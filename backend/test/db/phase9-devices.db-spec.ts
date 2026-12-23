import { randomUUID } from 'node:crypto';
import { ApiHarness, NEW_PASSWORD, Tenant } from './api-harness';

type Result = { id: string; status: string; code?: string; replayed?: boolean };

describe('Phase 9 — plusieurs appareils, coupures prolongées, appareil révoqué', () => {
  const h = new ApiHarness();
  let shop: Tenant;
  let owner: string;
  let branchId: string;
  let unitId: string;
  let cash: string;

  const PERMS = ['sales.create', 'sales.view', 'cash.manage', 'products.view'];

  async function device(perms = PERMS) {
    const u = await h.userWith(owner, shop, perms);
    return { ...u, ...(await connect(u.email)) };
  }
  async function connect(email: string, id?: string) {
    const l = await h.login({ slug: shop.slug, email }, NEW_PASSWORD, {
      ...(id ? { id } : {}),
      name: 'Caisse',
      platform: 'android',
    });
    return { login: l.status, token: l.body.accessToken as string, deviceId: l.body.deviceId };
  }
  async function product(stock: number) {
    const p = await h
      .post(owner, '/products', { name: 'Article', unitId, variants: [{ salePrice: '10.00' }] })
      .expect(201);
    const variantId = p.body.variants[0].id as string;
    await supply(variantId, stock, 'initial');
    return variantId;
  }
  const supply = (variantId: string, quantity: number, type = 'receipt') =>
    h
      .post(owner, '/stock/movements', { branchId, variantId, type, quantity: String(quantity) })
      .expect(201);
  const op = (variantId: string, hoursAgo: number) => ({
    id: randomUUID(),
    type: 'sale.create',
    schemaVersion: 1,
    createdAt: new Date(Date.now() - hoursAgo * 3600_000).toISOString(),
    payload: {
      lines: [{ variantId, quantity: '1' }],
      payments: [{ methodId: cash, amount: '10.00' }],
    },
  });
  const push = async (token: string, operations: object[]) =>
    (await h.post(token, '/sync/push', { operations }).expect(200)).body.results as Result[];
  const stockOf = async (variantId: string) =>
    Number(
      (await h.get(owner, `/stock/balances?branchId=${branchId}&variantId=${variantId}`)).body
        .items[0].quantity,
    );

  beforeAll(async () => {
    await h.start();
    shop = await h.provision('appareils');
    owner = await h.activate(shop);
    branchId = (await h.get(owner, '/branches').expect(200)).body[0].id;
    unitId = (await h.get(owner, '/units').expect(200)).body.find(
      (u: { code: string }) => u.code === 'pce',
    ).id;
    cash = (await h.get(owner, '/payment-methods').expect(200)).body.find(
      (m: { kind: string }) => m.kind === 'cash',
    ).id;
  });
  afterAll(async () => h.stop());

  it('6 caisses coupées 3 jours vendent le même article : stock exact, aucune vente perdue', async () => {
    const variantId = await product(100);
    const tills = await Promise.all(
      Array.from({ length: 6 }, async () => {
        const d = await device();
        await h.post(d.token, '/cash-sessions', { branchId, openingFloat: '0' }).expect(201);
        return { ...d, ops: Array.from({ length: 30 }, (_, i) => op(variantId, 72 - i)) };
      }),
    );
    // Retour du réseau en même temps, chaque lot envoyé deux fois (première réponse perdue).
    const all = await Promise.all(
      tills.map(async (t) => {
        await Promise.all([push(t.token, t.ops), push(t.token, t.ops)]);
        return push(t.token, t.ops);
      }),
    );
    const results = all.flat();
    const count = (s: string) => results.filter((r) => r.status === s).length;
    expect([count('synced'), count('needs_review')]).toEqual([100, 80]);
    expect(
      results.filter((r) => r.status !== 'synced').every((r) => r.code === 'insufficient_stock'),
    ).toBe(true);
    expect(await stockOf(variantId)).toBe(0);

    // Réapprovisionnement : les 80 ventes en attente passent, à leur date réelle.
    await supply(variantId, 80);
    const again = (await Promise.all(tills.map((t) => push(t.token, t.ops)))).flat();
    expect(again.every((r) => r.status === 'synced')).toBe(true);
    expect(await stockOf(variantId)).toBe(0);
    const [row] = await h.sql<{ n: number; numbers: number; days: number }>(
      `SELECT count(*)::int AS n, count(DISTINCT s.number)::int AS numbers,
              extract(day FROM now() - min(s.occurred_at))::int AS days
       FROM sales s WHERE s.id IN (SELECT sale_id FROM sale_lines WHERE variant_id = $1)`,
      [variantId],
    );
    expect(row).toEqual({ n: 180, numbers: 180, days: 3 });
  });

  it('un lot de 50 ventes à 40 lignes passe en une requête', async () => {
    const variantId = await product(10_000);
    const d = await device();
    await h.post(d.token, '/cash-sessions', { branchId, openingFloat: '0' }).expect(201);
    const ops = Array.from({ length: 50 }, () => {
      const o = op(variantId, 1);
      o.payload.lines = Array.from({ length: 40 }, () => ({ variantId, quantity: '1' }));
      o.payload.payments = [{ methodId: cash, amount: '400.00' }];
      return o;
    });
    expect(JSON.stringify(ops).length).toBeGreaterThan(100_000);
    let left = ops;
    // Le serveur rend ce qu'il n'a pas eu le temps de traiter ; l'appareil le renvoie.
    for (let i = 0; i < 10 && left.length > 0; i++) {
      const res = await push(d.token, left);
      const waiting = new Set(res.filter((r) => r.status === 'retry').map((r) => r.id));
      expect(res.every((r) => r.status === 'synced' || r.code === 'time_budget')).toBe(true);
      left = left.filter((o) => waiting.has(o.id));
    }
    expect(left).toEqual([]);
    expect(await stockOf(variantId)).toBe(8_000);
  });

  it('appareil révoqué puis réactivé : ses ventes finissent par arriver', async () => {
    const variantId = await product(10);
    const d = await device();
    await h.post(d.token, '/cash-sessions', { branchId, openingFloat: '0' }).expect(201);
    const ops = [op(variantId, 2)];
    await h.post(owner, `/devices/${d.deviceId}/revoke`).expect(204);
    await h.post(d.token, '/sync/push', { operations: ops }).expect(401);
    expect((await connect(d.email, d.deviceId)).login).toBe(403);

    await h.post(d.token, `/devices/${d.deviceId}/reactivate`).expect(401);
    await h.post(owner, `/devices/${d.deviceId}/reactivate`).expect(204);
    const back = await connect(d.email, d.deviceId);
    expect(back.deviceId).toBe(d.deviceId);
    expect((await push(back.token, ops))[0].status).toBe('synced');
  });

  it('employé suspendu : un responsable envoie ses ventes à sa place, avec trace de l’auteur', async () => {
    const variantId = await product(10);
    const gone = await device();
    const pending = [op(variantId, 5), op(variantId, 4)];
    await h.patch(owner, `/users/${gone.id}`, { status: 'suspended' }).expect(200);
    await h.post(gone.token, '/sync/push', { operations: pending }).expect(401);
    const taken = pending.map((o) => ({ ...o, originalUserId: gone.id }));

    const colleague = await device();
    await h.post(colleague.token, '/cash-sessions', { branchId, openingFloat: '0' }).expect(201);
    const denied = await push(colleague.token, taken);
    expect(denied.map((r) => r.code)).toEqual(['permission_denied', 'permission_denied']);

    const boss = await device([...PERMS, 'sales.cancel']);
    await h.post(boss.token, '/cash-sessions', { branchId, openingFloat: '0' }).expect(201);
    const forged = [{ ...op(variantId, 1), originalUserId: randomUUID() }];
    expect((await push(boss.token, forged))[0].code).toBe('unknown_author');
    expect((await push(boss.token, taken)).map((r) => r.status)).toEqual(['synced', 'synced']);
    expect((await push(boss.token, taken)).every((r) => r.replayed)).toBe(true);
    expect(await stockOf(variantId)).toBe(8);
    const rows = await h.sql(
      `SELECT DISTINCT o.original_user_id, s.cashier_user_id FROM sync_operations o
       JOIN sales s ON s.tenant_id = o.tenant_id AND s.idempotency_key = o.idempotency_key
       WHERE o.idempotency_key = ANY($1)`,
      [pending.map((o) => o.id)],
    );
    expect(rows).toEqual([{ original_user_id: gone.id, cashier_user_id: boss.id }]);
  });
});
