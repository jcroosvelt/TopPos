import {
  ConflictException,
  HttpException,
  HttpStatus,
  Inject,
  Injectable,
  BadRequestException,
  UnauthorizedException,
} from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { PasswordService } from '../auth/password.service';
import { TokenService } from '../auth/token.service';
import { APP_ENV, AppEnv } from '../config/env';
import { PrismaService } from '../prisma/prisma.service';
import { PlatformAuditService } from './platform-audit.service';
import type { PlatformAdminContext } from './platform.types';

const invalid = () =>
  new UnauthorizedException({ code: 'invalid_credentials', message: 'Identifiants invalides' });

@Injectable()
export class PlatformAuthService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly passwords: PasswordService,
    private readonly tokens: TokenService,
    private readonly audit: PlatformAuditService,
    @Inject(APP_ENV) private readonly env: AppEnv,
  ) {}

  /** Création d'un compte éditeur : réservée au script `platform:create-admin` (jamais exposée en HTTP). */
  async createAdmin(
    email: string,
    fullName: string,
  ): Promise<{ id: string; temporaryPassword: string }> {
    const temporaryPassword = this.passwords.generateTemporary();
    const passwordHash = await this.passwords.hash(temporaryPassword);
    try {
      const admin = await this.prisma.withPlatform(async (tx) => {
        const created = await tx.platformAdmin.create({
          data: { email: email.trim().toLowerCase(), fullName: fullName.trim(), passwordHash },
        });
        await this.audit.record(tx, {
          adminId: null,
          action: 'platform_admin.created',
          entityType: 'platform_admin',
          entityId: created.id,
          details: { email: created.email },
        });
        return created;
      });
      return { id: admin.id, temporaryPassword };
    } catch (e) {
      if (e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002') {
        throw new ConflictException('Ce compte éditeur existe déjà.');
      }
      throw e;
    }
  }

  async login(email: string, password: string, requestId?: string) {
    const admin = await this.prisma.withPlatform((tx) =>
      tx.platformAdmin.findUnique({ where: { email } }),
    );
    if (!admin) {
      await this.passwords.burn(password);
      throw invalid();
    }
    const now = new Date();
    if (admin.lockedUntil && admin.lockedUntil > now) {
      await this.passwords.burn(password);
      throw new HttpException(
        {
          code: 'account_locked',
          message: 'Trop de tentatives. Réessayez plus tard.',
          retryAfterSeconds: Math.ceil((admin.lockedUntil.getTime() - now.getTime()) / 1000),
        },
        HttpStatus.TOO_MANY_REQUESTS,
      );
    }
    const ok =
      admin.status === 'active' && (await this.passwords.verify(password, admin.passwordHash));
    if (!ok) {
      await this.prisma.withPlatform(async (tx) => {
        const failures = admin.failedLoginCount + 1;
        const lock = failures >= this.env.LOGIN_MAX_FAILURES;
        await tx.platformAdmin.update({
          where: { id: admin.id },
          data: {
            failedLoginCount: lock ? 0 : failures,
            lockedUntil: lock
              ? new Date(now.getTime() + this.env.LOGIN_LOCK_MINUTES * 60_000)
              : null,
          },
        });
        await this.audit.record(tx, {
          adminId: admin.id,
          action: lock ? 'platform_auth.locked' : 'platform_auth.login_failed',
          entityType: 'platform_admin',
          entityId: admin.id,
          requestId,
        });
      });
      throw invalid();
    }
    await this.prisma.withPlatform(async (tx) => {
      await tx.platformAdmin.update({
        where: { id: admin.id },
        data: { failedLoginCount: 0, lockedUntil: null, lastLoginAt: now },
      });
      await this.audit.record(tx, {
        adminId: admin.id,
        action: 'platform_auth.login',
        entityType: 'platform_admin',
        entityId: admin.id,
        requestId,
      });
    });
    return {
      accessToken: this.tokens.signPlatform(admin.id),
      tokenType: 'Bearer' as const,
      expiresIn: this.env.PLATFORM_TOKEN_TTL_SECONDS,
      admin: this.profile({
        id: admin.id,
        email: admin.email,
        fullName: admin.fullName,
        mustChangePassword: admin.mustChangePassword,
      }),
    };
  }

  profile(a: PlatformAdminContext) {
    return {
      id: a.id,
      email: a.email,
      fullName: a.fullName,
      mustChangePassword: a.mustChangePassword,
    };
  }

  async changePassword(admin: PlatformAdminContext, current: string, next: string): Promise<void> {
    const row = await this.prisma.withPlatform((tx) =>
      tx.platformAdmin.findUniqueOrThrow({ where: { id: admin.id } }),
    );
    if (!(await this.passwords.verify(current, row.passwordHash))) throw invalid();
    const problem = this.passwords.validatePolicy(next, { email: row.email });
    if (problem) throw new BadRequestException({ code: 'weak_password', message: problem });
    const passwordHash = await this.passwords.hash(next);
    await this.prisma.withPlatform(async (tx) => {
      await tx.platformAdmin.update({
        where: { id: admin.id },
        data: { passwordHash, mustChangePassword: false },
      });
      await this.audit.record(tx, {
        adminId: admin.id,
        action: 'platform_auth.password_changed',
        entityType: 'platform_admin',
        entityId: admin.id,
        requestId: admin.requestId,
      });
    });
  }
}
