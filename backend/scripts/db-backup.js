/**
 * Sauvegarde et restauration chiffrées (pg_dump + age). Outils requis : age, et pg_dump/pg_restore de la version
 * majeure du serveur (16).
 *
 *   BACKUP_DATABASE_URL='<url propriétaire directe>' BACKUP_RECIPIENT='age1…' \
 *     npm run -s db:backup -- <dossier>
 *   RESTORE_DATABASE_URL='<url propriétaire d'une base VIDE>' AGE_IDENTITY_FILE=<clé privée> \
 *     npm run -s db:restore -- <fichier.dump.age>
 *
 * Seule la clé PUBLIQUE est nécessaire pour sauvegarder : la machine qui sauvegarde ne peut pas relire
 * le fichier. La clé privée (`age-keygen`) se garde hors ligne, hors du dépôt.
 * Les URL passent par l'environnement : elles n'apparaissent ni dans les processus ni dans les journaux.
 */
const { spawn, spawnSync } = require('node:child_process');
const { createHash } = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const { pipeline } = require('node:stream/promises');
const { Client } = require('pg');

const need = (name) => {
  const v = process.env[name];
  if (!v) throw new Error(`Variable requise : ${name}`);
  return v;
};

/** Variables libpq équivalentes à l'URL (mot de passe compris), pour ne rien passer en argument. */
function pgEnv(raw) {
  const u = new URL(raw);
  const ssl = u.searchParams.get('sslmode');
  return {
    PATH: process.env.PATH,
    PGHOST: u.hostname,
    PGPORT: u.port || '5432',
    PGUSER: decodeURIComponent(u.username),
    PGPASSWORD: decodeURIComponent(u.password),
    PGDATABASE: u.pathname.slice(1),
    ...(ssl ? { PGSSLMODE: ssl } : {}),
  };
}

function run(command, args, env, stdio) {
  const child = spawn(command, args, { env, stdio });
  const done = new Promise((resolve, reject) => {
    child.on('error', (e) => reject(new Error(`${command} : ${e.message}`)));
    child.on('close', (code) =>
      code === 0 ? resolve() : reject(new Error(`${command} a échoué (code ${code})`)),
    );
  });
  return { child, done };
}

async function sha256(file) {
  const hash = createHash('sha256');
  await pipeline(fs.createReadStream(file), hash);
  return hash.digest('hex');
}

/**
 * Outil PostgreSQL de la MÊME version majeure que le serveur : un pg_dump/pg_restore plus récent écrit des
 * réglages que le serveur refuse. Cherché dans PG_BIN, puis /usr/lib/postgresql/<version>/bin, puis PATH.
 */
async function pgTool(name, url) {
  const client = new Client({ connectionString: url });
  await client.connect();
  const { rows } = await client.query(
    `SELECT current_setting('server_version_num')::int / 10000 AS major`,
  );
  await client.end();
  const { major } = rows[0];
  const candidates = [
    ...(process.env.PG_BIN ? [path.join(process.env.PG_BIN, name)] : []),
    `/usr/lib/postgresql/${major}/bin/${name}`,
    name,
  ];
  for (const tool of candidates) {
    const { stdout } = spawnSync(tool, ['--version'], { encoding: 'utf8' });
    if (Number(/\)\s+(\d+)/.exec(stdout ?? '')?.[1]) === major) return tool;
  }
  throw new Error(
    `${name} version ${major} introuvable (celle du serveur) : installez postgresql-client-${major} ou indiquez son dossier dans PG_BIN.`,
  );
}

