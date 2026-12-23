import {
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
  UnprocessableEntityException,
} from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { AuditService } from '../audit/audit.service';
import type { AuthContext } from '../auth/auth.types';
import { dec, qtyOut } from '../common/decimal';
import { pageArgs } from '../common/pagination';
import { PrismaService, TenantTransaction } from '../prisma/prisma.service';
import { IDEMPOTENCY_KEY } from './dto/stock.dto';
import { CreateTransferDto, TransferListQuery } from './dto/transfers.dto';
import { StockService } from './stock.service';

const fail = (code: string, message: string) => new UnprocessableEntityException({ code, message });
const isP2002 = (e: unknown) =>
  e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002';

const include = {
  items: true,
  from: true,
  to: true,
} satisfies Prisma.StockTransferInclude;
type TransferRow = Prisma.StockTransferGetPayload<{ include: typeof include }>;

const present = (t: TransferRow) => ({
  id: t.id,
  number: t.number,
  from: { id: t.from.id, code: t.from.code, name: t.from.name },
  to: { id: t.to.id, code: t.to.code, name: t.to.name },
  note: t.note,
  createdAt: t.createdAt,
  items: t.items.map((i) => ({ variantId: i.variantId, quantity: qtyOut(i.quantity) })),
});

/** Transfert immédiat de stock entre deux succursales : sortie à la source, entrée à la destination. */
@Injectable()
export class TransfersService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
    private readonly stock: StockService,
  ) {}

  async create(auth: AuthContext, dto: CreateTransferDto, key: string | undefined) {
    if (!key || !IDEMPOTENCY_KEY.test(key)) {
      throw fail(
        'idempotency_key_required',
        'En-tête Idempotency-Key obligatoire (8 à 128 caractères : lettres, chiffres, . _ : -).',
      );
    }
    if (dto.fromBranchId === dto.toBranchId) {
      throw fail('same_branch', 'Les succursales source et destination doivent différer.');
    }
    // Un utilisateur limité à une succursale ne peut sortir du stock que de la sienne.
    if (auth.branchId && auth.branchId !== dto.fromBranchId) {
      throw new ForbiddenException({
        code: 'branch_forbidden',
        message: "Vous n'avez pas accès à cette succursale.",
      });
    }
    const seen = new Set<string>();
    const lines = dto.items.map((i) => {
      if (seen.has(i.variantId)) {
        throw fail('duplicate_item', 'Un article ne peut figurer qu’une fois par transfert.');
      }
      seen.add(i.variantId);
      const qty = dec(i.quantity);
      if (qty.lte(0)) throw fail('invalid_quantity', 'La quantité doit être > 0.');
      return { variantId: i.variantId, qty };
    });
    const run = () =>
      this.prisma.withTenant(auth.tenantId, (tx) => this.createInTx(tx, auth, dto, lines, key));
    try {
      return await run();
    } catch (e) {
      if (isP2002(e)) return run();
      throw e;
    }
  }

  private async createInTx(
    tx: TenantTransaction,
    auth: AuthContext,
    dto: CreateTransferDto,
    lines: Array<{ variantId: string; qty: Prisma.Decimal }>,
    key: string,
  ) {
    const tenantId = auth.tenantId;
    const prior = await tx.stockTransfer.findFirst({
      where: { tenantId, idempotencyKey: key },
      include,
    });
    if (prior) {
      const sig = (rows: Array<{ variantId: string; quantity: string }>) =>
        rows
          .map((r) => `${r.variantId}:${dec(r.quantity).toFixed(3)}`)
          .sort()
          .join('|');
      if (
        prior.fromBranchId !== dto.fromBranchId ||
        prior.toBranchId !== dto.toBranchId ||
        sig(
          prior.items.map((i) => ({ variantId: i.variantId, quantity: i.quantity.toString() })),
        ) !== sig(dto.items)
      ) {
        throw fail(
          'idempotency_conflict',
          'Cette Idempotency-Key a déjà servi pour un transfert différent.',
        );
      }
      return { ...present(prior), replayed: true };
    }
    const [from, to] = await Promise.all([
      tx.branch.findFirst({ where: { id: dto.fromBranchId, tenantId } }),
      tx.branch.findFirst({ where: { id: dto.toBranchId, tenantId } }),
    ]);
    if (!from || !to) throw new NotFoundException('Succursale introuvable');
    if (!from.isActive || !to.isActive) {
      throw new ConflictException({ code: 'branch_inactive', message: 'Succursale désactivée.' });
    }
    const variants = await tx.productVariant.findMany({
      where: { tenantId, id: { in: lines.map((l) => l.variantId) } },
      include: { product: true },
    });
    const byId = new Map(variants.map((v) => [v.id, v]));
    for (const l of lines) {
      const v = byId.get(l.variantId);
      if (!v || !v.isActive || !v.product.isActive) {
        throw new NotFoundException('Article introuvable ou inactif');
      }
      if (!v.product.trackStock) {
        throw new ConflictException({
          code: 'stock_not_tracked',
          message: `Le stock de « ${v.product.name} » n'est pas suivi : transfert impossible.`,
        });
      }
    }
    const seq = await tx.$queryRaw<Array<{ last_value: number }>>`
      INSERT INTO document_sequences (tenant_id, branch_id, kind, last_value)
      VALUES (${tenantId}::uuid, ${from.id}::uuid, 'stock_transfer', 1)
      ON CONFLICT (tenant_id, branch_id, kind)
      DO UPDATE SET last_value = document_sequences.last_value + 1
      RETURNING last_value`;
    const number = `T-${from.code}-${String(seq[0].last_value).padStart(6, '0')}`;
    const row = await tx.stockTransfer.create({
      data: {
        tenantId,
        number,
        fromBranchId: from.id,
        toBranchId: to.id,
        note: dto.note?.trim() ?? null,
        idempotencyKey: key,
        actorUserId: auth.userId,
      },
    });
    await tx.stockTransferItem.createMany({
      data: lines.map((l) => ({
        tenantId,
        transferId: row.id,
        variantId: l.variantId,
        quantity: l.qty,
      })),
    });
    // Ordre stable (anti-interblocage) : sortie puis entrée, article par article.
    for (const l of [...lines].sort((a, b) => a.variantId.localeCompare(b.variantId))) {
      const cost = byId.get(l.variantId)!.costPrice;
      const out = await this.stock.applyMovement(tx, auth, {
        branchId: from.id,
        variantId: l.variantId,
        type: 'transfer_out',
        delta: l.qty.neg(),
        unitCost: cost,
        reference: number,
        reason: null,
      });
      await this.stock.applyMovement(tx, auth, {
        branchId: to.id,
        variantId: l.variantId,
        type: 'transfer_in',
        delta: l.qty,
        lots: { mirrorOf: out.id },
        unitCost: cost,
        reference: number,
        reason: null,
      });
    }
    await this.audit.record(tx, {
      tenantId,
      actorUserId: auth.userId,
      deviceId: auth.deviceId,
      branchId: from.id,
      action: 'stock.transferred',
      entityType: 'stock_transfer',
      entityId: row.id,
      after: { number, from: from.code, to: to.code, lines: lines.length },
    });
    const full = await tx.stockTransfer.findFirstOrThrow({
      where: { id: row.id, tenantId },
      include,
    });
    return { ...present(full), replayed: false };
  }

  async get(auth: AuthContext, id: string) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const t = await tx.stockTransfer.findFirst({
        where: { id, tenantId: auth.tenantId },
        include,
      });
      if (!t) throw new NotFoundException('Transfert introuvable');
      this.assertVisible(auth, t);
      return present(t);
    });
  }

  private assertVisible(auth: AuthContext, t: { fromBranchId: string; toBranchId: string }) {
    if (auth.branchId && auth.branchId !== t.fromBranchId && auth.branchId !== t.toBranchId) {
      throw new ForbiddenException({
        code: 'branch_forbidden',
        message: "Vous n'avez pas accès à cette succursale.",
      });
    }
  }

  async list(auth: AuthContext, q: TransferListQuery) {
    const scope = q.branchId ?? auth.branchId ?? undefined;
    if (auth.branchId && q.branchId && q.branchId !== auth.branchId) {
      throw new ForbiddenException({
        code: 'branch_forbidden',
        message: "Vous n'avez pas accès à cette succursale.",
      });
    }
    const where: Prisma.StockTransferWhereInput = {
      tenantId: auth.tenantId,
      ...(scope ? { OR: [{ fromBranchId: scope }, { toBranchId: scope }] } : {}),
    };
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const [rows, total] = await Promise.all([
        tx.stockTransfer.findMany({
          where,
          include,
          orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
          ...pageArgs(q),
        }),
        tx.stockTransfer.count({ where }),
      ]);
      return { items: rows.map(present), page: q.page, pageSize: q.pageSize, total };
    });
  }
}
