import { randomBytes } from 'node:crypto';
import { Client } from 'pg';

export const APP_ROLE = 'toppos_app';

export function adminUrl(): string {
  const url = process.env.TEST_DATABASE_ADMIN_URL;
  if (!url) {
    throw new Error(
      'TEST_DATABASE_ADMIN_URL est requise pour `npm run test:db` ' +
        '(URL PostgreSQL d’un superutilisateur de test, jamais une base de production).',
    );
  }
  return url;
}

export function withDatabase(url: string, database: string): string {
  const parsed = new URL(url);
  parsed.pathname = `/${database}`;
  return parsed.toString();
}

export function withCredentials(url: string, user: string, password: string): string {
  const parsed = new URL(url);
  parsed.username = user;
  parsed.password = password;
  return parsed.toString();
}

export async function withAdminClient<T>(
  url: string,
  work: (client: Client) => Promise<T>,
): Promise<T> {
  const client = new Client({ connectionString: url });
  await client.connect();
  try {
    return await work(client);
  } finally {
    await client.end();
  }
}

export function randomDbName(prefix: string): string {
  return `${prefix}_${randomBytes(4).toString('hex')}`;
}

/** Garantit l'existence du rôle applicatif de test (mot de passe aléatoire, valable pour la session). */
export async function ensureAppRole(url: string, password: string): Promise<void> {
  await withAdminClient(url, async (client) => {
    const exists = await client.query('SELECT 1 FROM pg_roles WHERE rolname = $1', [APP_ROLE]);
    const literal = `'${password.replace(/'/g, "''")}'`;
    if (exists.rowCount === 0) {
      await client.query(
        `CREATE ROLE ${APP_ROLE} LOGIN NOBYPASSRLS NOSUPERUSER NOCREATEDB NOCREATEROLE PASSWORD ${literal}`,
      );
    } else {
      await client.query(`ALTER ROLE ${APP_ROLE} PASSWORD ${literal}`);
    }
  });
}
