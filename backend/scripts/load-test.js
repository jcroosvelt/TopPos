/**
 * Test de charge de bout en bout : base jetable, vraies migrations, vraie commande de création
 * d'entreprise, API compilée lancée en plusieurs processus (comme des instances serverless).
 *
 *   npm run build
 *   TEST_DATABASE_ADMIN_URL=postgresql://<superuser>@localhost:5432/postgres npm run test:load -- \
 *     [--tenants 4] [--tills 10] [--seconds 25] [--instances 3] [--pool 3]
 *
 * Échoue (code 1) si une requête renvoie 5xx, si le stock, la caisse ou la numérotation divergent
 * d'une seule unité, ou si un 95e centile dépasse son seuil.
 */
const { execFileSync, spawn } = require('node:child_process');
const { randomBytes, randomUUID } = require('node:crypto');
const path = require('node:path');
const { Client } = require('pg');

const root = path.join(__dirname, '..');
const arg = (name, fallback) => {
  const i = process.argv.indexOf(`--${name}`);
  return i > 0 ? Number(process.argv[i + 1]) : fallback;
};
const TENANTS = arg('tenants', 4);
const TILLS = arg('tills', 10);
const SECONDS = arg('seconds', 25);
const INSTANCES = arg('instances', 3);
const POOL = arg('pool', 3);
const BASE_PORT = arg('port', 4310);
const PRODUCTS = 8;
const STOCK = 1_000_000;
const PASSWORD = 'Charge-mot-de-passe-42!';
/** 95e centile maximal par type d'appel (ms), base locale. `push` : budget de temps du serveur. */
const P95 = { sale: 1500, push: 10_000, pull: 1500, report: 3000 };

const admin = process.env.TEST_DATABASE_ADMIN_URL;
if (!admin) throw new Error('TEST_DATABASE_ADMIN_URL est requise (jamais une base de production).');
const database = `toppos_load_${randomBytes(4).toString('hex')}`;
const ownerUrl = Object.assign(new URL(admin), { pathname: `/${database}` }).toString();
const appPassword = randomBytes(16).toString('hex');
const appUrl = Object.assign(new URL(ownerUrl), {
  username: 'toppos_app',
  password: appPassword,
}).toString();
const env = {
  ...process.env,
  NODE_ENV: 'production',
  DATABASE_URL: appUrl,
  JWT_SECRET: randomBytes(48).toString('base64'),
  DB_POOL_MAX: String(POOL),
  LOG_LEVEL: 'error',
  // Les caisses simulées enchaînent sans pause : on mesure le serveur, pas la limite de débit.
  THROTTLE_LIMIT: '1000000',
  TRUST_PROXY_HOPS: '1',
};

async function sql(url, text, values) {
  const client = new Client({ connectionString: url });
  await client.connect();
  try {
    return (await client.query(text, values)).rows;
  } finally {
    await client.end();
  }
}

