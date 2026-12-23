import jwt from 'jsonwebtoken';
import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { ApiHarness, bearer, Tenant } from './api-harness';

const JWT_SECRET = 'integration-test-secret-at-least-32-chars!!';
const MARK = 'CONFIDENTIEL-ACME';

interface Route {
  method: 'get' | 'post' | 'put' | 'patch' | 'delete';
  path: string;
}

/** Routes sans jeton de commerce : liste fermée. Toute nouvelle route publique doit être ajoutée ici. */
const PUBLIC = [
  'get /health',
  'get /health/ready',
  'post /auth/login',
  'post /auth/refresh',
  'post /admin/auth/login',
];
/** Routes ouvertes à tout employé connecté, sans permission particulière : liste fermée. */
const NO_PERMISSION_NEEDED = [
  'get /auth/me',
  'post /auth/logout',
  'post /auth/change-password',
  'get /license/status',
  'get /branches',
  'get /business', // nom, devise et mentions du reçu : nécessaires à toute caisse
];

/** Huit routes à la fois : même couverture, durée divisée. */
async function inParallel(list: Route[], work: (r: Route) => Promise<void>): Promise<void> {
  const queue = [...list];
  await Promise.all(
    Array.from({ length: 8 }, async () => {
      for (let r = queue.shift(); r; r = queue.shift()) await work(r);
    }),
  );
}

