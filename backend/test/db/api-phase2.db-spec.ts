import { ApiHarness, Tenant, uniq } from './api-harness';

describe('API Phase 2 — catalogue et stocks (PostgreSQL réel, RLS active)', () => {
  const h = new ApiHarness();
  let acme: Tenant;
  let globex: Tenant;
  let owner: string; // Acme (rattaché à sa succursale par défaut)
  let gOwner: string; // Globex
  let boss: string; // Acme, multi-succursales
  let gBoss: string; // Globex, multi-succursales
  const ALL = [
    'products.view',
    'products.create',
    'products.edit',
    'products.edit_price',
    'inventory.view',
    'inventory.adjust',
    'purchases.manage',
    'reports.view',
  ];
  let branchId: string;
  let branch2Id: string;
  let gBranchId: string;
  let unitPce: string;
  let unitKg: string;

  /** Crée un produit simple (une variante) et renvoie ids + variante. */
  async function product(
    token: string,
    unitId: string,
    extra: Record<string, unknown> = {},
    variant: Record<string, unknown> = {},
  ) {
    const res = await h
      .post(token, '/products', {
        name: `Produit ${uniq()}`,
        unitId,
        variants: [{ salePrice: '10.50', costPrice: '6', ...variant }],
        ...extra,
      })
      .expect(201);
    return { id: res.body.id as string, variant: res.body.variants[0], body: res.body };
  }

  const move = (token: string, body: object, key?: string) => {
    const r = h.post(token, '/stock/movements', body);
    return key ? r.set('Idempotency-Key', key) : r;
  };

  beforeAll(async () => {
    await h.start();
    acme = await h.provision('acme');
    globex = await h.provision('globex');
    owner = await h.activate(acme);
    gOwner = await h.activate(globex);
    boss = (await h.userWith(owner, acme, ALL)).token;
    gBoss = (await h.userWith(gOwner, globex, ALL)).token;
    const b = await h.get(owner, '/branches').expect(200);
    branchId = b.body[0].id;
    const b2 = await h
      .post(owner, '/branches', { code: `S2-${uniq()}`.slice(0, 32), name: 'Seconde' })
      .expect(201);
    branch2Id = b2.body.id;
    gBranchId = (await h.get(gOwner, '/branches').expect(200)).body[0].id;
    const units = await h.get(owner, '/units').expect(200);
    unitPce = units.body.find((u: { code: string }) => u.code === 'pce').id;
    unitKg = units.body.find((u: { code: string }) => u.code === 'kg').id;
  });

  afterAll(async () => {
    await h.stop();
  });

  describe('catalogue', () => {
    it('le provisionnement crée les unités de base', async () => {
      const units = await h.get(owner, '/units').expect(200);
      expect(units.body.map((u: { code: string }) => u.code).sort()).toEqual([
        'kg',
        'l',
        'm',
        'm2',
        'pce',
      ]);
    });

    it('catégories, marques, fournisseurs : création, doublon 409, version périmée 409', async () => {
      const cat = await h.post(owner, '/categories', { name: `Boissons ${uniq()}` }).expect(201);
      await h.post(owner, '/categories', { name: cat.body.name }).expect(409);
      const sub = await h
        .post(owner, '/categories', { name: `Sodas ${uniq()}`, parentId: cat.body.id })
        .expect(201);
      expect(sub.body.parentId).toBe(cat.body.id);
      await h
        .patch(owner, `/categories/${cat.body.id}`, { name: 'Renommée ' + uniq(), version: 1 })
        .expect(200);
      const stale = await h
        .patch(owner, `/categories/${cat.body.id}`, { name: 'x', version: 1 })
        .expect(409);
      expect(stale.body.error.code).toBe('version_conflict');
      await h.post(owner, '/brands', { name: `Marque ${uniq()}` }).expect(201);
      const sup = await h
        .post(owner, '/suppliers', { name: `Fournisseur ${uniq()}`, email: 'F@Exemple.TEST' })
        .expect(201);
      expect(sup.body.email).toBe('f@exemple.test');
    });

    it('crée un produit à variantes avec codes-barres ; prix en chaînes décimales exactes', async () => {
      const res = await h
        .post(owner, '/products', {
          name: `T-shirt ${uniq()}`,
          unitId: unitPce,
          variants: [
            {
              name: 'Rouge / M',
              sku: `TS-R-M-${uniq()}`,
              salePrice: '19.99',
              costPrice: '7.1',
              barcodes: [`BC${uniq()}`],
            },
            {
              name: 'Bleu / L',
              salePrice: '21',
              wholesalePrice: '17.5',
              promoPrice: '18.25',
              minStock: '5',
            },
          ],
        })
        .expect(201);
      expect(res.body.variants).toHaveLength(2);
      expect(res.body.variants[0].salePrice).toBe('19.9900');
      expect(res.body.variants[0].costPrice).toBe('7.1000');
      expect(res.body.variants[1].sku).toMatch(/^P[0-9A-F]{10}$/);
      expect(res.body.variants[1].promoPrice).toBe('18.2500');
      expect(res.body.variants[1].minStock).toBe('5.000');
    });

    it('refuse les prix en nombre JSON, négatifs, ou à trop de décimales', async () => {
      const bad = (salePrice: unknown) =>
        h.post(owner, '/products', { name: 'X', unitId: unitPce, variants: [{ salePrice }] });
      await bad(10.5).expect(400);
      await bad('-1').expect(400);
      await bad('1.23456').expect(400);
      await bad('abc').expect(400);
      await bad('1e3').expect(400);
    });

    it('SKU et code-barres uniques par entreprise (mais réutilisables dans une autre)', async () => {
      const sku = `SKU-${uniq()}`;
      const code = `BAR-${uniq()}`;
      await product(owner, unitPce, {}, { sku, barcodes: [code] });
      const dupSku = await h
        .post(owner, '/products', {
          name: 'D',
          unitId: unitPce,
          variants: [{ sku, salePrice: '1' }],
        })
        .expect(409);
      expect(dupSku.body.error.code).toBe('sku_taken');
      const dupBar = await h
        .post(owner, '/products', {
          name: 'D',
          unitId: unitPce,
          variants: [{ salePrice: '1', barcodes: [code] }],
        })
        .expect(409);
      expect(dupBar.body.error.code).toBe('barcode_taken');
      // Une autre entreprise peut utiliser les mêmes valeurs.
      const gUnit = (await h.get(gOwner, '/units').expect(200)).body[0].id;
      await product(gOwner, gUnit, {}, { sku, barcodes: [code] });
    });

    it('recherche exacte par code-barres ou SKU, et liste filtrée', async () => {
      const code = `SCAN-${uniq()}`;
      const p = await product(owner, unitPce, { name: `Savon ${uniq()}` }, { barcodes: [code] });
      const byCode = await h.get(owner, `/variants/lookup?code=${code}`).expect(200);
      expect(byCode.body.id).toBe(p.variant.id);
      expect(byCode.body.product.name).toBe(p.body.name);
      const bySku = await h.get(owner, `/variants/lookup?code=${p.variant.sku}`).expect(200);
      expect(bySku.body.id).toBe(p.variant.id);
      await h.get(owner, '/variants/lookup?code=INCONNU-XYZ').expect(404);
      const list = await h.get(owner, `/products?q=${encodeURIComponent(p.body.name)}`).expect(200);
      expect(list.body.items.map((i: { id: string }) => i.id)).toContain(p.id);
      const byBarcode = await h.get(owner, `/products?q=${code}`).expect(200);
      expect(byBarcode.body.total).toBe(1);
    });

    it('ajout et retrait de code-barres, ajout de variante', async () => {
      const p = await product(owner, unitPce);
      const bc = await h
        .post(owner, `/variants/${p.variant.id}/barcodes`, { code: `ADD-${uniq()}` })
        .expect(201);
      await h.del(owner, `/variants/${p.variant.id}/barcodes/${bc.body.id}`).expect(204);
      await h.del(owner, `/variants/${p.variant.id}/barcodes/${bc.body.id}`).expect(404);
      const v = await h
        .post(owner, `/products/${p.id}/variants`, { name: 'Autre', salePrice: '3' })
        .expect(201);
      expect(v.body.productId).toBe(p.id);
    });

    it('modification de produit : concurrence optimiste et références invalides', async () => {
      const p = await product(owner, unitPce);
      const ok = await h
        .patch(owner, `/products/${p.id}`, { name: 'Nouveau nom ' + uniq(), version: 1 })
        .expect(200);
      expect(ok.body.version).toBe(2);
      await h.patch(owner, `/products/${p.id}`, { name: 'x', version: 1 }).expect(409);
      await h
        .patch(owner, `/products/${p.id}`, {
          categoryId: '11111111-1111-4111-8111-111111111111',
          version: 2,
        })
        .expect(404);
    });

    it('les prix exigent products.edit_price ; le changement est audité avec avant/après', async () => {
      const p = await product(owner, unitPce);
      const editor = await h.userWith(owner, acme, ['products.view', 'products.edit']);
      await h
        .patch(editor.token, `/variants/${p.variant.id}`, { salePrice: '99', version: 1 })
        .expect(403);
      await h
        .patch(editor.token, `/variants/${p.variant.id}`, { name: 'Renommée', version: 1 })
        .expect(200);
      const pricer = await h.userWith(owner, acme, [
        'products.view',
        'products.edit',
        'products.edit_price',
      ]);
      const changed = await h
        .patch(pricer.token, `/variants/${p.variant.id}`, {
          salePrice: '12.25',
          promoPrice: '',
          version: 2,
        })
        .expect(200);
      expect(changed.body.salePrice).toBe('12.2500');
      const audit = await h
        .get(owner, `/audit-logs?action=variant.price_changed&entityId=${p.variant.id}`)
        .expect(200);
      expect(audit.body.total).toBe(1);
      expect(audit.body.items[0].before.salePrice).toBe('10.5000');
      expect(audit.body.items[0].after.salePrice).toBe('12.2500');
    });

    it('un caissier voit le catalogue mais ne peut ni créer ni modifier', async () => {
      const cashier = await h.userWith(owner, acme, ['products.view', 'sales.create']);
      await h.get(cashier.token, '/products').expect(200);
      await h
        .post(cashier.token, '/products', {
          name: 'x',
          unitId: unitPce,
          variants: [{ salePrice: '1' }],
        })
        .expect(403);
      await h.post(cashier.token, '/categories', { name: 'x' }).expect(403);
      await h.get(cashier.token, '/stock/balances').expect(403);
    });

    it("isolation : l'autre entreprise ne voit ni ne modifie rien, et ne peut pas référencer ces identifiants", async () => {
      const p = await product(owner, unitPce, { name: `Secret ${uniq()}` });
      const list = await h.get(gOwner, `/products?q=Secret`).expect(200);
      expect(list.body.items.map((i: { id: string }) => i.id)).not.toContain(p.id);
      await h.get(gOwner, `/products/${p.id}`).expect(404);
      await h.patch(gOwner, `/products/${p.id}`, { name: 'Piraté', version: 1 }).expect(404);
      await h
        .patch(gOwner, `/variants/${p.variant.id}`, { name: 'Piraté', version: 1 })
        .expect(404);
      await h
        .post(gOwner, `/variants/${p.variant.id}/barcodes`, { code: 'ZZZ-' + uniq() })
        .expect(404);
      await h
        .post(gOwner, '/products', { name: 'X', unitId: unitPce, variants: [{ salePrice: '1' }] })
        .expect(404);
      await h.get(gOwner, `/variants/lookup?code=${p.variant.sku}`).expect(404);
    });
  });

  describe('mouvements de stock', () => {
    it('stock initial, réception, sortie : soldes et solde résultant corrects', async () => {
      const p = await product(owner, unitPce);
      const base = { branchId, variantId: p.variant.id };
      const init = await move(owner, { ...base, type: 'initial', quantity: '10' }).expect(201);
      expect(init.body.quantityDelta).toBe('10.000');
      expect(init.body.balanceAfter).toBe('10.000');
      await move(owner, { ...base, type: 'receipt', quantity: '5', unitCost: '6.5' }).expect(201);
      const out = await move(owner, { ...base, type: 'issue', quantity: '3' }).expect(201);
      expect(out.body.quantityDelta).toBe('-3.000');
      expect(out.body.balanceAfter).toBe('12.000');
      const bal = await h.get(owner, `/stock/balances?variantId=${p.variant.id}`).expect(200);
      expect(bal.body.items).toHaveLength(1);
      expect(bal.body.items[0].quantity).toBe('12.000');
      const hist = await h.get(owner, `/stock/movements?variantId=${p.variant.id}`).expect(200);
      expect(hist.body.total).toBe(3);
    });

    it('le stock initial ne peut être saisi qu’une fois, jamais après un autre mouvement', async () => {
      const p = await product(owner, unitPce);
      const base = { branchId, variantId: p.variant.id };
      await move(owner, { ...base, type: 'receipt', quantity: '1' }).expect(201);
      const r = await move(owner, { ...base, type: 'initial', quantity: '5' }).expect(409);
      expect(r.body.error.code).toBe('initial_stock_exists');
    });

    it('refuse un solde négatif et ne laisse aucune trace du mouvement refusé', async () => {
      const p = await product(owner, unitPce);
      const base = { branchId, variantId: p.variant.id };
      await move(owner, { ...base, type: 'initial', quantity: '2' }).expect(201);
      const r = await move(owner, { ...base, type: 'issue', quantity: '3' }).expect(409);
      expect(r.body.error.code).toBe('insufficient_stock');
      const hist = await h.get(owner, `/stock/movements?variantId=${p.variant.id}`).expect(200);
      expect(hist.body.total).toBe(1);
      await move(owner, {
        branchId,
        variantId: (await product(owner, unitPce)).variant.id,
        type: 'issue',
        quantity: '1',
      }).expect(409);
    });

    it('ajustement : sens et motif obligatoires ; pertes et casses exigent un motif', async () => {
      const p = await product(owner, unitPce);
      const base = { branchId, variantId: p.variant.id };
      await move(owner, { ...base, type: 'initial', quantity: '10' }).expect(201);
      await move(owner, { ...base, type: 'adjustment', quantity: '1', reason: 'r' }).expect(400);
      await move(owner, {
        ...base,
        type: 'adjustment',
        quantity: '1',
        direction: 'decrease',
      }).expect(400);
      await move(owner, { ...base, type: 'loss', quantity: '1' }).expect(400);
      const adj = await move(owner, {
        ...base,
        type: 'adjustment',
        quantity: '4',
        direction: 'decrease',
        reason: 'Erreur de saisie',
      }).expect(201);
      expect(adj.body.balanceAfter).toBe('6.000');
      await move(owner, { ...base, type: 'damage', quantity: '1', reason: 'Tombé' }).expect(201);
      const audit = await h
        .get(owner, `/audit-logs?action=stock.adjustment&entityId=${adj.body.id}`)
        .expect(200);
      expect(audit.body.total).toBe(1);
    });

    it('quantités : entières pour « pièce », décimales pour « kg » ; quantité 0 refusée', async () => {
      const piece = await product(owner, unitPce);
      const kg = await product(owner, unitKg);
      await move(owner, {
        branchId,
        variantId: piece.variant.id,
        type: 'initial',
        quantity: '1.5',
      }).expect(400);
      await move(owner, {
        branchId,
        variantId: piece.variant.id,
        type: 'initial',
        quantity: '0',
      }).expect(400);
      const r = await move(owner, {
        branchId,
        variantId: kg.variant.id,
        type: 'initial',
        quantity: '2.375',
      }).expect(201);
      expect(r.body.balanceAfter).toBe('2.375');
      await move(owner, {
        branchId,
        variantId: kg.variant.id,
        type: 'issue',
        quantity: '0.125',
      }).expect(201);
      await move(owner, {
        branchId,
        variantId: kg.variant.id,
        type: 'issue',
        quantity: 1.5,
      }).expect(400);
    });

    it('un produit sans suivi de stock refuse les mouvements', async () => {
      const p = await product(owner, unitPce, { trackStock: false });
      const r = await move(owner, {
        branchId,
        variantId: p.variant.id,
        type: 'initial',
        quantity: '1',
      }).expect(409);
      expect(r.body.error.code).toBe('stock_not_tracked');
    });

    it('idempotence : même clé = un seul mouvement ; charge différente = 422', async () => {
      const p = await product(owner, unitPce);
      const body = { branchId, variantId: p.variant.id, type: 'initial', quantity: '8' };
      const key = `idem-${uniq()}-abcdef`;
      const first = await move(owner, body, key).expect(201);
      const again = await move(owner, body, key).expect(200);
      expect(again.body.id).toBe(first.body.id);
      expect(again.body.replayed).toBe(true);
      const other = await move(owner, { ...body, quantity: '9' }, key).expect(422);
      expect(other.body.error.code).toBe('idempotency_conflict');
      const hist = await h.get(owner, `/stock/movements?variantId=${p.variant.id}`).expect(200);
      expect(hist.body.total).toBe(1);
      await move(owner, body, 'court').expect(400);
    });

    it('idempotence sous concurrence : 8 requêtes simultanées, un seul effet', async () => {
      const p = await product(owner, unitPce);
      await move(owner, {
        branchId,
        variantId: p.variant.id,
        type: 'initial',
        quantity: '20',
      }).expect(201);
      const key = `race-${uniq()}-abcdef`;
      const body = { branchId, variantId: p.variant.id, type: 'issue', quantity: '4' };
      const results = await Promise.all(Array.from({ length: 8 }, () => move(owner, body, key)));
      expect(results.every((r) => r.status === 200 || r.status === 201)).toBe(true);
      expect(new Set(results.map((r) => r.body.id)).size).toBe(1);
      const bal = await h.get(owner, `/stock/balances?variantId=${p.variant.id}`).expect(200);
      expect(bal.body.items[0].quantity).toBe('16.000');
    });

    it('concurrence : 12 sorties simultanées de 1 sur un stock de 5 → exactement 5 réussissent, jamais de négatif', async () => {
      const p = await product(owner, unitPce);
      await move(owner, {
        branchId,
        variantId: p.variant.id,
        type: 'initial',
        quantity: '5',
      }).expect(201);
      const results = await Promise.all(
        Array.from({ length: 12 }, () =>
          move(owner, { branchId, variantId: p.variant.id, type: 'issue', quantity: '1' }),
        ),
      );
      expect(results.filter((r) => r.status === 201)).toHaveLength(5);
      expect(results.filter((r) => r.status === 409)).toHaveLength(7);
      const bal = await h.get(owner, `/stock/balances?variantId=${p.variant.id}`).expect(200);
      expect(bal.body.items[0].quantity).toBe('0.000');
      const rec = await h.get(owner, `/stock/reconciliation?branchId=${branchId}`).expect(200);
      expect(rec.body.consistent).toBe(true);
    });

    it('le journal est la source de vérité : rapprochement cohérent, et détecte une dérive forcée', async () => {
      const p = await product(boss, unitPce);
      await move(boss, {
        branchId: branch2Id,
        variantId: p.variant.id,
        type: 'initial',
        quantity: '7',
      }).expect(201);
      let rec = await h.get(boss, `/stock/reconciliation?branchId=${branch2Id}`).expect(200);
      expect(rec.body.consistent).toBe(true);
      // Corruption volontaire (SQL propriétaire) : le rapprochement doit la révéler.
      await h.sql('UPDATE inventories SET quantity = quantity + 1 WHERE variant_id = $1', [
        p.variant.id,
      ]);
      rec = await h.get(boss, `/stock/reconciliation?branchId=${branch2Id}`).expect(200);
      expect(rec.body.consistent).toBe(false);
      expect(rec.body.mismatches[0].variantId).toBe(p.variant.id);
      await h.sql('UPDATE inventories SET quantity = quantity - 1 WHERE variant_id = $1', [
        p.variant.id,
      ]);
    });

    it('le journal des mouvements est en ajout seul (UPDATE/DELETE refusés, même pour le propriétaire)', async () => {
      const p = await product(owner, unitPce);
      const m = await move(owner, {
        branchId,
        variantId: p.variant.id,
        type: 'initial',
        quantity: '1',
      }).expect(201);
      await expect(
        h.sql('UPDATE stock_movements SET quantity_delta = 9 WHERE id = $1', [m.body.id]),
      ).rejects.toThrow(/ajout seul/);
      await expect(h.sql('DELETE FROM stock_movements WHERE id = $1', [m.body.id])).rejects.toThrow(
        /ajout seul/,
      );
    });

    it('alertes de stock bas et valorisation', async () => {
      const p = await product(boss, unitPce, {}, { costPrice: '2.5', minStock: '5' });
      const alerts0 = await h.get(boss, `/stock/alerts?branchId=${branch2Id}`).expect(200);
      expect(alerts0.body.map((a: { variantId: string }) => a.variantId)).toContain(p.variant.id);
      await move(boss, {
        branchId: branch2Id,
        variantId: p.variant.id,
        type: 'initial',
        quantity: '10',
      }).expect(201);
      const alerts1 = await h.get(boss, `/stock/alerts?branchId=${branch2Id}`).expect(200);
      expect(alerts1.body.map((a: { variantId: string }) => a.variantId)).not.toContain(
        p.variant.id,
      );
      await move(boss, {
        branchId: branch2Id,
        variantId: p.variant.id,
        type: 'issue',
        quantity: '5',
      }).expect(201);
      const alerts2 = await h.get(boss, `/stock/alerts?branchId=${branch2Id}`).expect(200);
      expect(alerts2.body.map((a: { variantId: string }) => a.variantId)).toContain(p.variant.id);
      const val = await h.get(boss, `/stock/valuation?branchId=${branch2Id}`).expect(200);
      expect(val.body.currency).toBe('HTG');
      expect(val.body.method).toBe('prix_achat_actuel');
      expect(Number(val.body.totalValue)).toBeGreaterThanOrEqual(12.5);
    });

    it('une succursale ne reçoit pas de mouvement sur un autre magasin si l’utilisateur y est rattaché', async () => {
      const p = await product(owner, unitPce);
      const clerk = await h.userWith(
        owner,
        acme,
        ['inventory.view', 'inventory.adjust', 'products.view'],
        branchId,
      );
      await move(clerk.token, {
        branchId: branch2Id,
        variantId: p.variant.id,
        type: 'initial',
        quantity: '1',
      }).expect(403);
      await move(clerk.token, {
        branchId,
        variantId: p.variant.id,
        type: 'initial',
        quantity: '1',
      }).expect(201);
      const b = await h.get(clerk.token, '/stock/balances').expect(200);
      expect(b.body.items.every((i: { branchId: string }) => i.branchId === branchId)).toBe(true);
    });

    it('permissions : lecture sans écriture ; écriture exige inventory.adjust', async () => {
      const p = await product(owner, unitPce);
      const viewer = await h.userWith(owner, acme, ['inventory.view']);
      await h.get(viewer.token, '/stock/balances').expect(200);
      await move(viewer.token, {
        branchId,
        variantId: p.variant.id,
        type: 'initial',
        quantity: '1',
      }).expect(403);
    });

    it("isolation : l'autre entreprise ne voit aucun solde ni mouvement et ne peut pas mouvementer", async () => {
      const p = await product(owner, unitPce);
      const m = await move(owner, {
        branchId,
        variantId: p.variant.id,
        type: 'initial',
        quantity: '3',
      }).expect(201);
      const gb = await h.get(gOwner, `/stock/balances?variantId=${p.variant.id}`).expect(200);
      expect(gb.body.total).toBe(0);
      const gm = await h.get(gOwner, `/stock/movements?variantId=${p.variant.id}`).expect(200);
      expect(gm.body.items.map((i: { id: string }) => i.id)).not.toContain(m.body.id);
      await move(gBoss, {
        branchId: gBranchId,
        variantId: p.variant.id,
        type: 'initial',
        quantity: '1',
      }).expect(404);
      await move(gBoss, {
        branchId,
        variantId: p.variant.id,
        type: 'initial',
        quantity: '1',
      }).expect(404);
    });

    it("une même clé d'idempotence peut servir dans deux entreprises sans collision", async () => {
      const key = `shared-${uniq()}-abcdef`;
      const p = await product(owner, unitPce);
      const gUnit = (await h.get(gOwner, '/units').expect(200)).body[0].id;
      const gp = await product(gOwner, gUnit);
      await move(
        owner,
        { branchId, variantId: p.variant.id, type: 'initial', quantity: '1' },
        key,
      ).expect(201);
      await move(
        gOwner,
        { branchId: gBranchId, variantId: gp.variant.id, type: 'initial', quantity: '1' },
        key,
      ).expect(201);
    });
  });

  describe('inventaire physique', () => {
    it('ouvre, compte, clôture : seuls les écarts génèrent des corrections, tout est audité', async () => {
      const a = await product(boss, unitPce);
      const b = await product(boss, unitPce);
      const c = await product(boss, unitPce);
      for (const [p, q] of [
        [a, '10'],
        [b, '4'],
        [c, '7'],
      ] as const) {
        await move(boss, {
          branchId: branch2Id,
          variantId: p.variant.id,
          type: 'initial',
          quantity: q,
        }).expect(201);
      }
      const count = await h
        .post(boss, '/stock-counts', { branchId: branch2Id, note: 'Fin de mois' })
        .expect(201);
      const dup = await h.post(boss, '/stock-counts', { branchId: branch2Id }).expect(409);
      expect(dup.body.error.code).toBe('count_already_open');
      // a : trouvé 8 (écart −2) ; b : 4 (aucun écart) ; c non compté.
      await h
        .put(boss, `/stock-counts/${count.body.id}/items`, {
          items: [
            { variantId: a.variant.id, countedQty: '8' },
            { variantId: b.variant.id, countedQty: '4' },
          ],
        })
        .expect(200);
      // Un mouvement survenu pendant le comptage est pris en compte à la clôture (théorique relevé à la clôture).
      await move(boss, {
        branchId: branch2Id,
        variantId: a.variant.id,
        type: 'receipt',
        quantity: '1',
      }).expect(201);
      const closed = await h.post(boss, `/stock-counts/${count.body.id}/close`).expect(200);
      expect(closed.body.status).toBe('closed');
      const itemA = closed.body.items.find(
        (i: { variantId: string }) => i.variantId === a.variant.id,
      );
      expect(itemA.expectedQty).toBe('11.000');
      expect(itemA.difference).toBe('-3.000');
      const balances = async (v: string) =>
        (await h.get(boss, `/stock/balances?branchId=${branch2Id}&variantId=${v}`).expect(200)).body
          .items[0].quantity;
      expect(await balances(a.variant.id)).toBe('8.000');
      expect(await balances(b.variant.id)).toBe('4.000');
      expect(await balances(c.variant.id)).toBe('7.000');
      const movs = await h
        .get(boss, `/stock/movements?branchId=${branch2Id}&variantId=${b.variant.id}`)
        .expect(200);
      expect(movs.body.items.some((m: { type: string }) => m.type === 'count_correction')).toBe(
        false,
      );
      const audit = await h
        .get(owner, `/audit-logs?action=stock_count.closed&entityId=${count.body.id}`)
        .expect(200);
      expect(audit.body.items[0].after).toEqual({ items: 2, corrected: 1 });
      expect(
        (await h.get(boss, `/stock/reconciliation?branchId=${branch2Id}`).expect(200)).body
          .consistent,
      ).toBe(true);
      // Clos : plus modifiable ni ré-clôturable, et un nouvel inventaire redevient possible.
      await h
        .put(boss, `/stock-counts/${count.body.id}/items`, {
          items: [{ variantId: a.variant.id, countedQty: '1' }],
        })
        .expect(409);
      await h.post(boss, `/stock-counts/${count.body.id}/close`).expect(409);
      await h.post(boss, '/stock-counts', { branchId: branch2Id }).expect(201);
    });

    it('annulation, quantités invalides, permissions et isolation', async () => {
      const gUnit = (await h.get(gOwner, '/units').expect(200)).body.find(
        (u: { code: string }) => u.code === 'pce',
      ).id;
      const gp = await product(gOwner, gUnit);
      const count = await h.post(gOwner, '/stock-counts', { branchId: gBranchId }).expect(201);
      await h
        .put(gOwner, `/stock-counts/${count.body.id}/items`, {
          items: [{ variantId: gp.variant.id, countedQty: '1.5' }],
        })
        .expect(409);
      await h
        .put(gOwner, `/stock-counts/${count.body.id}/items`, {
          items: [{ variantId: gp.variant.id, countedQty: '-1' }],
        })
        .expect(400);
      // Acme ne voit ni ne touche l'inventaire de Globex.
      await h.get(owner, `/stock-counts/${count.body.id}`).expect(404);
      await h.post(owner, `/stock-counts/${count.body.id}/close`).expect(404);
      await h.post(boss, '/stock-counts', { branchId: gBranchId }).expect(404);
      const viewer = await h.userWith(gOwner, globex, ['inventory.view']);
      await h.get(viewer.token, `/stock-counts/${count.body.id}`).expect(200);
      await h.post(viewer.token, `/stock-counts/${count.body.id}/close`).expect(403);
      const cancelled = await h.post(gOwner, `/stock-counts/${count.body.id}/cancel`).expect(200);
      expect(cancelled.body.status).toBe('cancelled');
    });
  });

  describe('base de données', () => {
    it('les nouvelles tables sont sous RLS : sans contexte tenant, aucune ligne visible', async () => {
      const { Client } = await import('pg');
      const { dbState } = await import('./helpers');
      const client = new Client({ connectionString: dbState().appUrl });
      await client.connect();
      try {
        for (const t of [
          'products',
          'product_variants',
          'barcodes',
          'inventories',
          'stock_movements',
          'stock_counts',
          'stock_count_items',
          'units',
          'categories',
          'brands',
          'suppliers',
        ]) {
          expect((await client.query(`SELECT 1 FROM ${t} LIMIT 1`)).rows).toHaveLength(0);
        }
        await expect(client.query('UPDATE stock_movements SET reason = $1', ['x'])).rejects.toThrow(
          /permission denied/,
        );
        await expect(client.query('DELETE FROM stock_movements')).rejects.toThrow(
          /permission denied/,
        );
      } finally {
        await client.end();
      }
    });

    it('CHECK : un mouvement de sortie positif ou un delta nul est refusé même en SQL direct', async () => {
      const p = await product(owner, unitPce);
      const base = [acme.tenantId, branchId, p.variant.id];
      await expect(
        h.sql(
          "INSERT INTO stock_movements (tenant_id, branch_id, variant_id, type, quantity_delta, balance_after) VALUES ($1,$2,$3,'issue', 1, 1)",
          base,
        ),
      ).rejects.toThrow(/stock_movements_sign_chk/);
      await expect(
        h.sql(
          "INSERT INTO stock_movements (tenant_id, branch_id, variant_id, type, quantity_delta, balance_after) VALUES ($1,$2,$3,'adjustment', 0, 0)",
          base,
        ),
      ).rejects.toThrow(/stock_movements_delta_nonzero_chk/);
    });

    it("FK composites : un inventaire ne peut viser une variante d'une autre entreprise", async () => {
      const p = await product(owner, unitPce);
      await expect(
        h.sql(
          'INSERT INTO inventories (tenant_id, branch_id, variant_id, quantity) VALUES ($1,$2,$3,1)',
          [globex.tenantId, gBranchId, p.variant.id],
        ),
      ).rejects.toThrow(/inventories_tenant_id_variant_id_fkey/);
    });
  });
});
