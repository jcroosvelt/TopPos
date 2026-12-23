import { ApiHarness } from './api-harness';
import { SectorShop } from './sector-harness';

describe('Extension boutique (seule active)', () => {
  const h = new ApiHarness();
  let s: SectorShop;
  let other: SectorShop;
  beforeAll(async () => {
    await h.start();
    s = await new SectorShop(h, ['boutique']).open();
    other = await new SectorShop(h, ['boutique']).open();
  });
  afterAll(() => h.stop());

  const axes = [
    { name: 'Couleur', values: ['Rouge', 'Bleu'] },
    { name: 'Taille', values: ['S', 'M', 'L'] },
  ];

  it('génère la grille, remplace la variante par défaut, et ne duplique rien au second passage', async () => {
    const p = await s.product('10.00');
    const path = `/boutique/products/${p.productId}/matrix`;
    const r = await h
      .post(s.owner, path, { axes, salePrice: '25.00', replaceDefault: true })
      .expect(201);
    expect(r.body).toMatchObject({ created: 6, skipped: 0 });
    expect(r.body.axes).toHaveLength(2);
    const active = r.body.variants.filter((v: { isActive: boolean }) => v.isActive);
    expect(active.map((v: { name: string }) => v.name).sort()).toEqual([
      'Bleu / L',
      'Bleu / M',
      'Bleu / S',
      'Rouge / L',
      'Rouge / M',
      'Rouge / S',
    ]);
    const more = await h
      .post(s.owner, path, {
        axes: [axes[0], { name: 'taille', values: ['m', 'XL'] }],
        salePrice: '30.00',
      })
      .expect(201);
    expect(more.body).toMatchObject({ created: 2, skipped: 2 });

    // Chaque variante a son propre stock et se vend comme un article normal.
    const red = active.find((v: { name: string }) => v.name === 'Rouge / M').id;
    await s.move(red, 'initial', '3').expect(201);
    await s.sell([{ variantId: red, quantity: '1' }], '25.00').expect(201);
    const grid = await h.get(s.owner, `${path}?branchId=${s.branchId}`).expect(200);
    expect(grid.body.variants.find((v: { id: string }) => v.id === red).stock).toBe('2.000');
  });

  it('refuse grilles excessives, axes en double, variante par défaut encore en stock', async () => {
    const p = await s.product('10.00', '2');
    const path = `/boutique/products/${p.productId}/matrix`;
    const many = (n: number, c: string) => Array.from({ length: n }, (_, i) => `${c}${i}`);
    const big = await h
      .post(s.owner, path, {
        salePrice: '1',
        axes: [
          { name: 'A', values: many(20, 'a') },
          { name: 'B', values: many(11, 'b') },
        ],
      })
      .expect(422);
    expect(big.body.error.code).toBe('too_many_variants');
    await h
      .post(s.owner, path, { salePrice: '1', axes: [axes[0], { name: 'couleur', values: ['x'] }] })
      .expect(422);
    const stock = await h
      .post(s.owner, path, { salePrice: '1', axes, replaceDefault: true })
      .expect(409);
    expect(stock.body.error.code).toBe('default_variant_has_stock');
    const grid = await h.get(s.owner, path).expect(200);
    expect(grid.body.variants).toHaveLength(1); // tout ou rien
  });

  it('deux générations simultanées ne créent aucune combinaison en double', async () => {
    const p = await s.product('10.00');
    const path = `/boutique/products/${p.productId}/matrix`;
    const rs = await Promise.all(
      [1, 2, 3].map(() => h.post(s.owner, path, { axes, salePrice: '5' })),
    );
    expect(rs.map((r) => r.status)).toEqual([201, 201, 201]);
    expect(rs.reduce((a, r) => a + r.body.created, 0)).toBe(6);
  });

  it('corrige les caractéristiques sans créer de jumelle', async () => {
    const p = await s.product('10.00');
    const g = await h
      .post(s.owner, `/boutique/products/${p.productId}/matrix`, { axes, salePrice: '5' })
      .expect(201);
    const [a, b] = g.body.variants.filter((v: { options: object[] }) => v.options.length > 0);
    await h.put(s.owner, `/boutique/variants/${a.id}/options`, { options: b.options }).expect(409);
    await h
      .put(s.owner, `/boutique/variants/${a.id}/options`, {
        options: [{ name: 'Couleur', value: 'Vert' }],
      })
      .expect(200);
  });

  it('isolation et droits', async () => {
    const p = await s.product('10.00');
    const path = `/boutique/products/${p.productId}/matrix`;
    await h.get(other.owner, path).expect(404);
    await h.post(other.owner, path, { axes, salePrice: '5' }).expect(404);
    const seller = await h.userWith(s.owner, s.tenant, ['products.view', 'sales.create']);
    await h.get(seller.token, path).expect(200);
    await h.post(seller.token, path, { axes, salePrice: '5' }).expect(403);
  });
});
