import { randomUUID } from 'node:crypto';
import {
  BadRequestException,
  HttpException,
  HttpStatus,
  Inject,
  Injectable,
  UnauthorizedException,
  ForbiddenException,
} from '@nestjs/common';
import { AuditService } from '../audit/audit.service';
import { APP_ENV, AppEnv } from '../config/env';
import { LicenseService, LicenseStatus } from '../licensing/license.service';
import { PrismaService, TenantTransaction } from '../prisma/prisma.service';
import type { AuthContext } from './auth.types';
import { ChangePasswordDto, DeviceInfoDto, LoginDto } from './dto/auth.dto';
import { PasswordService } from './password.service';
import { SessionContextService } from './session-context.service';
import { TokenService } from './token.service';

/** Réutilisation d'un jeton déjà tourné : sous ce délai, simple rejet (double envoi hors-ligne
 * légitime) ; au-delà, vol présumé → toute la famille de sessions est révoquée. */
export const REFRESH_REUSE_GRACE_MS = 30_000;

export interface RequestMeta {
  userAgent?: string;
  requestId?: string;
}

const invalidCredentials = () =>
  new UnauthorizedException({ code: 'invalid_credentials', message: 'Identifiants invalides' });
const invalidRefresh = () =>
  new UnauthorizedException({ code: 'invalid_refresh_token', message: 'Session expirée' });

export interface SessionResponse {
  accessToken: string;
  refreshToken: string;
  tokenType: 'Bearer';
  expiresIn: number;
  deviceId: string | null;
  profile: ProfileResponse;
}

export interface ProfileResponse {
  user: { id: string; email: string; fullName: string };
  tenantId: string;
  role: { id: string; code: string };
  branchId: string | null;
  permissions: string[];
  mustChangePassword: boolean;
  /** État de licence relu côté serveur ; l'application en garde une copie pour la tolérance hors ligne. */
  license?: LicenseStatus;
}

