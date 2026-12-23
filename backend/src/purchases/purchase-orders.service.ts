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
import { dec, qtyOut, roundMoney } from '../common/decimal';
import { pageArgs } from '../common/pagination';
import { PrismaService, TenantTransaction } from '../prisma/prisma.service';
import { money } from '../sales/money';
import { IDEMPOTENCY_KEY } from '../stock/dto/stock.dto';
import {
  CreatePurchaseOrderDto,
  PurchaseOrderListQuery,
  ReceivePurchaseOrderDto,
} from './dto/purchases.dto';
import { PurchasesService } from './purchases.service';

const fail = (code: string, message: string) => new UnprocessableEntityException({ code, message });
const conflict = (code: string, message: string) => new ConflictException({ code, message });
const isP2002 = (e: unknown) =>
  e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002';
function badKey(): never {
  throw fail(
    'idempotency_key_required',
    'En-tête Idempotency-Key obligatoire (8 à 128 caractères : lettres, chiffres, . _ : -).',
  );
}

const include = {
  items: { orderBy: { position: 'asc' }, include: { variant: { include: { product: true } } } },
  branch: true,
  supplier: true,
} satisfies Prisma.PurchaseOrderInclude;
type OrderRow = Prisma.PurchaseOrderGetPayload<{ include: typeof include }>;

const present = (o: OrderRow) => ({
  id: o.id,
  number: o.number,
  status: o.status,
  branch: { id: o.branch.id, code: o.branch.code, name: o.branch.name },
  supplier: { id: o.supplier.id, name: o.supplier.name },
  expectedDate: o.expectedDate ? o.expectedDate.toISOString().slice(0, 10) : null,
  note: o.note,
  total: money(o.total),
  receivedPurchaseId: o.receivedPurchaseId,
  createdAt: o.createdAt,
  items: o.items.map((i) => ({
    variantId: i.variantId,
    productName: [i.variant.product.name, i.variant.name].filter(Boolean).join(' — '),
    trackLots: i.variant.product.trackLots,
    quantity: qtyOut(i.quantity),
    unitCost: money(i.unitCost),
    lineTotal: money(i.lineTotal),
  })),
});

