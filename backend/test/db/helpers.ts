import { randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { parseEnv } from '../../src/config/env';
import { PrismaService } from '../../src/prisma/prisma.service';
import { STATE_FILE } from './global-setup';

export interface DbState {
  database: string;
  adminUrl: string;
  ownerUrl: string;
  appUrl: string;
}

export function dbState(): DbState {
  return JSON.parse(readFileSync(STATE_FILE, 'utf8')) as DbState;
}

/** Service Prisma connecté avec le rôle applicatif (soumis à RLS), pool limité à 1 connexion. */
export function appPrisma(poolMax = 1): PrismaService {
  return new PrismaService(
    parseEnv({
      DATABASE_URL: dbState().appUrl,
      DB_POOL_MAX: String(poolMax),
      JWT_SECRET: 'x'.repeat(32),
    }),
  );
}

export interface TenantFixture {
  tenantId: string;
  businessId: string;
  branchId: string;
  deviceId: string;
}

/** Crée un tenant complet via le chemin applicatif (RLS active) — chaque tenant a des identifiants uniques. */
export async function createTenant(prisma: PrismaService, label: string): Promise<TenantFixture> {
  const tenantId = randomUUID();
  const suffix = tenantId.slice(0, 8);
  return prisma.withTenant(tenantId, async (tx) => {
    await tx.tenant.create({
      data: { id: tenantId, slug: `${label}-${suffix}`, legalName: `Société ${label}` },
    });
    const business = await tx.business.create({
      data: { tenantId, name: `Commerce ${label}`, baseCurrency: 'HTG' },
    });
    const branch = await tx.branch.create({
      data: { tenantId, businessId: business.id, code: 'MAIN', name: 'Principale' },
    });
    const device = await tx.device.create({
      data: { tenantId, branchId: branch.id, name: 'Caisse 1', platform: 'android' },
    });
    return { tenantId, businessId: business.id, branchId: branch.id, deviceId: device.id };
  });
}
