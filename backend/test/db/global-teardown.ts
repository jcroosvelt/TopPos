import { existsSync, readFileSync, rmSync } from 'node:fs';
import { withAdminClient, withDatabase } from './db-env';
import { STATE_FILE } from './global-setup';

export default async function globalTeardown(): Promise<void> {
  if (!existsSync(STATE_FILE)) return;
  const state = JSON.parse(readFileSync(STATE_FILE, 'utf8')) as {
    database: string;
    adminUrl: string;
  };
  await withAdminClient(withDatabase(state.adminUrl, 'postgres'), (client) =>
    client.query(`DROP DATABASE IF EXISTS ${state.database} WITH (FORCE)`),
  );
  rmSync(STATE_FILE, { force: true });
}
