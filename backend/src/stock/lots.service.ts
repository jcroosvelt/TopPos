import {
  ConflictException,
  Injectable,
  NotFoundException,
  UnprocessableEntityException,
} from '@nestjs/common';
import { Prisma, StockMovementType } from '@prisma/client';
import type { AuthContext } from '../auth/auth.types';
import { dec, qtyOut } from '../common/decimal';
import type { TenantTransaction } from '../prisma/prisma.service';
import type { LotEntryDto } from './dto/lots.dto';

/** Lot de reprise du stock existant à l'activation du suivi, et lot des excédents d'inventaire. */
export const OPENING_LOT = 'STOCK-INITIAL';
export const SURPLUS_LOT = 'ECART-INVENTAIRE';

export interface LotRouting {
  /** Lots d'une entrée (achat, réception, stock initial, ajustement positif). */
  lots?: LotEntryDto[];
  /** Lot précis d'une sortie ; à défaut, premier périmé premier sorti. */
  lotId?: string;
  /** Ligne de vente servie (sortie) ou reprise (annulation, retour). */
  saleLineId?: string;
  /** Mouvement de sortie dont l'entrée reprend exactement les lots (transfert). */
  mirrorOf?: string;
  /** Pièce d'achat dont les lots sont repris en priorité (retour fournisseur). */
  purchaseNumber?: string;
}

interface LotRow {
  id: string;
  lot_number: string;
  quantity: Prisma.Decimal;
  expired: boolean;
  is_blocked: boolean;
  from_purchase: boolean;
}

const fail = (code: string, message: string) => new UnprocessableEntityException({ code, message });
const conflict = (code: string, message: string) => new ConflictException({ code, message });

/**
 * Répartition des mouvements de stock par lot (extension pharmacie).
 *
 * Invariant : pour un article suivi par lots, la somme des soldes de lots d'une succursale égale
 * `inventories.quantity`. Appelé par `StockService.applyMovement` après la mise à jour du solde :
 * le verrou de cette ligne sérialise déjà les mouvements d'un même article.
 */
@Injectable()
export class LotsService {
  /** Date du jour dans le fuseau du commerce : un lot est utilisable jusqu'à sa date incluse. */
  async today(tx: TenantTransaction, tenantId: string): Promise<string> {
    const rows = await tx.$queryRaw<Array<{ d: string }>>`
      SELECT to_char(now() AT TIME ZONE b.timezone, 'YYYY-MM-DD') AS d
      FROM businesses b WHERE b.tenant_id = ${tenantId}::uuid LIMIT 1`;
    return rows[0]?.d ?? new Date().toISOString().slice(0, 10);
  }

  async allocate(
    tx: TenantTransaction,
    auth: AuthContext,
    movement: {
      id: string;
      branchId: string;
      variantId: string;
      type: StockMovementType;
      quantityDelta: Prisma.Decimal;
    },
    route: LotRouting,
  ): Promise<void> {
    const parts = movement.quantityDelta.gt(0)
      ? await this.incoming(tx, auth.tenantId, movement, route)
      : await this.outgoing(tx, auth.tenantId, movement, route);
    for (const p of parts) {
      await this.move(tx, auth.tenantId, {
        branchId: movement.branchId,
        lotId: p.lotId,
        delta: p.delta,
        stockMovementId: movement.id,
        saleLineId: route.saleLineId ?? null,
      });
    }
  }

  /** Applique une variation à un lot : solde puis journal. */
  async move(
    tx: TenantTransaction,
    tenantId: string,
    m: {
      branchId: string;
      lotId: string;
      delta: Prisma.Decimal;
      stockMovementId: string | null;
      saleLineId: string | null;
    },
  ): Promise<void> {
    await tx.$executeRaw`
      INSERT INTO lot_balances (tenant_id, branch_id, lot_id, quantity)
      VALUES (${tenantId}::uuid, ${m.branchId}::uuid, ${m.lotId}::uuid, 0)
      ON CONFLICT (tenant_id, branch_id, lot_id) DO NOTHING`;
    const updated = await tx.$executeRaw`
      UPDATE lot_balances SET quantity = quantity + ${m.delta.toFixed()}::numeric
      WHERE tenant_id = ${tenantId}::uuid AND branch_id = ${m.branchId}::uuid
        AND lot_id = ${m.lotId}::uuid AND quantity + ${m.delta.toFixed()}::numeric >= 0`;
    if (updated !== 1) throw conflict('lot_stock_insufficient', 'Stock du lot insuffisant.');
    await tx.lotMovement.create({
      data: {
        tenantId,
        branchId: m.branchId,
        lotId: m.lotId,
        stockMovementId: m.stockMovementId,
        saleLineId: m.saleLineId,
        quantityDelta: m.delta,
      },
    });
  }

