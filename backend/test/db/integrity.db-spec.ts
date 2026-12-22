import { randomUUID } from 'node:crypto';
import { Client } from 'pg';
import { PrismaService, TenantTransaction } from '../../src/prisma/prisma.service';
import { appPrisma, createTenant, dbState, TenantFixture } from './helpers';

describe('Intégrité des données et immuabilité (PostgreSQL réelle)', () => {
  let prisma: PrismaService;
  let admin: Client;
  let a: TenantFixture;
  let b: TenantFixture;

  beforeAll(async () => {
    prisma = appPrisma(1);
    a = await createTenant(prisma, 'inta');
    b = await createTenant(prisma, 'intb');
    admin = new Client({ connectionString: dbState().ownerUrl });
    await admin.connect();
  });
  afterAll(async () => {
    await prisma.$disconnect();
    await admin.end();
  });

  describe('audit_logs en ajout seul', () => {
    it('autorise l’ajout', async () => {
      const log = await prisma.withTenant(a.tenantId, (tx) =>
        tx.auditLog.create({
          data: { tenantId: a.tenantId, action: 'price.changed', entityType: 'product' },
        }),
      );
      expect(log.id).toBeDefined();
    });

    it('le rôle applicatif ne peut ni modifier ni supprimer (privilèges)', async () => {
      await expect(
        prisma.withTenant(a.tenantId, (tx) =>
          tx.auditLog.updateMany({ data: { action: 'falsifié' } }),
        ),
      ).rejects.toThrow(/permission denied/i);
      await expect(prisma.withTenant(a.tenantId, (tx) => tx.auditLog.deleteMany())).rejects.toThrow(
        /permission denied/i,
      );
    });

    it('même un superutilisateur est bloqué par le trigger (UPDATE, DELETE, TRUNCATE)', async () => {
      await expect(admin.query(`UPDATE audit_logs SET action = 'x'`)).rejects.toThrow(/ajout seul/);
      await expect(admin.query(`DELETE FROM audit_logs`)).rejects.toThrow(/ajout seul/);
      await expect(admin.query(`TRUNCATE audit_logs`)).rejects.toThrow(/ajout seul/);
    });
  });

  describe('idempotence de la synchronisation', () => {
    const op = (f: TenantFixture, key: string) => ({
      tenantId: f.tenantId,
      branchId: f.branchId,
      deviceId: f.deviceId,
      idempotencyKey: key,
      operationType: 'sale.create',
      schemaVersion: 1,
      payload: { total: '100.0000', currency: 'HTG' },
      clientCreatedAt: new Date(),
    });

    it('rejette la répétition d’une même clé d’idempotence pour un tenant', async () => {
      const key = randomUUID();
      await prisma.withTenant(a.tenantId, (tx) => tx.syncOperation.create({ data: op(a, key) }));
      await expect(
        prisma.withTenant(a.tenantId, (tx) => tx.syncOperation.create({ data: op(a, key) })),
      ).rejects.toMatchObject({ code: 'P2002' });
      const rows = await prisma.withTenant(a.tenantId, (tx) =>
        tx.syncOperation.count({ where: { idempotencyKey: key } }),
      );
      expect(rows).toBe(1);
    });

    it('la même clé reste autorisée pour un autre tenant (espaces de clés indépendants)', async () => {
      const key = randomUUID();
      await prisma.withTenant(a.tenantId, (tx) => tx.syncOperation.create({ data: op(a, key) }));
      await expect(
        prisma.withTenant(b.tenantId, (tx) => tx.syncOperation.create({ data: op(b, key) })),
      ).resolves.toBeDefined();
    });

    it('refuse une clé trop courte et un compteur de tentatives négatif', async () => {
      await expect(
        prisma.withTenant(a.tenantId, (tx) => tx.syncOperation.create({ data: op(a, 'court') })),
      ).rejects.toThrow(/check constraint/i);
      await expect(
        prisma.withTenant(a.tenantId, (tx) =>
          tx.syncOperation.create({ data: { ...op(a, randomUUID()), attempts: -1 } }),
        ),
      ).rejects.toThrow(/check constraint/i);
    });

    it('refuse une opération rattachée à l’appareil d’un autre tenant', async () => {
      await expect(
        prisma.withTenant(a.tenantId, (tx) =>
          tx.syncOperation.create({ data: { ...op(a, randomUUID()), deviceId: b.deviceId } }),
        ),
      ).rejects.toThrow(/foreign key/i);
    });
  });

  describe('contraintes métier de base', () => {
    it('refuse un code devise invalide', async () => {
      await expect(
        prisma.withTenant(a.tenantId, (tx) =>
          tx.business.create({ data: { tenantId: a.tenantId, name: 'X', baseCurrency: 'htg' } }),
        ),
      ).rejects.toThrow(/check constraint/i);
    });

    it('refuse un code de succursale en double dans un tenant, mais l’accepte dans un autre', async () => {
      await expect(
        prisma.withTenant(a.tenantId, (tx) =>
          tx.branch.create({
            data: { tenantId: a.tenantId, businessId: a.businessId, code: 'MAIN', name: 'Doublon' },
          }),
        ),
      ).rejects.toMatchObject({ code: 'P2002' });
      // Les deux tenants de test possèdent déjà une succursale « MAIN » : pas de conflit entre eux.
      expect(a.branchId).not.toBe(b.branchId);
    });

    it('refuse un appareil révoqué sans date de révocation (et inversement)', async () => {
      await expect(
        prisma.withTenant(a.tenantId, (tx) =>
          tx.device.create({
            data: { tenantId: a.tenantId, name: 'R', platform: 'web', status: 'revoked' },
          }),
        ),
      ).rejects.toThrow(/check constraint/i);
      await expect(
        prisma.withTenant(a.tenantId, (tx) =>
          tx.device.create({
            data: {
              tenantId: a.tenantId,
              name: 'R2',
              platform: 'web',
              status: 'active',
              revokedAt: new Date(),
            },
          }),
        ),
      ).rejects.toThrow(/check constraint/i);
    });

    it('refuse un email non normalisé en minuscules', async () => {
      await expect(
        prisma.withTenant(a.tenantId, (tx) =>
          tx.user.create({
            data: {
              tenantId: a.tenantId,
              email: 'Owner@Example.com',
              passwordHash: 'hash',
              fullName: 'Owner',
            },
          }),
        ),
      ).rejects.toThrow(/check constraint/i);
    });

    it('interdit la suppression d’un tenant qui possède des données (RESTRICT)', async () => {
      await expect(
        prisma.withTenant(a.tenantId, (tx) => tx.tenant.delete({ where: { id: a.tenantId } })),
      ).rejects.toThrow(/foreign key/i);
    });
  });

  describe('administration centrale des licences', () => {
    const asPlatform = <T>(work: (tx: TenantTransaction) => Promise<T>) =>
      prisma.withPlatform(work);
    let installationId: string;
    let licenseId: string;

    it('autorise une seule licence active par installation', async () => {
      const company = await asPlatform((tx) =>
        tx.clientCompany.create({ data: { legalName: 'Client Test SA' } }),
      );
      const installation = await asPlatform((tx) =>
        tx.installation.create({ data: { clientCompanyId: company.id, tenantId: a.tenantId } }),
      );
      installationId = installation.id;
      const license = (status: 'active' | 'draft') => ({
        installationId: installation.id,
        status,
        keyHash: randomUUID().replace(/-/g, ''),
      });
      licenseId = (
        await asPlatform((tx) => tx.installationLicense.create({ data: license('active') }))
      ).id;
      await asPlatform((tx) => tx.installationLicense.create({ data: license('draft') }));
      await expect(
        asPlatform((tx) => tx.installationLicense.create({ data: license('active') })),
      ).rejects.toMatchObject({ code: 'P2002' });
    });

    it('refuse une période de licence incohérente', async () => {
      await expect(
        asPlatform((tx) =>
          tx.installationLicense.create({
            data: {
              installationId,
              keyHash: randomUUID().replace(/-/g, ''),
              startsAt: new Date('2027-01-02T00:00:00Z'),
              expiresAt: new Date('2027-01-01T00:00:00Z'),
            },
          }),
        ),
      ).rejects.toThrow(/check constraint/i);
    });

    it('license_events est en ajout seul', async () => {
      const event = await asPlatform((tx) =>
        tx.licenseEvent.create({
          data: { licenseId, eventType: 'license.activated', details: { by: 'editor' } },
        }),
      );
      await expect(
        asPlatform((tx) =>
          tx.licenseEvent.update({ where: { id: event.id }, data: { eventType: 'x' } }),
        ),
      ).rejects.toThrow(/permission denied/i);
      await expect(admin.query(`DELETE FROM license_events`)).rejects.toThrow(/ajout seul/);
    });

    it('les tables de la plateforme sont invisibles sans contexte éditeur', async () => {
      await expect(prisma.clientCompany.findMany()).resolves.toEqual([]);
      await expect(prisma.platformAdmin.findMany()).resolves.toEqual([]);
      await expect(prisma.clientCompany.create({ data: { legalName: 'Intrus' } })).rejects.toThrow(
        /row-level security/i,
      );
    });

    it('un commerce lit SA licence mais pas celle des autres, et ne peut pas la modifier', async () => {
      const own = await prisma.withTenant(a.tenantId, (tx) => tx.installationLicense.findMany());
      expect(own.map((l) => l.id)).toContain(licenseId);
      const other = await prisma.withTenant(b.tenantId, (tx) => tx.installationLicense.findMany());
      expect(other.map((l) => l.id)).not.toContain(licenseId);
      const upd = await prisma.withTenant(a.tenantId, (tx) =>
        tx.installationLicense.updateMany({ data: { maxUsers: 9999 } }),
      );
      expect(upd.count).toBe(0);
    });

    it('platform_audit_logs et support_records sont en ajout seul', async () => {
      const log = await asPlatform((tx) =>
        tx.platformAuditLog.create({ data: { action: 'x', entityType: 'license' } }),
      );
      await expect(
        asPlatform((tx) =>
          tx.platformAuditLog.update({ where: { id: log.id }, data: { action: 'y' } }),
        ),
      ).rejects.toThrow(/permission denied/i);
      await expect(admin.query(`DELETE FROM platform_audit_logs`)).rejects.toThrow(/ajout seul/);
      const rec = await asPlatform((tx) =>
        tx.supportRecord.create({ data: { installationId, kind: 'note', summary: 'Test' } }),
      );
      await expect(
        asPlatform((tx) =>
          tx.supportRecord.update({ where: { id: rec.id }, data: { summary: 'Modifié' } }),
        ),
      ).rejects.toThrow(/permission denied/i);
      await expect(admin.query(`DELETE FROM support_records`)).rejects.toThrow(/ajout seul/);
    });
  });

  describe('privilèges du rôle applicatif', () => {
    it('n’a aucun accès à l’historique des migrations', async () => {
      await expect(prisma.$queryRawUnsafe('SELECT * FROM _prisma_migrations')).rejects.toThrow(
        /permission denied/i,
      );
    });

    it('n’est ni superutilisateur ni autorisé à contourner la RLS', async () => {
      const rows = await prisma.$queryRaw<{ rolsuper: boolean; rolbypassrls: boolean }[]>`
        SELECT rolsuper, rolbypassrls FROM pg_roles WHERE rolname = current_user`;
      expect(rows[0]).toEqual({ rolsuper: false, rolbypassrls: false });
    });
  });
});