const stats = {};
const errors = {};
let turn = 0;
let addresses = 1;
/** Appel HTTP réparti sur les instances ; `kind` = mesuré. Chaque caisse a sa propre adresse IP. */
async function call(till, method, url, body, kind, headers = {}) {
  const port = BASE_PORT + (turn++ % INSTANCES);
  const t0 = performance.now();
  const res = await fetch(`http://127.0.0.1:${port}/api/v1${url}`, {
    method,
    headers: {
      ...(body ? { 'Content-Type': 'application/json' } : {}),
      ...(till.token ? { Authorization: `Bearer ${till.token}` } : {}),
      'X-Forwarded-For': till.ip,
      ...headers,
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  const json = text ? JSON.parse(text) : null;
  if (kind) (stats[kind] ??= []).push(performance.now() - t0);
  if (!res.ok) {
    const k = `${kind ?? url} ${res.status} ${json?.error?.code}`;
    errors[k] = (errors[k] ?? 0) + 1;
    if (!kind) throw new Error(`${method} ${url} → ${res.status} ${text}`);
    return null;
  }
  return json;
}

async function signIn(slug, email, temporary) {
  const till = { sales: 0, total: 0, ip: `10.0.${addresses >> 8}.${addresses++ & 255}` };
  const login = (password) =>
    call(till, 'POST', '/auth/login', {
      tenant: slug,
      email,
      password,
      device: { name: 'Caisse', platform: 'web' },
    });
  till.token = (await login(temporary)).accessToken;
  await call(till, 'POST', '/auth/change-password', {
    currentPassword: temporary,
    newPassword: PASSWORD,
  });
  till.token = undefined;
  till.token = (await login(PASSWORD)).accessToken;
  return till;
}

async function setup(n) {
  const slug = `charge-${n}`;
  const out = execFileSync(
    process.execPath,
    [
      'dist/src/cli/provision-tenant.js',
      ...['--slug', slug, '--name', `Charge ${n}`, '--currency', 'HTG'],
      ...['--owner-email', `patron@${slug}.test`, '--owner-name', 'Patron'],
    ],
    { cwd: root, env, encoding: 'utf8' },
  );
  const owner = await signIn(slug, `patron@${slug}.test`, /: (\S+)\s*$/.exec(out.trim())[1]);
  const branch = (await call(owner, 'GET', '/branches'))[0].id;
  const unitId = (await call(owner, 'GET', '/units')).find((u) => u.code === 'pce').id;
  const cash = (await call(owner, 'GET', '/payment-methods')).find((m) => m.kind === 'cash').id;
  const roles = await call(owner, 'GET', '/roles');
  const roleId = (roles.items ?? roles).find((r) => r.code === 'cashier').id;
  const variants = [];
  for (let i = 0; i < PRODUCTS; i++) {
    const p = await call(owner, 'POST', '/products', {
      name: `Article ${i}`,
      unitId,
      variants: [{ salePrice: '10.00', costPrice: '4.00' }],
    });
    variants.push(p.variants[0].id);
    await call(owner, 'POST', '/stock/movements', {
      branchId: branch,
      variantId: p.variants[0].id,
      type: 'initial',
      quantity: String(STOCK),
    });
  }
  const tills = await Promise.all(
    Array.from({ length: TILLS }, async (_, i) => {
      const email = `caisse${i}@${slug}.test`;
      const u = await call(owner, 'POST', '/users', {
        email,
        fullName: `Caisse ${i}`,
        roleId,
        branchId: branch,
      });
      const till = await signIn(slug, email, u.temporaryPassword);
      await call(till, 'POST', '/cash-sessions', { branchId: branch, openingFloat: '0' });
      return till;
    }),
  );
  return { slug, owner, tills, variants, cash, branch };
}

const pick = (list) => list[Math.floor(Math.random() * list.length)];

function sale(tenant) {
  const lines = Array.from({ length: 1 + Math.floor(Math.random() * 4) }, () => ({
    variantId: pick(tenant.variants),
    quantity: String(1 + Math.floor(Math.random() * 3)),
  }));
  const total = lines.reduce((a, l) => a + Number(l.quantity) * 10, 0);
  return {
    total,
    body: { lines, payments: [{ methodId: tenant.cash, amount: total.toFixed(2) }] },
  };
}

/** Une caisse active : ventes à la chaîne, lots hors ligne (dont un envoyé deux fois), catalogue. */
async function runTill(tenant, till, end) {
  for (let i = 0; performance.now() < end; i++) {
    if (i % 10 === 9) {
      const batch = Array.from({ length: 10 }, () => sale(tenant));
      const operations = batch.map((s) => ({
        id: randomUUID(),
        type: 'sale.create',
        schemaVersion: 1,
        createdAt: new Date().toISOString(),
        payload: s.body,
      }));
      const send = () => call(till, 'POST', '/sync/push', { operations }, 'push');
      const answers = i % 20 === 19 ? await Promise.all([send(), send()]) : [await send()];
      const accepted = new Set();
      for (const a of answers) {
        for (const r of a?.results ?? []) {
          if (r.status === 'synced') accepted.add(r.id);
          else errors[`op ${r.status} ${r.code}`] = (errors[`op ${r.status} ${r.code}`] ?? 0) + 1;
        }
      }
      operations.forEach((o, k) => {
        if (accepted.has(o.id)) {
          till.sales++;
          till.total += batch[k].total;
        }
      });
      await call(till, 'GET', '/sync/pull?limit=200', undefined, 'pull');
    } else {
      const s = sale(tenant);
      const done = await call(till, 'POST', '/sales', s.body, 'sale', {
        'Idempotency-Key': randomUUID(),
      });
      if (done) {
        till.sales++;
        till.total += s.total;
      }
    }
  }
}

async function runOwner(tenant, end) {
  while (performance.now() < end) {
    await call(tenant.owner, 'GET', '/reports/dashboard', undefined, 'report');
    await new Promise((r) => setTimeout(r, 1000));
  }
}

const quantile = (values, q) => {
  const s = [...values].sort((a, b) => a - b);
  return Math.round(s[Math.min(s.length - 1, Math.floor(s.length * q))]);
};

async function main() {
  const failures = [];
  const servers = [];
  const exists = await sql(admin, `SELECT 1 FROM pg_roles WHERE rolname = 'toppos_app'`);
  await sql(
    admin,
    `${exists.length ? 'ALTER' : 'CREATE'} ROLE toppos_app LOGIN NOBYPASSRLS PASSWORD '${appPassword}'`,
  );
  await sql(admin, `CREATE DATABASE ${database}`);
  try {
    execFileSync('npx', ['prisma', 'migrate', 'deploy'], {
      cwd: root,
      env: { ...process.env, DIRECT_URL: ownerUrl },
      stdio: 'pipe',
    });
    for (let i = 0; i < INSTANCES; i++) {
      servers.push(
        spawn(process.execPath, ['dist/src/main.js'], {
          cwd: root,
          env: { ...env, PORT: String(BASE_PORT + i) },
          stdio: ['ignore', 'inherit', 'inherit'],
        }),
      );
    }
    for (let i = 0; i < INSTANCES; i++) {
      for (let k = 0; ; k++) {
        const ok = await fetch(`http://127.0.0.1:${BASE_PORT + i}/api/v1/health`).catch(() => 0);
        if (ok) break;
        if (k > 60) throw new Error('API non démarrée');
        await new Promise((r) => setTimeout(r, 250));
      }
    }
    const tenants = [];
    for (let n = 0; n < TENANTS; n++) tenants.push(await setup(n));
    console.log(`Préparation terminée : ${TENANTS} entreprises × ${TILLS} caisses.`);

    const start = performance.now();
    const end = start + SECONDS * 1000;
    await Promise.all(
      tenants.flatMap((t) => [...t.tills.map((till) => runTill(t, till, end)), runOwner(t, end)]),
    );
    const elapsed = (performance.now() - start) / 1000;

    // ── Exactitude : la base doit raconter exactement ce que les caisses ont reçu ──
    let sales = 0;
    for (const t of tenants) {
      const expected = t.tills.reduce((a, x) => ({ n: a.n + x.sales, v: a.v + x.total }), {
        n: 0,
        v: 0,
      });
      sales += expected.n;
      const [got] = await sql(
        ownerUrl,
        `WITH s AS (SELECT s.* FROM sales s JOIN tenants t ON t.id = s.tenant_id WHERE t.slug = $1)
         SELECT (SELECT count(*) FROM s)::int AS n,
                (SELECT coalesce(sum(total), 0) FROM s)::float AS v,
                (SELECT count(DISTINCT number) FROM s)::int AS numbers,
                (SELECT max(substring(number from '[0-9]+$')::int) FROM s) AS last,
                (SELECT coalesce(sum(m.amount), 0) FROM cash_movements m WHERE m.sale_id IN (SELECT id FROM s))::float AS cash,
                (SELECT coalesce(sum(l.quantity), 0) FROM sale_lines l WHERE l.sale_id IN (SELECT id FROM s))::float AS sold,
                (SELECT sum($2 - i.quantity) FROM inventories i JOIN tenants t ON t.id = i.tenant_id WHERE t.slug = $1)::float AS out`,
        [t.slug, STOCK],
      );
      const check = (label, a, b) => {
        if (a !== b) failures.push(`${t.slug} : ${label} — attendu ${a}, trouvé ${b}`);
      };
      check('ventes', expected.n, got.n);
      check('chiffre d’affaires', expected.v, got.v);
      check('numéros uniques', got.n, got.numbers);
      check('numérotation sans trou', got.n, got.last);
      check('espèces en caisse', got.v, got.cash);
      check('stock sorti', got.sold, got.out);
    }
    console.log(`${sales} ventes en ${elapsed.toFixed(1)} s (${(sales / elapsed).toFixed(0)}/s).`);
    for (const [kind, values] of Object.entries(stats)) {
      const p95 = quantile(values, 0.95);
      console.log(
        `${kind.padEnd(7)} n=${String(values.length).padStart(5)}  médiane ${quantile(values, 0.5)} ms  p95 ${p95} ms  max ${quantile(values, 1)} ms`,
      );
      if (p95 > P95[kind]) failures.push(`${kind} : p95 ${p95} ms > ${P95[kind]} ms`);
    }
    for (const [k, n] of Object.entries(errors)) failures.push(`${n} × ${k}`);
  } finally {
    for (const s of servers) s.kill();
    await sql(admin, `DROP DATABASE IF EXISTS ${database} WITH (FORCE)`);
  }
  if (failures.length) {
    console.error(`ÉCHEC\n- ${failures.join('\n- ')}`);
    process.exit(1);
  }
  console.log('Test de charge OK : aucune erreur, stock, caisse et numérotation exacts.');
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
