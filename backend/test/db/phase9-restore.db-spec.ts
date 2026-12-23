import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import {
  appendFileSync,
  copyFileSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { ApiHarness, NEW_PASSWORD, Tenant } from './api-harness';
import { randomDbName, withAdminClient, withDatabase } from './db-env';
import { dbState } from './helpers';

const root = join(__dirname, '..', '..');

/** Outils externes : `apt-get install -y age postgresql-client-16`. Leur absence fait échouer le test. */
describe('Phase 9 — sauvegarde chiffrée et restauration (bases séparées)', () => {
  const { adminUrl, appUrl } = dbState();
  const source = randomDbName('toppos_backup');
  const target = randomDbName('toppos_restored');
  const url = (db: string) => withDatabase(adminUrl, db);
  const app = (db: string) => withDatabase(appUrl, db);
  const dir = mkdtempSync(join(tmpdir(), 'toppos-backup-'));
  const keyFile = join(dir, 'cle.txt');
  const h = new ApiHarness();
  const restored = new ApiHarness();
  let recipient: string;
  let file: string;
  let shop: Tenant;
  let cashier: { token: string; email: string; id: string };
  let owner: string;
  let branchId: string;
  let variantId: string;
  let cash: string;

  const script = (args: string[], env: Record<string, string>) =>
    execFileSync(process.execPath, ['scripts/db-backup.js', ...args], {
      cwd: root,
      env: { ...process.env, ...env },
      encoding: 'utf8',
      stdio: 'pipe',
    });
  const restore = (path: string, db = target, key = keyFile) =>
    script(['restore', path], { RESTORE_DATABASE_URL: url(db), AGE_IDENTITY_FILE: key });
  const failure = (work: () => unknown): string => {
    try {
      work();
      return 'aucune erreur';
    } catch (e) {
      return String((e as { stderr?: string }).stderr);
    }
  };
  const op = () => ({
    id: randomUUID(),
    type: 'sale.create',
    schemaVersion: 1,
    createdAt: new Date().toISOString(),
    payload: {
      lines: [{ variantId, quantity: '1' }],
      payments: [{ methodId: cash, amount: '10.00' }],
    },
  });
  let operations: Array<ReturnType<typeof op>>;

  beforeAll(async () => {
    await withAdminClient(url('postgres'), async (c) => {
      await c.query(`CREATE DATABASE ${source}`);
      await c.query(`CREATE DATABASE ${target}`);
    });
    execFileSync('npx', ['prisma', 'migrate', 'deploy'], {
      cwd: root,
      env: { ...process.env, DIRECT_URL: url(source) },
      stdio: 'pipe',
    });
    execFileSync('age-keygen', ['-o', keyFile], { stdio: 'pipe' });
    recipient = /public key: (age1\w+)/.exec(readFileSync(keyFile, 'utf8'))![1];

    await h.start({ DATABASE_URL: app(source) });
    shop = await h.provision('sauvegarde');
    owner = await h.activate(shop);
    branchId = (await h.get(owner, '/branches').expect(200)).body[0].id;
    const unitId = (await h.get(owner, '/units').expect(200)).body[0].id;
    cash = (await h.get(owner, '/payment-methods').expect(200)).body.find(
      (m: { kind: string }) => m.kind === 'cash',
    ).id;
    const p = await h
      .post(owner, '/products', {
        name: 'Savon SECRET-EN-CLAIR',
        unitId,
        variants: [{ salePrice: '10.00' }],
      })
      .expect(201);
    variantId = p.body.variants[0].id;
    await h
      .post(owner, '/stock/movements', { branchId, variantId, type: 'initial', quantity: '10' })
      .expect(201);
    const u = await h.userWith(owner, shop, ['sales.create', 'cash.manage', 'products.view']);
    const device = { name: 'Caisse 1', platform: 'android' };
    const l = await h.login({ slug: shop.slug, email: u.email }, NEW_PASSWORD, device).expect(200);
    cashier = { ...u, token: l.body.accessToken };
    await h.post(cashier.token, '/cash-sessions', { branchId, openingFloat: '0' }).expect(201);

    operations = Array.from({ length: 5 }, op);
    // 3 ventes, sauvegarde, puis 2 ventes que la sauvegarde ne contient pas.
    const send = async (ops: object[]) => {
      const res = await h.post(cashier.token, '/sync/push', { operations: ops }).expect(200);
      const statuses = (res.body.results as Array<{ status: string }>).map((r) => r.status);
      expect(statuses).toEqual(ops.map(() => 'synced'));
    };
    await send(operations.slice(0, 3));
    file = script(['backup', dir], {
      BACKUP_DATABASE_URL: url(source),
      BACKUP_RECIPIENT: recipient,
    }).trim();
    await send(operations.slice(3));
  });

  afterAll(async () => {
    await h.stop();
    await restored.stop();
    await withAdminClient(url('postgres'), async (c) => {
      await c.query(`DROP DATABASE IF EXISTS ${source} WITH (FORCE)`);
      await c.query(`DROP DATABASE IF EXISTS ${target} WITH (FORCE)`);
    });
    rmSync(dir, { recursive: true, force: true });
  });

  it('le fichier est chiffré et n’expose aucune donnée', () => {
    const raw = readFileSync(file);
    expect(raw.subarray(0, 21).toString()).toBe('age-encryption.org/v1');
    expect(raw.includes('SECRET-EN-CLAIR')).toBe(false);
    expect(raw.includes('PGDMP')).toBe(false);
  });

  it('refuse un fichier altéré, une mauvaise clé et une base déjà remplie, sans rien écrire', async () => {
    const altered = join(dir, 'altere.dump.age');
    copyFileSync(file, altered);
    copyFileSync(`${file}.sha256`, `${altered}.sha256`);
    appendFileSync(altered, 'x');
    expect(failure(() => restore(altered))).toContain('Empreinte incorrecte');

    const other = join(dir, 'autre.txt');
    execFileSync('age-keygen', ['-o', other], { stdio: 'pipe' });
    expect(failure(() => restore(file, target, other))).toContain('ÉCHEC');
    expect(failure(() => restore(file, source))).toContain('n’est pas vide');
    const tables = await withAdminClient(url(target), (c) =>
      c.query(`SELECT 1 FROM pg_tables WHERE schemaname = 'public'`),
    );
    expect(tables.rowCount).toBe(0);
  });

  it('restaure, change d’époque, puis retrouve les ventes postérieures depuis la caisse', async () => {
    const before = (await h.get(cashier.token, `/sync/pull?lastOp=${operations[4].id}`).expect(200))
      .body;
    expect(before.lostOperations).toBe(false);

    // Un pg_restore plus récent, premier du PATH, ne doit pas être choisi : il échouerait.
    const newer = join(dir, 'bin');
    mkdirSync(newer);
    writeFileSync(
      join(newer, 'pg_restore'),
      '#!/bin/sh\necho "pg_restore (PostgreSQL) 99.0"\n[ "$1" = --version ]\n',
      { mode: 0o755 },
    );
    process.env.PATH = `${newer}:${process.env.PATH}`;
    expect(restore(file)).toContain('1 entreprise(s), 3 vente(s)');
    await restored.start({ DATABASE_URL: app(target) });

    // La session de la caisse est encore valable ; le serveur signale la perte.
    const pull = (
      await restored.get(cashier.token, `/sync/pull?lastOp=${operations[4].id}`).expect(200)
    ).body;
    expect(pull.lostOperations).toBe(true);
    expect(pull.dataEpoch).not.toBe(before.dataEpoch);
    // Appareil dont la dernière vente est dans la sauvegarde : seule l'époque le prévient.
    const old = await restored
      .get(cashier.token, `/sync/pull?lastOp=${operations[2].id}`)
      .expect(200);
    expect(old.body.lostOperations).toBe(false);
    expect(old.body.dataEpoch).toBe(pull.dataEpoch);

    // L'appareil renvoie tout ce qu'il a gardé : 3 rejeux sans effet, 2 ventes récupérées.
    const res = await restored.post(cashier.token, '/sync/push', { operations }).expect(200);
    const results = res.body.results as Array<{ status: string; replayed?: boolean }>;
    expect(results.map((r) => r.status)).toEqual(Array(5).fill('synced'));
    expect(results.filter((r) => r.replayed)).toHaveLength(3);
    const stock = await restored.get(owner, `/stock/balances?branchId=${branchId}`).expect(200);
    expect(stock.body.items[0].quantity).toBe('5.000');
  });

  it('l’isolation, les journaux immuables et les droits survivent à la restauration', async () => {
    const other = await restored.provision('voisin');
    const token = await restored.activate(other);
    expect((await restored.get(token, '/products').expect(200)).body.total).toBe(0);
    await withAdminClient(app(target), async (c) => {
      expect((await c.query('SELECT 1 FROM sales')).rowCount).toBe(0); // sans contexte : rien
      await expect(c.query('UPDATE system_state SET restored_at = now()')).rejects.toThrow(
        /permission denied/,
      );
      await expect(c.query('DELETE FROM stock_movements')).rejects.toThrow(/permission denied/);
    });
    await withAdminClient(url(target), (c) =>
      expect(c.query('UPDATE stock_movements SET quantity = 1')).rejects.toThrow(),
    );
  });
});
