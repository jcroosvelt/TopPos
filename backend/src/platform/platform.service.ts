import { createHash, randomBytes } from 'node:crypto';
import {
  BadRequestException,
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { PrismaService, TenantTransaction } from '../prisma/prisma.service';
import { ProvisioningService } from '../provisioning/provisioning.service';
import {
  CreateClientDto,
  CreateInstallationDto,
  CreateLicenseDto,
  LimitsDto,
  SetModulesDto,
  SupportRecordDto,
  UpdateClientDto,
  UpdateLicenseDto,
} from './dto/platform.dto';
import { PlatformAuditService } from './platform-audit.service';
import type { PlatformAdminContext } from './platform.types';

const fail = (code: string, message: string) => new BadRequestException({ code, message });
const notFound = (what: string) => new NotFoundException(`${what} introuvable`);
const DAY = 86_400_000;

/** Administration centrale : toutes les opérations de l'éditeur (jamais accessibles à un commerce). */
@Injectable()
export class PlatformService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: PlatformAuditService,
    private readonly provisioning: ProvisioningService,
  ) {}

  // ───────────────────────────── Dossiers clients ─────────────────────────────

  listClients() {
    return this.prisma.withPlatform((tx) =>
      tx.clientCompany.findMany({
        orderBy: { createdAt: 'desc' },
        include: { _count: { select: { installations: true } } },
      }),
    );
  }

  async getClient(id: string) {
    const row = await this.prisma.withPlatform((tx) =>
      tx.clientCompany.findUnique({ where: { id }, include: { installations: true } }),
    );
    if (!row) throw notFound('Client');
    return row;
  }

  createClient(admin: PlatformAdminContext, dto: CreateClientDto) {
    return this.prisma.withPlatform(async (tx) => {
      const row = await tx.clientCompany.create({ data: dto });
      await this.audit.record(tx, {
        adminId: admin.id,
        action: 'client.created',
        entityType: 'client_company',
        entityId: row.id,
        details: { legalName: row.legalName },
        requestId: admin.requestId,
      });
      return row;
    });
  }

  async updateClient(admin: PlatformAdminContext, id: string, dto: UpdateClientDto) {
    return this.prisma.withPlatform(async (tx) => {
      const before = await tx.clientCompany.findUnique({ where: { id } });
      if (!before) throw notFound('Client');
      const row = await tx.clientCompany.update({ where: { id }, data: dto });
      await this.audit.record(tx, {
        adminId: admin.id,
        action: 'client.updated',
        entityType: 'client_company',
        entityId: id,
        details: { fields: Object.keys(dto) },
        requestId: admin.requestId,
      });
      return row;
    });
  }

  // ───────────────────────────── Installations ─────────────────────────────

  listInstallations() {
    return this.prisma.withPlatform(async (tx) => {
      const rows = await tx.installation.findMany({
        orderBy: { createdAt: 'desc' },
        include: {
          clientCompany: { select: { id: true, legalName: true } },
          tenant: { select: { slug: true, status: true } },
          licenses: { orderBy: { createdAt: 'desc' }, take: 1 },
          modules: true,
        },
      });
      return rows.map((r) => this.summarize(r));
    });
  }

  async getInstallation(id: string) {
    return this.prisma.withPlatform(async (tx) => {
      const row = await tx.installation.findUnique({
        where: { id },
        include: {
          clientCompany: true,
          tenant: { select: { slug: true, status: true } },
          licenses: { orderBy: { createdAt: 'desc' } },
          modules: true,
          supportRecords: { orderBy: { createdAt: 'desc' }, take: 50 },
        },
      });
      if (!row) throw notFound('Installation');
      return {
        ...this.summarize(row),
        licenses: row.licenses.map((l) => this.publicLicense(l)),
        supportRecords: row.supportRecords,
      };
    });
  }

  /**
   * Prépare une installation : crée l'entreprise (code, propriétaire) à l'état « planifiée », sans
   * licence ni accès. Rien n'est utilisable tant que l'éditeur n'a pas activé l'installation ET
   * une licence. Le mot de passe temporaire du propriétaire n'est renvoyé qu'ici, une seule fois.
   */
  async createInstallation(admin: PlatformAdminContext, dto: CreateInstallationDto) {
    const r = await this.provisioning.provisionTenant({
      slug: dto.slug,
      legalName: dto.legalName,
      baseCurrency: dto.baseCurrency,
      ownerEmail: dto.ownerEmail,
      ownerFullName: dto.ownerFullName,
      clientCompanyId: dto.clientCompanyId,
      environment: dto.environment,
      modules: dto.modules,
      activate: false,
    });
    await this.prisma.withPlatform((tx) =>
      this.audit.record(tx, {
        adminId: admin.id,
        action: 'installation.prepared',
        entityType: 'installation',
        entityId: r.installationId,
        installationId: r.installationId,
        details: { slug: r.slug, environment: dto.environment ?? 'production' },
        requestId: admin.requestId,
      }),
    );
    return {
      installationId: r.installationId,
      tenantId: r.tenantId,
      slug: r.slug,
      ownerUserId: r.ownerUserId,
      temporaryPassword: r.temporaryPassword,
    };
  }

  async setInstallationStatus(
    admin: PlatformAdminContext,
    id: string,
    action: 'activate' | 'suspend' | 'reactivate' | 'decommission',
    reason?: string,
  ) {
    return this.prisma.withPlatform(async (tx) => {
      const inst = await tx.installation.findUnique({ where: { id } });
      if (!inst) throw notFound('Installation');
      const allowed: Record<typeof action, string[]> = {
        activate: ['planned', 'provisioning'],
        suspend: ['active'],
        reactivate: ['suspended'],
        decommission: ['planned', 'provisioning', 'active', 'suspended'],
      };
      if (!allowed[action].includes(inst.status)) {
        throw fail(
          'invalid_transition',
          `Action « ${action} » impossible depuis l'état « ${inst.status} ».`,
        );
      }
      const status =
        action === 'suspend'
          ? 'suspended'
          : action === 'decommission'
            ? 'decommissioned'
            : 'active';
      const row = await tx.installation.update({
        where: { id },
        data: { status, suspendedReason: action === 'suspend' ? (reason ?? null) : null },
      });
      if (action === 'decommission') {
        await tx.tenant.update({ where: { id: inst.tenantId }, data: { status: 'archived' } });
        await tx.refreshSession.updateMany({
          where: { tenantId: inst.tenantId, revokedAt: null },
          data: { revokedAt: new Date() },
        });
      }
      await this.audit.record(tx, {
        adminId: admin.id,
        action: `installation.${action}`,
        entityType: 'installation',
        entityId: id,
        installationId: id,
        details: { from: inst.status, to: status, reason: reason ?? null },
        requestId: admin.requestId,
      });
      return { id: row.id, status: row.status };
    });
  }

  async setModules(admin: PlatformAdminContext, id: string, dto: SetModulesDto) {
    return this.prisma.withPlatform(async (tx) => {
      const inst = await tx.installation.findUnique({ where: { id } });
      if (!inst) throw notFound('Installation');
      await tx.installationModule.deleteMany({ where: { installationId: id } });
      if (dto.modules.length > 0) {
        await tx.installationModule.createMany({
          data: dto.modules.map((moduleCode) => ({ installationId: id, moduleCode })),
        });
      }
      await this.audit.record(tx, {
        adminId: admin.id,
        action: 'installation.modules_set',
        entityType: 'installation',
        entityId: id,
        installationId: id,
        details: { modules: dto.modules },
        requestId: admin.requestId,
      });
      return { modules: dto.modules };
    });
  }

  async setAppVersion(admin: PlatformAdminContext, id: string, appVersion: string) {
    return this.prisma.withPlatform(async (tx) => {
      if (!(await tx.installation.findUnique({ where: { id } }))) throw notFound('Installation');
      await tx.installation.update({ where: { id }, data: { appVersion } });
      await this.audit.record(tx, {
        adminId: admin.id,
        action: 'installation.version_set',
        entityType: 'installation',
        entityId: id,
        installationId: id,
        details: { appVersion },
        requestId: admin.requestId,
      });
      return { appVersion };
    });
  }

  async addSupportRecord(admin: PlatformAdminContext, id: string, dto: SupportRecordDto) {
    return this.prisma.withPlatform(async (tx) => {
      if (!(await tx.installation.findUnique({ where: { id } }))) throw notFound('Installation');
      const row = await tx.supportRecord.create({
        data: { installationId: id, adminId: admin.id, ...dto },
      });
      await this.audit.record(tx, {
        adminId: admin.id,
        action: 'support.recorded',
        entityType: 'support_record',
        entityId: row.id,
        installationId: id,
        details: { kind: dto.kind },
        requestId: admin.requestId,
      });
      return row;
    });
  }

  // ───────────────────────────── Licences ─────────────────────────────

  listLicenses(installationId?: string) {
    return this.prisma.withPlatform(async (tx) => {
      const rows = await tx.installationLicense.findMany({
        where: installationId ? { installationId } : undefined,
        orderBy: { createdAt: 'desc' },
        take: 200,
      });
      return rows.map((l) => this.publicLicense(l));
    });
  }

  /** Crée une licence (brouillon). Le secret n'est renvoyé qu'ici : seul son hash est conservé. */
  async createLicense(admin: PlatformAdminContext, dto: CreateLicenseDto) {
    const startsAt = dto.startsAt ? new Date(dto.startsAt) : new Date();
    const expiresAt = new Date(dto.expiresAt);
    if (expiresAt <= startsAt) throw fail('invalid_period', "L'échéance doit suivre le début.");
    const secret = `TP-${randomBytes(18).toString('base64url')}`;
    return this.prisma.withPlatform(async (tx) => {
      const inst = await tx.installation.findUnique({ where: { id: dto.installationId } });
      if (!inst) throw notFound('Installation');
      if (inst.status === 'decommissioned')
        throw fail('invalid_transition', 'Installation désactivée.');
      const row = await tx.installationLicense.create({
        data: {
          installationId: dto.installationId,
          status: 'draft',
          keyHash: createHash('sha256').update(secret).digest('hex'),
          keyHint: secret.slice(-6),
          startsAt,
          expiresAt,
          offlineGraceHours: dto.offlineGraceHours ?? 72,
          maxBranches: dto.maxBranches ?? null,
          maxDevices: dto.maxDevices ?? null,
          maxUsers: dto.maxUsers ?? null,
          planName: dto.planName ?? null,
        },
      });
      await this.event(tx, admin, row.id, inst.id, 'created', {
        expiresAt,
        planName: dto.planName,
      });
      return { ...this.publicLicense(row), licenseKey: secret };
    });
  }

  async updateLicense(admin: PlatformAdminContext, id: string, dto: UpdateLicenseDto) {
    return this.prisma.withPlatform(async (tx) => {
      const lic = await this.load(tx, id);
      if (lic.status === 'revoked') throw fail('invalid_transition', 'Licence révoquée.');
      const data: Prisma.InstallationLicenseUpdateInput = {};
      for (const k of [
        'maxBranches',
        'maxDevices',
        'maxUsers',
        'offlineGraceHours',
        'planName',
      ] as const) {
        if (dto[k] !== undefined) (data as Record<string, unknown>)[k] = dto[k];
      }
      const row = await tx.installationLicense.update({ where: { id }, data });
      await this.event(tx, admin, id, lic.installationId, 'updated', dto as LimitsDto);
      return this.publicLicense(row);
    });
  }

  /** Réémet la clé (licences de reprise sans clé connue, perte, fuite) : l'ancienne n'est plus valable. */
  async rotateLicenseKey(admin: PlatformAdminContext, id: string) {
    const secret = `TP-${randomBytes(18).toString('base64url')}`;
    return this.prisma.withPlatform(async (tx) => {
      const lic = await this.load(tx, id);
      if (lic.status === 'revoked') throw fail('invalid_transition', 'Licence révoquée.');
      const row = await tx.installationLicense.update({
        where: { id },
        data: {
          keyHash: createHash('sha256').update(secret).digest('hex'),
          keyHint: secret.slice(-6),
        },
      });
      await this.event(tx, admin, id, lic.installationId, 'key_rotated', {});
      return { ...this.publicLicense(row), licenseKey: secret };
    });
  }

  async activateLicense(admin: PlatformAdminContext, id: string) {
    return this.transition(admin, id, 'activate', ['draft', 'suspended'], 'active');
  }
  suspendLicense(admin: PlatformAdminContext, id: string, reason?: string) {
    return this.transition(admin, id, 'suspend', ['active'], 'suspended', reason);
  }
  revokeLicense(admin: PlatformAdminContext, id: string, reason?: string) {
    return this.transition(
      admin,
      id,
      'revoke',
      ['draft', 'active', 'suspended'],
      'revoked',
      reason,
    );
  }

  async renewLicense(admin: PlatformAdminContext, id: string, expiresAtIso: string) {
    const expiresAt = new Date(expiresAtIso);
    return this.prisma.withPlatform(async (tx) => {
      const lic = await this.load(tx, id);
      if (!['active', 'suspended'].includes(lic.status)) {
        throw fail('invalid_transition', 'Seule une licence active ou suspendue se renouvelle.');
      }
      if (expiresAt.getTime() <= Date.now() + DAY / 24) {
        throw fail('invalid_period', 'La nouvelle échéance doit être dans le futur.');
      }
      if (lic.startsAt && expiresAt <= lic.startsAt)
        throw fail('invalid_period', 'Échéance antérieure au début.');
      const row = await tx.installationLicense.update({ where: { id }, data: { expiresAt } });
      await this.event(tx, admin, id, lic.installationId, 'renewed', {
        from: lic.expiresAt,
        to: expiresAt,
      });
      return this.publicLicense(row);
    });
  }

  listLicenseEvents(id: string) {
    return this.prisma.withPlatform((tx) =>
      tx.licenseEvent.findMany({
        where: { licenseId: id },
        orderBy: { createdAt: 'desc' },
        take: 200,
      }),
    );
  }

  // ───────────────────────────── Audit ─────────────────────────────

  listAudit(installationId?: string, limit = 100) {
    return this.prisma.withPlatform((tx) =>
      tx.platformAuditLog.findMany({
        where: installationId ? { installationId } : undefined,
        orderBy: { createdAt: 'desc' },
        take: limit,
      }),
    );
  }

  // ───────────────────────────── Interne ─────────────────────────────

  private async load(tx: TenantTransaction, id: string) {
    const lic = await tx.installationLicense.findUnique({ where: { id } });
    if (!lic) throw notFound('Licence');
    return lic;
  }

  private async transition(
    admin: PlatformAdminContext,
    id: string,
    action: string,
    from: string[],
    to: 'active' | 'suspended' | 'revoked',
    reason?: string,
  ) {
    try {
      return await this.prisma.withPlatform(async (tx) => {
        const lic = await this.load(tx, id);
        if (!from.includes(lic.status)) {
          throw fail(
            'invalid_transition',
            `Action « ${action} » impossible depuis l'état « ${lic.status} ».`,
          );
        }
        if (to === 'active') {
          const inst = await tx.installation.findUniqueOrThrow({
            where: { id: lic.installationId },
          });
          if (inst.status === 'decommissioned')
            throw fail('invalid_transition', 'Installation désactivée.');
        }
        const row = await tx.installationLicense.update({ where: { id }, data: { status: to } });
        await this.event(tx, admin, id, lic.installationId, action, {
          from: lic.status,
          to,
          reason: reason ?? null,
        });
        return this.publicLicense(row);
      });
    } catch (e) {
      if (e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002') {
        throw new ConflictException({
          code: 'active_license_exists',
          message:
            'Une autre licence est déjà active pour cette installation (suspendez ou révoquez-la d’abord).',
        });
      }
      throw e;
    }
  }

  private async event(
    tx: TenantTransaction,
    admin: PlatformAdminContext,
    licenseId: string,
    installationId: string,
    type: string,
    details: object,
  ) {
    const safe = JSON.parse(
      JSON.stringify({ ...details, adminId: admin.id }),
    ) as Prisma.InputJsonValue;
    await tx.licenseEvent.create({ data: { licenseId, eventType: type, details: safe } });
    await this.audit.record(tx, {
      adminId: admin.id,
      action: `license.${type}`,
      entityType: 'license',
      entityId: licenseId,
      installationId,
      details: safe,
      requestId: admin.requestId,
    });
  }

  /** La licence exposée ne contient jamais le hash de la clé. */
  private publicLicense<T extends { keyHash: string }>(l: T): Omit<T, 'keyHash'> {
    const { keyHash: _hash, ...rest } = l;
    void _hash;
    return rest;
  }

  private summarize(r: {
    id: string;
    status: string;
    environment: string;
    appVersion: string | null;
    lastLicenseCheckAt: Date | null;
    suspendedReason: string | null;
    createdAt: Date;
    clientCompany: { id: string; legalName: string };
    tenant: { slug: string; status: string };
    licenses: Array<{ keyHash: string; status: string; expiresAt: Date | null }>;
    modules: Array<{ moduleCode: string; enabled: boolean }>;
  }) {
    const lic = r.licenses[0];
    return {
      id: r.id,
      status: r.status,
      environment: r.environment,
      appVersion: r.appVersion,
      lastLicenseCheckAt: r.lastLicenseCheckAt,
      suspendedReason: r.suspendedReason,
      createdAt: r.createdAt,
      clientCompany: r.clientCompany,
      tenant: r.tenant,
      latestLicense: lic ? { status: lic.status, expiresAt: lic.expiresAt } : null,
      modules: r.modules.filter((m) => m.enabled).map((m) => m.moduleCode),
    };
  }
}
