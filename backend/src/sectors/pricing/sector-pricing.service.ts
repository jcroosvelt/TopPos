import { Injectable, NotFoundException, UnprocessableEntityException } from '@nestjs/common';
import type { Prisma } from '@prisma/client';
import { dec } from '../../common/decimal';
import { LicenseService } from '../../licensing/license.service';
import type { TenantTransaction } from '../../prisma/prisma.service';
import {
  Cut,
  cutLabel,
  cutQuantity,
  lineGross,
  packCount,
  PriceRule,
  PriceSource,
  Tier,
  unitPriceFor,
} from './pricing';

export interface PricedLineInput {
  variantId: string;
  quantity: string;
  priceTier?: string;
  saleUnitId?: string;
  cut?: Cut;
}

export interface PricedLine {
  unitPrice: Prisma.Decimal;
  gross: Prisma.Decimal;
  rule: PriceRule | null;
  dimensions: string | null;
  saleUnit: { name: string; quantity: Prisma.Decimal; price: Prisma.Decimal } | null;
}

const fail = (code: string, message: string) => new UnprocessableEntityException({ code, message });
const moduleOff = (message: string) => fail('module_disabled', message);

/** Prix d'une vente entière. Sans extension active, se réduit au calcul standard du noyau. */
@Injectable()
export class SectorPricingService {
  constructor(private readonly licenses: LicenseService) {}

  async forSale(
    tx: TenantTransaction,
    tenantId: string,
    lines: readonly PricedLineInput[],
    customerId: string | undefined,
  ) {
    const modules = await this.licenses.enabledModules(tx, tenantId);
    const wholesale = modules.has('wholesale');
    const hardware = modules.has('hardware');
    const ids = [...new Set(lines.map((l) => l.variantId))];

    const tiers = new Map<string, Tier[]>();
    let wholesaleCustomer = false;
    if (wholesale) {
      for (const t of await tx.priceTier.findMany({
        where: { tenantId, variantId: { in: ids } },
        orderBy: { minQuantity: 'asc' },
      })) {
        tiers.set(t.variantId, [...(tiers.get(t.variantId) ?? []), t]);
      }
      if (customerId) {
        const c = await tx.customer.findFirst({ where: { tenantId, id: customerId } });
        wholesaleCustomer = c?.priceGroup === 'wholesale';
      }
    }

    const unitIds = lines.flatMap((l) => (l.saleUnitId ? [l.saleUnitId] : []));
    if (unitIds.length > 0 && !wholesale && !hardware) {
      throw moduleOff("La vente par conditionnement n'est pas incluse dans votre contrat.");
    }
    if (lines.some((l) => l.cut) && !hardware) {
      throw moduleOff("La vente à la dimension n'est pas incluse dans votre contrat.");
    }
    const units = new Map(
      (unitIds.length
        ? await tx.variantUnit.findMany({ where: { tenantId, id: { in: unitIds } } })
        : []
      ).map((u) => [u.id, u]),
    );

    // Un palier se calcule sur toute la vente : 6 + 6 d'un même article valent 12.
    const totals = new Map<string, Prisma.Decimal>();
    for (const l of lines) {
      totals.set(l.variantId, (totals.get(l.variantId) ?? dec(0)).plus(dec(l.quantity)));
    }

    return (
      line: PricedLineInput,
      source: PriceSource & { productName: string; measureKind: string | null },
    ): PricedLine => {
      const quantity = dec(line.quantity);
      let base: { price: Prisma.Decimal; rule: PriceRule | null };
      if (line.priceTier === 'wholesale') {
        if (!source.wholesalePrice) {
          throw fail('no_wholesale_price', `Pas de prix de gros pour « ${source.productName} ».`);
        }
        base = { price: source.wholesalePrice, rule: null };
      } else {
        base = unitPriceFor(source, {
          wholesaleCustomer,
          tiers: tiers.get(line.variantId) ?? [],
          totalQuantity: totals.get(line.variantId)!,
        });
      }

      if (line.cut) {
        if (line.saleUnitId) {
          throw fail('sale_unit_conflict', 'Conditionnement et découpe : choisissez-en un.');
        }
        const expected = cutQuantity(line.cut, source.measureKind);
        if (!expected.equals(quantity)) {
          throw fail(
            'measure_mismatch',
            `Quantité ${quantity.toFixed(3)} différente des dimensions (${expected.toFixed(3)}).`,
          );
        }
        return {
          unitPrice: base.price,
          gross: lineGross(quantity, base.price),
          rule: base.rule,
          dimensions: cutLabel(line.cut),
          saleUnit: null,
        };
      }

      if (line.saleUnitId) {
        const unit = units.get(line.saleUnitId);
        if (!unit || !unit.isActive || unit.variantId !== line.variantId) {
          throw new NotFoundException('Conditionnement introuvable ou inactif');
        }
        const count = packCount(quantity, unit);
        // Prix propre au conditionnement : il prime ; sinon facteur × prix unitaire applicable.
        const price = unit.salePrice ?? base.price.mul(unit.factor).toDecimalPlaces(4);
        return {
          unitPrice: unit.salePrice
            ? unit.salePrice.div(unit.factor).toDecimalPlaces(4)
            : base.price,
          gross: unit.salePrice ? lineGross(count, price) : lineGross(quantity, base.price),
          rule: unit.salePrice ? 'unit' : base.rule,
          dimensions: null,
          saleUnit: { name: unit.name, quantity: count, price },
        };
      }

      return {
        unitPrice: base.price,
        gross: lineGross(quantity, base.price),
        rule: base.rule,
        dimensions: null,
        saleUnit: null,
      };
    };
  }
}
