import { randomUUID } from 'node:crypto';
import { SECTOR_MODULE_CODES } from '../../src/licensing/modules';
import { PrismaService } from '../../src/prisma/prisma.service';
import { ApiHarness } from './api-harness';
import { appPrisma, createTenant } from './helpers';
import { key, SectorShop } from './sector-harness';

const TABLES = [
  'variant_options',
  'aisles',
  'aisle_products',
  'scale_formats',
  'variant_plus',
  'product_lots',
  'lot_balances',
  'lot_movements',
  'dining_tables',
  'restaurant_orders',
  'restaurant_order_items',
  'kitchen_tickets',
  'restaurant_bills',
  'variant_units',
  'price_tiers',
];

describe('Extensions sectorielles : isolation en base et cohabitation', () => {
  const h = new ApiHarness();
  let prisma: PrismaService;
  let s: SectorShop;
  beforeAll(async () => {
    await h.start();
    prisma = appPrisma(1);
    s = await new SectorShop(h, SECTOR_MODULE_CODES).open();
  });
  afterAll(async () => {
    await prisma.$disconnect();
    await h.stop();
  });

  it('toute table portant tenant_id a une RLS activée, forcée, avec politique', async () => {
    const bad = await h.sql(
      `SELECT c.relname FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
       JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped
       WHERE n.nspname = 'public' AND c.relkind = 'r'
         AND (NOT c.relrowsecurity OR NOT c.relforcerowsecurity
              OR NOT EXISTS (SELECT 1 FROM pg_policy p WHERE p.polrelid = c.oid))`,
    );
    expect(bad).toEqual([]);
  });

  it('six extensions ensemble, puis aucune ligne visible depuis un autre commerce', async () => {
    const p = await s.product('10.00', undefined, 'kg');
    const v = p.variantId;
    const o = s.owner;
    await h
      .put(o, `/boutique/variants/${v}/options`, { options: [{ name: 'Taille', value: 'M' }] })
      .expect(200);
    const aisle = await h
      .post(o, '/supermarket/aisles', { branchId: s.branchId, code: 'A', name: 'A' })
      .expect(201);
    await h
      .put(o, `/supermarket/aisles/${aisle.body.id}/products`, { productIds: [p.productId] })
      .expect(200);
    await h
      .put(o, '/supermarket/scale/formats', { formats: [{ prefix: '20', decimals: 3 }] })
      .expect(200);
    await h.put(o, `/supermarket/variants/${v}/plu`, { code: '00001' }).expect(200);
    await h.put(o, `/pharmacy/products/${p.productId}/lot-tracking`, { enabled: true }).expect(200);
    await s
      .move(v, 'receipt', '20', {
        lots: [{ lotNumber: 'Z', expiryDate: '2090-01-01', quantity: '20' }],
      })
      .expect(201);
    await h.post(o, '/sale-units', { variantId: v, name: 'Sac', factor: '5' }).expect(201);
    await h
      .put(o, `/wholesale/variants/${v}/tiers`, { tiers: [{ minQuantity: '10', unitPrice: '9' }] })
      .expect(200);
    const table = await h
      .post(o, '/restaurant/tables', { branchId: s.branchId, name: 'T1' })
      .expect(201);
    const order = await h
      .post(o, '/restaurant/orders', { branchId: s.branchId, tableId: table.body.id })
      .expect(201);
    await h
      .post(o, `/restaurant/orders/${order.body.id}/items`, {
        items: [{ id: randomUUID(), variantId: v, quantity: '10' }],
      })
      .expect(200);
    // Une addition applique le palier du grossiste et sort le lot de la pharmacie.
    const bill = await h
      .post(o, `/restaurant/orders/${order.body.id}/bills`, {
        payments: [{ methodId: s.cash, amount: '90' }],
      })
      .set('Idempotency-Key', key())
      .expect(201);
    expect(bill.body.sale.total).toBe('90.0000');

    const stranger = await createTenant(prisma, 'etranger');
    for (const t of TABLES) {
      const own = await h.sql<{ n: number }>(
        `SELECT count(*)::int AS n FROM ${t} WHERE tenant_id = $1`,
        [s.tenant.tenantId],
      );
      expect([t, own[0].n > 0]).toEqual([t, true]); // le contrôle suivant porte sur de vraies lignes
      const seen = await prisma.withTenant(stranger.tenantId, (tx) =>
        tx.$queryRawUnsafe<Array<{ n: number }>>(`SELECT count(*)::int AS n FROM ${t}`),
      );
      expect([t, seen[0].n]).toEqual([t, 0]);
    }
  });

  it('journal des lots et additions : ajout seul, même pour le rôle applicatif', async () => {
    for (const t of ['lot_movements', 'restaurant_bills']) {
      await expect(
        prisma.withTenant(s.tenant.tenantId, (tx) => tx.$executeRawUnsafe(`DELETE FROM ${t}`)),
      ).rejects.toThrow();
      await expect(
        h.sql(`DELETE FROM ${t} WHERE tenant_id = $1`, [s.tenant.tenantId]),
      ).rejects.toThrow();
    }
  });
});