  // ───────────── Entrées ─────────────

  private async incoming(
    tx: TenantTransaction,
    tenantId: string,
    m: { variantId: string; type: StockMovementType; quantityDelta: Prisma.Decimal },
    route: LotRouting,
  ): Promise<Array<{ lotId: string; delta: Prisma.Decimal }>> {
    if (route.mirrorOf) {
      const rows = await tx.lotMovement.findMany({
        where: { tenantId, stockMovementId: route.mirrorOf },
      });
      return rows.map((r) => ({ lotId: r.lotId, delta: r.quantityDelta.neg() }));
    }
    if (route.saleLineId) return this.restore(tx, tenantId, m, route.saleLineId);
    if (m.type === 'count_correction') {
      // Excédent d'origine inconnue : isolé dans un lot bloqué jusqu'à identification.
      const lot = await tx.productLot.upsert({
        where: {
          tenantId_variantId_lotNumber: {
            tenantId,
            variantId: m.variantId,
            lotNumber: SURPLUS_LOT,
          },
        },
        create: {
          tenantId,
          variantId: m.variantId,
          lotNumber: SURPLUS_LOT,
          isBlocked: true,
          blockReason: "Excédent d'inventaire : lot à identifier",
        },
        update: { isBlocked: true },
      });
      return [{ lotId: lot.id, delta: m.quantityDelta }];
    }

    if (!route.lots?.length) {
      throw fail(
        'lot_required',
        'Cet article est suivi par lots : indiquez le numéro de lot et la date de péremption.',
      );
    }
    const sum = route.lots.reduce((a, l) => a.plus(dec(l.quantity)), dec(0));
    if (!sum.equals(m.quantityDelta)) {
      throw fail(
        'lot_quantity_mismatch',
        `La somme des lots (${qtyOut(sum)}) diffère de la quantité (${qtyOut(m.quantityDelta)}).`,
      );
    }
    const today = await this.today(tx, tenantId);
    const seen = new Set<string>();
    const out: Array<{ lotId: string; delta: Prisma.Decimal }> = [];
    for (const l of route.lots) {
      const lotNumber = l.lotNumber.trim().toUpperCase();
      if (seen.has(lotNumber)) throw fail('duplicate_lot', `Lot ${lotNumber} en double.`);
      seen.add(lotNumber);
      const qty = dec(l.quantity);
      if (qty.lte(0)) throw fail('invalid_quantity', 'La quantité de chaque lot doit être > 0.');
      const expiry = new Date(`${l.expiryDate}T00:00:00.000Z`);
      if (Number.isNaN(expiry.getTime()) || expiry.toISOString().slice(0, 10) !== l.expiryDate) {
        throw fail('invalid_expiry_date', 'Date de péremption inexistante.');
      }
      if (m.type === 'receipt' && l.expiryDate < today) {
        throw fail('lot_expired', `Le lot ${lotNumber} est déjà périmé : réception refusée.`);
      }
      const existing = await tx.productLot.findFirst({
        where: { tenantId, variantId: m.variantId, lotNumber },
      });
      if (existing && existing.expiryDate?.toISOString().slice(0, 10) !== l.expiryDate) {
        throw conflict(
          'lot_expiry_mismatch',
          `Le lot ${lotNumber} existe déjà avec une autre date de péremption.`,
        );
      }
      const lot =
        existing ??
        (await tx.productLot.create({
          data: { tenantId, variantId: m.variantId, lotNumber, expiryDate: expiry },
        }));
      out.push({ lotId: lot.id, delta: qty });
    }
    return out;
  }

