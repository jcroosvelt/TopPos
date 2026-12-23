import { Inject, Injectable, Logger, OnModuleDestroy } from '@nestjs/common';
import { PrismaPg } from '@prisma/adapter-pg';
import { Prisma, PrismaClient } from '@prisma/client';
import { APP_ENV, AppEnv } from '../config/env';

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export type TenantTransaction = Prisma.TransactionClient;

/**
 * Accès base de données. La connexion est paresseuse (compatible serverless) :
 * aucune connexion n'est ouverte au démarrage.
 *
 * L'isolation multi-tenant repose sur deux couches complémentaires :
 *  1. le filtrage explicite `tenantId` dans chaque requête métier (côté serveur) ;
 *  2. Row-Level Security PostgreSQL, activée via {@link withTenant}.
 */
@Injectable()
export class PrismaService extends PrismaClient implements OnModuleDestroy {
  private readonly logger = new Logger(PrismaService.name);

  constructor(@Inject(APP_ENV) env: AppEnv) {
    super({
      adapter: new PrismaPg({ connectionString: env.DATABASE_URL, max: env.DB_POOL_MAX }),
      // Pic d'activité : attendre une connexion libre plutôt que d'échouer au bout de 2 s.
      transactionOptions: { maxWait: 10_000, timeout: 20_000 },
    });
  }

  /**
   * Exécute `work` dans une transaction dont le contexte RLS est fixé au tenant
   * donné. `set_config(..., true)` limite le réglage à la transaction : il ne
   * peut pas fuiter vers une autre requête via le pool de connexions.
   */
  async withTenant<T>(tenantId: string, work: (tx: TenantTransaction) => Promise<T>): Promise<T> {
    if (!UUID_PATTERN.test(tenantId)) {
      throw new Error('tenantId invalide : un UUID est attendu');
    }
    return this.$transaction(async (tx) => {
      await tx.$executeRaw`SELECT set_config('app.tenant_id', ${tenantId}, true)`;
      return work(tx);
    });
  }

  /**
   * Contexte de l'éditeur (administration centrale) : lève la RLS des tables de la plateforme pour
   * CETTE transaction seulement. À n'appeler que depuis du code déjà authentifié comme éditeur
   * (garde `PlatformGuard`) ou depuis les vérifications internes de licence.
   */
  async withPlatform<T>(work: (tx: TenantTransaction) => Promise<T>): Promise<T> {
    return this.$transaction(async (tx) => {
      await tx.$executeRaw`SELECT set_config('app.platform', 'on', true)`;
      return work(tx);
    });
  }

  /**
   * Résout le code entreprise saisi à la connexion en identifiant de tenant (avant authentification).
   * Repose sur la politique RLS `tenant_slug_lookup` : seule la ligne du tenant ACTIF portant
   * exactement ce slug est visible, en lecture seule.
   */
  async resolveTenantId(slug: string): Promise<string | null> {
    if (!/^[a-z0-9]+(-[a-z0-9]+)*$/.test(slug) || slug.length > 63) return null;
    return this.$transaction(async (tx) => {
      await tx.$executeRaw`SELECT set_config('app.tenant_slug', ${slug}, true)`;
      const tenant = await tx.tenant.findFirst({ where: { slug }, select: { id: true } });
      return tenant?.id ?? null;
    });
  }

  /** Vérifie la connectivité de la base (utilisé par la sonde de disponibilité). */
  async ping(): Promise<void> {
    await this.$queryRaw`SELECT 1`;
  }

  async onModuleDestroy(): Promise<void> {
    await this.$disconnect().catch((error: unknown) => {
      this.logger.warn(`Fermeture de la connexion : ${String(error)}`);
    });
  }
}
