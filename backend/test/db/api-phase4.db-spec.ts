import { ApiHarness, NEW_PASSWORD, Tenant, uniq } from './api-harness';

const CASHIER = ['sales.view', 'sales.create', 'products.view', 'cash.manage'];

describe('API Phase 4 — synchronisation hors ligne (PostgreSQL réel, RLS active)', () => {
  const h = new ApiHarness();
  let acme: Tenant;
  let globex: Tenant;
  let owner: string;
  let gOwner: string;
  let branchId: string;
  let unitPce: string;
  let cashMethod: string;

  const opId = () => `op-${uniq()}-abcdefgh`;

  /** Caissier connecté AVEC un appareil enregistré (nécessaire à la synchronisation). */
  async function device(t: Tenant, ownerToken: string, perms: string[] = CASHIER) {
    const u = await h.userWith(ownerToken, t, perms);
    const l = await h
      .login({ slug: t.slug, email: u.email }, NEW_PASSWORD, {
        name: `Tablette ${uniq()}`,
        platform: 'android',
      })
      .expect(200);
    return { id: u.id, token: l.body.accessToken as string, deviceId: l.body.deviceId as string };
  }

  async function openSession(token: string) {
    return (await h.post(token, '/cash-sessions', { branchId, openingFloat: '50.00' }).expect(201))
      .body.id as string;
  }

  async function product(price: string, stock: string | null) {
    const res = await h
      .post(owner, '/products', {
        name: `Article ${uniq()}`,
        unitId: unitPce,
        variants: [{ salePrice: price, costPrice: '1.00' }],
      })
      .expect(201);
    const v = res.body.variants[0].id as string;
    if (stock) {
      await h
        .post(owner, '/stock/movements', {
          branchId,
          variantId: v,
          type: 'initial',
          quantity: stock,
        })
        .expect(201);
    }
    return { productId: res.body.id as string, variantId: v };
  }

  const stockOf = async (variantId: string) =>
    (await h.get(owner, `/stock/balances?branchId=${branchId}&variantId=${variantId}`).expect(200))
      .body.items[0]?.quantity;

  const saleOp = (
    variantId: string,
    qty: string,
    amount: string,
    extra: Record<string, unknown> = {},
  ) => ({
    id: opId(),
    type: 'sale.create',
    schemaVersion: 1,
    createdAt: new Date(Date.now() - 3600_000).toISOString(),
    payload: {
      lines: [{ variantId, quantity: qty }],
      payments: [{ methodId: cashMethod, amount }],
    },
    ...extra,
  });

  const push = (token: string, operations: object[]) => h.post(token, '/sync/push', { operations });

  beforeAll(async () => {
    await h.start();
    acme = await h.provision('acme');
    globex = await h.provision('globex');
    owner = await h.activate(acme);
    gOwner = await h.activate(globex);
    branchId = (await h.get(owner, '/branches').expect(200)).body[0].id;
    unitPce = (await h.get(owner, '/units').expect(200)).body.find(
      (u: { code: string }) => u.code === 'pce',
    ).id;
    cashMethod = (
      (await h.get(owner, '/payment-methods').expect(200)).body as Array<{
        id: string;
        code: string;
      }>
    ).find((m) => m.code === 'cash')!.id;
  });

  afterAll(async () => {
    await h.stop();
  });

  describe('envoi (push)', () => {
    it('une vente hors ligne est enregistrée avec sa date réelle, le stock baisse, le résultat est mémorisé', async () => {
      const t = await device(acme, owner);
      await openSession(t.token);
      const p = await product('10.00', '5');
      const op = saleOp(p.variantId, '2', '20.00');
      const res = await push(t.token, [op]).expect(200);
      expect(res.body.results).toHaveLength(1);
      expect(res.body.results[0]).toMatchObject({ id: op.id, status: 'synced', total: '20.0000' });
      expect(res.body.results[0].number).toMatch(/^V-/);
      expect(await stockOf(p.variantId)).toBe('3.000');

      const sale = (await h.get(t.token, `/sales/${res.body.results[0].saleId}`).expect(200)).body;
      // La vente est datée de l'instant saisi sur l'appareil, pas de la réception.
      expect(new Date(sale.occurredAt).getTime()).toBe(new Date(op.createdAt).getTime());
      expect(new Date(sale.createdAt).getTime()).toBeGreaterThan(new Date(op.createdAt).getTime());

      const rows = await h.sql<{ status: string; attempts: number; result: { saleId: string } }>(
        `SELECT status, attempts, result FROM sync_operations WHERE idempotency_key = $1`,
        [op.id],
      );
      expect(rows).toHaveLength(1);
      expect(rows[0].status).toBe('synced');
      expect(rows[0].result.saleId).toBe(res.body.results[0].saleId);
    });

    it('requête répétée ou réponse perdue : aucun doublon (vente, paiement, stock)', async () => {
      const t = await device(acme, owner);
      await openSession(t.token);
      const p = await product('10.00', '5');
      const op = saleOp(p.variantId, '1', '10.00');
      const first = await push(t.token, [op]).expect(200);
      const again = await push(t.token, [op]).expect(200);
      expect(again.body.results[0]).toMatchObject({
        id: op.id,
        status: 'synced',
        replayed: true,
        saleId: first.body.results[0].saleId,
        number: first.body.results[0].number,
      });
      expect(await stockOf(p.variantId)).toBe('4.000');
      const n = await h.sql<{ n: number }>(
        `SELECT count(*)::int AS n FROM sales WHERE idempotency_key = $1`,
        [op.id],
      );
      expect(n[0].n).toBe(1);
    });

    it('deux envois simultanés de la même opération créent une seule vente', async () => {
      const t = await device(acme, owner);
      await openSession(t.token);
      const p = await product('10.00', '5');
      const op = saleOp(p.variantId, '1', '10.00');
      const [a, b] = await Promise.all([push(t.token, [op]), push(t.token, [op])]);
      expect(a.body.results[0].status).toBe('synced');
      expect(b.body.results[0].status).toBe('synced');
      expect(a.body.results[0].saleId).toBe(b.body.results[0].saleId);
      expect(await stockOf(p.variantId)).toBe('4.000');
    });

    it('succès partiel : chaque opération a son résultat ; un conflit de stock reste visible puis se rejoue', async () => {
      const t = await device(acme, owner);
      await openSession(t.token);
      const p = await product('10.00', '1');
      const ok = saleOp(p.variantId, '1', '10.00');
      const conflict = saleOp(p.variantId, '3', '30.00'); // stock épuisé par la première
      const invalid = {
        ...saleOp(p.variantId, '1', '10.00'),
        payload: { lines: [], payments: [] },
      };
      const res = await push(t.token, [ok, conflict, invalid]).expect(200);
      const by = Object.fromEntries(
        res.body.results.map((r: { id: string }) => [r.id, r]),
      ) as Record<string, { status: string; code?: string }>;
      expect(by[ok.id].status).toBe('synced');
      expect(by[conflict.id]).toMatchObject({ status: 'needs_review', code: 'insufficient_stock' });
      expect(by[invalid.id].status).toBe('failed');
      expect(await stockOf(p.variantId)).toBe('0.000');

      // Jamais supprimée : l'opération en conflit est conservée avec son motif.
      const kept = await h.sql<{ status: string; last_error: string }>(
        `SELECT status, last_error FROM sync_operations WHERE idempotency_key = $1`,
        [conflict.id],
      );
      expect(kept[0].status).toBe('needs_review');
      expect(kept[0].last_error).toContain('insufficient_stock');

      // Un responsable réapprovisionne, l'appareil rejoue la même opération.
      await h
        .post(owner, '/stock/movements', {
          branchId,
          variantId: p.variantId,
          type: 'receipt',
          quantity: '5',
        })
        .expect(201);
      const retry = await push(t.token, [conflict]).expect(200);
      expect(retry.body.results[0].status).toBe('synced');
      expect(await stockOf(p.variantId)).toBe('2.000');
      const after = await h.sql<{ status: string; attempts: number }>(
        `SELECT status, attempts FROM sync_operations WHERE idempotency_key = $1`,
        [conflict.id],
      );
      expect(after[0]).toMatchObject({ status: 'synced', attempts: 2 });
    });

    it('caisse fermée entre-temps : opération à examiner, rejouable une fois la caisse ouverte', async () => {
      const t = await device(acme, owner);
      const p = await product('10.00', '5');
      const op = saleOp(p.variantId, '1', '10.00');
      const res = await push(t.token, [op]).expect(200);
      expect(res.body.results[0]).toMatchObject({
        status: 'needs_review',
        code: 'no_open_session',
      });
      expect(await stockOf(p.variantId)).toBe('5.000');
      await openSession(t.token);
      const retry = await push(t.token, [op]).expect(200);
      expect(retry.body.results[0].status).toBe('synced');
    });

    it('opération trop ancienne : à examiner ; horloge en avance : bornée à maintenant', async () => {
      const t = await device(acme, owner);
      await openSession(t.token);
      const p = await product('10.00', '10');
      const old = saleOp(p.variantId, '1', '10.00', {
        createdAt: new Date(Date.now() - 40 * 24 * 3600_000).toISOString(),
      });
      const future = saleOp(p.variantId, '1', '10.00', {
        createdAt: new Date(Date.now() + 3 * 24 * 3600_000).toISOString(),
      });
      const res = await push(t.token, [old, future]).expect(200);
      expect(res.body.results[0]).toMatchObject({
        status: 'needs_review',
        code: 'operation_too_old',
      });
      expect(res.body.results[1].status).toBe('synced');
      const sale = (await h.get(t.token, `/sales/${res.body.results[1].saleId}`).expect(200)).body;
      expect(new Date(sale.occurredAt).getTime()).toBeLessThanOrEqual(Date.now());
    });

    it("l'identifiant d'une opération ne peut pas être repris par un autre appareil", async () => {
      const a = await device(acme, owner);
      const b = await device(acme, owner);
      await openSession(a.token);
      await openSession(b.token);
      const p = await product('10.00', '5');
      const op = saleOp(p.variantId, '1', '10.00');
      await push(a.token, [op]).expect(200);
      // Rejeu par l'autre appareil : refusé (la vente de A n'est pas la sienne).
      const stolen = await push(b.token, [{ ...op, createdAt: new Date().toISOString() }]).expect(
        200,
      );
      expect(stolen.body.results[0]).toMatchObject({
        status: 'failed',
        code: 'operation_owned_by_other_device',
      });
      const n = await h.sql<{ n: number }>(
        `SELECT count(*)::int AS n FROM sales WHERE idempotency_key = $1`,
        [op.id],
      );
      expect(n[0].n).toBe(1);
    });

    it('exige un appareil enregistré, la permission sales.create et un lot valide', async () => {
      const noDevice = await h.userWith(owner, acme, CASHIER);
      const p = await product('10.00', '5');
      await push(noDevice.token, [saleOp(p.variantId, '1', '10.00')]).expect(400);

      const viewer = await device(acme, owner, ['sales.view']);
      await push(viewer.token, [saleOp(p.variantId, '1', '10.00')]).expect(403);
      await h.get(viewer.token, '/sync/pull').expect(403);

      const t = await device(acme, owner);
      await push(t.token, []).expect(400);
      await push(
        t.token,
        Array.from({ length: 51 }, () => saleOp(p.variantId, '1', '1.00')),
      ).expect(400);
      await push(t.token, [{ ...saleOp(p.variantId, '1', '1.00'), type: 'sale.delete' }]).expect(
        400,
      );
    });

    it('isolation : le même identifiant d’opération chez deux entreprises est indépendant', async () => {
      const a = await device(acme, owner);
      const g = await device(globex, gOwner);
      await openSession(a.token);
      const op = saleOp('00000000-0000-4000-8000-000000000001', '1', '10.00');
      const ra = await push(a.token, [op]).expect(200);
      const rg = await push(g.token, [op]).expect(200);
      // Aucune des deux ne voit l'autre : articles inconnus → pas de fuite d'information.
      expect(ra.body.results[0].status).toBe('needs_review');
      expect(rg.body.results[0].status).toBe('needs_review');
      const rows = await h.sql<{ n: number }>(
        `SELECT count(DISTINCT tenant_id)::int AS n FROM sync_operations WHERE idempotency_key = $1`,
        [op.id],
      );
      expect(rows[0].n).toBe(2);
    });
  });

  describe('téléchargement (pull)', () => {
    it('catalogue sans prix d’achat, références, soldes de la succursale ; curseur incrémental', async () => {
      const t = await device(acme, owner);
      const p = await product('12.50', '7');
      const first = await h.get(t.token, `/sync/pull?branchId=${branchId}`).expect(200);
      const prod = first.body.products.find((x: { id: string }) => x.id === p.productId) as {
        variants: Array<Record<string, unknown>>;
      };
      expect(prod.variants[0].salePrice).toBe('12.5000');
      expect(prod.variants[0]).not.toHaveProperty('costPrice');
      expect(JSON.stringify(first.body)).not.toContain('"costPrice"');
      expect(first.body.balances).toEqual(
        expect.arrayContaining([{ variantId: p.variantId, quantity: '7.000' }]),
      );
      expect(first.body.paymentMethods.map((m: { code: string }) => m.code)).toContain('cash');
      expect(first.body.hasMore).toBe(false);
      expect(first.body.business.currency).toMatch(/^[A-Z]{3}$/);
      expect(first.body.branch).toMatchObject({ id: branchId });

      // Rien de neuf ensuite (hors produit en bordure de curseur).
      const cursor = first.body.cursor as string;
      const quiet = await h
        .get(t.token, `/sync/pull?cursor=${encodeURIComponent(cursor)}`)
        .expect(200);
      expect(quiet.body.products.length).toBeLessThanOrEqual(1);

      // Changement de prix d'un article : le produit réapparaît après le curseur.
      const variant = (await h.get(owner, `/products/${p.productId}`).expect(200)).body.variants[0];
      await h
        .patch(owner, `/variants/${variant.id}`, { version: variant.version, salePrice: '15.00' })
        .expect(200);
      const next = await h
        .get(t.token, `/sync/pull?cursor=${encodeURIComponent(cursor)}`)
        .expect(200);
      const changed = next.body.products.find((x: { id: string }) => x.id === p.productId);
      expect(changed.variants[0].salePrice).toBe('15.0000');
      expect(new Date(next.body.cursor).getTime()).toBeGreaterThanOrEqual(
        new Date(cursor).getTime(),
      );
    });

    it('pagination par curseur : hasMore puis fin', async () => {
      const t = await device(acme, owner);
      await product('1.00', null);
      await product('2.00', null);
      await product('3.00', null);
      const page1 = await h.get(t.token, '/sync/pull?limit=2').expect(200);
      expect(page1.body.products).toHaveLength(2);
      expect(page1.body.hasMore).toBe(true);
      const page2 = await h
        .get(t.token, `/sync/pull?limit=500&cursor=${encodeURIComponent(page1.body.cursor)}`)
        .expect(200);
      expect(page2.body.hasMore).toBe(false);
      expect(page2.body.products.length).toBeGreaterThanOrEqual(1);
    });

    it("isolation : un appareil d'une autre entreprise ne reçoit rien de ce catalogue", async () => {
      const g = await device(globex, gOwner);
      const p = await product('99.00', '3');
      const res = await h.get(g.token, '/sync/pull?limit=500').expect(200);
      expect(JSON.stringify(res.body)).not.toContain(p.productId);
      expect(res.body.balances).toBeNull(); // propriétaire sans succursale fixe : pas de soldes sans branchId
    });
  });
});
