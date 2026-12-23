import { UnprocessableEntityException } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { dec, qtyOut, roundMoney } from '../../common/decimal';

/**
 * Règles de prix des extensions grossiste et quincaillerie. Fonctions pures : la caisse Flutter
 * applique exactement les mêmes (`mobile/lib/features/sectors/sector_pricing.dart`), sinon une vente
 * hors ligne serait refusée à la synchronisation.
 */

export type PriceRule = 'tier' | 'wholesale' | 'unit';

export interface PriceSource {
  salePrice: Prisma.Decimal;
  promoPrice: Prisma.Decimal | null;
  wholesalePrice: Prisma.Decimal | null;
}
export interface Tier {
  minQuantity: Prisma.Decimal;
  unitPrice: Prisma.Decimal;
}

const fail = (code: string, message: string) => new UnprocessableEntityException({ code, message });

/**
 * Prix d'une unité de base : prix courant (promotion comprise), abaissé par le tarif de gros du
 * client puis par le palier atteint. Le client paie toujours le plus avantageux des trois.
 */
export function unitPriceFor(
  source: PriceSource,
  opts: { wholesaleCustomer: boolean; tiers: readonly Tier[]; totalQuantity: Prisma.Decimal },
): { price: Prisma.Decimal; rule: PriceRule | null } {
  let price = source.promoPrice ?? source.salePrice;
  let rule: PriceRule | null = null;
  if (opts.wholesaleCustomer && source.wholesalePrice?.lt(price)) {
    price = source.wholesalePrice;
    rule = 'wholesale';
  }
  for (const t of opts.tiers) {
    if (opts.totalQuantity.gte(t.minQuantity) && t.unitPrice.lt(price)) {
      price = t.unitPrice;
      rule = 'tier';
    }
  }
  return { price, rule };
}

/** Nombre de conditionnements : la quantité de base doit en être un multiple entier. */
export function packCount(
  quantity: Prisma.Decimal,
  unit: { name: string; factor: Prisma.Decimal },
): Prisma.Decimal {
  const count = quantity.div(unit.factor);
  if (!count.mod(1).isZero()) {
    throw fail(
      'sale_unit_mismatch',
      `« ${unit.name} » contient ${qtyOut(unit.factor)} : quantité ${qtyOut(quantity)} impossible.`,
    );
  }
  return count;
}

export interface Cut {
  length: string;
  width?: string;
  pieces: number;
}

/** Quantité facturée d'une découpe : longueur × (largeur) × nombre de pièces, au millième. */
export function cutQuantity(cut: Cut, kind: string | null): Prisma.Decimal {
  if (kind === null) {
    throw fail('measure_not_configured', 'Cet article ne se vend pas à la dimension.');
  }
  if ((kind === 'area') !== (cut.width !== undefined)) {
    throw fail(
      'measure_mismatch',
      kind === 'area'
        ? 'Longueur et largeur requises pour cet article.'
        : 'Cet article se vend à la longueur seule.',
    );
  }
  const one = dec(cut.length).mul(cut.width !== undefined ? dec(cut.width) : 1);
  const total = one.mul(cut.pieces).toDecimalPlaces(3, Prisma.Decimal.ROUND_HALF_UP);
  if (total.lte(0)) throw fail('invalid_quantity', 'Dimensions nulles.');
  return total;
}

export const cutLabel = (cut: Cut): string =>
  [cut.length, ...(cut.width !== undefined ? [cut.width] : [])]
    .map((v) => dec(v).toFixed(3))
    .concat(String(cut.pieces))
    .join(' × ');

export const lineGross = (count: Prisma.Decimal, price: Prisma.Decimal): Prisma.Decimal =>
  roundMoney(count.mul(price));
