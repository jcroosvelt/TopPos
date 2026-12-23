import { ApiHarness, uniq } from './api-harness';
import { key, SectorShop } from './sector-harness';

describe('Extensions quincaillerie et grossiste (chacune seule active)', () => {
  const h = new ApiHarness();
  let hw: SectorShop;
  let gros: SectorShop;
  let plain: SectorShop;
  beforeAll(async () => {
    await h.start();
    hw = await new SectorShop(h, ['hardware']).open();
    gros = await new SectorShop(h, ['wholesale']).open();
    plain = await new SectorShop(h, []).open();
  });
  afterAll(() => h.stop());

  const unit = (s: SectorShop, variantId: string, body: object) =>
    h.post(s.owner, '/sale-units', { variantId, ...body });

  describe('quincaillerie', () => {
    it('conditionnement : prix propre, stock en unité de base, multiple exigé', async () => {
      const p = await hw.product('0.50', '1000');
      const box = (
        await unit(hw, p.variantId, { name: 'Boîte 100', factor: '100', salePrice: '40' }).expect(
          201,
        )
      ).body;
      const bag = (await unit(hw, p.variantId, { name: 'Sachet 25', factor: '25' }).expect(201))
        .body;
      await unit(hw, p.variantId, { name: 'Boîte 100', factor: '50' }).expect(409);
      await unit(hw, p.variantId, { name: 'Demi', factor: '0.5' }).expect(422);
      const k = key();
      const line = { variantId: p.variantId, quantity: '200', saleUnitId: box.id };
      const sale = await hw
        .sell(
          [line, { variantId: p.variantId, quantity: '25', saleUnitId: bag.id }],
          '92.50',
          {},
          k,
        )
        .expect(201);
      expect(sale.body.total).toBe('92.5000');
      expect(sale.body.lines[0]).toMatchObject({
        quantity: '200.000',
        unitPrice: '0.4000',
        saleUnit: { name: 'Boîte 100', quantity: '2.000', price: '40.0000' },
      });
      expect(await hw.stock(p.variantId)).toBe('775.000');
      const other = await hw
        .sell(
          [
            { variantId: p.variantId, quantity: '200' },
            { variantId: p.variantId, quantity: '25' },
          ],
          '92.50',
          {},
          k,
        )
        .expect(422);
      expect(other.body.error.code).toBe('idempotency_conflict');
      const odd = await hw.sell([{ ...line, quantity: '150' }], '100').expect(422);
      expect(odd.body.error.code).toBe('sale_unit_mismatch');
      // Désactivé : invendable. Un retour rend la quantité et la valeur exactes.
      await h.patch(hw.owner, `/sale-units/${box.id}`, { version: 1, isActive: false }).expect(200);
      await hw.sell([line], '80').expect(404);
      const back = await h
        .post(hw.owner, `/sales/${sale.body.id}/returns`, {
          reason: 'Retour boîte',
          refundMethodId: hw.cash,
          lines: [{ saleLineId: sale.body.lines[0].id, quantity: '100' }],
        })
        .set('Idempotency-Key', key())
        .expect(201);
      expect(JSON.stringify(back.body)).toContain('40.0000');
      expect(await hw.stock(p.variantId)).toBe('875.000');
    });

    it('code-barres : unique entre articles et conditionnements, dans les deux sens', async () => {
      const code = `61${Date.now()}`;
      const p = await hw.product('1.00', undefined, 'pce', { barcodes: [code] });
      await unit(hw, p.variantId, { name: 'X', factor: '2', barcode: code }).expect(409);
      await unit(hw, p.variantId, { name: 'X', factor: '2', barcode: `${code}9` }).expect(201);
      await h.post(hw.owner, `/variants/${p.variantId}/barcodes`, { code: `${code}9` }).expect(409);
    });

    it('découpe : quantité recalculée par le serveur', async () => {
      const wood = await hw.product('10.00', '100', 'm');
      const measure = (id: string, kind: string | null) =>
        h.put(hw.owner, `/hardware/products/${id}/measure`, { kind });
      const cut = { length: '2.4', width: '1.2', pieces: 3 };
      const line = { variantId: wood.variantId, quantity: '8.64', cut };
      const off = await hw.sell([line], '86.40').expect(422);
      expect(off.body.error.code).toBe('measure_not_configured');
      await measure(wood.productId, 'area').expect(200);
      const sale = await hw.sell([line], '86.40').expect(201);
      expect(sale.body.lines[0].dimensions).toBe('2.400 × 1.200 × 3');
      expect(await hw.stock(wood.variantId)).toBe('91.360');
      const lie = await hw.sell([{ ...line, quantity: '1' }], '10').expect(422);
      expect(lie.body.error.code).toBe('measure_mismatch');
      await hw
        .sell([{ ...line, quantity: '7.2', cut: { length: '2.4', pieces: 3 } }], '72')
        .expect(422);
      const p = await hw.product('1.00');
      await measure(p.productId, 'length').expect(422);
    });

    it('n’ouvre pas les fonctions du grossiste', async () => {
      const p = await hw.product('10.00');
      const r = await h
        .put(hw.owner, `/wholesale/variants/${p.variantId}/tiers`, { tiers: [] })
        .expect(403);
      expect(r.body.error.code).toBe('module_disabled');
    });
  });

  describe('grossiste', () => {
    const tiers = (variantId: string, list: Array<[string, string]>, token = gros.owner) =>
      h.put(token, `/wholesale/variants/${variantId}/tiers`, {
        tiers: list.map(([minQuantity, unitPrice]) => ({ minQuantity, unitPrice })),
      });

    it('paliers : calculés sur toute la vente, décroissants, jamais au-dessus du prix courant', async () => {
      const p = await gros.product('10.00', '500');
      await tiers(p.variantId, [
        ['12', '9'],
        ['50', '8'],
      ]).expect(200);
      expect(
        (
          await tiers(p.variantId, [
            ['12', '9'],
            ['50', '9'],
          ]).expect(422)
        ).body.error.code,
      ).toBe('tier_not_decreasing');
      const total = async (quantities: string[]) => {
        const r = await gros
          .sell(
            quantities.map((quantity) => ({ variantId: p.variantId, quantity })),
            '9999',
          )
          .expect(201);
        return r.body.total as string;
      };
      expect(await total(['11'])).toBe('110.0000');
      expect(await total(['6', '6'])).toBe('108.0000');
      expect(await total(['50'])).toBe('400.0000');
    });

    it('client grossiste : tarif de gros automatique, le plus avantageux gagne', async () => {
      const p = await gros.product('10.00', '500', 'pce', { wholesalePrice: '8.50' });
      await tiers(p.variantId, [
        ['12', '9'],
        ['50', '8'],
      ]).expect(200);
      const c = (await h.post(gros.owner, '/customers', { name: `G ${uniq()}` }).expect(201)).body;
      expect(c.priceGroup).toBe('retail');
      await h
        .put(gros.owner, `/wholesale/customers/${c.id}/price-group`, { priceGroup: 'wholesale' })
        .expect(200);
      const sale = async (quantity: string, customerId?: string) =>
        (
          await gros
            .sell([{ variantId: p.variantId, quantity }], '9999', { customerId })
            .expect(201)
        ).body.lines[0];
      expect(await sale('1')).toMatchObject({ unitPrice: '10.0000' });
      expect(await sale('1', c.id)).toMatchObject({ unitPrice: '8.5000', priceRule: 'wholesale' });
      expect(await sale('20', c.id)).toMatchObject({ unitPrice: '8.5000' });
      expect(await sale('50', c.id)).toMatchObject({ unitPrice: '8.0000', priceRule: 'tier' });
    });

    it('conditionnement sans prix propre : suit le palier ; données fournies à la caisse', async () => {
      const p = await gros.product('10.00', '500');
      await tiers(p.variantId, [['24', '9']]).expect(200);
      const u = (await unit(gros, p.variantId, { name: 'Carton 24', factor: '24' }).expect(201))
        .body;
      const r = await gros
        .sell([{ variantId: p.variantId, quantity: '24', saleUnitId: u.id }], '216')
        .expect(201);
      expect(r.body.lines[0].saleUnit.price).toBe('216.0000');
      const pull = (await h.get(gros.owner, '/sync/pull?limit=500').expect(200)).body.sectors;
      expect(pull.modules).toEqual(['wholesale']);
      expect(pull.saleUnits.map((x: { id: string }) => x.id)).toContain(u.id);
      expect(pull.priceTiers.length).toBeGreaterThan(0);
    });

    it('droits et isolation', async () => {
      const p = await gros.product('10.00');
      const editor = await h.userWith(gros.owner, gros.tenant, ['products.view', 'products.edit']);
      await tiers(p.variantId, [['2', '1']], editor.token).expect(403);
      await h
        .post(editor.token, '/sale-units', {
          variantId: p.variantId,
          name: 'Q',
          factor: '2',
          salePrice: '1',
        })
        .expect(403);
      const hp = await hw.product('10.00');
      await tiers(hp.variantId, [['2', '1']]).expect(404);
      await unit(gros, hp.variantId, { name: 'Q', factor: '2' }).expect(404);
    });
  });

  describe('sans extension : caisse standard inchangée', () => {
    it('toutes les routes sectorielles sont fermées et la synchronisation reste légère', async () => {
      const id = plain.branchId;
      for (const path of [
        `/boutique/products/${id}/matrix`,
        `/supermarket/aisles?branchId=${id}`,
        '/pharmacy/lots',
        `/restaurant/tables?branchId=${id}`,
        '/sale-units',
        `/wholesale/variants/${id}/tiers`,
      ]) {
        const r = await h.get(plain.owner, path).expect(403);
        expect(r.body.error.code).toBe('module_disabled');
      }
      expect((await h.get(plain.owner, '/sync/pull').expect(200)).body.sectors).toBeNull();
      const p = await plain.product('10.00', '5');
      const cut = await plain
        .sell([{ variantId: p.variantId, quantity: '1', cut: { length: '1', pieces: 1 } }], '10')
        .expect(422);
      expect(cut.body.error.code).toBe('module_disabled');
      await plain.sell([{ variantId: p.variantId, quantity: '1' }], '10').expect(201);
    });

    it('extension retirée du contrat : règles de prix inactives, exports Excel fermés sans leur module', async () => {
      const s = await new SectorShop(h, ['wholesale']).open();
      const p = await s.product('10.00', '100');
      await h
        .put(s.owner, `/wholesale/variants/${p.variantId}/tiers`, {
          tiers: [{ minQuantity: '10', unitPrice: '5' }],
        })
        .expect(200);
      await h.sql(
        `UPDATE installation_modules SET enabled = false WHERE module_code IN ('wholesale', 'exports')
         AND installation_id IN (SELECT id FROM installations WHERE tenant_id = $1)`,
        [s.tenant.tenantId],
      );
      const r = await s.sell([{ variantId: p.variantId, quantity: '10' }], '100').expect(201);
      expect(r.body.total).toBe('100.0000');
      await h.get(s.owner, '/reports/stock?format=xlsx').expect(403);
      await h.get(s.owner, '/reports/stock?format=csv').expect(200);
    });
  });
});
