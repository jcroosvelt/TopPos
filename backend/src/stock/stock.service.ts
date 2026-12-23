import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
  UnprocessableEntityException,
} from '@nestjs/common';
import { Prisma, StockMovementType } from '@prisma/client';
import { AuditService } from '../audit/audit.service';
import type { AuthContext } from '../auth/auth.types';
import { dec, moneyOut, qtyOut } from '../common/decimal';
import { pageArgs } from '../common/pagination';
import { PrismaService, TenantTransaction } from '../prisma/prisma.service';
import { LotRouting, LotsService } from './lots.service';
import {
  AdjustmentDirection,
  BalanceQuery,
  CreateMovementDto,
  IDEMPOTENCY_KEY,
  MovementListQuery,
} from './dto/stock.dto';

type Movement = Prisma.StockMovementGetPayload<object>;

const present = (m: Movement) => ({
  id: m.id,
  branchId: m.branchId,
  variantId: m.variantId,
  type: m.type,
  quantityDelta: qtyOut(m.quantityDelta),
  balanceAfter: qtyOut(m.balanceAfter),
  unitCost: moneyOut(m.unitCost),
  reason: m.reason,
  reference: m.reference,
  actorUserId: m.actorUserId,
  stockCountId: m.stockCountId,
  createdAt: m.createdAt,
});

const AUDITED: StockMovementType[] = [
  'initial',
  'adjustment',
  'loss',
  'damage',
  'count_correction',
];
const REASON_REQUIRED: StockMovementType[] = ['adjustment', 'loss', 'damage'];

export interface MovementInput {
  branchId: string;
  variantId: string;
  type: StockMovementType;
  /** Variation signée déjà résolue. */
  delta: Prisma.Decimal;
  unitCost?: Prisma.Decimal | null;
  reason?: string | null;
  reference?: string | null;
  stockCountId?: string | null;
  idempotencyKey?: string | null;
  /** Répartition par lots (ignorée si l'article n'est pas suivi par lots). */
  lots?: LotRouting;
}

