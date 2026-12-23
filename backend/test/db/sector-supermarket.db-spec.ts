import { ean13CheckDigit } from '../../src/sectors/supermarket/scale-barcode';
import { ApiHarness, uniq } from './api-harness';
import { SectorShop } from './sector-harness';

const label = (first12: string) => `${first12}${ean13CheckDigit(first12)}`;

describe('Extension supermarché (seule active)', () => {
  const h = new ApiHarness();
  let s: SectorShop;
  let other: SectorShop;
  beforeAll(async () => {
    await h.start();
    s = await new SectorShop(h, ['supermarket']).open();
    other = await new SectorShop(h, ['supermarket']).open();
  });
  afterAll(() => h.stop());

  it('rayons : un produit occupe un seul rayon par succursale', async () => {
    const mk = async (code: string) =>
      (
        await h
          .post(s.owner, '/supermarket/aisles', { branchId: s.branchId, code, name: `R ${code}` })
          .expect(201)
      ).body;
    const a = await mk('A1');
    const b = await mk('B2');
    await h
      .post(s.owner, '/supermarket/aisles', { branchId: s.branchId, code: 'a1', name: 'X' })
      .expect(409);
    const p = await s.product('5.00');
    const ids = { productIds: [p.productId] };
    await h.put(s.owner, `/supermarket/aisles/${a.id}/products`, ids).expect(200);
    await h.put(s.owner, `/supermarket/aisles/${b.id}/products`, ids).expect(200);
    const list = async () =>
      (await h.get(s.owner, `/supermarket/aisles?branchId=${s.branchId}`).expect(200)).body;
    expect((await list()).map((x: { products: object[] }) => x.products.length)).toEqual([0, 1]);
    await h
      .patch(s.owner, `/supermarket/aisles/${a.id}`, { version: 1, name: 'Frais' })
      .expect(200);
    await h.patch(s.owner, `/supermarket/aisles/${a.id}`, { version: 1, name: 'Z' }).expect(409);
    await h.del(s.owner, `/supermarket/aisles/${b.id}/products/${p.productId}`).expect(204);
    await h.put(other.owner, `/supermarket/aisles/${a.id}/products`, ids).expect(404);
    await h.get(other.owner, `/supermarket/aisles?branchId=${s.branchId}`).expect(200, []);
  });

  it('balance : étiquette de poids lue, vérifiée, puis vendue au poids exact', async () => {
    const kg = await s.product('8.00', '50', 'kg');
    const pce = await s.product('3.00');
    await h
      .put(s.owner, '/supermarket/scale/formats', { formats: [{ prefix: '21', decimals: 3 }] })
      .expect(200);
    await h
      .put(s.owner, `/supermarket/variants/${kg.variantId}/plu`, { code: '00042' })
      .expect(200);
    const unit = await h
      .put(s.owner, `/supermarket/variants/${pce.variantId}/plu`, { code: '00043' })
      .expect(422);
    expect(unit.body.error.code).toBe('decimal_unit_required');
    const kg2 = await s.product('8.00', undefined, 'kg');
    await h
      .put(s.owner, `/supermarket/variants/${kg2.variantId}/plu`, { code: '00042' })
      .expect(409);

    const code = label('210004201234');
    const scan = await h.get(s.owner, `/supermarket/scan/${code}`).expect(200);
    expect(scan.body).toMatchObject({ variantId: kg.variantId, quantity: '1.234', weighed: true });
    const sale = await s
      .sell([{ variantId: kg.variantId, quantity: scan.body.quantity }], '9.87')
      .expect(201);
    expect(sale.body.total).toBe('9.8700');
    expect(await s.stock(kg.variantId)).toBe('48.766');

    const wrong = `${code.slice(0, 12)}${(Number(code[12]) + 1) % 10}`;
    const bad = await h.get(s.owner, `/supermarket/scan/${wrong}`).expect(422);
    expect(bad.body.error.code).toBe('invalid_scale_label');
    await h.get(s.owner, `/supermarket/scan/${label('210004200000')}`).expect(422);
    await h.get(s.owner, `/supermarket/scan/${label('219999901000')}`).expect(404);
    await h.get(other.owner, `/supermarket/scan/${code}`).expect(404);

    // L'unité ne peut plus devenir entière tant qu'un code balance existe.
    const prod = (await h.get(s.owner, `/products/${kg.productId}`).expect(200)).body;
    await h
      .patch(s.owner, `/products/${kg.productId}`, { version: prod.version, unitId: s.units.pce })
      .expect(409);
  });

  it('un code-barres ordinaire reste prioritaire et vaut une unité', async () => {
    const code = label('210007700500');
    const p = await s.product('4.00', undefined, 'pce', { barcodes: [code] });
    const r = await h.get(s.owner, `/supermarket/scan/${code}`).expect(200);
    expect(r.body).toMatchObject({ variantId: p.variantId, quantity: '1.000', weighed: false });
  });

  it('synchronisation : réglages balance et rayons fournis à la caisse', async () => {
    const pull = await h.get(s.owner, `/sync/pull?branchId=${s.branchId}&limit=500`).expect(200);
    expect(pull.body.sectors).toMatchObject({
      modules: ['supermarket'],
      scaleFormats: [{ prefix: '21', decimals: 3 }],
      saleUnits: [],
      priceTiers: [],
    });
    expect(pull.body.sectors.plus).toHaveLength(1);

    // Sans succursale attitrée : l'unique succursale, puis celle de la caisse ouverte.
    const auto = async () => (await h.get(s.owner, '/sync/pull?limit=500').expect(200)).body;
    const only = await auto();
    expect(only.branchId).toBe(s.branchId);
    expect(only.sectors.aisles).toEqual(pull.body.sectors.aisles);
    expect(only.balances.length).toBeGreaterThan(0);
    await h.post(s.owner, '/branches', { code: `B${uniq()}`, name: 'Annexe' }).expect(201);
    expect((await auto()).branchId).toBe(s.branchId);
    const session = (await h.get(s.owner, '/cash-sessions/current').expect(200)).body;
    await h
      .post(s.owner, `/cash-sessions/${session.id ?? session.session.id}/close`, {
        countedCash: '100',
        note: 'fin de test',
      })
      .expect(201);
    expect((await auto()).branchId).toBeNull();
  });
});
