import { Injectable, NotFoundException } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { AuditService } from '../../audit/audit.service';
import type { AuthContext } from '../../auth/auth.types';
import { dec, qtyOut } from '../../common/decimal';
import { PrismaService } from '../../prisma/prisma.service';
import { LotsService, OPENING_LOT } from '../../stock/lots.service';
import { assertBranch, conflict, fail, versionConflict } from '../sector-support';
import { LotListQuery, UpdateLotDto } from '../sector.dto';

const day = (d: Date | null) => d?.toISOString().slice(0, 10) ?? null;

/** Pharmacie : suivi par lots, péremption, blocage (rappel) et traçabilité jusqu'au client. */
@Injectable()
export class PharmacyService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
    private readonly lots: LotsService,
  ) {}

  /**
   * Active ou retire le suivi par lots d'un produit. À l'activation, le stock présent est repris
   * dans un lot `STOCK-INITIAL` sans date. Le retrait exige un stock nul partout.
   */
  async setTracking(auth: AuthContext, productId: string, enabled: boolean) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const tenantId = auth.tenantId;
      const rows = await tx.$queryRaw<
        Array<{ track_lots: boolean; track_stock: boolean }>
      >`SELECT track_lots, track_stock FROM products
         WHERE id = ${productId}::uuid AND tenant_id = ${tenantId}::uuid FOR UPDATE`;
      if (rows.length === 0) throw new NotFoundException('Produit introuvable');
      if (rows[0].track_lots === enabled) return { productId, trackLots: enabled };
      if (enabled && !rows[0].track_stock) {
        throw conflict('stock_not_tracked', "Activez d'abord le suivi de stock du produit.");
      }
      // Même verrou que les mouvements de stock : aucun mouvement ne passe pendant la bascule.
      const stock = await tx.$queryRaw<
        Array<{ branch_id: string; variant_id: string; quantity: Prisma.Decimal }>
      >`SELECT i.branch_id, i.variant_id, i.quantity FROM inventories i
         JOIN product_variants v ON v.tenant_id = i.tenant_id AND v.id = i.variant_id
         WHERE i.tenant_id = ${tenantId}::uuid AND v.product_id = ${productId}::uuid
         ORDER BY i.variant_id, i.branch_id FOR UPDATE OF i`;
      const present = stock.filter((s) => dec(s.quantity).gt(0));
      if (!enabled && present.length > 0) {
        throw conflict('stock_not_empty', 'Le suivi par lots ne se retire que sur un stock nul.');
      }
      await tx.product.updateMany({
        where: { tenantId, id: productId },
        data: { trackLots: enabled, version: { increment: 1 } },
      });
      if (enabled) {
        for (const s of present) {
          const lot = await tx.productLot.upsert({
            where: {
              tenantId_variantId_lotNumber: {
                tenantId,
                variantId: s.variant_id,
                lotNumber: OPENING_LOT,
              },
            },
            create: { tenantId, variantId: s.variant_id, lotNumber: OPENING_LOT },
            update: {},
          });
          await this.lots.move(tx, tenantId, {
            branchId: s.branch_id,
            lotId: lot.id,
            delta: dec(s.quantity),
            stockMovementId: null,
            saleLineId: null,
          });
        }
      }
      await this.audit.record(tx, {
        tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        action: 'product.lot_tracking_changed',
        entityType: 'product',
        entityId: productId,
        after: { trackLots: enabled, reprise: present.length },
        requestId: auth.requestId,
      });
      return { productId, trackLots: enabled };
    });
  }

  async list(auth: AuthContext, q: LotListQuery) {
    if (q.branchId) assertBranch(auth, q.branchId);
    const branchId = q.branchId ?? auth.branchId ?? null;
    const days = q.days ?? 90;
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const today = await this.lots.today(tx, auth.tenantId);
      const status = q.status
        ? {
            expired: Prisma.sql`AND l.expiry_date < ${today}::date`,
            expiring: Prisma.sql`AND l.expiry_date >= ${today}::date AND l.expiry_date <= ${today}::date + ${days}::int`,
            blocked: Prisma.sql`AND l.is_blocked`,
            available: Prisma.sql`AND NOT l.is_blocked AND (l.expiry_date IS NULL OR l.expiry_date >= ${today}::date)`,
          }[q.status]!
        : Prisma.empty;
      const like = q.q ? `%${q.q.replace(/[\\%_]/g, '\\$&')}%` : null;
      const from = Prisma.sql`
        FROM product_lots l
        JOIN product_variants v ON v.tenant_id = l.tenant_id AND v.id = l.variant_id
        JOIN products p ON p.tenant_id = v.tenant_id AND p.id = v.product_id
        JOIN LATERAL (
          SELECT COALESCE(SUM(lb.quantity), 0) AS quantity FROM lot_balances lb
          WHERE lb.tenant_id = l.tenant_id AND lb.lot_id = l.id
            AND (${branchId}::uuid IS NULL OR lb.branch_id = ${branchId}::uuid)
        ) b ON true
        WHERE l.tenant_id = ${auth.tenantId}::uuid AND b.quantity > 0
          AND (${q.variantId ?? null}::uuid IS NULL OR l.variant_id = ${q.variantId ?? null}::uuid)
          AND (${like}::text IS NULL OR l.lot_number ILIKE ${like} OR p.name ILIKE ${like})
          ${status}`;
      const rows = await tx.$queryRaw<
        Array<{
          id: string;
          lot_number: string;
          expiry_date: Date | null;
          is_blocked: boolean;
          block_reason: string | null;
          version: number;
          variant_id: string;
          variant_name: string;
          sku: string;
          product_name: string;
          quantity: Prisma.Decimal;
          days_left: number | null;
        }>
      >`SELECT l.id, l.lot_number, l.expiry_date, l.is_blocked, l.block_reason, l.version,
               v.id AS variant_id, v.name AS variant_name, v.sku, p.name AS product_name,
               b.quantity, (l.expiry_date - ${today}::date)::int AS days_left
        ${from}
        ORDER BY l.expiry_date ASC NULLS LAST, p.name, l.lot_number
        LIMIT ${q.pageSize} OFFSET ${(q.page - 1) * q.pageSize}`;
      const total = await tx.$queryRaw<Array<{ n: number }>>`SELECT count(*)::int AS n ${from}`;
      return {
        items: rows.map((r) => ({
          id: r.id,
          lotNumber: r.lot_number,
          expiryDate: day(r.expiry_date),
          daysLeft: r.days_left,
          state: r.is_blocked
            ? 'blocked'
            : r.days_left === null
              ? 'undated'
              : r.days_left < 0
                ? 'expired'
                : r.days_left <= days
                  ? 'expiring'
                  : 'ok',
          blockReason: r.block_reason,
          variantId: r.variant_id,
          productName: r.product_name,
          variantName: r.variant_name,
          sku: r.sku,
          quantity: qtyOut(dec(r.quantity)),
          version: r.version,
        })),
        page: q.page,
        pageSize: q.pageSize,
        total: total[0].n,
      };
    });
  }

  /** Bloque (rappel, quarantaine), débloque ou corrige la date d'un lot ; toujours motivé et audité. */
  async update(auth: AuthContext, id: string, dto: UpdateLotDto) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const tenantId = auth.tenantId;
      const before = await tx.productLot.findFirst({ where: { tenantId, id } });
      if (!before) throw new NotFoundException('Lot introuvable');
      if (dto.isBlocked === undefined && dto.expiryDate === undefined) {
        throw fail('nothing_to_update', 'Aucune modification demandée.');
      }
      let expiryDate: Date | undefined;
      if (dto.expiryDate !== undefined) {
        expiryDate = new Date(`${dto.expiryDate}T00:00:00.000Z`);
        if (day(expiryDate) !== dto.expiryDate) {
          throw fail('invalid_expiry_date', 'Date de péremption inexistante.');
        }
      }
      const r = await tx.productLot.updateMany({
        where: { tenantId, id, version: dto.version },
        data: {
          ...(dto.isBlocked !== undefined
            ? { isBlocked: dto.isBlocked, blockReason: dto.isBlocked ? dto.reason.trim() : null }
            : {}),
          ...(expiryDate ? { expiryDate } : {}),
          version: { increment: 1 },
        },
      });
      if (r.count !== 1) throw versionConflict();
      const after = await tx.productLot.findUniqueOrThrow({ where: { id } });
      const view = (l: typeof after) => ({
        isBlocked: l.isBlocked,
        expiryDate: day(l.expiryDate),
      });
      await this.audit.record(tx, {
        tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        action: 'lot.updated',
        entityType: 'product_lot',
        entityId: id,
        before: view(before),
        after: { ...view(after), lotNumber: after.lotNumber, reason: dto.reason.trim() },
        requestId: auth.requestId,
      });
      return {
        id,
        lotNumber: after.lotNumber,
        ...view(after),
        blockReason: after.blockReason,
        version: after.version,
      };
    });
  }

  /** Traçabilité : d'où vient le lot, où il se trouve, à qui il a été vendu. */
  async trace(auth: AuthContext, id: string) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const tenantId = auth.tenantId;
      const lot = await tx.productLot.findFirst({
        where: { tenantId, id },
        include: {
          variant: { include: { product: true } },
          balances: { include: { branch: true } },
          movements: {
            where: auth.branchId ? { branchId: auth.branchId } : {},
            include: {
              branch: true,
              movement: true,
              saleLine: { include: { sale: { include: { customer: true } } } },
            },
            orderBy: [{ createdAt: 'asc' }, { id: 'asc' }],
          },
        },
      });
      if (!lot) throw new NotFoundException('Lot introuvable');
      return {
        id: lot.id,
        lotNumber: lot.lotNumber,
        expiryDate: day(lot.expiryDate),
        isBlocked: lot.isBlocked,
        blockReason: lot.blockReason,
        productName: lot.variant.product.name,
        variantName: lot.variant.name,
        balances: lot.balances
          .filter((b) => !auth.branchId || b.branchId === auth.branchId)
          .map((b) => ({ branch: b.branch.name, quantity: qtyOut(b.quantity) })),
        movements: lot.movements.map((m) => ({
          at: m.createdAt,
          branch: m.branch.name,
          type: m.movement?.type ?? 'opening',
          reference: m.movement?.reference ?? null,
          quantityDelta: qtyOut(m.quantityDelta),
          sale: m.saleLine
            ? {
                id: m.saleLine.sale.id,
                number: m.saleLine.sale.number,
                // Coordonnées visibles seulement avec le droit de consulter les clients.
                customer:
                  m.saleLine.sale.customer && auth.permissions.has('customers.view')
                    ? {
                        name: m.saleLine.sale.customer.name,
                        phone: m.saleLine.sale.customer.phone,
                      }
                    : null,
              }
            : null,
        })),
      };
    });
  }
}
