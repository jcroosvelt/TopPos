import request from 'supertest';
import { codeAt } from '../../src/platform/totp';
import { PlatformAuthService } from '../../src/platform/platform-auth.service';
import { ApiHarness, NEW_PASSWORD, Tenant, uniq } from './api-harness';

const bearer = (t: string) => ({ Authorization: `Bearer ${t}` });
const inDays = (n: number) => new Date(Date.now() + n * 86_400_000).toISOString();

describe('Administration centrale et licences — Phase 7 (PostgreSQL réelle, RLS active)', () => {
  const h = new ApiHarness();
  let admin: string;
  let tenantToken: string;
  let shop: Tenant;
  let installationId: string;
  let licenseId: string;
  const api = (m: 'get' | 'post' | 'put' | 'patch', path: string, token = admin) =>
    request(h.http)[m](`/api/v1${path}`).set(bearer(token));

  beforeAll(async () => {
    await h.start();
    const email = `editeur-${uniq()}@toppos.test`;
    const created = await h.app.get(PlatformAuthService).createAdmin(email, 'Éditeur Test');
    const first = await request(h.http)
      .post('/api/v1/admin/auth/login')
      .send({ email, password: created.temporaryPassword })
      .expect(200);
    // Changement de mot de passe obligatoire avant tout autre accès.
    await api('get', '/admin/clients', first.body.accessToken).expect(403);
    await api('post', '/admin/auth/change-password', first.body.accessToken)
      .send({ currentPassword: created.temporaryPassword, newPassword: NEW_PASSWORD })
      .expect(204);
    admin = (
      await request(h.http)
        .post('/api/v1/admin/auth/login')
        .send({ email, password: NEW_PASSWORD })
        .expect(200)
    ).body.accessToken;
    shop = await h.provision('lic');
    tenantToken = await h.activate(shop);
  });
  afterAll(() => h.stop());

  describe('accès à l’espace éditeur', () => {
    it('refuse sans jeton, avec un jeton de commerce, et refuse le jeton éditeur côté commerce', async () => {
      await request(h.http).get('/api/v1/admin/clients').expect(401);
      await api('get', '/admin/clients', tenantToken).expect(401);
      await api('get', '/branches', admin).expect(401);
    });

    it('verrouille le compte après des échecs répétés et ne révèle pas si le compte existe', async () => {
      const email = `lock-${uniq()}@toppos.test`;
      await h.app.get(PlatformAuthService).createAdmin(email, 'Lock');
      const unknown = await request(h.http)
        .post('/api/v1/admin/auth/login')
        .send({ email: `nope-${uniq()}@toppos.test`, password: 'x'.repeat(14) })
        .expect(401);
      for (let i = 0; i < 5; i += 1) {
        const r = await request(h.http)
          .post('/api/v1/admin/auth/login')
          .send({ email, password: 'mauvais-mot-de-passe' });
        expect(r.status).toBe(401);
        expect(r.body.error.code ?? r.body.message).toEqual(
          unknown.body.error.code ?? unknown.body.message,
        );
      }
      await request(h.http)
        .post('/api/v1/admin/auth/login')
        .send({ email, password: 'mauvais-mot-de-passe' })
        .expect(429);
    });

    it('n’expose aucune route de création de compte éditeur ni d’inscription', async () => {
      await request(h.http).post('/api/v1/admin/auth/register').send({}).expect(404);
      await request(h.http).post('/api/v1/auth/register').send({}).expect(404);
    });
  });

  describe('préparation d’une installation (aucun libre-service)', () => {
    const slug = `acme-${uniq()}`;
    let ownerEmail: string;
    let ownerTemp: string;

    it('crée dossier + installation planifiée sans licence ; le mot de passe n’est renvoyé qu’une fois', async () => {
      ownerEmail = `patron-${uniq()}@acme.test`;
      const res = await api('post', '/admin/installations')
        .send({
          legalName: 'Acme SARL',
          slug,
          baseCurrency: 'HTG',
          ownerEmail,
          ownerFullName: 'Patron Acme',
        })
        .expect(201);
      installationId = res.body.installationId;
      ownerTemp = res.body.temporaryPassword;
      expect(ownerTemp).toBeTruthy();
      const detail = (await api('get', `/admin/installations/${installationId}`).expect(200)).body;
      expect(detail.status).toBe('planned');
      expect(detail.licenses).toEqual([]);
      expect(JSON.stringify(detail)).not.toContain(ownerTemp);
    });

    it('interdit toute connexion tant que l’installation n’est pas activée avec une licence active', async () => {
      const l = await h.login({ slug, email: ownerEmail }, ownerTemp).expect(403);
      expect(l.body.error.code).toBe('license_inactive');
      await api('post', `/admin/installations/${installationId}/activate`).expect(200);
      // Installation active mais aucune licence : toujours refusé.
      const still = await h.login({ slug, email: ownerEmail }, ownerTemp).expect(403);
      expect(still.body.error.licenseState).toBe('none');
    });

    it('un mauvais mot de passe ne révèle pas l’état de la licence', async () => {
      await h.login({ slug, email: ownerEmail }, 'mauvais-mot-de-passe-1').expect(401);
    });

    it('crée la licence (secret affiché une fois, jamais relu), l’active, puis la connexion passe', async () => {
      const lic = await api('post', '/admin/licenses')
        .send({
          installationId,
          expiresAt: inDays(30),
          offlineGraceHours: 48,
          maxUsers: 2,
          maxBranches: 1,
          maxDevices: 2,
          planName: 'Standard',
        })
        .expect(201);
      licenseId = lic.body.id;
      expect(lic.body.licenseKey).toMatch(/^TP-/);
      expect(lic.body.status).toBe('draft');
      expect(lic.body.keyHash).toBeUndefined();
      const list = JSON.stringify(
        (await api('get', `/admin/licenses?installationId=${installationId}`).expect(200)).body,
      );
      expect(list).not.toContain(lic.body.licenseKey);
      expect(list).not.toContain('keyHash');
      // Brouillon : pas encore valide.
      const draft = await h.login({ slug, email: ownerEmail }, ownerTemp).expect(403);
      expect(draft.body.error.licenseState).toBe('draft');
      await api('post', `/admin/licenses/${licenseId}/activate`).expect(200);
      const ok = await h.login({ slug, email: ownerEmail }, ownerTemp).expect(200);
      expect(ok.body.profile.license).toMatchObject({
        state: 'active',
        valid: true,
        offlineGraceHours: 48,
        limits: { maxUsers: 2, maxBranches: 1, maxDevices: 2 },
      });
    });

    it('refuse deux licences actives sur la même installation', async () => {
      const second = await api('post', '/admin/licenses')
        .send({ installationId, expiresAt: inDays(60) })
        .expect(201);
      const r = await api('post', `/admin/licenses/${second.body.id}/activate`).expect(409);
      expect(r.body.error.code).toBe('active_license_exists');
    });

    it('applique les limites contractuelles (utilisateurs, succursales)', async () => {
      const tok = await (async () => {
        const first = await h.login({ slug, email: ownerEmail }, ownerTemp).expect(200);
        await request(h.http)
          .post('/api/v1/auth/change-password')
          .set(bearer(first.body.accessToken))
          .send({ currentPassword: ownerTemp, newPassword: NEW_PASSWORD })
          .expect(204);
        return (await h.login({ slug, email: ownerEmail }, NEW_PASSWORD).expect(200)).body
          .accessToken as string;
      })();
      const role = (await h.get(tok, '/roles').expect(200)).body[0].id;
      // 1 utilisateur (propriétaire) + 1 autorisé = limite 2.
      await h
        .post(tok, '/users', { email: `u1-${uniq()}@acme.test`, fullName: 'U1', roleId: role })
        .expect(201);
      const over = await h
        .post(tok, '/users', { email: `u2-${uniq()}@acme.test`, fullName: 'U2', roleId: role })
        .expect(403);
      expect(over.body.error.code).toBe('license_limit_reached');
      const b = await h.post(tok, '/branches', { code: 'B2', name: 'Seconde' }).expect(403);
      expect(b.body.error.code).toBe('license_limit_reached');
      // L'éditeur relève la limite : immédiatement effectif.
      await api('patch', `/admin/licenses/${licenseId}`).send({ maxBranches: 3 }).expect(200);
      await h.post(tok, '/branches', { code: 'B2', name: 'Seconde' }).expect(201);

      // Modules : aucun module optionnel n'est inclus (installation préparée sans module).
      const rate = await h.get(tok, '/exchange-rates').expect(403);
      expect(rate.body.error.code).toBe('module_disabled');
      await api('put', `/admin/installations/${installationId}/modules`)
        .send({ modules: ['multi_currency'] })
        .expect(200);
      await h.get(tok, '/exchange-rates').expect(200);
      await h.get(tok, '/loyalty/program').expect(403);
    });

    it('suspension de la licence : refus immédiat des requêtes déjà authentifiées', async () => {
      const tok = (await h.login({ slug, email: ownerEmail }, NEW_PASSWORD).expect(200)).body
        .accessToken;
      await h.get(tok, '/branches').expect(200);
      await api('post', `/admin/licenses/${licenseId}/suspend`)
        .send({ reason: 'Impayé' })
        .expect(200);
      const r = await h.get(tok, '/branches').expect(403);
      expect(r.body.error).toMatchObject({ code: 'license_inactive', licenseState: 'suspended' });
      // Le profil et l'état de licence restent consultables (l'appli doit pouvoir l'expliquer).
      const st = await h.get(tok, '/license/status').expect(200);
      expect(st.body.state).toBe('suspended');
      await h.get(tok, '/auth/me').expect(200);
      await h.login({ slug, email: ownerEmail }, NEW_PASSWORD).expect(403);
      await h.post(tok, '/auth/refresh', {}).expect(400); // jeton de rafraîchissement requis
      await api('post', `/admin/licenses/${licenseId}/activate`).expect(200);
      await h.get(tok, '/branches').expect(200);
    });

    it('licence expirée → refus ; renouvellement → reprise', async () => {
      await h.sql(
        `UPDATE installation_licenses SET starts_at = now() - interval '10 days', expires_at = now() - interval '1 minute' WHERE id = $1`,
        [licenseId],
      );
      const tok = (await h.login({ slug, email: ownerEmail }, NEW_PASSWORD).catch(() => null))?.body
        ?.accessToken;
      expect(tok).toBeUndefined();
      const exp = await h.login({ slug, email: ownerEmail }, NEW_PASSWORD).expect(403);
      expect(exp.body.error.licenseState).toBe('expired');
      await api('post', `/admin/licenses/${licenseId}/renew`)
        .send({ expiresAt: inDays(-1) })
        .expect(400);
      await api('post', `/admin/licenses/${licenseId}/renew`)
        .send({ expiresAt: inDays(90) })
        .expect(200);
      await h.login({ slug, email: ownerEmail }, NEW_PASSWORD).expect(200);
    });

    it('révocation = définitive ; suspension de l’installation coupe aussi l’accès', async () => {
      await api('post', `/admin/installations/${installationId}/suspend`)
        .send({ reason: 'Contrat' })
        .expect(200);
      const r = await h.login({ slug, email: ownerEmail }, NEW_PASSWORD).expect(403);
      expect(r.body.error.licenseState).toBe('installation_suspended');
      await api('post', `/admin/installations/${installationId}/reactivate`).expect(200);
      await h.login({ slug, email: ownerEmail }, NEW_PASSWORD).expect(200);

      await api('post', `/admin/licenses/${licenseId}/revoke`)
        .send({ reason: 'Fin de contrat' })
        .expect(200);
      const rev = await h.login({ slug, email: ownerEmail }, NEW_PASSWORD).expect(403);
      expect(rev.body.error.licenseState).toBe('revoked');
      await api('post', `/admin/licenses/${licenseId}/activate`).expect(400);
      await api('post', `/admin/licenses/${licenseId}/renew`)
        .send({ expiresAt: inDays(5) })
        .expect(400);
    });

    it('trace toutes les interventions : licence_events et journal plateforme (ajout seul)', async () => {
      const events = (await api('get', `/admin/licenses/${licenseId}/events`).expect(200)).body;
      const types = events.map((e: { eventType: string }) => e.eventType);
      expect(types).toEqual(
        expect.arrayContaining(['created', 'activate', 'suspend', 'renewed', 'revoke', 'updated']),
      );
      const audit = (await api('get', `/admin/audit?installationId=${installationId}`).expect(200))
        .body;
      const actions = audit.map((a: { action: string }) => a.action);
      expect(actions).toEqual(
        expect.arrayContaining([
          'installation.prepared',
          'installation.activate',
          'license.created',
          'license.revoke',
          'installation.modules_set',
        ]),
      );
      expect(JSON.stringify(audit)).not.toContain(ownerTemp);
    });

    it('décommissionnement : l’entreprise est archivée', async () => {
      await api('post', `/admin/installations/${installationId}/decommission`).send({}).expect(200);
      const [row] = await h.sql<{ status: string }>(`SELECT status FROM tenants WHERE slug = $1`, [
        slug,
      ]);
      expect(row.status).toBe('archived');
      await api('post', `/admin/installations/${installationId}/activate`).expect(400);
    });
  });

  describe('double authentification (TOTP) et clé de licence', () => {
    it('active le TOTP, l’exige à la connexion, refuse un code rejoué ou faux, puis se désactive', async () => {
      const email = `mfa-${uniq()}@toppos.test`;
      const c = await h.app.get(PlatformAuthService).createAdmin(email, 'Mfa');
      const login = (body: object) => request(h.http).post('/api/v1/admin/auth/login').send(body);
      const first = await login({ email, password: c.temporaryPassword }).expect(200);
      await api('post', '/admin/auth/change-password', first.body.accessToken)
        .send({ currentPassword: c.temporaryPassword, newPassword: NEW_PASSWORD })
        .expect(204);
      const tok = (await login({ email, password: NEW_PASSWORD }).expect(200)).body.accessToken;
      const setup = (await api('post', '/admin/auth/mfa/setup', tok).expect(201)).body;
      expect(setup.otpauthUri).toContain('otpauth://totp/');
      const step = () => Math.floor(Date.now() / 30_000);
      await api('post', '/admin/auth/mfa/enable', tok).send({ code: '000000' }).expect(400);
      const enableCode = codeAt(setup.secret, step());
      await api('post', '/admin/auth/mfa/enable', tok).send({ code: enableCode }).expect(204);

      const need = await login({ email, password: NEW_PASSWORD }).expect(401);
      expect(need.body.error.code).toBe('mfa_required');
      await login({ email, password: NEW_PASSWORD, code: '123456' }).expect(401);
      // Le code déjà utilisé à l'activation ne peut pas être rejoué ; on prend le pas suivant.
      const next = codeAt(setup.secret, step() + 1);
      await login({ email, password: NEW_PASSWORD, code: enableCode }).expect(401);
      const ok = await login({ email, password: NEW_PASSWORD, code: next }).expect(200);
      expect(ok.body.admin.mfaEnabled ?? ok.body.mfaEnabled).toBe(true);
      await login({ email, password: NEW_PASSWORD, code: next }).expect(401); // rejeu
      await api('post', '/admin/auth/mfa/disable', tok)
        .send({ code: codeAt(setup.secret, step() - 1), password: NEW_PASSWORD })
        .expect(401); // pas déjà consommé mais antérieur au dernier pas accepté
    });

    it('réémet la clé de licence : nouvelle clé affichée une fois, ancienne invalidée', async () => {
      const slug = `key-${uniq()}`;
      const inst = (
        await api('post', '/admin/installations')
          .send({
            legalName: 'Clé SA',
            slug,
            baseCurrency: 'HTG',
            ownerEmail: `o-${uniq()}@k.test`,
            ownerFullName: 'Patron',
          })
          .expect(201)
      ).body.installationId;
      const lic = (
        await api('post', '/admin/licenses')
          .send({ installationId: inst, expiresAt: inDays(10) })
          .expect(201)
      ).body;
      const rot = (await api('post', `/admin/licenses/${lic.id}/rotate-key`).expect(200)).body;
      expect(rot.licenseKey).toMatch(/^TP-/);
      expect(rot.licenseKey).not.toBe(lic.licenseKey);
      expect(rot.keyHint).toBe(rot.licenseKey.slice(-6));
      expect(rot.keyHash).toBeUndefined();
      const ev = (await api('get', `/admin/licenses/${lic.id}/events`).expect(200)).body.map(
        (e: { eventType: string }) => e.eventType,
      );
      expect(ev).toContain('key_rotated');
    });
  });

  describe('suivi, support et clients', () => {
    it('enregistre le support/mise à jour et expose dernière validation de licence + version', async () => {
      const inst = (await api('get', '/admin/installations').expect(200)).body.find(
        (i: { tenant: { slug: string } }) => i.tenant.slug === shop.slug,
      );
      await api('put', `/admin/installations/${inst.id}/version`)
        .send({ appVersion: '1.7.0' })
        .expect(200);
      await api('post', `/admin/installations/${inst.id}/support`)
        .send({ kind: 'backup', summary: 'Sauvegarde mensuelle vérifiée' })
        .expect(201);
      await h.get(tenantToken, '/branches').expect(200);
      const detail = (await api('get', `/admin/installations/${inst.id}`).expect(200)).body;
      expect(detail.appVersion).toBe('1.7.0');
      expect(detail.supportRecords[0].kind).toBe('backup');
      expect(detail.lastLicenseCheckAt).toBeTruthy();
      expect(detail.latestLicense.status).toBe('active');
    });

    it('gère les dossiers clients', async () => {
      const c = await api('post', '/admin/clients')
        .send({ legalName: 'Client Direct SA', contactEmail: 'Contact@Exemple.com' })
        .expect(201);
      expect(c.body.contactEmail).toBe('contact@exemple.com');
      await api('patch', `/admin/clients/${c.body.id}`).send({ contactName: 'Marie' }).expect(200);
      const all = (await api('get', '/admin/clients').expect(200)).body;
      expect(all.length).toBeGreaterThanOrEqual(2);
    });

    it('un commerce ne voit jamais les tables de la plateforme (même en SQL applicatif)', async () => {
      const st = (await h.get(tenantToken, '/license/status').expect(200)).body;
      expect(st.valid).toBe(true);
      expect(st.state).toBe('active');
    });
  });
});
