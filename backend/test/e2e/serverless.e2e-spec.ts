import { createServer, Server } from 'node:http';
import request from 'supertest';

function serverFor(handler: (req: never, res: never) => Promise<void>): Server {
  return createServer((req, res) => void handler(req as never, res as never));
}

describe('Fonction serverless Vercel (src/serverless.ts)', () => {
  beforeEach(() => jest.resetModules());

  it('sert l’API avec réutilisation de l’instance', async () => {
    const { default: entry } = await import('../../src/serverless');
    const server = serverFor(entry as never);
    const first = await request(server).get('/api/v1/health').expect(200);
    const second = await request(server).get('/api/v1/health').expect(200);
    expect(first.body.status).toBe('ok');
    expect(second.body.status).toBe('ok');
    expect(first.headers['x-request-id']).not.toBe(second.headers['x-request-id']);
  });

  it('renvoie une 500 générique, sans fuite, si la configuration est invalide, puis réessaie', async () => {
    const original = process.env.DATABASE_URL;
    process.env.DATABASE_URL = 'mysql://admin:TopSecret@host/db';
    const { handler } = await import('../../src/serverless');
    const server = serverFor(handler as never);
    const failed = await request(server).get('/api/v1/health').expect(500);
    expect(JSON.stringify(failed.body)).not.toContain('TopSecret');
    expect(failed.body.error.code).toBe('internal_error');

    process.env.DATABASE_URL = original;
    await request(server).get('/api/v1/health').expect(200);
  });
});
