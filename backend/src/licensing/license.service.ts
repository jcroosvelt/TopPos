import { ForbiddenException, Injectable } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { PrismaService, TenantTransaction } from '../prisma/prisma.service';
import { OPTIONAL_MODULE_CODES, OptionalModule } from './modules';

export type LicenseState =
  | 'active'
  | 'expired'
  | 'not_started'
  | 'suspended'
  | 'revoked'
  | 'draft'
  | 'none'
  | 'installation_suspended'
  | 'installation_inactive';

export interface LicenseStatus {
  state: LicenseState;
  /** Vrai seulement si l'installation est active ET la licence en cours de validité. */
  valid: boolean;
  expiresAt: Date | null;
  offlineGraceHours: number;
  limits: { maxBranches: number | null; maxDevices: number | null; maxUsers: number | null };
  modules: string[];
  /** Horodatage serveur de cette validation (point de départ de la tolérance hors ligne). */
  validatedAt: Date;
}

const MESSAGES: Record<LicenseState, string> = {
  active: 'Licence valide.',
  expired: 'La licence a expiré. Contactez votre revendeur TopPos pour la renouveler.',
  not_started: "La licence n'a pas encore commencé.",
  suspended: 'La licence est suspendue. Contactez votre revendeur TopPos.',
  revoked: 'La licence a été révoquée. Contactez votre revendeur TopPos.',
  draft: "La licence n'a pas encore été activée par l'éditeur.",
  none: "Aucune licence n'est attribuée à cette installation.",
  installation_suspended: "L'installation est suspendue. Contactez votre revendeur TopPos.",
  installation_inactive: "L'installation n'est pas encore activée par l'éditeur.",
};

/**
 * Validation de licence CÔTÉ SERVEUR (master prompt §3.3). Le statut transmis par l'application
 * n'est jamais cru : chaque requête authentifiée relit l'installation et la licence.
 */
@Injectable()
export class LicenseService {
  constructor(private readonly prisma: PrismaService) {}

  async statusFor(tenantId: string): Promise<LicenseStatus> {
    const now = new Date();
    const data = await this.prisma.withTenant(tenantId, async (tx) => {
      const installation = await tx.installation.findFirst({
        where: { tenantId },
        include: {
          modules: true,
          licenses: { orderBy: { createdAt: 'desc' } },
        },
      });
      return installation;
    });
    const empty = {
      expiresAt: null,
      offlineGraceHours: 72,
      limits: { maxBranches: null, maxDevices: null, maxUsers: null },
      modules: [] as string[],
      validatedAt: now,
    };
    if (!data) return { ...empty, state: 'none', valid: false };

    const active = data.licenses.find((l) => l.status === 'active');
    // Licence de référence : l'active ; sinon la plus récente déjà engagée (suspendue/révoquée/expirée),
    // sinon un brouillon.
    const lic = active ?? data.licenses.find((l) => l.status !== 'draft') ?? data.licenses[0];
    const modules = data.modules.filter((m) => m.enabled).map((m) => m.moduleCode);
    const base = lic
      ? {
          expiresAt: lic.expiresAt,
          offlineGraceHours: lic.offlineGraceHours,
          limits: {
            maxBranches: lic.maxBranches,
            maxDevices: lic.maxDevices,
            maxUsers: lic.maxUsers,
          },
          modules,
          validatedAt: now,
        }
      : { ...empty, modules };

    let state: LicenseState;
    if (data.status === 'suspended') state = 'installation_suspended';
    else if (data.status !== 'active') state = 'installation_inactive';
    else if (!lic) state = 'none';
    else if (lic.status === 'active') {
      if (lic.startsAt && lic.startsAt > now) state = 'not_started';
      else if (lic.expiresAt && lic.expiresAt <= now) state = 'expired';
      else state = 'active';
    } else state = lic.status as LicenseState;
    return { ...base, state, valid: state === 'active' };
  }

  /** Lève 403 `license_inactive` si l'installation n'est pas autorisée à fonctionner. */
  async assertActive(tenantId: string): Promise<LicenseStatus> {
    const status = await this.statusFor(tenantId);
    if (!status.valid) {
      throw new ForbiddenException({
        code: 'license_inactive',
        licenseState: status.state,
        message: MESSAGES[status.state],
      });
    }
    void this.recordCheck(tenantId);
    return status;
  }

  /** Dernière validation vue par le serveur (au plus une écriture toutes les 5 minutes). */
  private async recordCheck(tenantId: string): Promise<void> {
    try {
      await this.prisma.withPlatform(async (tx) => {
        await tx.$executeRaw`UPDATE installations SET last_license_check_at = now()
          WHERE tenant_id = ${tenantId}::uuid
            AND (last_license_check_at IS NULL OR last_license_check_at < now() - interval '5 minutes')`;
      });
    } catch {
      // Information de suivi seulement : ne bloque jamais une requête.
    }
  }

  async moduleEnabled(
    tx: TenantTransaction,
    tenantId: string,
    code: OptionalModule,
  ): Promise<boolean> {
    if (!OPTIONAL_MODULE_CODES.includes(code)) return true; // module de base
    const row = await tx.installationModule.findFirst({
      where: { installation: { tenantId }, moduleCode: code },
    });
    return row?.enabled === true;
  }

  /** Codes des modules activables inclus dans le contrat (une seule requête). */
  async enabledModules(tx: TenantTransaction, tenantId: string): Promise<Set<string>> {
    const rows = await tx.installationModule.findMany({
      where: { installation: { tenantId }, enabled: true },
      select: { moduleCode: true },
    });
    return new Set(rows.map((r) => r.moduleCode));
  }

  async assertModule(tx: TenantTransaction, tenantId: string, code: OptionalModule): Promise<void> {
    await this.assertAnyModule(tx, tenantId, [code]);
  }

  /** Lève 403 `module_disabled` si aucun des modules cités n'est inclus. */
  async assertAnyModule(
    tx: TenantTransaction,
    tenantId: string,
    codes: OptionalModule[],
  ): Promise<void> {
    const enabled = await this.enabledModules(tx, tenantId);
    if (!codes.some((c) => enabled.has(c))) {
      throw new ForbiddenException({
        code: 'module_disabled',
        module: codes[0],
        message: "Ce module n'est pas inclus dans votre contrat.",
      });
    }
  }

  /** Refuse la création d'une ressource au-delà de la limite contractuelle (si elle existe). */
  async assertWithinLimit(
    tx: TenantTransaction,
    tenantId: string,
    kind: 'branches' | 'devices' | 'users',
  ): Promise<void> {
    const lic = await tx.installationLicense.findFirst({
      where: { status: 'active', installation: { tenantId } },
    });
    const limit =
      kind === 'branches' ? lic?.maxBranches : kind === 'devices' ? lic?.maxDevices : lic?.maxUsers;
    if (limit === null || limit === undefined) return;
    const count =
      kind === 'branches'
        ? await tx.branch.count({ where: { tenantId, isActive: true } })
        : kind === 'devices'
          ? await tx.device.count({ where: { tenantId, status: 'active' } })
          : await tx.user.count({ where: { tenantId, status: 'active' } });
    if (count >= limit) {
      throw new ForbiddenException({
        code: 'license_limit_reached',
        limit: kind,
        max: limit,
        message: `Limite contractuelle atteinte (${limit} maximum). Contactez votre revendeur TopPos.`,
      });
    }
  }
}

export type { Prisma };
