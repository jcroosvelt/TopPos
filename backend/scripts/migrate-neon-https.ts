/* eslint-disable no-console -- outil en ligne de commande : la sortie standard est son interface */
/**
 * Équivalent de `prisma migrate deploy` par HTTPS (point d'accès SQL de Neon), pour les
 * environnements où le port PostgreSQL 5432 est fermé.
 *   DIRECT_URL='<url propriétaire>' npm run migrate:neon-https -- [--dry-run]
 * Chaque migration est appliquée ET enregistrée dans `_prisma_migrations` en une seule instruction :
 * tout ou rien. S'arrête si une migration déjà appliquée a été modifiée depuis.
 */
import { createHash } from 'node:crypto';
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

const connection = process.env.DIRECT_URL ?? '';

async function sql<T>(query: string): Promise<T[]> {
  const res = await fetch(`https://${new URL(connection).hostname}/sql`, {
    method: 'POST',
    headers: { 'Neon-Connection-String': connection, 'Content-Type': 'application/json' },
    body: JSON.stringify({ query, params: [] }),
  });
  const text = await res.text();
  if (!res.ok) throw new Error(`HTTP ${res.status} : ${text.slice(0, 800)}`);
  return (JSON.parse(text) as { rows?: T[] }).rows ?? [];
}

/** Délimiteur `$tag$` absent du contenu. */
function quote(text: string, base: string): string {
  let tag = `$${base}$`;
  for (let i = 0; text.includes(tag); i += 1) tag = `$${base}${i}$`;
  return `${tag}${text}${tag}`;
}

async function main(): Promise<void> {
  if (!connection) throw new Error('DIRECT_URL est requis');
  const dryRun = process.argv.includes('--dry-run');
  const root = join(__dirname, '../prisma/migrations');
  const rows = await sql<{ migration_name: string; checksum: string }>(
    'SELECT migration_name, checksum FROM _prisma_migrations WHERE finished_at IS NOT NULL AND rolled_back_at IS NULL',
  );
  const applied = new Map(rows.map((r) => [r.migration_name, r.checksum]));
  const names = readdirSync(root)
    .filter((n) => existsSync(join(root, n, 'migration.sql')))
    .sort();
  for (const name of names) {
    const content = readFileSync(join(root, name, 'migration.sql'), 'utf8');
    const checksum = createHash('sha256').update(content).digest('hex');
    const known = applied.get(name);
    if (known !== undefined) {
      if (known !== checksum) throw new Error(`${name} a été modifiée après son application`);
      continue;
    }
    if (dryRun) {
      console.log(`à appliquer : ${name}`);
      continue;
    }
    const record =
      'INSERT INTO _prisma_migrations (id, checksum, migration_name, started_at, finished_at, applied_steps_count) ' +
      `VALUES (gen_random_uuid()::text, '${checksum}', '${name}', now(), now(), 1);`;
    // Un bloc DO est une instruction unique : migration et enregistrement réussissent ou échouent ensemble.
    const block = `BEGIN EXECUTE ${quote(content, 'tp_mig')}; ${record} END;`;
    await sql(`DO ${quote(block, 'tp_do')}`);
    console.log(`appliquée : ${name}`);
  }
  console.log(dryRun ? 'Vérification terminée.' : 'Base à jour.');
}

main().catch((error: unknown) => {
  console.error(error instanceof Error ? error.message : error);
  process.exit(1);
});