describe('Phase 9 — sécurité de toutes les routes (PostgreSQL réel)', () => {
  const h = new ApiHarness();
  let routes: Route[];
  let acme: Tenant;
  let globex: Tenant;
  let owner: string;
  let gOwner: string;
  const ids: string[] = [];

  const key = (r: Route) => `${r.method} ${r.path}`;
  const call = (r: Route, url: string, token?: string) => {
    const q = request(h.http)[r.method](`/api/v1${url}`);
    return token ? q.set(bearer(token)) : q;
  };
  const fill = (path: string, id: string) => path.replace(/:[A-Za-z]+/g, id);

  beforeAll(async () => {
    await h.start();
    const stack = (
      h.app.getHttpAdapter().getInstance() as {
        router: { stack: Array<{ route?: { path: string; methods: Record<string, boolean> } }> };
      }
    ).router.stack;
    routes = stack
      .filter((l) => l.route && l.route.path.startsWith('/api/v1/'))
      .flatMap((l) =>
        Object.keys(l.route!.methods).map((m) => ({
          method: m as Route['method'],
          path: l.route!.path.replace('/api/v1', ''),
        })),
      )
      .filter((r) => !r.path.startsWith('/docs'));

    const all = ['boutique', 'supermarket', 'restaurant', 'pharmacy', 'hardware', 'wholesale'];
    acme = await h.provision('acme', all as never);
    globex = await h.provision('globex', all as never);
    owner = await h.activate(acme);
    gOwner = await h.activate(globex);

    // Un exemplaire de chaque type de donnée chez Acme, marqué.
    const branch = (await h.get(owner, '/branches').expect(200)).body[0].id as string;
    const unit = (await h.get(owner, '/units').expect(200)).body[0].id as string;
    const cash = (await h.get(owner, '/payment-methods').expect(200)).body.find(
      (m: { kind: string }) => m.kind === 'cash',
    ).id as string;
    const make = async (path: string, body: object) => {
      const res = await h.post(owner, path, body).expect(201);
      ids.push(res.body.id as string);
      return res.body;
    };
    const cat = await make('/categories', { name: MARK });
    const product = await make('/products', {
      name: MARK,
      unitId: unit,
      categoryId: cat.id,
      variants: [{ salePrice: '10.00', costPrice: '4.00' }],
    });
    const variant = product.variants[0].id as string;
    await make('/stock/movements', {
      branchId: branch,
      variantId: variant,
      type: 'initial',
      quantity: '10',
    });
    await make('/customers', { name: MARK });
    await make('/suppliers', { name: MARK });
    const session = await make('/cash-sessions', { branchId: branch, openingFloat: '5' });
    const sale = await request(h.http)
      .post('/api/v1/sales')
      .set(bearer(owner))
      .set('Idempotency-Key', randomUUID())
      .send({
        lines: [{ variantId: variant, quantity: '1' }],
        payments: [{ methodId: cash, amount: '10.00' }],
      })
      .expect(201);
    const staff = await h.userWith(owner, acme, ['sales.view']);
    const rows = await h.sql<{ id: string }>(
      `SELECT id FROM roles WHERE tenant_id = $1 UNION ALL SELECT id FROM financial_accounts WHERE tenant_id = $1`,
      [acme.tenantId],
    );
    ids.push(branch, unit, cash, variant, session.id, sale.body.id, staff.id);
    ids.push(...rows.map((r) => r.id));
  });

  afterAll(async () => h.stop());

  it('inventaire : toutes les routes sont vues par ce test', () => {
    expect(routes.length).toBeGreaterThan(150);
  });

  it('sans jeton : 401 partout, hors liste publique', async () => {
    const open: string[] = [];
    for (const r of routes) {
      if (PUBLIC.includes(key(r))) continue;
      const res = await call(r, fill(r.path, randomUUID())).send({});
      if (res.status !== 401) open.push(`${key(r)} → ${res.status}`);
    }
    expect(open).toEqual([]);
  });

  it('employé sans aucune permission : 403 partout, hors liste ouverte', async () => {
    const nobody = await h.userWith(owner, acme, []);
    const open: string[] = [];
    for (const r of routes) {
      if (PUBLIC.includes(key(r)) || NO_PERMISSION_NEEDED.includes(key(r))) continue;
      const res = await call(r, fill(r.path, randomUUID()), nobody.token).send({});
      const expected = r.path.startsWith('/admin/') ? 401 : 403;
      if (res.status !== expected) open.push(`${key(r)} → ${res.status}`);
    }
    expect(open).toEqual([]);
  });

  it('jetons falsifiés, expirés ou d’une autre audience : refusés', async () => {
    const good = jwt.decode(owner) as Record<string, unknown>;
    const { sub, tid, mid, sid } = good;
    const claims = { sub, tid, mid, sid } as object;
    const base = { issuer: 'toppos-api', audience: 'toppos-clients', expiresIn: 600 } as const;
    const unsigned = [{ alg: 'none', typ: 'JWT' }, good]
      .map((p) => Buffer.from(JSON.stringify(p)).toString('base64url'))
      .join('.');
    const forged: Record<string, string> = {
      'autre secret': jwt.sign(claims, 'x'.repeat(48), base),
      'algorithme none': `${unsigned}.`,
      'autre algorithme': jwt.sign(claims, JWT_SECRET, { ...base, algorithm: 'HS512' }),
      expiré: jwt.sign(claims, JWT_SECRET, { ...base, expiresIn: -10 }),
      'audience éditeur': jwt.sign(claims, JWT_SECRET, { ...base, audience: 'toppos-platform' }),
      'autre émetteur': jwt.sign(claims, JWT_SECRET, { ...base, issuer: 'ailleurs' }),
      'autre entreprise': jwt.sign({ ...claims, tid: globex.tenantId }, JWT_SECRET, base),
    };
    await h.get(jwt.sign(claims, JWT_SECRET, base), '/auth/me').expect(200); // témoin
    for (const [label, token] of Object.entries(forged)) {
      const res = await h.get(token, '/auth/me');
      expect([label, res.status]).toEqual([label, 401]);
    }
  });

  it('une autre entreprise, propriétaire compris, ne lit ni ne modifie rien', async () => {
    const tables = (
      await h.sql<{ t: string }>(
        `SELECT table_name AS t FROM information_schema.columns
         WHERE table_schema = 'public' AND column_name = 'tenant_id' ORDER BY 1`,
      )
    ).map((r) => r.t);
    // Dernière activité et suivi technique mis à jour par les seules requêtes d'Acme : non concernés ici.
    const snapshot = async () => {
      const out: Record<string, string> = {};
      for (const t of tables) {
        const [row] = await h.sql<{ s: string }>(
          `SELECT count(*) || ':' || coalesce(md5(string_agg(x::text, '|' ORDER BY x::text)), '') AS s
           FROM ${t} x WHERE x.tenant_id = $1`,
          [acme.tenantId],
        );
        out[t] = row.s;
      }
      return out;
    };
    const before = await snapshot();
    const leaks: string[] = [];
    const bodies = [{}, { name: 'pirate', isActive: false, version: 1, status: 'suspended' }];
    await inParallel(routes, async (r) => {
      if (r.path.startsWith('/admin/') || r.path.startsWith('/auth/')) return;
      const targets = r.path.includes(':') ? ids : [''];
      for (const id of targets) {
        for (const body of r.method === 'get' ? [undefined] : bodies) {
          const url = fill(r.path, id) + (r.method === 'get' ? `?branchId=${ids.at(-1)}` : '');
          const urls = r.method === 'get' ? [url, fill(r.path, id)] : [url];
          for (const u of urls) {
            const res = await call(r, u, gOwner).send(body);
            const text = JSON.stringify(res.body);
            if (text.includes(MARK) || text.includes(acme.tenantId)) leaks.push(`${key(r)} fuite`);
            if (r.path.includes(':') && res.status < 300 && r.method !== 'get') {
              leaks.push(`${key(r)} accepté (${res.status})`);
            }
            if (res.status >= 500) leaks.push(`${key(r)} → ${res.status}`);
          }
        }
      }
    });
    expect([...new Set(leaks)]).toEqual([]);
    expect(await snapshot()).toEqual(before);
  });

  it('entrées hostiles : jamais d’erreur 5xx ni de détail interne', async () => {
    const nasty: unknown[] = [
      "' OR 1=1; DROP TABLE sales; --",
      'a\u0000b',
      '\ud800',
      '9'.repeat(400),
      '1e309',
      -1,
      1e308,
      [],
      [null],
      { $ne: null },
      { constructor: { prototype: { x: 1 } } },
      true,
      null,
    ];
    const fields = [
      ...['name', 'code', 'email', 'fullName', 'quantity', 'amount', 'note', 'reason', 'version'],
      ...['lines', 'payments', 'items', 'permissions', 'branchId', 'variantId', 'unitId', 'date'],
      ...[
        'type',
        'operations',
        'variants',
        'tenant',
        'password',
        'refreshToken',
        'rate',
        'currency',
      ],
    ];
    const queries = [
      'search',
      'q',
      'from',
      'to',
      'page',
      'pageSize',
      'cursor',
      'limit',
      'branchId',
    ];
    const bad: string[] = [];
    await inParallel(routes, async (r) => {
      if (key(r) === 'post /auth/logout') return; // fermerait la session du test
      for (const value of nasty) {
        const text = typeof value === 'string' ? value : JSON.stringify(value);
        const safe = value !== '\ud800' ? encodeURIComponent(text) : '%ED%A0%80';
        const url =
          r.method === 'get'
            ? `${fill(r.path, r.path.includes(':code') ? safe : ids[0])}?${queries.map((k) => `${k}=${safe}`).join('&')}`
            : fill(r.path, ids[0]);
        const req = call(r, url, owner);
        if (r.method !== 'get') req.set('Idempotency-Key', randomUUID());
        const res = await (r.method === 'get'
          ? req
          : req.send(Object.fromEntries(fields.map((f) => [f, value]))));
        const body = JSON.stringify(res.body);
        if (res.status >= 500 && key(r) !== 'get /health/ready')
          bad.push(`${key(r)} ${text.slice(0, 20)} → ${res.status}`);
        if (/prisma|SELECT |node_modules|at [A-Z]\w+\./.test(body))
          bad.push(`${key(r)} détail interne`);
      }
      // Champ texte isolé : la validation des autres champs ne masque pas l'octet nul.
      if (r.method === 'get') {
        for (const k of queries) {
          const res = await call(r, `${fill(r.path, ids[0])}?${k}=a%00b`, owner);
          if (res.status >= 500 && key(r) !== 'get /health/ready')
            bad.push(`${key(r)} ${k}=NUL → ${res.status}`);
        }
      }
    });
    for (const [path, body] of [
      ['/categories', { name: 'a\u0000b' }],
      ['/customers', { name: 'a\u0000b' }],
      ['/suppliers', { name: 'a\u0000b' }],
      ['/roles', { name: 'a\u0000b', permissions: [] }],
      ['/branches', { code: 'X1', name: 'a\u0000b' }],
    ] as const) {
      const res = await h.post(owner, path, body);
      if (res.status >= 500 || res.status < 400) bad.push(`post ${path} octet nul → ${res.status}`);
    }
    expect([...new Set(bad)]).toEqual([]);
  });

  it('corps trop volumineux ou illisible : refus propre', async () => {
    const big = await h.post(owner, '/categories', { name: 'x'.repeat(1_200_000) });
    expect(big.status).toBe(413);
    const broken = await request(h.http)
      .post('/api/v1/categories')
      .set(bearer(owner))
      .set('Content-Type', 'application/json')
      .send('{"name":');
    expect(broken.status).toBe(400);
  });
});
