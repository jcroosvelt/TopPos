import { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { Client } from 'pg';
import request from 'supertest';
import { AppModule } from '../../src/app.module';
import { configureApp } from '../../src/bootstrap';
import { parseEnv } from '../../src/config/env';
import type { SectorModule } from '../../src/licensing/modules';
import { ProvisioningService } from '../../src/provisioning/provisioning.service';
import { dbState } from './helpers';

export const NEW_PASSWORD = 'Nouveau-mot-de-passe-42!';
export interface Tenant {
  tenantId: string;
  slug: string;
  email: string;
  tempPassword: string;
}

let counter = 0;
export const uniq = () => `${Date.now().toString(36)}${(counter++).toString(36)}`;
export const bearer = (token: string) => ({ Authorization: `Bearer ${token}` });

/** Application Nest complète branchée sur la base PostgreSQL de test (rôle applicatif, RLS active). */
export class ApiHarness {
  app!: INestApplication;
  http!: ReturnType<INestApplication['getHttpServer']>;
  provisioning!: ProvisioningService;

  async start(extraEnv: Record<string, string> = {}): Promise<void> {
    process.env.TOPPOS_TEST_NO_AUTH_THROTTLE = '1';
    const env = parseEnv({
      DATABASE_URL: dbState().appUrl,
      DB_POOL_MAX: '10',
      JWT_SECRET: 'integration-test-secret-at-least-32-chars!!',
      THROTTLE_LIMIT: '100000',
      PASSWORD_SCRYPT_LOG_N: '10',
      ...extraEnv,
    });
    const moduleRef = await Test.createTestingModule({
      imports: [AppModule.register(env)],
    }).compile();
    this.app = moduleRef.createNestApplication({
      logger: process.env.HARNESS_LOG ? ['error'] : false,
    });
    configureApp(this.app, env);
    await this.app.init();
    this.http = this.app.getHttpServer();
    this.provisioning = this.app.get(ProvisioningService);
  }

  async stop(): Promise<void> {
    await this.app.close();
  }

  login(t: { slug: string; email: string }, password: string, device?: object) {
    return request(this.http)
      .post('/api/v1/auth/login')
      .send({ tenant: t.slug, email: t.email, password, ...(device ? { device } : {}) });
  }

  async provision(label: string, sectors: SectorModule[] = []): Promise<Tenant> {
    const slug = `${label}-${uniq()}`;
    const email = `owner-${uniq()}@${label}.test`;
    const r = await this.provisioning.provisionTenant({
      slug,
      legalName: `Société ${label}`,
      baseCurrency: 'HTG',
      ownerEmail: email,
      ownerFullName: `Patron ${label}`,
      sectors,
    });
    return { tenantId: r.tenantId, slug, email, tempPassword: r.temporaryPassword };
  }

  /** Connexion + changement du mot de passe temporaire ; renvoie un jeton d'accès utilisable. */
  async activate(t: Tenant): Promise<string> {
    const first = await this.login(t, t.tempPassword).expect(200);
    await request(this.http)
      .post('/api/v1/auth/change-password')
      .set(bearer(first.body.accessToken))
      .send({ currentPassword: t.tempPassword, newPassword: NEW_PASSWORD })
      .expect(204);
    const second = await this.login(t, NEW_PASSWORD).expect(200);
    return second.body.accessToken as string;
  }

  /** Crée un rôle personnalisé aux permissions données puis un utilisateur actif ; renvoie son jeton. */
  async userWith(
    ownerToken: string,
    t: Tenant,
    permissions: string[],
    branchId?: string,
  ): Promise<{ id: string; token: string; email: string }> {
    const role = await request(this.http)
      .post('/api/v1/roles')
      .set(bearer(ownerToken))
      .send({ name: `Rôle ${uniq()}`, permissions })
      .expect(201);
    const email = `u-${uniq()}@${t.slug}.test`;
    const created = await request(this.http)
      .post('/api/v1/users')
      .set(bearer(ownerToken))
      .send({ email, fullName: 'Test', roleId: role.body.id, ...(branchId ? { branchId } : {}) })
      .expect(201);
    const temp = created.body.temporaryPassword as string;
    const l1 = await this.login({ slug: t.slug, email }, temp).expect(200);
    await request(this.http)
      .post('/api/v1/auth/change-password')
      .set(bearer(l1.body.accessToken))
      .send({ currentPassword: temp, newPassword: NEW_PASSWORD })
      .expect(204);
    const l2 = await this.login({ slug: t.slug, email }, NEW_PASSWORD).expect(200);
    return { id: created.body.user.id, token: l2.body.accessToken, email };
  }

  async sql<T = Record<string, unknown>>(text: string, values: unknown[] = []): Promise<T[]> {
    const client = new Client({ connectionString: dbState().ownerUrl });
    await client.connect();
    try {
      return (await client.query(text, values)).rows as T[];
    } finally {
      await client.end();
    }
  }

  get(token: string, path: string) {
    return request(this.http).get(`/api/v1${path}`).set(bearer(token));
  }
  post(token: string, path: string, body: object = {}) {
    return request(this.http).post(`/api/v1${path}`).set(bearer(token)).send(body);
  }
  patch(token: string, path: string, body: object) {
    return request(this.http).patch(`/api/v1${path}`).set(bearer(token)).send(body);
  }
  put(token: string, path: string, body: object) {
    return request(this.http).put(`/api/v1${path}`).set(bearer(token)).send(body);
  }
  del(token: string, path: string) {
    return request(this.http).delete(`/api/v1${path}`).set(bearer(token));
  }
}
