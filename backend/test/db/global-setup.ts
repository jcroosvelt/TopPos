import { execFileSync } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import {
  adminUrl,
  APP_ROLE,
  ensureAppRole,
  randomDbName,
  withAdminClient,
  withCredentials,
  withDatabase,
} from './db-env';

export const STATE_FILE = join(tmpdir(), 'toppos-db-test-state.json');

/** Crée une base jetable, applique les VRAIES migrations, expose les URLs aux tests. */
export default async function globalSetup(): Promise<void> {
  const admin = adminUrl();
  const database = randomDbName('toppos_test');
  const appPassword = randomBytes(16).toString('hex');

  await ensureAppRole(admin, appPassword);
  await withAdminClient(withDatabase(admin, 'postgres'), (client) =>
    client.query(`CREATE DATABASE ${database}`),
  );
  const ownerUrl = withDatabase(admin, database);

  execFileSync('npx', ['prisma', 'migrate', 'deploy'], {
    cwd: join(__dirname, '..', '..'),
    env: { ...process.env, DIRECT_URL: ownerUrl },
    stdio: 'pipe',
  });

  writeFileSync(
    STATE_FILE,
    JSON.stringify({
      database,
      adminUrl: admin,
      ownerUrl,
      appUrl: withCredentials(ownerUrl, APP_ROLE, appPassword),
    }),
  );
}