@Injectable()
export class StockService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
    private readonly lots: LotsService,
  ) {}

  /** Une personne rattachée à une succursale ne peut agir que sur celle-ci. */
  assertBranchAccess(auth: AuthContext, branchId: string): void {
    if (auth.branchId && auth.branchId !== branchId) {
      throw new ForbiddenException({
        code: 'branch_forbidden',
        message: "Vous n'avez pas accès à cette succursale.",
      });
    }
  }

  // ───────────── Écriture ─────────────

  async createMovement(auth: AuthContext, dto: CreateMovementDto, idempotencyKey?: string) {
    this.assertBranchAccess(auth, dto.branchId);
    if (idempotencyKey !== undefined && !IDEMPOTENCY_KEY.test(idempotencyKey)) {
      throw new BadRequestException({
        code: 'invalid_idempotency_key',
        message: 'Idempotency-Key invalide (8 à 128 caractères : lettres, chiffres, . _ : -).',
      });
    }
    const quantity = dec(dto.quantity);
    if (quantity.lte(0)) {
      throw new BadRequestException({
        code: 'invalid_quantity',
        message: 'La quantité doit être > 0.',
      });
    }
    if (dto.type === 'adjustment' && !dto.direction) {
      throw new BadRequestException({
        code: 'direction_required',
        message: 'Un ajustement exige `direction` (increase ou decrease).',
      });
    }
    if (REASON_REQUIRED.includes(dto.type as StockMovementType) && !dto.reason?.trim()) {
      throw new BadRequestException({
        code: 'reason_required',
        message: 'Un motif est obligatoire.',
      });
    }
    const negative =
      dto.type === 'issue' ||
      dto.type === 'loss' ||
      dto.type === 'damage' ||
      (dto.type === 'adjustment' && dto.direction === AdjustmentDirection.decrease);
    const input: MovementInput = {
      branchId: dto.branchId,
      variantId: dto.variantId,
      type: dto.type as StockMovementType,
      delta: negative ? quantity.neg() : quantity,
      unitCost: dto.unitCost !== undefined ? dec(dto.unitCost) : null,
      reason: dto.reason?.trim() ?? null,
      reference: dto.reference ?? null,
      idempotencyKey: idempotencyKey ?? null,
      lots: { lots: dto.lots, lotId: dto.lotId },
    };

    const run = () =>
      this.prisma.withTenant(auth.tenantId, async (tx) => {
        if (idempotencyKey) {
          const existing = await this.findByKey(tx, auth.tenantId, idempotencyKey);
          if (existing) return { movement: this.replay(existing, input), replayed: true };
        }
        const movement = await this.applyMovement(tx, auth, input);
        return { movement, replayed: false };
      });

    try {
      const { movement, replayed } = await run();
      return { ...present(movement), replayed };
    } catch (e) {
      // Course entre deux requêtes portant la même clé : la seconde retrouve la première.
      if (
        idempotencyKey &&
        e instanceof Prisma.PrismaClientKnownRequestError &&
        e.code === 'P2002'
      ) {
        const { movement } = await run();
        return { ...present(movement), replayed: true };
      }
      throw e;
    }
  }

  private async findByKey(tx: TenantTransaction, tenantId: string, key: string) {
    return tx.stockMovement.findFirst({ where: { tenantId, idempotencyKey: key } });
  }

  /** Même clé, charge utile différente : refus explicite (jamais de second effet silencieux). */
  private replay(existing: Movement, input: MovementInput): Movement {
    const same =
      existing.branchId === input.branchId &&
      existing.variantId === input.variantId &&
      existing.type === input.type &&
      existing.quantityDelta.equals(input.delta);
    if (!same) {
      throw new UnprocessableEntityException({
        code: 'idempotency_conflict',
        message: 'Cette Idempotency-Key a déjà servi pour une opération différente.',
      });
    }
    return existing;
  }

  /**
   * Applique un mouvement : met à jour le solde de façon atomique (verrou de ligne),
   * refuse un solde négatif, puis ajoute la ligne au journal avec le solde résultant.
   */
  async applyMovement(
    tx: TenantTransaction,
    auth: AuthContext,
    input: MovementInput,
  ): Promise<Movement> {
    const tenantId = auth.tenantId;
    const branch = await tx.branch.findFirst({ where: { id: input.branchId, tenantId } });
    if (!branch) throw new NotFoundException('Succursale introuvable');
    if (!branch.isActive) {
      throw new ConflictException({ code: 'branch_inactive', message: 'Succursale désactivée.' });
    }
    const variant = await tx.productVariant.findFirst({
      where: { id: input.variantId, tenantId },
      include: { product: { include: { unit: true } } },
    });
    if (!variant) throw new NotFoundException('Article introuvable');
    if (!variant.product.trackStock) {
      throw new ConflictException({
        code: 'stock_not_tracked',
        message: 'Le suivi de stock est désactivé pour ce produit.',
      });
    }
    if (!variant.product.unit.allowDecimal && !input.delta.mod(1).isZero()) {
      throw new BadRequestException({
        code: 'quantity_must_be_integer',
        message: `L'unité « ${variant.product.unit.code} » n'accepte que des quantités entières.`,
      });
    }

    if (input.type === 'initial') {
      const prior = await tx.stockMovement.count({
        where: { tenantId, branchId: input.branchId, variantId: input.variantId },
      });
      if (prior > 0) {
        throw new ConflictException({
          code: 'initial_stock_exists',
          message: 'Le stock initial ne peut être saisi que sur un article sans mouvement.',
        });
      }
    }

    await tx.$executeRaw`
      INSERT INTO inventories (tenant_id, branch_id, variant_id, quantity)
      VALUES (${tenantId}::uuid, ${input.branchId}::uuid, ${input.variantId}::uuid, 0)
      ON CONFLICT (tenant_id, branch_id, variant_id) DO NOTHING`;
    const delta = input.delta.toFixed();
    const updated = await tx.$queryRaw<Array<{ quantity: Prisma.Decimal }>>`
      UPDATE inventories SET quantity = quantity + ${delta}::numeric, updated_at = now()
      WHERE tenant_id = ${tenantId}::uuid AND branch_id = ${input.branchId}::uuid
        AND variant_id = ${input.variantId}::uuid AND quantity + ${delta}::numeric >= 0
      RETURNING quantity`;
    if (updated.length === 0) {
      throw new ConflictException({
        code: 'insufficient_stock',
        message: 'Stock insuffisant : le solde ne peut pas devenir négatif.',
      });
    }
    const balanceAfter = dec(updated[0].quantity);

    const movement = await tx.stockMovement.create({
      data: {
        tenantId,
        branchId: input.branchId,
        variantId: input.variantId,
        type: input.type,
        quantityDelta: input.delta,
        balanceAfter,
        unitCost: input.unitCost ?? null,
        reason: input.reason ?? null,
        reference: input.reference ?? null,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        stockCountId: input.stockCountId ?? null,
        idempotencyKey: input.idempotencyKey ?? null,
      },
    });

    // Relu APRÈS le verrou du solde : l'activation du suivi par lots prend ce même verrou.
    const current = await tx.product.findUniqueOrThrow({
      where: { id: variant.productId },
      select: { trackLots: true },
    });
    if (current.trackLots) {
      await this.lots.allocate(tx, auth, movement, input.lots ?? {});
    } else if (input.lots?.lots?.length || input.lots?.lotId) {
      throw new UnprocessableEntityException({
        code: 'lots_not_tracked',
        message: "Cet article n'est pas suivi par lots.",
      });
    }

    if (AUDITED.includes(input.type)) {
      await this.audit.record(tx, {
        tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        branchId: input.branchId,
        action: `stock.${input.type}`,
        entityType: 'stock_movement',
        entityId: movement.id,
        after: {
          variantId: input.variantId,
          delta: qtyOut(input.delta),
          balanceAfter: qtyOut(balanceAfter),
          reason: input.reason ?? null,
        },
        requestId: auth.requestId,
      });
    }
    return movement;
  }

  // ───────────── Lecture ─────────────

  async movements(auth: AuthContext, query: MovementListQuery) {
    if (query.branchId) this.assertBranchAccess(auth, query.branchId);
    const where: Prisma.StockMovementWhereInput = {
      tenantId: auth.tenantId,
      ...((query.branchId ?? auth.branchId) ? { branchId: query.branchId ?? auth.branchId! } : {}),
      ...(query.variantId ? { variantId: query.variantId } : {}),
      ...(query.type ? { type: query.type as StockMovementType } : {}),
    };
    const [rows, total] = await this.prisma.withTenant(auth.tenantId, (tx) =>
      Promise.all([
        tx.stockMovement.findMany({
          where,
          orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
          ...pageArgs(query),
        }),
        tx.stockMovement.count({ where }),
      ]),
    );
    return { items: rows.map(present), page: query.page, pageSize: query.pageSize, total };
  }

  async balances(auth: AuthContext, query: BalanceQuery) {
    if (query.branchId) this.assertBranchAccess(auth, query.branchId);
    const branchId = query.branchId ?? auth.branchId ?? undefined;
    const where: Prisma.InventoryWhereInput = {
      tenantId: auth.tenantId,
      ...(branchId ? { branchId } : {}),
      ...(query.variantId ? { variantId: query.variantId } : {}),
    };
    const [rows, total] = await this.prisma.withTenant(auth.tenantId, (tx) =>
      Promise.all([
        tx.inventory.findMany({
          where,
          include: {
            variant: {
              include: { product: { select: { id: true, name: true, trackLots: true } } },
            },
          },
          orderBy: [{ branchId: 'asc' }, { variantId: 'asc' }],
          ...pageArgs(query),
        }),
        tx.inventory.count({ where }),
      ]),
    );
    return {
      items: rows.map((r) => ({
        branchId: r.branchId,
        variantId: r.variantId,
        sku: r.variant.sku,
        variantName: r.variant.name,
        productId: r.variant.product.id,
        productName: r.variant.product.name,
        trackLots: r.variant.product.trackLots,
        quantity: qtyOut(r.quantity),
        minStock: qtyOut(r.variant.minStock),
      })),
      page: query.page,
      pageSize: query.pageSize,
      total,
    };
  }

  /** Articles dont le stock est inférieur ou égal au minimum (y compris ceux sans aucun mouvement). */
  async alerts(auth: AuthContext, branchId: string) {
    this.assertBranchAccess(auth, branchId);
    const rows = await this.prisma.withTenant(
      auth.tenantId,
      (tx) =>
        tx.$queryRaw<
          Array<{
            variant_id: string;
            sku: string;
            product_name: string;
            quantity: Prisma.Decimal;
            min_stock: Prisma.Decimal;
          }>
        >`
        SELECT v.id AS variant_id, v.sku, p.name AS product_name,
               COALESCE(i.quantity, 0) AS quantity, v.min_stock
        FROM product_variants v
        JOIN products p ON p.tenant_id = v.tenant_id AND p.id = v.product_id
        LEFT JOIN inventories i ON i.tenant_id = v.tenant_id AND i.variant_id = v.id
          AND i.branch_id = ${branchId}::uuid
        WHERE v.tenant_id = ${auth.tenantId}::uuid AND p.track_stock AND p.is_active AND v.is_active
          AND v.min_stock > 0 AND COALESCE(i.quantity, 0) <= v.min_stock
        ORDER BY p.name, v.sku`,
    );
    return rows.map((r) => ({
      variantId: r.variant_id,
      sku: r.sku,
      productName: r.product_name,
      quantity: qtyOut(dec(r.quantity)),
      minStock: qtyOut(dec(r.min_stock)),
    }));
  }

  /**
   * Valorisation au PRIX D'ACHAT ACTUEL de chaque article (pas de coût moyen pondéré en Phase 2 :
   * limite documentée). Les soldes négatifs n'existent pas (refusés).
   */
  async valuation(auth: AuthContext, branchId: string) {
    this.assertBranchAccess(auth, branchId);
    const { rows, business } = await this.prisma.withTenant(auth.tenantId, async (tx) => ({
      rows: await tx.$queryRaw<Array<{ total: Prisma.Decimal | null; lines: bigint }>>`
        SELECT SUM(i.quantity * v.cost_price) AS total, COUNT(*) AS lines
        FROM inventories i
        JOIN product_variants v ON v.tenant_id = i.tenant_id AND v.id = i.variant_id
        WHERE i.tenant_id = ${auth.tenantId}::uuid AND i.branch_id = ${branchId}::uuid
          AND i.quantity > 0`,
      business: await tx.business.findFirst({ where: { tenantId: auth.tenantId } }),
    }));
    return {
      branchId,
      currency: business?.baseCurrency ?? null,
      method: 'prix_achat_actuel',
      totalValue: moneyOut(dec(rows[0]?.total ?? 0)),
      lines: Number(rows[0]?.lines ?? 0),
    };
  }

  /** Rapprochement : soldes matérialisés vs somme du journal. Doit toujours renvoyer une liste vide. */
  async reconciliation(auth: AuthContext, branchId: string) {
    this.assertBranchAccess(auth, branchId);
    const rows = await this.prisma.withTenant(
      auth.tenantId,
      (tx) =>
        tx.$queryRaw<
          Array<{ variant_id: string; balance: Prisma.Decimal; journal: Prisma.Decimal }>
        >`
        SELECT COALESCE(i.variant_id, m.variant_id) AS variant_id,
               COALESCE(i.quantity, 0) AS balance, COALESCE(m.total, 0) AS journal
        FROM (SELECT variant_id, quantity FROM inventories
              WHERE tenant_id = ${auth.tenantId}::uuid AND branch_id = ${branchId}::uuid) i
        FULL JOIN (SELECT variant_id, SUM(quantity_delta) AS total FROM stock_movements
                   WHERE tenant_id = ${auth.tenantId}::uuid AND branch_id = ${branchId}::uuid
                   GROUP BY variant_id) m ON m.variant_id = i.variant_id
        WHERE COALESCE(i.quantity, 0) <> COALESCE(m.total, 0)`,
    );
    return {
      branchId,
      consistent: rows.length === 0,
      mismatches: rows.map((r) => ({
        variantId: r.variant_id,
        balance: qtyOut(dec(r.balance)),
        journal: qtyOut(dec(r.journal)),
      })),
    };
  }
}