/** Bons de commande : brouillon → commandé → reçu (devient un achat) ou annulé. */
@Injectable()
export class PurchaseOrdersService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
    private readonly purchases: PurchasesService,
  ) {}

  private assertBranch(auth: AuthContext, branchId: string): void {
    if (auth.branchId && auth.branchId !== branchId) {
      throw new ForbiddenException({
        code: 'branch_forbidden',
        message: "Vous n'avez pas accès à cette succursale.",
      });
    }
  }

  async create(auth: AuthContext, dto: CreatePurchaseOrderDto, key: string | undefined) {
    if (!key || !IDEMPOTENCY_KEY.test(key)) badKey();
    this.assertBranch(auth, dto.branchId);
    const seen = new Set<string>();
    let total = dec(0);
    const lines = dto.items.map((it, position) => {
      if (seen.has(it.variantId)) {
        throw fail('duplicate_item', 'Un article ne peut figurer qu’une fois par commande.');
      }
      seen.add(it.variantId);
      const qty = dec(it.quantity);
      if (qty.lte(0)) throw fail('invalid_quantity', 'La quantité doit être > 0.');
      const unitCost = dec(it.unitCost);
      const lineTotal = roundMoney(qty.mul(unitCost));
      total = total.plus(lineTotal);
      return { variantId: it.variantId, qty, unitCost, lineTotal, position };
    });
    if (total.lte(0))
      throw fail('total_must_be_positive', 'Le total de la commande doit être > 0.');
    const run = () =>
      this.prisma.withTenant(auth.tenantId, async (tx) => {
        const tenantId = auth.tenantId;
        const prior = await tx.purchaseOrder.findFirst({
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
            prior.supplierId !== dto.supplierId ||
            prior.branchId !== dto.branchId ||
            !prior.total.equals(total) ||
            sig(
              prior.items.map((i) => ({ variantId: i.variantId, quantity: i.quantity.toString() })),
            ) !== sig(dto.items)
          ) {
            throw fail(
              'idempotency_conflict',
              'Cette Idempotency-Key a déjà servi pour une commande différente.',
            );
          }
          return { ...present(prior), replayed: true };
        }
        const branch = await tx.branch.findFirst({ where: { id: dto.branchId, tenantId } });
        if (!branch) throw new NotFoundException('Succursale introuvable');
        if (!branch.isActive) throw conflict('branch_inactive', 'Succursale désactivée.');
        const supplier = await tx.supplier.findFirst({ where: { id: dto.supplierId, tenantId } });
        if (!supplier) throw new NotFoundException('Fournisseur introuvable');
        if (!supplier.isActive) throw conflict('supplier_inactive', 'Fournisseur désactivé.');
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
        }
        const seq = await tx.$queryRaw<Array<{ last_value: number }>>`
          INSERT INTO document_sequences (tenant_id, branch_id, kind, last_value)
          VALUES (${tenantId}::uuid, ${branch.id}::uuid, 'purchase_order', 1)
          ON CONFLICT (tenant_id, branch_id, kind)
          DO UPDATE SET last_value = document_sequences.last_value + 1
          RETURNING last_value`;
        const number = `BC-${branch.code}-${String(seq[0].last_value).padStart(6, '0')}`;
        const order = await tx.purchaseOrder.create({
          data: {
            tenantId,
            branchId: branch.id,
            supplierId: supplier.id,
            number,
            expectedDate: dto.expectedDate ? new Date(`${dto.expectedDate}T00:00:00.000Z`) : null,
            note: dto.note?.trim() ?? null,
            total,
            idempotencyKey: key,
            actorUserId: auth.userId,
          },
        });
        await tx.purchaseOrderItem.createMany({
          data: lines.map((l) => ({
            tenantId,
            orderId: order.id,
            position: l.position,
            variantId: l.variantId,
            quantity: l.qty,
            unitCost: l.unitCost,
            lineTotal: l.lineTotal,
          })),
        });
        await this.audit.record(tx, {
          tenantId,
          actorUserId: auth.userId,
          deviceId: auth.deviceId,
          branchId: branch.id,
          action: 'purchase_order.created',
          entityType: 'purchase_order',
          entityId: order.id,
          after: { number, supplier: supplier.name, total: money(total) },
        });
        const full = await tx.purchaseOrder.findFirstOrThrow({
          where: { id: order.id, tenantId },
          include,
        });
        return { ...present(full), replayed: false };
      });
    try {
      return await run();
    } catch (e) {
      if (isP2002(e)) return run();
      throw e;
    }
  }

  private async load(tx: TenantTransaction, auth: AuthContext, id: string) {
    const o = await tx.purchaseOrder.findFirst({
      where: { id, tenantId: auth.tenantId },
      include,
    });
    if (!o) throw new NotFoundException('Bon de commande introuvable');
    this.assertBranch(auth, o.branchId);
    return o;
  }

  get(auth: AuthContext, id: string) {
    return this.prisma.withTenant(auth.tenantId, async (tx) =>
      present(await this.load(tx, auth, id)),
    );
  }

  async list(auth: AuthContext, q: PurchaseOrderListQuery) {
    if (q.branchId) this.assertBranch(auth, q.branchId);
    const where: Prisma.PurchaseOrderWhereInput = {
      tenantId: auth.tenantId,
      ...((q.branchId ?? auth.branchId) ? { branchId: q.branchId ?? auth.branchId! } : {}),
      ...(q.supplierId ? { supplierId: q.supplierId } : {}),
      ...(q.status ? { status: q.status } : {}),
    };
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const [rows, total] = await Promise.all([
        tx.purchaseOrder.findMany({
          where,
          include,
          orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
          ...pageArgs(q),
        }),
        tx.purchaseOrder.count({ where }),
      ]);
      return { items: rows.map(present), page: q.page, pageSize: q.pageSize, total };
    });
  }

  /** Transition gardée par le statut courant (UPDATE conditionnel : aucune course possible). */
  private async transition(
    tx: TenantTransaction,
    auth: AuthContext,
    o: OrderRow,
    from: string[],
    to: 'ordered' | 'cancelled' | 'received',
    receivedPurchaseId?: string,
  ) {
    const r = await tx.purchaseOrder.updateMany({
      where: { id: o.id, tenantId: auth.tenantId, status: { in: from }, version: o.version },
      data: {
        status: to,
        version: { increment: 1 },
        updatedAt: new Date(),
        ...(receivedPurchaseId ? { receivedPurchaseId } : {}),
      },
    });
    if (r.count !== 1) {
      throw conflict(
        'order_status_conflict',
        `Ce bon de commande ne peut plus passer à « ${to} » (statut actuel modifié).`,
      );
    }
    await this.audit.record(tx, {
      tenantId: auth.tenantId,
      actorUserId: auth.userId,
      deviceId: auth.deviceId,
      branchId: o.branchId,
      action: `purchase_order.${to}`,
      entityType: 'purchase_order',
      entityId: o.id,
      after: { number: o.number },
    });
  }

  send(auth: AuthContext, id: string) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const o = await this.load(tx, auth, id);
      if (o.status === 'ordered') return present(o); // rejeu sans effet
      if (o.status !== 'draft') {
        throw conflict('order_status_conflict', `Un bon « ${o.status} » ne peut pas être envoyé.`);
      }
      await this.transition(tx, auth, o, ['draft'], 'ordered');
      return present(await this.load(tx, auth, id));
    });
  }

  cancel(auth: AuthContext, id: string) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const o = await this.load(tx, auth, id);
      if (o.status === 'cancelled') return present(o);
      if (o.status === 'received') {
        throw conflict('order_status_conflict', 'Un bon déjà reçu ne peut pas être annulé.');
      }
      await this.transition(tx, auth, o, ['draft', 'ordered'], 'cancelled');
      return present(await this.load(tx, auth, id));
    });
  }

  async receive(
    auth: AuthContext,
    id: string,
    dto: ReceivePurchaseOrderDto,
    key: string | undefined,
  ) {
    if (!key || !IDEMPOTENCY_KEY.test(key)) badKey();
    const run = () =>
      this.prisma.withTenant(auth.tenantId, async (tx) => {
        const o = await this.load(tx, auth, id);
        if (o.status === 'received') {
          const p = await tx.purchase.findFirst({
            where: { id: o.receivedPurchaseId!, tenantId: auth.tenantId },
          });
          if (p?.idempotencyKey === key) {
            return {
              order: present(o),
              purchase: await this.purchases.getIn(tx, auth, o.receivedPurchaseId!),
              replayed: true,
            };
          }
          throw conflict('order_status_conflict', 'Ce bon de commande est déjà reçu.');
        }
        if (o.status !== 'ordered') {
          throw conflict(
            'order_status_conflict',
            'Seul un bon « commandé » peut être reçu (envoyez-le d’abord).',
          );
        }
        const lotsOf = (variantId: string) => {
          const lots = (dto.lots ?? []).filter((l) => l.variantId === variantId);
          return lots.length > 0 ? lots : undefined;
        };
        if (dto.lots?.some((l) => !o.items.some((i) => i.variantId === l.variantId))) {
          throw new NotFoundException('Lot reçu pour un article absent du bon de commande');
        }
        const purchase = await this.purchases.createInTx(
          tx,
          auth,
          {
            supplierId: o.supplierId,
            branchId: o.branchId,
            invoiceRef: dto.invoiceRef,
            note: dto.note ?? `Bon de commande ${o.number}`,
            items: o.items.map((i) => ({
              variantId: i.variantId,
              quantity: i.quantity.toFixed(),
              unitCost: i.unitCost.toFixed(),
              lots: lotsOf(i.variantId),
            })),
            payments: dto.payments,
            updateCostPrice: dto.updateCostPrice,
          },
          key,
        );
        await this.transition(tx, auth, o, ['ordered'], 'received', purchase.id);
        return {
          order: present(await this.load(tx, auth, id)),
          purchase,
          replayed: false,
        };
      });
    try {
      return await run();
    } catch (e) {
      if (isP2002(e)) return run();
      throw e;
    }
  }
}
