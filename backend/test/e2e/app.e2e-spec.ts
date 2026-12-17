import { Controller, Get, INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import request from 'supertest';
import { AppModule } from '../../src/app.module';
import { Public } from '../../src/auth/decorators';
import { configureApp } from '../../src/bootstrap';
import { AppEnv, parseEnv } from '../../src/config/env';
import { PrismaService } from '../../src/prisma/prisma.service';

@Public()
@Controller('probe')
class ProbeController {
  @Get()
  ping() {
    return { ok: true };
  }
}

async function createApp(
  overrides: Record<string, string> = {},
  ping: () => Promise<void> = async () => undefined,
): Promise<INestApplication> {
  const env: AppEnv = parseEnv({ ...process.env, ...overrides });
  const moduleRef = await Test.createTestingModule({
    imports: [AppModule.register(env)],
    controllers: [ProbeController],
  })
    .overrideProvider(PrismaService)
    .useValue({ ping, onModuleDestroy: async () => undefined })
    .compile();
  const app = moduleRef.createNestApplication();
  configureApp(app, env);
  await app.init();
  return app;
}

describe('API TopPos (e2e, sans base de données)', () => {
  let app: INestApplication;
  afterEach(async () => app?.close());

  describe('GET /api/v1/health', () => {
    it('répond 200 avec un corps minimal et sans dépendance base de données', async () => {
      app = await createApp({}, async () => {
        throw new Error('la base ne doit pas être sollicitée');
      });
      const res = await request(app.getHttpServer()).get('/api/v1/health').expect(200);
      expect(res.body).toMatchObject({ status: 'ok', service: 'toppos-api' });
      expect(res.body.version).toEqual(expect.any(String));
      expect(new Date(res.body.timestamp).toString()).not.toBe('Invalid Date');
    });

    it('applique les en-têtes de sécurité et ne révèle pas Express', async () => {
      app = await createApp();
      const res = await request(app.getHttpServer()).get('/api/v1/health');
      expect(res.headers['x-powered-by']).toBeUndefined();
      expect(res.headers['x-content-type-options']).toBe('nosniff');
      expect(res.headers['strict-transport-security']).toBeDefined();
    });

    it('génère un X-Request-Id et réutilise celui du client', async () => {
      app = await createApp();
      const generated = await request(app.getHttpServer()).get('/api/v1/health');
      expect(generated.headers['x-request-id']).toMatch(/^[0-9a-f-]{36}$/);
      const echoed = await request(app.getHttpServer())
        .get('/api/v1/health')
        .set('X-Request-Id', 'trace-abcdef-123');
      expect(echoed.headers['x-request-id']).toBe('trace-abcdef-123');
    });
  });

  describe('GET /api/v1/health/ready', () => {
    it('répond 200 quand la base répond', async () => {
      app = await createApp();
      const res = await request(app.getHttpServer()).get('/api/v1/health/ready').expect(200);
      expect(res.body.database.status).toBe('up');
      expect(res.body.database.latencyMs).toEqual(expect.any(Number));
    });

    it('répond 503 structuré, sans fuite de détails internes, quand la base est en panne', async () => {
      app = await createApp({}, async () => {
        throw new Error('connect ECONNREFUSED 10.0.0.5:5432 password=hunter2');
      });
      const res = await request(app.getHttpServer()).get('/api/v1/health/ready').expect(503);
      expect(res.body.error).toMatchObject({
        code: 'service_unavailable',
        statusCode: 503,
        message: 'Base de données indisponible',
      });
      expect(res.body.error.requestId).toBe(res.headers['x-request-id']);
      expect(JSON.stringify(res.body)).not.toMatch(/hunter2|ECONNREFUSED|10\.0\.0\.5/);
    });
  });

  describe('gestion des erreurs', () => {
    it('renvoie une 404 au format d’erreur standard', async () => {
      app = await createApp();
      const res = await request(app.getHttpServer()).get('/api/v1/inconnu').expect(404);
      expect(res.body.error).toMatchObject({ code: 'not_found', statusCode: 404 });
    });

    it('n’expose rien en dehors du préfixe /api/v1', async () => {
      app = await createApp();
      await request(app.getHttpServer()).get('/health').expect(404);
    });
  });

  describe('CORS', () => {
    it('autorise uniquement les origines configurées', async () => {
      app = await createApp({ CORS_ORIGINS: 'https://app.toppos.test' });
      const allowed = await request(app.getHttpServer())
        .get('/api/v1/health')
        .set('Origin', 'https://app.toppos.test');
      expect(allowed.headers['access-control-allow-origin']).toBe('https://app.toppos.test');
      const denied = await request(app.getHttpServer())
        .get('/api/v1/health')
        .set('Origin', 'https://evil.test');
      expect(denied.headers['access-control-allow-origin']).toBeUndefined();
    });

    it('n’autorise aucune origine tierce par défaut', async () => {
      app = await createApp();
      const res = await request(app.getHttpServer())
        .get('/api/v1/health')
        .set('Origin', 'https://anything.test');
      expect(res.headers['access-control-allow-origin']).toBeUndefined();
    });
  });

  describe('limitation de débit', () => {
    it('renvoie 429 au format standard au-delà de la limite, sauf sur les sondes de santé', async () => {
      app = await createApp({ THROTTLE_LIMIT: '2', THROTTLE_TTL_SECONDS: '60' });
      const server = app.getHttpServer();
      await request(server).get('/api/v1/probe').expect(200);
      await request(server).get('/api/v1/probe').expect(200);
      const limited = await request(server).get('/api/v1/probe').expect(429);
      expect(limited.body.error.code).toBe('too_many_requests');
      for (let i = 0; i < 5; i += 1) {
        await request(server).get('/api/v1/health').expect(200);
      }
    });
  });

  describe('documentation OpenAPI', () => {
    it('publie le document OpenAPI quand Swagger est activé', async () => {
      app = await createApp({ SWAGGER_ENABLED: 'true' });
      const res = await request(app.getHttpServer()).get('/api/v1/docs-json').expect(200);
      expect(res.body.openapi).toMatch(/^3\./);
      expect(Object.keys(res.body.paths)).toEqual(
        expect.arrayContaining(['/api/v1/health', '/api/v1/health/ready']),
      );
    });

    it('masque la documentation quand Swagger est désactivé', async () => {
      app = await createApp({ SWAGGER_ENABLED: 'false' });
      await request(app.getHttpServer()).get('/api/v1/docs-json').expect(404);
    });
  });
});
