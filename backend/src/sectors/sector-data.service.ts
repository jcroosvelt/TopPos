import { Injectable } from '@nestjs/common';
import { moneyOut, qtyOut } from '../common/decimal';
import { LicenseService } from '../licensing/license.service';
import { SECTOR_MODULE_CODES } from '../licensing/modules';
import type { TenantTransaction } from '../prisma/prisma.service';

/**
 * Données dont la caisse a besoin pour appliquer les extensions HORS LIGNE : mêmes prix que le
 * serveur, étiquettes de balance, conditionnements. Seules les extensions actives sont envoyées.
 */
@Injectable()
export class SectorDataService {
  constructor(private readonly licenses: LicenseService) {}

  async posData(tx: TenantTransaction, tenantId: string, branchId: string | null) {
    const enabled = await this.licenses.enabledModules(tx, tenantId);
    const modules = SECTOR_MODULE_CODES.filter((m) => enabled.has(m));
    if (modules.length === 0) return null;
    const on = (m: string) => enabled.has(m);
    const units = on('hardware') || on('wholesale');

    const [saleUnits, tiers, formats, plus, aisles] = await Promise.all([
      units
        ? tx.variantUnit.findMany({
            where: { tenantId, isActive: true },
            orderBy: [{ variantId: 'asc' }, { factor: 'asc' }],
          })
        : [],
      on('wholesale')
        ? tx.priceTier.findMany({
            where: { tenantId },
            orderBy: [{ variantId: 'asc' }, { minQuantity: 'asc' }],
          })
        : [],
      on('supermarket') ? tx.scaleFormat.findMany({ where: { tenantId } }) : [],
      on('supermarket') ? tx.variantPlu.findMany({ where: { tenantId } }) : [],
      on('supermarket') && branchId
        ? tx.aisle.findMany({
            where: { tenantId, branchId, isActive: true },
            include: { products: true },
            orderBy: { code: 'asc' },
          })
        : [],
    ]);
    return {
      modules,
      saleUnits: saleUnits.map((u) => ({
        id: u.id,
        variantId: u.variantId,
        name: u.name,
        factor: qtyOut(u.factor),
        salePrice: moneyOut(u.salePrice),
        barcode: u.barcode,
      })),
      priceTiers: tiers.map((t) => ({
        variantId: t.variantId,
        minQuantity: qtyOut(t.minQuantity),
        unitPrice: moneyOut(t.unitPrice),
      })),
      scaleFormats: formats.map((f) => ({ prefix: f.prefix, decimals: f.decimals })),
      plus: plus.map((p) => ({ variantId: p.variantId, code: p.code })),
      aisles: aisles.map((a) => ({
        id: a.id,
        code: a.code,
        name: a.name,
        productIds: a.products.map((p) => p.productId),
      })),
    };
  }
}
