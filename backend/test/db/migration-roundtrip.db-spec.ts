import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { Client } from 'pg';
import { randomDbName, withAdminClient, withDatabase } from './db-env';
import { dbState } from './helpers';

const root = join(__dirname, '..', '..');

function deploy(url: string): void {
  execFileSync('npx', ['prisma', 'migrate', 'deploy'], {
    cwd: root,
    env: { ...process.env, DIRECT_URL: url },
    stdio: 'pipe',
  });
}

describe('Migrations versionnées', () => {
  it('s’appliquent, s’annulent (down.sql) puis se réappliquent sur une base vierge', async () => {
    const { adminUrl } = dbState();
    const database = randomDbName('toppos_roundtrip');
    await withAdminClient(withDatabase(adminUrl, 'postgres'), (c) =>
      c.query(`CREATE DATABASE ${database}`),
    );
    const url = withDatabase(adminUrl, database);
    try {
      deploy(url);
      const count = async () =>
        withAdminClient(url, async (c: Client) => {
          const r = await c.query(
            `SELECT count(*)::int AS n FROM information_schema.tables WHERE table_schema = 'public'`,
          );
          return r.rows[0].n as number;
        });
      const tablesAfterUp = await count();
      expect(tablesAfterUp).toBeGreaterThanOrEqual(19);

      // Retours arrière dans l'ordre inverse des migrations.
      for (const name of [
        '20270102000000_restore_recovery',
        '20270101000000_sector_extensions',
        '20261231000000_platform_admin_mfa',
        '20261230000000_platform_admin',
        '20261229000000_multi_currency_purchases_expenses',
        '20261228000000_multi_currency',
        '20261227000000_loyalty',
        '20261226000000_purchase_returns_transfers',
        '20261225000000_stock_movement_kinds',
        '20261224000000_credit_sale_returns',
        '20261223000000_customers_purchases_finance',
        '20261222000000_offline_sync',
        '20261221000000_cash_and_sales',
        '20261220000000_catalog_and_stock',
        '20261219000000_tenant_scoped_users',
        '20261218000000_auth_foundations',
        '20261217000000_init_multi_tenant',
      ]) {
        const down = readFileSync(join(root, `prisma/rollbacks/${name}.down.sql`), 'utf8');
        await withAdminClient(url, (c) => c.query(down));
      }
      expect(await count()).toBe(0);

      deploy(url);
      expect(await count()).toBe(tablesAfterUp);
    } finally {
      await withAdminClient(withDatabase(adminUrl, 'postgres'), (c) =>
        c.query(`DROP DATABASE IF EXISTS ${database} WITH (FORCE)`),
      );
    }
  });

  it('ne présentent aucune dérive par rapport à schema.prisma', () => {
    const { ownerUrl } = dbState();
    const out = execFileSync(
      'npx',
      [
        'prisma',
        'migrate',
        'diff',
        '--from-config-datasource',
        '--to-schema',
        'prisma/schema.prisma',
        '--script',
      ],
      { cwd: root, env: { ...process.env, DIRECT_URL: ownerUrl }, encoding: 'utf8' },
    );
    expect(out).toContain('This is an empty migration');
  });
});