  /** Annulation ou retour client : la marchandise revient dans les lots d'où elle est sortie. */
  private async restore(
    tx: TenantTransaction,
    tenantId: string,
    m: { variantId: string; quantityDelta: Prisma.Decimal },
    saleLineId: string,
  ) {
    const rows = await tx.lotMovement.groupBy({
      by: ['lotId'],
      where: { tenantId, saleLineId },
      _sum: { quantityDelta: true },
      orderBy: { lotId: 'asc' },
    });
    let left = m.quantityDelta;
    const out: Array<{ lotId: string; delta: Prisma.Decimal }> = [];
    for (const r of rows) {
      const outstanding = dec(r._sum.quantityDelta ?? 0).neg();
      const take = Prisma.Decimal.min(outstanding, left);
      if (take.lte(0)) continue;
      out.push({ lotId: r.lotId, delta: take });
      left = left.minus(take);
    }
    if (left.gt(0)) {
      // Vente antérieure au suivi par lots : lot d'origine inconnu, donc isolé et bloqué.
      out.push(
        ...(await this.incoming(
          tx,
          tenantId,
          { variantId: m.variantId, type: 'count_correction', quantityDelta: left },
          {},
        )),
      );
    }
    return out;
  }

  // ───────────── Sorties ─────────────

  private async outgoing(
    tx: TenantTransaction,
    tenantId: string,
    m: {
      branchId: string;
      variantId: string;
      type: StockMovementType;
      quantityDelta: Prisma.Decimal;
    },
    route: LotRouting,
  ): Promise<Array<{ lotId: string; delta: Prisma.Decimal }>> {
    const today = await this.today(tx, tenantId);
    // Premier périmé, premier sorti. Verrou partagé sur le lot : un blocage simultané attend.
    const rows = await tx.$queryRaw<LotRow[]>`
      SELECT l.id, l.lot_number, lb.quantity, l.is_blocked,
             COALESCE(l.expiry_date < ${today}::date, false) AS expired,
             EXISTS (
               SELECT 1 FROM lot_movements lm
               JOIN stock_movements sm ON sm.tenant_id = lm.tenant_id AND sm.id = lm.stock_movement_id
               WHERE lm.tenant_id = l.tenant_id AND lm.lot_id = l.id AND lm.quantity_delta > 0
                 AND sm.type = 'receipt' AND sm.reference = ${route.purchaseNumber ?? null}::text
             ) AS from_purchase
      FROM lot_balances lb
      JOIN product_lots l ON l.tenant_id = lb.tenant_id AND l.id = lb.lot_id
      WHERE lb.tenant_id = ${tenantId}::uuid AND lb.branch_id = ${m.branchId}::uuid
        AND l.variant_id = ${m.variantId}::uuid AND lb.quantity > 0
      ORDER BY l.expiry_date ASC NULLS LAST, l.created_at, l.id
      FOR UPDATE OF lb FOR SHARE OF l`;

    // Vendre ou transférer : jamais un lot périmé ou bloqué. Perte, casse, retour fournisseur, écart : tout lot.
    const sellableOnly = m.type === 'issue' || (m.type === 'transfer_out' && !route.lotId);
    let candidates = rows;
    if (route.lotId) {
      candidates = rows.filter((r) => r.id === route.lotId);
      if (candidates.length === 0) {
        throw new NotFoundException('Lot introuvable ou épuisé dans cette succursale');
      }
    } else if (route.purchaseNumber) {
      candidates = [
        ...rows.filter((r) => r.from_purchase),
        ...rows.filter((r) => !r.from_purchase),
      ];
    }
    if (sellableOnly) candidates = candidates.filter((r) => !r.expired && !r.is_blocked);

    let left = m.quantityDelta.neg();
    const out: Array<{ lotId: string; delta: Prisma.Decimal }> = [];
    for (const r of candidates) {
      if (left.lte(0)) break;
      const take = Prisma.Decimal.min(dec(r.quantity), left);
      out.push({ lotId: r.id, delta: take.neg() });
      left = left.minus(take);
    }
    if (left.gt(0)) {
      const available = m.quantityDelta.neg().minus(left);
      throw conflict(
        'lot_stock_unavailable',
        sellableOnly
          ? `Lots utilisables insuffisants : ${qtyOut(available)} disponible(s), le reste est périmé ou bloqué.`
          : `Stock du lot insuffisant : ${qtyOut(available)} disponible(s).`,
      );
    }
    return out;
  }
}