@Injectable()
export class AuthService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly passwords: PasswordService,
    private readonly tokens: TokenService,
    private readonly sessions: SessionContextService,
    private readonly audit: AuditService,
    private readonly licenses: LicenseService,
    @Inject(APP_ENV) private readonly env: AppEnv,
  ) {}

  async profileWithLicense(auth: AuthContext): Promise<ProfileResponse> {
    return { ...this.profile(auth), license: await this.licenses.statusFor(auth.tenantId) };
  }

  profile(auth: AuthContext): ProfileResponse {
    return {
      user: { id: auth.userId, email: auth.email, fullName: auth.fullName },
      tenantId: auth.tenantId,
      role: { id: auth.roleId, code: auth.roleCode },
      branchId: auth.branchId,
      permissions: [...auth.permissions].sort(),
      mustChangePassword: auth.mustChangePassword,
    };
  }

  // ───────────────────────────── Connexion ─────────────────────────────

  async login(dto: LoginDto, meta: RequestMeta): Promise<SessionResponse> {
    const tenantId = await this.prisma.resolveTenantId(dto.tenant);
    // Les identifiants sont propres à chaque entreprise (ADR-004) : recherche dans CE tenant.
    const user = tenantId
      ? await this.prisma.withTenant(tenantId, (tx) =>
          tx.user.findUnique({ where: { tenantId_email: { tenantId, email: dto.email } } }),
        )
      : null;

    // Compte ou entreprise inconnus : même temps de calcul, même réponse (pas d'énumération).
    if (!tenantId || !user) {
      await this.passwords.burn(dto.password);
      throw invalidCredentials();
    }

    const now = new Date();
    if (user.lockedUntil && user.lockedUntil > now) {
      await this.passwords.burn(dto.password);
      throw new HttpException(
        {
          code: 'account_locked',
          message: 'Trop de tentatives. Réessayez plus tard.',
          retryAfterSeconds: Math.ceil((user.lockedUntil.getTime() - now.getTime()) / 1000),
        },
        HttpStatus.TOO_MANY_REQUESTS,
      );
    }

    const passwordOk =
      user.status === 'active' && (await this.passwords.verify(dto.password, user.passwordHash));
    if (!passwordOk) {
      await this.registerFailure(user.id, tenantId, meta);
      throw invalidCredentials();
    }
    // Identifiants valides : seulement alors on révèle l'état de la licence (pas d'énumération).
    await this.licenses.assertActive(tenantId);

    // Mise à niveau transparente du coût de hachage si la politique a été renforcée.
    const upgradedHash = this.passwords.needsRehash(user.passwordHash)
      ? await this.passwords.hash(dto.password)
      : undefined;

    const outcome = await this.prisma.withTenant(tenantId, async (tx) => {
      const membership = await tx.membership.findFirst({
        where: { tenantId, userId: user.id, status: 'active', tenant: { status: 'active' } },
      });
      if (!membership) return { kind: 'no_membership' as const };

      const device = await this.registerDevice(tx, tenantId, membership.branchId, dto.device);
      if (device === 'revoked') return { kind: 'device_revoked' as const };

      const session = await this.createSession(tx, {
        tenantId,
        userId: user.id,
        deviceId: device?.id ?? null,
        familyId: undefined,
        userAgent: meta.userAgent,
      });
      await this.audit.record(tx, {
        tenantId,
        actorUserId: user.id,
        deviceId: device?.id ?? null,
        branchId: membership.branchId,
        action: 'auth.login',
        entityType: 'session',
        entityId: session.id,
        requestId: meta.requestId,
      });
      return { kind: 'ok' as const, membership, session, refreshToken: session.refreshToken };
    });

    if (outcome.kind === 'no_membership') {
      // Mot de passe correct mais aucun accès dans cette entreprise : réponse identique.
      throw invalidCredentials();
    }
    if (outcome.kind === 'device_revoked') {
      throw new ForbiddenException({
        code: 'device_revoked',
        message: 'Cet appareil a été révoqué. Contactez un administrateur.',
      });
    }

    await this.prisma.withTenant(tenantId, (tx) =>
      tx.user.update({
        where: { id: user.id },
        data: {
          failedLoginCount: 0,
          lockedUntil: null,
          lastLoginAt: now,
          ...(upgradedHash ? { passwordHash: upgradedHash } : {}),
        },
      }),
    );

    return this.buildSessionResponse(
      outcome.membership.id,
      tenantId,
      user.id,
      outcome.session.id,
      outcome.refreshToken,
    );
  }

  private async registerFailure(
    userId: string,
    tenantId: string,
    meta: RequestMeta,
  ): Promise<void> {
    const updated = await this.prisma.withTenant(tenantId, (tx) =>
      tx.user.update({
        where: { id: userId },
        data: { failedLoginCount: { increment: 1 } },
        select: { failedLoginCount: true },
      }),
    );
    const locks = updated.failedLoginCount >= this.env.LOGIN_MAX_FAILURES;
    if (locks) {
      await this.prisma.withTenant(tenantId, (tx) =>
        tx.user.update({
          where: { id: userId },
          data: {
            failedLoginCount: 0,
            lockedUntil: new Date(Date.now() + this.env.LOGIN_LOCK_MINUTES * 60_000),
          },
        }),
      );
    }
    // Audit uniquement si la personne est réellement membre de cette entreprise : un tiers ne
    // peut pas remplir le journal d'une entreprise en devinant un code entreprise.
    await this.prisma.withTenant(tenantId, async (tx) => {
      const member = await tx.membership.findFirst({ where: { tenantId, userId } });
      if (!member) return;
      await this.audit.record(tx, {
        tenantId,
        actorUserId: userId,
        action: locks ? 'auth.account_locked' : 'auth.login_failed',
        entityType: 'user',
        entityId: userId,
        requestId: meta.requestId,
      });
    });
  }

  /** L'identifiant d'appareil est TOUJOURS attribué par le serveur (jamais choisi par le client). */
  private async registerDevice(
    tx: TenantTransaction,
    tenantId: string,
    branchId: string | null,
    info: DeviceInfoDto | undefined,
  ): Promise<{ id: string } | 'revoked' | null> {
    if (!info) return null;
    if (info.id) {
      const existing = await tx.device.findFirst({ where: { id: info.id, tenantId } });
      if (existing) {
        if (existing.status === 'revoked') return 'revoked';
        await tx.device.update({ where: { id: existing.id }, data: { lastSeenAt: new Date() } });
        return { id: existing.id };
      }
    }
    await this.licenses.assertWithinLimit(tx, tenantId, 'devices');
    const created = await tx.device.create({
      data: {
        tenantId,
        branchId,
        name: info.name,
        platform: info.platform,
        status: 'active',
        lastSeenAt: new Date(),
      },
    });
    return { id: created.id };
  }

  private async createSession(
    tx: TenantTransaction,
    input: {
      tenantId: string;
      userId: string;
      deviceId: string | null;
      familyId: string | undefined;
      userAgent?: string;
    },
  ): Promise<{ id: string; familyId: string; refreshToken: string }> {
    const { token, hash } = this.tokens.generateRefresh(input.tenantId);
    const familyId = input.familyId ?? randomUUID();
    const session = await tx.refreshSession.create({
      data: {
        tenantId: input.tenantId,
        userId: input.userId,
        deviceId: input.deviceId,
        familyId,
        tokenHash: hash,
        expiresAt: new Date(Date.now() + this.env.REFRESH_TOKEN_TTL_DAYS * 86_400_000),
        userAgent: input.userAgent?.slice(0, 200),
        lastUsedAt: new Date(),
      },
    });
    return { id: session.id, familyId, refreshToken: token };
  }

  private async buildSessionResponse(
    membershipId: string,
    tenantId: string,
    userId: string,
    sessionId: string,
    refreshToken: string,
  ): Promise<SessionResponse> {
    const claims = { sub: userId, tid: tenantId, mid: membershipId, sid: sessionId };
    const context = await this.sessions.load(claims);
    if (!context) throw new UnauthorizedException('Session invalide');
    return {
      accessToken: this.tokens.signAccess(claims),
      refreshToken,
      tokenType: 'Bearer',
      expiresIn: this.env.ACCESS_TOKEN_TTL_SECONDS,
      deviceId: context.deviceId,
      profile: await this.profileWithLicense(context),
    };
  }

  // ───────────────────────────── Rafraîchissement ─────────────────────────────

  async refresh(refreshToken: string, meta: RequestMeta): Promise<SessionResponse> {
    const parsed = this.tokens.parseRefresh(refreshToken);
    if (!parsed) throw invalidRefresh();
    const { tenantId } = parsed;
    const hash = this.tokens.hashRefresh(refreshToken);

    const outcome = await this.prisma.withTenant(tenantId, async (tx) => {
      const session = await tx.refreshSession.findFirst({ where: { tenantId, tokenHash: hash } });
      if (!session) return null;
      const now = new Date();

      if (session.revokedAt) {
        if (now.getTime() - session.revokedAt.getTime() > REFRESH_REUSE_GRACE_MS) {
          await tx.refreshSession.updateMany({
            where: { tenantId, familyId: session.familyId, revokedAt: null },
            data: { revokedAt: now },
          });
          await this.audit.record(tx, {
            tenantId,
            actorUserId: session.userId,
            deviceId: session.deviceId,
            action: 'auth.refresh_reuse_detected',
            entityType: 'session',
            entityId: session.id,
            requestId: meta.requestId,
          });
        }
        return null;
      }
      if (session.expiresAt <= now) return null;

      const membership = await tx.membership.findFirst({
        where: {
          tenantId,
          userId: session.userId,
          status: 'active',
          user: { status: 'active' },
          tenant: { status: 'active' },
        },
      });
      if (!membership) return null;
      if (session.deviceId) {
        const device = await tx.device.findFirst({ where: { id: session.deviceId, tenantId } });
        if (!device || device.status !== 'active') return null;
        await tx.device.update({ where: { id: device.id }, data: { lastSeenAt: now } });
      }

      // Rotation atomique : un seul appelant concurrent peut « consommer » le jeton.
      const claimed = await tx.refreshSession.updateMany({
        where: { id: session.id, tenantId, revokedAt: null },
        data: { revokedAt: now, lastUsedAt: now },
      });
      if (claimed.count !== 1) return null;

      const next = await this.createSession(tx, {
        tenantId,
        userId: session.userId,
        deviceId: session.deviceId,
        familyId: session.familyId,
        userAgent: meta.userAgent,
      });
      return { membership, userId: session.userId, next };
    });

    if (!outcome) throw invalidRefresh();
    await this.licenses.assertActive(tenantId);
    return this.buildSessionResponse(
      outcome.membership.id,
      tenantId,
      outcome.userId,
      outcome.next.id,
      outcome.next.refreshToken,
    );
  }

  // ───────────────────────────── Déconnexion ─────────────────────────────

  async logout(auth: AuthContext): Promise<void> {
    await this.prisma.withTenant(auth.tenantId, async (tx) => {
      await tx.refreshSession.updateMany({
        where: { tenantId: auth.tenantId, familyId: auth.familyId, revokedAt: null },
        data: { revokedAt: new Date() },
      });
      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        action: 'auth.logout',
        entityType: 'session',
        entityId: auth.sessionId,
        requestId: auth.requestId,
      });
    });
  }

  // ───────────────────────────── Mot de passe ─────────────────────────────

  async changePassword(auth: AuthContext, dto: ChangePasswordDto): Promise<void> {
    const user = await this.prisma.withTenant(auth.tenantId, (tx) =>
      tx.user.findFirstOrThrow({ where: { id: auth.userId, tenantId: auth.tenantId } }),
    );
    if (!(await this.passwords.verify(dto.currentPassword, user.passwordHash))) {
      throw new BadRequestException({
        code: 'invalid_current_password',
        message: 'Mot de passe actuel incorrect',
      });
    }
    if (dto.newPassword === dto.currentPassword) {
      throw new BadRequestException({
        code: 'password_unchanged',
        message: "Le nouveau mot de passe doit être différent de l'ancien.",
      });
    }
    const policyError = this.passwords.validatePolicy(dto.newPassword, { email: user.email });
    if (policyError) {
      throw new BadRequestException({ code: 'weak_password', message: policyError });
    }
    const passwordHash = await this.passwords.hash(dto.newPassword);

    await this.prisma.withTenant(auth.tenantId, async (tx) => {
      await tx.user.update({
        where: { id: auth.userId },
        data: {
          passwordHash,
          mustChangePassword: false,
          passwordChangedAt: new Date(),
          failedLoginCount: 0,
          lockedUntil: null,
        },
      });
      // Toutes les AUTRES sessions de cet utilisateur dans l'entreprise sont fermées.
      await tx.refreshSession.updateMany({
        where: {
          tenantId: auth.tenantId,
          userId: auth.userId,
          revokedAt: null,
          NOT: { familyId: auth.familyId },
        },
        data: { revokedAt: new Date() },
      });
      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        action: 'auth.password_changed',
        entityType: 'user',
        entityId: auth.userId,
        requestId: auth.requestId,
      });
    });
  }
}
