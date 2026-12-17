import { randomUUID } from 'node:crypto';
import { PrismaService } from '../../src/prisma/prisma.service';
import { appPrisma, createTenant, TenantFixture } from './helpers';

describe('Isolation multi-tenant (RLS PostgreSQL réelle, rôle non propriétaire)', () => {
  let prisma: PrismaService;
  let a: TenantFixture;
  let b: TenantFixture;

  beforeAll(async () => {
    prisma = appPrisma(1);
    a = await createTenant(prisma, 'alpha');
    b = await createTenant(prisma, 'bravo');
  });
  afterAll(async () => prisma.$disconnect());

  it('un tenant ne voit que ses propres lignes, table par table', async () => {
    const seenByA = await prisma.withTenant(a.tenantId, async (tx) => ({
      tenants: await tx.tenant.findMany(),
      businesses: await tx.business.findMany(),
      branches: await tx.branch.findMany(),
      devices: await tx.device.findMany(),
    }));
    expect(seenByA.tenants.map((t) => t.id)).toEqual([a.tenantId]);
    expect(seenByA.businesses.map((r) => r.id)).toEqual([a.businessId]);
    expect(seenByA.branches.map((r) => r.id)).toEqual([a.branchId]);
    expect(seenByA.devices.map((r) => r.id)).toEqual([a.deviceId]);
  });

  it('un tenant ne peut pas lire une ligne d’un autre tenant, même en connaissant son identifiant', async () => {
    const stolen = await prisma.withTenant(a.tenantId, (tx) =>
      tx.business.findUnique({ where: { id: b.businessId } }),
    );
    expect(stolen).toBeNull();
  });

  it('sans contexte tenant, aucune ligne n’est visible (échec fermé)', async () => {
    expect(await prisma.business.findMany()).toEqual([]);
    expect(await prisma.tenant.findMany()).toEqual([]);
    expect(await prisma.auditLog.findMany()).toEqual([]);
  });

  it('le contexte ne fuit pas vers la requête suivante sur la même connexion du pool', async () => {
    await prisma.withTenant(a.tenantId, (tx) => tx.business.findMany());
    // Pool = 1 connexion : cette requête réutilise la même connexion physique.
    expect(await prisma.business.findMany()).toEqual([]);
  });

  it('interdit d’écrire une ligne pour un autre tenant (WITH CHECK)', async () => {
    await expect(
      prisma.withTenant(a.tenantId, (tx) =>
        tx.business.create({ data: { tenantId: b.tenantId, name: 'Intrus', baseCurrency: 'USD' } }),
      ),
    ).rejects.toThrow();
  });

  it('interdit de déplacer une ligne existante vers un autre tenant', async () => {
    await expect(
      prisma.withTenant(
        a.tenantId,
        (tx) =>
          tx.$executeRaw`UPDATE businesses SET tenant_id = ${b.tenantId}::uuid WHERE id = ${a.businessId}::uuid`,
      ),
    ).rejects.toThrow();
  });

  it('les mises à jour et suppressions ne touchent aucune ligne d’un autre tenant', async () => {
    const updated = await prisma.withTenant(a.tenantId, (tx) =>
      tx.business.updateMany({ where: { id: b.businessId }, data: { name: 'Piraté' } }),
    );
    const deleted = await prisma.withTenant(a.tenantId, (tx) =>
      tx.business.deleteMany({ where: { id: b.businessId } }),
    );
    expect(updated.count).toBe(0);
    expect(deleted.count).toBe(0);
    const intact = await prisma.withTenant(b.tenantId, (tx) =>
      tx.business.findUniqueOrThrow({ where: { id: b.businessId } }),
    );
    expect(intact.name).toBe('Commerce bravo');
  });

  it('les clés étrangères composites interdisent de relier deux tenants', async () => {
    // La succursale appartient au tenant A mais cible le commerce du tenant B.
    await expect(
      prisma.withTenant(a.tenantId, (tx) =>
        tx.branch.create({
          data: { tenantId: a.tenantId, businessId: b.businessId, code: 'CROSS', name: 'Croisée' },
        }),
      ),
    ).rejects.toThrow(/foreign key|violates/i);
  });

  it('refuse un contexte tenant inventé : un tenant inexistant ne voit rien', async () => {
    const ghost = await prisma.withTenant(randomUUID(), (tx) => tx.business.findMany());
    expect(ghost).toEqual([]);
  });

  it('les audits et opérations de synchronisation sont isolés aussi', async () => {
    await prisma.withTenant(a.tenantId, (tx) =>
      tx.auditLog.create({
        data: { tenantId: a.tenantId, action: 'test.created', entityType: 'test' },
      }),
    );
    const seenByB = await prisma.withTenant(b.tenantId, (tx) => tx.auditLog.findMany());
    expect(seenByB).toEqual([]);
  });
});