async function backup(dir) {
  const env = pgEnv(need('BACKUP_DATABASE_URL'));
  const recipient = need('BACKUP_RECIPIENT');
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  const stamp = new Date().toISOString().replace(/[-:]|\.\d+/g, '');
  const file = path.join(dir, `toppos-${stamp}.dump.age`);
  const partial = `${file}.partial`;
  const dumpTool = await pgTool('pg_dump', process.env.BACKUP_DATABASE_URL);
  try {
    const dump = run(dumpTool, ['--format=custom', '--no-owner'], env, [
      'ignore',
      'pipe',
      'inherit',
    ]);
    const age = run('age', ['--encrypt', '--recipient', recipient], { PATH: process.env.PATH }, [
      'pipe',
      'pipe',
      'inherit',
    ]);
    // Les trois maillons doivent réussir : un pg_dump interrompu ne produit jamais de fichier final.
    await Promise.all([
      dump.done,
      age.done,
      pipeline(dump.child.stdout, age.child.stdin),
      pipeline(age.child.stdout, fs.createWriteStream(partial, { mode: 0o600 })),
    ]);
    fs.renameSync(partial, file);
  } finally {
    fs.rmSync(partial, { force: true });
  }
  fs.writeFileSync(`${file}.sha256`, `${await sha256(file)}  ${path.basename(file)}\n`);
  console.log(file);
}

async function restore(file) {
  const url = need('RESTORE_DATABASE_URL');
  const identity = need('AGE_IDENTITY_FILE');
  const expected = fs.readFileSync(`${file}.sha256`, 'utf8').split(' ')[0];
  if ((await sha256(file)) !== expected) {
    throw new Error('Empreinte incorrecte : fichier altéré ou incomplet. Rien n’a été restauré.');
  }
  const client = new Client({ connectionString: url });
  await client.connect();
  try {
    const { rows } = await client.query(
      `SELECT count(*)::int AS n FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
       WHERE n.nspname = 'public' AND c.relkind = 'r'`,
    );
    if (rows[0].n > 0) {
      throw new Error('La base cible n’est pas vide : restaurez toujours dans une base neuve.');
    }
    const role = await client.query(`SELECT 1 FROM pg_roles WHERE rolname = 'toppos_app'`);
    if (role.rowCount === 0) {
      throw new Error('Rôle toppos_app absent : lancez d’abord scripts/create-app-role.sql.');
    }
    const restoreTool = await pgTool('pg_restore', url);
    const age = run(
      'age',
      ['--decrypt', '--identity', identity, file],
      { PATH: process.env.PATH },
      ['ignore', 'pipe', 'inherit'],
    );
    const pg = run(
      restoreTool,
      ['--no-owner', '--single-transaction', '--exit-on-error', '--dbname', pgEnv(url).PGDATABASE],
      pgEnv(url),
      ['pipe', 'inherit', 'inherit'],
    );
    await Promise.all([age.done, pg.done, pipeline(age.child.stdout, pg.child.stdin)]);

    const loose = await client.query(
      `SELECT c.relname FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
       JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped
       WHERE n.nspname = 'public' AND c.relkind = 'r' AND NOT (c.relrowsecurity AND c.relforcerowsecurity)`,
    );
    if (loose.rowCount) {
      throw new Error(`Isolation absente sur : ${loose.rows.map((r) => r.relname).join(', ')}`);
    }
    // Nouvelle époque : les appareils renverront les ventes faites depuis la sauvegarde.
    await client.query(fs.readFileSync(path.join(__dirname, 'after-restore.sql'), 'utf8'));
    const counts = await client.query(
      `SELECT (SELECT count(*) FROM tenants)::int AS tenants, (SELECT count(*) FROM sales)::int AS sales,
              (SELECT max(created_at) FROM sales) AS last_sale`,
    );
    const c = counts.rows[0];
    console.log(
      `Restauration OK : ${c.tenants} entreprise(s), ${c.sales} vente(s), dernière vente ${c.last_sale?.toISOString() ?? 'aucune'}.`,
    );
  } finally {
    await client.end();
  }
}

const [action, target] = process.argv.slice(2);
const actions = { backup, restore };
if (!actions[action] || !target) {
  console.error('Usage : db-backup.js backup <dossier> | restore <fichier.dump.age>');
  process.exit(1);
}
actions[action](target).catch((e) => {
  console.error(`ÉCHEC : ${e.message}`);
  process.exit(1);
});
