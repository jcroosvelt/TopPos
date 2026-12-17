import { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import { Client } from 'pg';
import request from 'supertest';
import { PERMISSIONS } from '../../src/access/catalog';
import { AppModule } from '../../src/app.module';
import { configureApp } from '../../src/bootstrap';
import { parseEnv } from '../../src/config/env';
import { ProvisioningService } from '../../src/provisioning/provisioning.service';
import { dbState } from './helpers';

const NEW_PASSWORD = 'Nouveau-mot-de-passe-42!';

interface Tenant {
  tenantId: string;
  slug: string;
  email: string;
  tempPassword: string;
}

describe('API Phase 1 (PostgreSQL réel, RLS active)', () => {
  let app: INestApplication;
  let http: ReturnType<INestApplication['getHttpServer']>;
  let provisioning: ProvisioningService;
  let acme: Tenant;
  let globex: Tenant;
  let acmeOwner: string; // access token (mot de passe déjà changé)
  let globexOwner: string;
  let n = 0;
  const uniq = () => `${Date.now().toString(36)}${(n++).toString(36)}`;

  const env = () =>
    parseEnv({
      DATABASE_URL: dbState().appUrl,
      DB_POOL_MAX: '5',
      JWT_SECRET: 'integration-test-secret-at-least-32-chars!!',
      THROTTLE_LIMIT: '100000',
      PASSWORD_SCRYPT_LOG_N: '10',
      LOGIN_MAX_FAILURES: '3',
      LOGIN_LOCK_MINUTES: '15',
    });

  const login = (t: Tenant | { slug: string; email: string }, password: string, device?: object) =>
    request(http)
      .post('/api/v1/auth/login')
      .send({ tenant: t.slug, email: t.email, password, ...(device ? { device } : {}) });

  const bearer = (token: string) => ({ Authorization: `Bearer ${token}` });

  async function provision(label: string): Promise<Tenant> {
    const slug = `${label}-${uniq()}`;
    const email = `owner-${uniq()}@${label}.test`;
    const r = await provisioning.provisionTenant({
      slug,
      legalName: `Société ${label}`,
      baseCurrency: 'HTG',
      ownerEmail: email,
      ownerFullName: `Patron ${label}`,
    });
    return { tenantId: r.tenantId, slug, email, tempPassword: r.temporaryPassword };
  }

  /** Connexion + changement du mot de passe temporaire ; renvoie un jeton d'accès utilisable. */
  async function activate(t: Tenant): Promise<string> {
    const first = await login(t, t.tempPassword).expect(200);
    expect(first.body.profile.mustChangePassword).toBe(true);
    await request(http)
      .post('/api/v1/auth/change-password')
      .set(bearer(first.body.accessToken))
      .send({ currentPassword: t.tempPassword, newPassword: NEW_PASSWORD })
      .expect(204);
    const second = await login(t, NEW_PASSWORD).expect(200);
    return second.body.accessToken as string;
  }

  /** Crée un utilisateur (par l'API) et l'active avec un mot de passe choisi ; renvoie son jeton. */
  async function newUser(
    ownerToken: string,
    t: Tenant,
    roleCode: string,
  ): Promise<{ id: string; email: string; token: string }> {
    const roles = await request(http).get('/api/v1/roles').set(bearer(ownerToken)).expect(200);
    const role = roles.body.find((r: { code: string }) => r.code === roleCode);
    const email = `u-${uniq()}@${t.slug}.test`;
    const created = await request(http)
      .post('/api/v1/users')
      .set(bearer(ownerToken))
      .send({ email, fullName: `Utilisateur ${roleCode}`, roleId: role.id })
      .expect(201);
    const temp = created.body.temporaryPassword as string;
    const l1 = await login({ slug: t.slug, email }, temp).expect(200);
    await request(http)
      .post('/api/v1/auth/change-password')
      .set(bearer(l1.body.accessToken))
      .send({ currentPassword: temp, newPassword: NEW_PASSWORD })
      .expect(204);
    const l2 = await login({ slug: t.slug, email }, NEW_PASSWORD).expect(200);
    return { id: created.body.user.id, email, token: l2.body.accessToken };
  }

  const sql = async <T = Record<string, unknown>>(text: string, values: unknown[] = []) => {
    const client = new Client({ connectionString: dbState().ownerUrl });
    await client.connect();
    try {
      return (await client.query(text, values)).rows as T[];
    } finally {
      await client.end();
    }
  };

  beforeAll(async () => {
    process.env.TOPPOS_TEST_NO_AUTH_THROTTLE = '1';
    const e = env();
    const moduleRef = await Test.createTestingModule({
      imports: [AppModule.register(e)],
    }).compile();
    app = moduleRef.createNestApplication({ logger: false });
    configureApp(app, e);
    await app.init();
    http = app.getHttpServer();
    provisioning = app.get(ProvisioningService);
    acme = await provision('acme');
    globex = await provision('globex');
    acmeOwner = await activate(acme);
    globexOwner = await activate(globex);
  });

  afterAll(async () => {
    await app.close();
  });

  describe('provisionnement', () => {
    it('crée 7 rôles système, un propriétaire, une succursale et un audit', async () => {
      const roles = await request(http).get('/api/v1/roles').set(bearer(acmeOwner)).expect(200);
      expect(roles.body.map((r: { code: string }) => r.code).sort()).toEqual(
        ['accountant', 'admin', 'cashier', 'manager', 'owner', 'storekeeper', 'waiter'].sort(),
      );
      const owner = roles.body.find((r: { code: string }) => r.code === 'owner');
      expect(owner.permissions).toEqual([...PERMISSIONS].sort());
      const audit = await request(http)
        .get('/api/v1/audit-logs?action=tenant.provisioned')
        .set(bearer(acmeOwner))
        .expect(200);
      expect(audit.body.total).toBe(1);
    });

    it("refuse un code entreprise déjà utilisé et n'enregistre aucun compte", async () => {
      const email = `dup-${uniq()}@x.test`;
      await expect(
        provisioning.provisionTenant({
          slug: acme.slug,
          legalName: 'Doublon',
          baseCurrency: 'HTG',
          ownerEmail: email,
          ownerFullName: 'X',
        }),
      ).rejects.toThrow();
      expect(await sql('SELECT 1 FROM users WHERE email = $1', [email])).toHaveLength(0);
    });

    it('le catalogue de permissions en base est identique à PERMISSIONS', async () => {
      const rows = await sql<{ code: string }>('SELECT code FROM permissions ORDER BY code');
      expect(rows.map((r) => r.code)).toEqual([...PERMISSIONS].sort());
    });
  });

  describe('authentification', () => {
    it('refuse sans jeton, avec un jeton invalide ou falsifié (401)', async () => {
      await request(http).get('/api/v1/auth/me').expect(401);
      await request(http).get('/api/v1/auth/me').set(bearer('abc.def.ghi')).expect(401);
      const tampered = acmeOwner.slice(0, -3) + (acmeOwner.endsWith('AAA') ? 'BBB' : 'AAA');
      await request(http).get('/api/v1/auth/me').set(bearer(tampered)).expect(401);
    });

    it('/auth/me renvoie le profil sans aucun secret', async () => {
      const res = await request(http).get('/api/v1/auth/me').set(bearer(acmeOwner)).expect(200);
      expect(res.body.user.email).toBe(acme.email);
      expect(res.body.tenantId).toBe(acme.tenantId);
      expect(JSON.stringify(res.body)).not.toMatch(/passwordHash|password_hash|scrypt/i);
    });

    it('réponse identique pour entreprise inconnue, e-mail inconnu et mauvais mot de passe', async () => {
      const a = await login({ slug: 'nexistepas', email: acme.email }, 'x').expect(401);
      const b = await login({ slug: acme.slug, email: 'inconnu@x.test' }, 'x').expect(401);
      const c = await login(acme, 'mauvais-mot-de-passe').expect(401);
      expect(a.body.error.code).toBe('invalid_credentials');
      const strip = (e: Record<string, unknown>) => ({ ...e, requestId: undefined });
      expect(strip(b.body.error)).toEqual(strip(a.body.error));
      expect(strip(c.body.error)).toEqual(strip(a.body.error));
    });

    it("un e-mail inconnu dans l'entreprise visée est refusé, même avec un mot de passe valide ailleurs", async () => {
      const res = await login({ slug: globex.slug, email: acme.email }, NEW_PASSWORD).expect(401);
      expect(res.body.error.code).toBe('invalid_credentials');
    });

    it('verrouille temporairement après des échecs répétés, même avec le bon mot de passe', async () => {
      const t = await provision('lock');
      for (let i = 0; i < 3; i++) await login(t, 'faux-mot-de-passe').expect(401);
      const locked = await login(t, t.tempPassword);
      expect(locked.status).toBe(429);
      expect(locked.body.error.code).toBe('account_locked');
      await sql("UPDATE users SET locked_until = now() - interval '1 minute' WHERE email = $1", [
        t.email,
      ]);
      await login(t, t.tempPassword).expect(200);
    });

    it('mot de passe temporaire : seules les routes autorisées fonctionnent avant changement', async () => {
      const t = await provision('mustchange');
      const l = await login(t, t.tempPassword).expect(200);
      const blocked = await request(http)
        .get('/api/v1/branches')
        .set(bearer(l.body.accessToken))
        .expect(403);
      expect(blocked.body.error.code).toBe('password_change_required');
      await request(http).get('/api/v1/auth/me').set(bearer(l.body.accessToken)).expect(200);
    });

    it('change-password : refuse un mauvais mot de passe actuel et un mot de passe faible', async () => {
      const t = await provision('chpw');
      const l = await login(t, t.tempPassword).expect(200);
      const h = bearer(l.body.accessToken);
      await request(http)
        .post('/api/v1/auth/change-password')
        .set(h)
        .send({ currentPassword: 'faux', newPassword: NEW_PASSWORD })
        .expect(400);
      await request(http)
        .post('/api/v1/auth/change-password')
        .set(h)
        .send({ currentPassword: t.tempPassword, newPassword: 'court' })
        .expect(400);
    });

    it("change-password révoque les autres sessions de l'utilisateur", async () => {
      const t = await provision('chpw2');
      const a = await login(t, t.tempPassword).expect(200);
      const b = await login(t, t.tempPassword).expect(200);
      await request(http)
        .post('/api/v1/auth/change-password')
        .set(bearer(a.body.accessToken))
        .send({ currentPassword: t.tempPassword, newPassword: NEW_PASSWORD })
        .expect(204);
      await request(http)
        .post('/api/v1/auth/refresh')
        .send({ refreshToken: b.body.refreshToken })
        .expect(401);
    });
  });

  describe('jetons de rafraîchissement', () => {
    it('rotation : le nouveau jeton fonctionne, le jeton renvoyé est différent', async () => {
      const l = await login(acme, NEW_PASSWORD).expect(200);
      const r = await request(http)
        .post('/api/v1/auth/refresh')
        .send({ refreshToken: l.body.refreshToken })
        .expect(200);
      expect(r.body.refreshToken).not.toBe(l.body.refreshToken);
      await request(http).get('/api/v1/auth/me').set(bearer(r.body.accessToken)).expect(200);
    });

    it('rejeu d’un ancien jeton après le délai de grâce : toute la famille est révoquée', async () => {
      const l = await login(acme, NEW_PASSWORD).expect(200);
      const r1 = await request(http)
        .post('/api/v1/auth/refresh')
        .send({ refreshToken: l.body.refreshToken })
        .expect(200);
      // Simule l'écoulement du délai de grâce sur l'ancienne session.
      await sql(
        "UPDATE refresh_sessions SET revoked_at = now() - interval '5 minutes' WHERE tenant_id = $1 AND revoked_at IS NOT NULL AND revoked_at > now() - interval '1 minute'",
        [acme.tenantId],
      );
      await request(http)
        .post('/api/v1/auth/refresh')
        .send({ refreshToken: l.body.refreshToken })
        .expect(401);
      // Le jeton légitime de la même famille est désormais révoqué aussi.
      await request(http)
        .post('/api/v1/auth/refresh')
        .send({ refreshToken: r1.body.refreshToken })
        .expect(401);
    });

    it('rejeu immédiat (course réseau) : refusé sans révoquer la famille', async () => {
      const l = await login(acme, NEW_PASSWORD).expect(200);
      const r1 = await request(http)
        .post('/api/v1/auth/refresh')
        .send({ refreshToken: l.body.refreshToken })
        .expect(200);
      await request(http)
        .post('/api/v1/auth/refresh')
        .send({ refreshToken: l.body.refreshToken })
        .expect(401);
      await request(http)
        .post('/api/v1/auth/refresh')
        .send({ refreshToken: r1.body.refreshToken })
        .expect(200);
    });

    it('logout révoque la session : accès et rafraîchissement refusés', async () => {
      const l = await login(acme, NEW_PASSWORD).expect(200);
      await request(http).post('/api/v1/auth/logout').set(bearer(l.body.accessToken)).expect(204);
      await request(http).get('/api/v1/auth/me').set(bearer(l.body.accessToken)).expect(401);
      await request(http)
        .post('/api/v1/auth/refresh')
        .send({ refreshToken: l.body.refreshToken })
        .expect(401);
    });

    it('un jeton forgé pour un autre tenant est refusé', async () => {
      const l = await login(acme, NEW_PASSWORD).expect(200);
      const forged = l.body.refreshToken.replace(acme.tenantId, globex.tenantId);
      await request(http).post('/api/v1/auth/refresh').send({ refreshToken: forged }).expect(401);
    });
  });

  describe('permissions et rôles', () => {
    it('un caissier ne peut ni gérer les utilisateurs ni lire le journal (403)', async () => {
      const cashier = await newUser(acmeOwner, acme, 'cashier');
      await request(http).get('/api/v1/users').set(bearer(cashier.token)).expect(403);
      await request(http).get('/api/v1/audit-logs').set(bearer(cashier.token)).expect(403);
      await request(http).get('/api/v1/branches').set(bearer(cashier.token)).expect(200);
      await request(http)
        .post('/api/v1/branches')
        .set(bearer(cashier.token))
        .send({ code: 'X1', name: 'Interdit' })
        .expect(403);
    });

    it('un administrateur ne peut pas accorder une permission qu’il ne possède pas', async () => {
      const admin = await newUser(acmeOwner, acme, 'admin');
      const roles = await request(http).get('/api/v1/roles').set(bearer(admin.token)).expect(200);
      const owner = roles.body.find((r: { code: string }) => r.code === 'owner');
      const cashier = roles.body.find((r: { code: string }) => r.code === 'cashier');
      // Création d'un utilisateur Propriétaire : escalade de privilèges.
      const esc = await request(http)
        .post('/api/v1/users')
        .set(bearer(admin.token))
        .send({ email: `esc-${uniq()}@x.test`, fullName: 'Esc', roleId: owner.id })
        .expect(403);
      expect(esc.body.error.code).toBe('privilege_escalation');
      // roles.manage absent pour admin.
      await request(http)
        .put(`/api/v1/roles/${cashier.id}/permissions`)
        .set(bearer(admin.token))
        .send({ permissions: ['sales.view'] })
        .expect(403);
    });

    it('le rôle Propriétaire est immuable ; un rôle personnalisé est créé, modifié puis supprimé', async () => {
      const roles = await request(http).get('/api/v1/roles').set(bearer(acmeOwner)).expect(200);
      const owner = roles.body.find((r: { code: string }) => r.code === 'owner');
      await request(http)
        .put(`/api/v1/roles/${owner.id}/permissions`)
        .set(bearer(acmeOwner))
        .send({ permissions: ['sales.view'] })
        .expect(403);
      const created = await request(http)
        .post('/api/v1/roles')
        .set(bearer(acmeOwner))
        .send({ name: 'Superviseur é', permissions: ['sales.view', 'reports.view'] })
        .expect(201);
      expect(created.body.code).toMatch(/^custom_/);
      await request(http)
        .put(`/api/v1/roles/${created.body.id}/permissions`)
        .set(bearer(acmeOwner))
        .send({ permissions: ['sales.view'] })
        .expect(200);
      await request(http)
        .put(`/api/v1/roles/${created.body.id}/permissions`)
        .set(bearer(acmeOwner))
        .send({ permissions: ['inconnue.perm'] })
        .expect(400);
      await request(http)
        .delete(`/api/v1/roles/${created.body.id}`)
        .set(bearer(acmeOwner))
        .expect(204);
      const sys = roles.body.find((r: { code: string }) => r.code === 'waiter');
      await request(http).delete(`/api/v1/roles/${sys.id}`).set(bearer(acmeOwner)).expect(403);
    });

    it('les permissions sont relues à chaque requête : modifier un rôle agit immédiatement', async () => {
      const mgr = await newUser(acmeOwner, acme, 'admin');
      await request(http).get('/api/v1/audit-logs').set(bearer(mgr.token)).expect(200);
      const roles = await request(http).get('/api/v1/roles').set(bearer(acmeOwner)).expect(200);
      const acc = roles.body.find((r: { code: string }) => r.code === 'admin');
      const rest = acc.permissions.filter((p: string) => p !== 'audit.view');
      await request(http)
        .put(`/api/v1/roles/${acc.id}/permissions`)
        .set(bearer(acmeOwner))
        .send({ permissions: rest })
        .expect(200);
      await request(http).get('/api/v1/audit-logs').set(bearer(mgr.token)).expect(403);
    });
  });

  describe('utilisateurs', () => {
    it('suspendre un utilisateur invalide immédiatement ses jetons', async () => {
      const u = await newUser(acmeOwner, acme, 'cashier');
      await request(http).get('/api/v1/branches').set(bearer(u.token)).expect(200);
      await request(http)
        .patch(`/api/v1/users/${u.id}`)
        .set(bearer(acmeOwner))
        .send({ status: 'suspended' })
        .expect(200);
      await request(http).get('/api/v1/branches').set(bearer(u.token)).expect(401);
      await login({ slug: acme.slug, email: u.email }, NEW_PASSWORD).expect(401);
    });

    it('protège le dernier propriétaire et interdit de se modifier soi-même', async () => {
      const me = await request(http).get('/api/v1/auth/me').set(bearer(acmeOwner)).expect(200);
      const self = await request(http)
        .patch(`/api/v1/users/${me.body.user.id}`)
        .set(bearer(acmeOwner))
        .send({ status: 'suspended' });
      expect([403, 409]).toContain(self.status);
    });

    it('réinitialisation : mot de passe temporaire, sessions révoquées, changement exigé', async () => {
      const u = await newUser(acmeOwner, acme, 'storekeeper');
      const reset = await request(http)
        .post(`/api/v1/users/${u.id}/reset-password`)
        .set(bearer(acmeOwner))
        .expect(200);
      expect(reset.body.temporaryPassword).toEqual(expect.any(String));
      await request(http).get('/api/v1/branches').set(bearer(u.token)).expect(401);
      await login({ slug: acme.slug, email: u.email }, NEW_PASSWORD).expect(401);
      const l = await login(
        { slug: acme.slug, email: u.email },
        reset.body.temporaryPassword,
      ).expect(200);
      expect(l.body.profile.mustChangePassword).toBe(true);
    });

    it('e-mail déjà pris dans la MÊME entreprise : 409', async () => {
      const roles = await request(http).get('/api/v1/roles').set(bearer(acmeOwner)).expect(200);
      const role = roles.body.find((r: { code: string }) => r.code === 'cashier');
      const res = await request(http)
        .post('/api/v1/users')
        .set(bearer(acmeOwner))
        .send({ email: acme.email, fullName: 'Doublon', roleId: role.id })
        .expect(409);
      expect(res.body.error.code).toBe('email_taken');
    });

    it('la liste ne contient jamais de secret', async () => {
      const res = await request(http).get('/api/v1/users').set(bearer(acmeOwner)).expect(200);
      expect(res.body.items.length).toBeGreaterThan(0);
      expect(JSON.stringify(res.body)).not.toMatch(/password_?hash|passwordHash|scrypt/i);
    });
  });

  describe('isolation entre entreprises (via l’API)', () => {
    it('chaque entreprise ne voit que ses propres utilisateurs, rôles et succursales', async () => {
      const a = await request(http).get('/api/v1/users').set(bearer(acmeOwner)).expect(200);
      const g = await request(http).get('/api/v1/users').set(bearer(globexOwner)).expect(200);
      const gEmails = g.body.items.map((u: { email: string }) => u.email);
      expect(gEmails).toEqual([globex.email]);
      expect(a.body.items.map((u: { email: string }) => u.email)).not.toContain(globex.email);

      const ar = await request(http).get('/api/v1/roles').set(bearer(acmeOwner)).expect(200);
      const gr = await request(http).get('/api/v1/roles').set(bearer(globexOwner)).expect(200);
      const arIds = new Set(ar.body.map((r: { id: string }) => r.id));
      expect(gr.body.some((r: { id: string }) => arIds.has(r.id))).toBe(false);
    });

    it("renvoie 404 pour les identifiants d'une autre entreprise (lecture et écriture)", async () => {
      const gUsers = await request(http).get('/api/v1/users').set(bearer(globexOwner)).expect(200);
      const gRoles = await request(http).get('/api/v1/roles').set(bearer(globexOwner)).expect(200);
      const gBranches = await request(http)
        .get('/api/v1/branches')
        .set(bearer(globexOwner))
        .expect(200);
      const gUserId = gUsers.body.items[0].id;
      const gRoleId = gRoles.body[0].id;
      const gBranchId = gBranches.body[0].id;

      await request(http)
        .patch(`/api/v1/users/${gUserId}`)
        .set(bearer(acmeOwner))
        .send({ status: 'suspended' })
        .expect(404);
      await request(http)
        .post(`/api/v1/users/${gUserId}/reset-password`)
        .set(bearer(acmeOwner))
        .expect(404);
      await request(http)
        .put(`/api/v1/roles/${gRoleId}/permissions`)
        .set(bearer(acmeOwner))
        .send({ permissions: ['sales.view'] })
        .expect(404);
      await request(http)
        .patch(`/api/v1/branches/${gBranchId}`)
        .set(bearer(acmeOwner))
        .send({ name: 'Piraté', version: 1 })
        .expect(404);
      // Création d'un utilisateur avec un rôle ou une succursale d'une autre entreprise.
      await request(http)
        .post('/api/v1/users')
        .set(bearer(acmeOwner))
        .send({ email: `x-${uniq()}@x.test`, fullName: 'X', roleId: gRoleId })
        .expect(404);
    });

    it('un champ tenantId fourni par le client est rejeté (jamais pris en compte)', async () => {
      await request(http)
        .post('/api/v1/branches')
        .set(bearer(acmeOwner))
        .send({ code: 'T1', name: 'Test', tenantId: globex.tenantId })
        .expect(400);
    });

    it("la révocation d'appareil d'une autre entreprise est impossible", async () => {
      const l = await login(globex, NEW_PASSWORD, { name: 'Caisse G', platform: 'android' }).expect(
        200,
      );
      await request(http)
        .post(`/api/v1/devices/${l.body.deviceId}/revoke`)
        .set(bearer(acmeOwner))
        .expect(404);
    });
  });

  describe('même e-mail dans plusieurs entreprises (identifiants par entreprise)', () => {
    it('comptes, mots de passe, verrouillage et réinitialisation sont indépendants', async () => {
      const email = `partage-${uniq()}@exemple.test`;
      const mk = async (label: string) => {
        const slug = `${label}-${uniq()}`;
        const r = await provisioning.provisionTenant({
          slug,
          legalName: label,
          baseCurrency: 'HTG',
          ownerEmail: email,
          ownerFullName: 'Même personne',
        });
        return { tenantId: r.tenantId, slug, email, tempPassword: r.temporaryPassword };
      };
      const x = await mk('xray');
      const y = await mk('yankee');
      expect(x.tempPassword).not.toBe(y.tempPassword);

      // Chaque mot de passe ne fonctionne que dans SON entreprise.
      await login(x, x.tempPassword).expect(200);
      await login(y, y.tempPassword).expect(200);
      await login(x, y.tempPassword).expect(401);
      await login(y, x.tempPassword).expect(401);

      // Le verrouillage d'un compte n'affecte pas l'autre.
      // 1 échec déjà enregistré ci-dessus + 2 = seuil (3) atteint.
      for (let i = 0; i < 2; i++) await login(x, 'faux-mot-de-passe').expect(401);
      expect((await login(x, x.tempPassword)).status).toBe(429);
      await login(y, y.tempPassword).expect(200);

      // Changer le mot de passe chez Y ne touche pas X.
      const ly = await login(y, y.tempPassword).expect(200);
      await request(http)
        .post('/api/v1/auth/change-password')
        .set(bearer(ly.body.accessToken))
        .send({ currentPassword: y.tempPassword, newPassword: NEW_PASSWORD })
        .expect(204);
      await login(y, NEW_PASSWORD).expect(200);
      await sql('UPDATE users SET locked_until = NULL WHERE email = $1', [email]);
      await login(x, x.tempPassword).expect(200);
      await login(x, NEW_PASSWORD).expect(401);
    });

    it("un administrateur ne peut pas réinitialiser le compte homonyme d'une autre entreprise", async () => {
      const shared = `homonyme-${uniq()}@exemple.test`;
      const roles = await request(http).get('/api/v1/roles').set(bearer(acmeOwner)).expect(200);
      const role = roles.body.find((r: { code: string }) => r.code === 'cashier');
      const groles = await request(http).get('/api/v1/roles').set(bearer(globexOwner)).expect(200);
      const grole = groles.body.find((r: { code: string }) => r.code === 'cashier');
      const a = await request(http)
        .post('/api/v1/users')
        .set(bearer(acmeOwner))
        .send({ email: shared, fullName: 'A', roleId: role.id })
        .expect(201);
      const g = await request(http)
        .post('/api/v1/users')
        .set(bearer(globexOwner))
        .send({ email: shared, fullName: 'G', roleId: grole.id })
        .expect(201);
      expect(g.body.user.id).not.toBe(a.body.user.id);

      // Acme tente d'agir sur l'identifiant du compte Globex : introuvable.
      await request(http)
        .post(`/api/v1/users/${g.body.user.id}/reset-password`)
        .set(bearer(acmeOwner))
        .expect(404);

      // Réinitialiser le compte Acme laisse intact le mot de passe temporaire de Globex.
      await request(http)
        .post(`/api/v1/users/${a.body.user.id}/reset-password`)
        .set(bearer(acmeOwner))
        .expect(200);
      await login({ slug: globex.slug, email: shared }, g.body.temporaryPassword).expect(200);
    });
  });

  describe('succursales et commerce', () => {
    it('concurrence optimiste : une version périmée donne 409', async () => {
      const created = await request(http)
        .post('/api/v1/branches')
        .set(bearer(acmeOwner))
        .send({ code: `B${uniq()}`.slice(0, 32), name: 'Nord' })
        .expect(201);
      const ok = await request(http)
        .patch(`/api/v1/branches/${created.body.id}`)
        .set(bearer(acmeOwner))
        .send({ name: 'Nord 2', version: created.body.version })
        .expect(200);
      expect(ok.body.version).toBe(created.body.version + 1);
      const stale = await request(http)
        .patch(`/api/v1/branches/${created.body.id}`)
        .set(bearer(acmeOwner))
        .send({ name: 'Nord 3', version: created.body.version })
        .expect(409);
      expect(stale.body.error.code).toBe('version_conflict');
    });

    it('code de succursale en double : 409', async () => {
      const code = `D${uniq()}`.slice(0, 32);
      await request(http)
        .post('/api/v1/branches')
        .set(bearer(acmeOwner))
        .send({ code, name: 'A' })
        .expect(201);
      const dup = await request(http)
        .post('/api/v1/branches')
        .set(bearer(acmeOwner))
        .send({ code, name: 'B' })
        .expect(409);
      expect(dup.body.error.code).toBe('branch_code_taken');
    });

    it('la devise de base est immuable via l’API ; les autres réglages sont modifiables', async () => {
      const b = await request(http).get('/api/v1/business').set(bearer(acmeOwner)).expect(200);
      expect(b.body.baseCurrency).toBe('HTG');
      await request(http)
        .patch('/api/v1/business')
        .set(bearer(acmeOwner))
        .send({ baseCurrency: 'USD', version: b.body.version })
        .expect(400);
      const ok = await request(http)
        .patch('/api/v1/business')
        .set(bearer(acmeOwner))
        .send({ timezone: 'America/Port-au-Prince', version: b.body.version })
        .expect(200);
      expect(ok.body.timezone).toBe('America/Port-au-Prince');
      await request(http)
        .patch('/api/v1/business')
        .set(bearer(acmeOwner))
        .send({ timezone: 'Mars/Olympus', version: ok.body.version })
        .expect(400);
    });
  });

  describe('appareils', () => {
    it('un appareil révoqué ne peut plus se connecter ni rafraîchir ; la révocation est idempotente et auditée', async () => {
      const l = await login(acme, NEW_PASSWORD, { name: 'Caisse 7', platform: 'android' }).expect(
        200,
      );
      const deviceId = l.body.deviceId as string;
      expect(deviceId).toEqual(expect.any(String));
      await request(http)
        .post(`/api/v1/devices/${deviceId}/revoke`)
        .set(bearer(acmeOwner))
        .expect(204);
      await request(http)
        .post(`/api/v1/devices/${deviceId}/revoke`)
        .set(bearer(acmeOwner))
        .expect(204);
      await request(http).get('/api/v1/auth/me').set(bearer(l.body.accessToken)).expect(401);
      await request(http)
        .post('/api/v1/auth/refresh')
        .send({ refreshToken: l.body.refreshToken })
        .expect(401);
      const again = await login(acme, NEW_PASSWORD, {
        id: deviceId,
        name: 'Caisse 7',
        platform: 'android',
      });
      expect(again.status).toBe(403);
      expect(again.body.error.code).toBe('device_revoked');
      const audit = await request(http)
        .get(`/api/v1/audit-logs?action=device.revoked&entityId=${deviceId}`)
        .set(bearer(acmeOwner))
        .expect(200);
      expect(audit.body.total).toBe(1);
    });

    it("l'identifiant d'appareil est attribué par le serveur (un id inconnu n'est pas adopté)", async () => {
      const fake = '11111111-1111-4111-8111-111111111111';
      const l = await login(acme, NEW_PASSWORD, {
        id: fake,
        name: 'Pirate',
        platform: 'web',
      }).expect(200);
      expect(l.body.deviceId).not.toBe(fake);
    });
  });

  describe('audit', () => {
    it('enregistre connexions, créations et changements sans aucun secret', async () => {
      const res = await request(http)
        .get('/api/v1/audit-logs?pageSize=100')
        .set(bearer(acmeOwner))
        .expect(200);
      const actions = new Set(res.body.items.map((i: { action: string }) => i.action));
      for (const a of [
        'auth.login',
        'user.created',
        'role.created',
        'branch.created',
        'business.updated',
      ]) {
        expect(actions).toContain(a);
      }
      expect(JSON.stringify(res.body)).not.toMatch(
        /temporaryPassword|passwordHash|scrypt\$|refreshToken|tokenHash/i,
      );
    });

    it("le journal d'une entreprise est invisible pour l'autre", async () => {
      const g = await request(http)
        .get('/api/v1/audit-logs?pageSize=100')
        .set(bearer(globexOwner))
        .expect(200);
      expect(g.body.items.every((i: { action: string }) => i.action !== 'role.created')).toBe(true);
    });
  });

  describe('base de données', () => {
    it("une appartenance ne peut référencer qu'un compte de SON entreprise (clé composite)", async () => {
      const [m] = await sql<{ user_id: string }>(
        'SELECT user_id FROM memberships WHERE tenant_id = $1 LIMIT 1',
        [acme.tenantId],
      );
      const [gRole] = await sql<{ id: string }>(
        'SELECT id FROM roles WHERE tenant_id = $1 LIMIT 1',
        [globex.tenantId],
      );
      await expect(
        sql('INSERT INTO memberships (tenant_id, user_id, role_id, status) VALUES ($1,$2,$3,$4)', [
          globex.tenantId,
          m.user_id,
          gRole.id,
          'active',
        ]),
      ).rejects.toThrow(/memberships_tenant_id_user_id_fkey/);
    });

    it('la table users est sous RLS : sans contexte tenant, aucun compte visible', async () => {
      const client = new Client({ connectionString: dbState().appUrl });
      await client.connect();
      try {
        expect((await client.query('SELECT id FROM users')).rows).toHaveLength(0);
        await client.query("SELECT set_config('app.tenant_id', $1, false)", [acme.tenantId]);
        const rows = (await client.query('SELECT tenant_id FROM users')).rows;
        expect(rows.length).toBeGreaterThan(0);
        expect(rows.every((r) => r.tenant_id === acme.tenantId)).toBe(true);
      } finally {
        await client.end();
      }
    });

    it('le rôle applicatif ne peut pas modifier le catalogue de permissions', async () => {
      const state = dbState();
      const client = new Client({ connectionString: state.appUrl });
      await client.connect();
      try {
        await expect(
          client.query("INSERT INTO permissions (code, description) VALUES ('x.y','z')"),
        ).rejects.toThrow(/permission denied/);
        await expect(client.query('DELETE FROM permissions')).rejects.toThrow(/permission denied/);
      } finally {
        await client.end();
      }
    });

    it('sans slug, la politique de recherche par slug ne révèle aucun tenant', async () => {
      const client = new Client({ connectionString: dbState().appUrl });
      await client.connect();
      try {
        expect((await client.query('SELECT id FROM tenants')).rows).toHaveLength(0);
        await client.query("SELECT set_config('app.tenant_slug', $1, false)", [acme.slug]);
        expect((await client.query('SELECT slug FROM tenants')).rows.map((r) => r.slug)).toEqual([
          acme.slug,
        ]);
        await expect(client.query("UPDATE tenants SET legal_name = 'x'")).resolves.toMatchObject({
          rowCount: 0,
        });
      } finally {
        await client.end();
      }
    });
  });
});
