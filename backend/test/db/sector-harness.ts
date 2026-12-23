import { randomUUID } from 'node:crypto';
import type { SectorModule } from '../../src/licensing/modules';
import { ApiHarness, Tenant, uniq } from './api-harness';

export const key = () => `k-${randomUUID()}`;

/** Commerce de test avec UNE SEULE extension active, caisse ouverte par le propriétaire. */
export class SectorShop {
  owner!: string;
  tenant!: Tenant;
  branchId!: string;
  cash!: string;
  units: Record<string, string> = {};

  constructor(
    readonly h: ApiHarness,
    readonly sectors: SectorModule[],
  ) {}

  async open(): Promise<this> {
    const { h } = this;
    this.tenant = await h.provision('secteur', this.sectors);
    this.owner = await h.activate(this.tenant);
    this.branchId = (await h.get(this.owner, '/branches').expect(200)).body[0].id;
    for (const u of (await h.get(this.owner, '/units').expect(200)).body) this.units[u.code] = u.id;
    this.cash = (await h.get(this.owner, '/payment-methods').expect(200)).body.find(
      (m: { code: string }) => m.code === 'cash',
    ).id;
    await h
      .post(this.owner, '/cash-sessions', { branchId: this.branchId, openingFloat: '100' })
      .expect(201);
    return this;
  }

  async product(price: string, stock?: string, unit = 'pce', variant: object = {}) {
    const r = await this.h
      .post(this.owner, '/products', {
        name: `Article ${uniq()}`,
        unitId: this.units[unit],
        variants: [{ salePrice: price, costPrice: '1', ...variant }],
      })
      .expect(201);
    const variantId = r.body.variants[0].id as string;
    if (stock) await this.move(variantId, 'initial', stock).expect(201);
    return { productId: r.body.id as string, variantId, sku: r.body.variants[0].sku as string };
  }

  move(variantId: string, type: string, quantity: string, extra: object = {}) {
    return this.h.post(this.owner, '/stock/movements', {
      branchId: this.branchId,
      variantId,
      type,
      quantity,
      ...extra,
    });
  }

  async stock(variantId: string, branchId = this.branchId): Promise<string | undefined> {
    const r = await this.h
      .get(this.owner, `/stock/balances?branchId=${branchId}&variantId=${variantId}`)
      .expect(200);
    return r.body.items[0]?.quantity;
  }

  sell(lines: object[], amount: string, extra: object = {}, k = key()) {
    return this.h
      .post(this.owner, '/sales', {
        lines,
        payments: [{ methodId: this.cash, amount }],
        ...extra,
      })
      .set('Idempotency-Key', k);
  }
}
