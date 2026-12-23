// Test de fumée du build de production : démarre le handler serverless compilé (api/index.js)
// sur un serveur HTTP local et vérifie la sonde de vivacité. Aucune base de données requise.
const http = require('node:http');

process.env.DATABASE_URL ||= 'postgresql://smoke:smoke@localhost:5432/smoke';
process.env.LOG_LEVEL ||= 'error';
process.env.JWT_SECRET ||= 'smoke-test-only-secret-not-used-in-production-0000';

// Commandes éditeur : l'application Nest doit se construire puis réclamer ses arguments.
const { spawnSync } = require('node:child_process');
for (const [cli, expected] of [
  ['provision-tenant', 'Argument manquant : --slug'],
  ['create-platform-admin', 'Arguments requis'],
]) {
  const r = spawnSync(process.execPath, [require.resolve(`../dist/src/cli/${cli}.js`)], {
    encoding: 'utf8',
    timeout: 20000,
  });
  if (r.status !== 1 || !r.stderr.includes(expected)) {
    console.error(`smoke:dist ÉCHEC — ${cli}`, r.stderr);
    process.exit(1);
  }
}

const handler = require('../api/index.js');
const server = http.createServer((req, res) => void handler(req, res));

server.listen(0, '127.0.0.1', async () => {
  const { port } = server.address();
  let exitCode = 1;
  try {
    const response = await fetch(`http://127.0.0.1:${port}/api/v1/health`);
    const body = await response.json();
    if (response.status === 200 && body.status === 'ok') {
      console.log(`smoke:dist OK — ${JSON.stringify(body)}`);
      exitCode = 0;
    } else {
      console.error(`smoke:dist ÉCHEC — HTTP ${response.status}`, body);
    }
  } catch (error) {
    console.error('smoke:dist ÉCHEC', error);
  } finally {
    server.close(() => process.exit(exitCode));
  }
});
