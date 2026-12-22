import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { assertWithinOwnPermissions } from '../access/access';
import { OWNER_ROLE_CODE } from '../access/catalog';
import { AuditService } from '../audit/audit.service';
import { LicenseService } from '../licensing/license.service';
import type { AuthContext } from '../auth/auth.types';
import { PasswordService } from '../auth/password.service';
import { PageQuery, pageArgs } from '../common/pagination';
import { PrismaService, TenantTransaction } from '../prisma/prisma.service';
import { CreateUserDto, UpdateUserDto } from './dto/users.dto';

const memberInclude = {
  user: true,
  role: { include: { rolePermissions: { include: { permission: true } } } },
} satisfies Prisma.MembershipInclude;

type MemberRow = Prisma.MembershipGetPayload<{ include: typeof memberInclude }>;

function present(m: MemberRow) {
  return {
    id: m.userId,
    email: m.user.email,
    fullName: m.user.fullName,
    status: m.status,
    role: { id: m.role.id, code: m.role.code, name: m.role.name },
    branchId: m.branchId,
    mustChangePassword: m.user.mustChangePassword,
    lastLoginAt: m.user.lastLoginAt,
    createdAt: m.createdAt,
  };
}

const rolePermissionCodes = (m: MemberRow) =>
  m.role.rolePermissions.map((rp) => rp.permission.code);

@Injectable()
export class UsersService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly passwords: PasswordService,
    private readonly audit: AuditService,
    private readonly licenses: LicenseService,
  ) {}

  async list(auth: AuthContext, query: PageQuery) {
    const [rows, total] = await this.prisma.withTenant(auth.tenantId, (tx) =>
      Promise.all([
        tx.membership.findMany({
          where: { tenantId: auth.tenantId },
          include: memberInclude,
          orderBy: { createdAt: 'asc' },
          ...pageArgs(query),
        }),
        tx.membership.count({ where: { tenantId: auth.tenantId } }),
      ]),
    );
    return { items: rows.map(present), page: query.page, pageSize: query.pageSize, total };
  }

  async create(auth: AuthContext, dto: CreateUserDto) {
    const temporaryPassword = this.passwords.generateTemporary();
    const passwordHash = await this.passwords.hash(temporaryPassword);

    try {
      const member = await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const role = await this.findRole(tx, auth.tenantId, dto.roleId);
        assertWithinOwnPermissions(
          role.rolePermissions.map((rp) => rp.permission.code),
          auth.permissions,
        );
        await this.assertBranch(tx, auth.tenantId, dto.branchId);
        await this.licenses.assertWithinLimit(tx, auth.tenantId, 'users');

        const user = await tx.user.create({
          data: {
            tenantId: auth.tenantId,
            email: dto.email,
            fullName: dto.fullName.trim(),
            passwordHash,
            mustChangePassword: true,
          },
        });
        const membership = await tx.membership.create({
          data: {
            tenantId: auth.tenantId,
            userId: user.id,
            roleId: role.id,
            branchId: dto.branchId ?? null,
            status: 'active',
          },
          include: memberInclude,
        });
        await this.audit.record(tx, {
          tenantId: auth.tenantId,
          actorUserId: auth.userId,
          deviceId: auth.deviceId,
          action: 'user.created',
          entityType: 'user',
          entityId: user.id,
          after: { roleCode: role.code, branchId: dto.branchId ?? null },
          requestId: auth.requestId,
        });
        return membership;
      });
      return { user: present(member), temporaryPassword };
    } catch (error) {
      if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === 'P2002') {
        throw new ConflictException({
          code: 'email_taken',
          message: 'Cet e-mail est déjà utilisé.',
        });
      }
      throw error;
    }
  }

  async update(auth: AuthContext, userId: string, dto: UpdateUserDto) {
    if (userId === auth.userId && (dto.roleId !== undefined || dto.status !== undefined)) {
      throw new ForbiddenException({
        code: 'cannot_modify_self',
        message: 'Vous ne pouvez pas modifier votre propre rôle ou statut.',
      });
    }
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const target = await this.findMember(tx, auth.tenantId, userId);
      assertWithinOwnPermissions(rolePermissionCodes(target), auth.permissions);

      const data: Prisma.MembershipUncheckedUpdateInput = {};
      if (dto.roleId !== undefined) {
        const role = await this.findRole(tx, auth.tenantId, dto.roleId);
        assertWithinOwnPermissions(
          role.rolePermissions.map((rp) => rp.permission.code),
          auth.permissions,
        );
        data.roleId = role.id;
      }
      if (dto.branchId !== undefined) {
        await this.assertBranch(tx, auth.tenantId, dto.branchId);
        data.branchId = dto.branchId;
      }
      if (dto.status !== undefined) data.status = dto.status;

      const losesOwnership =
        target.role.code === OWNER_ROLE_CODE &&
        ((data.roleId !== undefined && data.roleId !== target.roleId) ||
          data.status === 'suspended');
      if (losesOwnership) await this.assertAnotherActiveOwner(tx, auth.tenantId, userId);

      const updated = await tx.membership.update({
        where: { id: target.id },
        data,
        include: memberInclude,
      });
      if (data.status === 'suspended') await this.revokeAllSessions(tx, auth.tenantId, userId);

      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        action: 'user.updated',
        entityType: 'user',
        entityId: userId,
        before: { roleCode: target.role.code, status: target.status, branchId: target.branchId },
        after: { roleCode: updated.role.code, status: updated.status, branchId: updated.branchId },
        requestId: auth.requestId,
      });
      return present(updated);
    });
  }

  async resetPassword(auth: AuthContext, userId: string) {
    if (userId === auth.userId) {
      throw new BadRequestException({
        code: 'use_change_password',
        message: 'Utilisez « changer mon mot de passe » pour votre propre compte.',
      });
    }
    const temporaryPassword = this.passwords.generateTemporary();
    const passwordHash = await this.passwords.hash(temporaryPassword);
    await this.prisma.withTenant(auth.tenantId, async (tx) => {
      const target = await this.findMember(tx, auth.tenantId, userId);
      assertWithinOwnPermissions(rolePermissionCodes(target), auth.permissions);
      await tx.user.update({
        where: { id: userId },
        data: {
          passwordHash,
          mustChangePassword: true,
          passwordChangedAt: new Date(),
          failedLoginCount: 0,
          lockedUntil: null,
        },
      });
      await this.revokeAllSessions(tx, auth.tenantId, userId);
      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        action: 'user.password_reset',
        entityType: 'user',
        entityId: userId,
        requestId: auth.requestId,
      });
    });
    return { temporaryPassword };
  }

  async revokeSessions(auth: AuthContext, userId: string): Promise<void> {
    await this.prisma.withTenant(auth.tenantId, async (tx) => {
      const target = await this.findMember(tx, auth.tenantId, userId);
      assertWithinOwnPermissions(rolePermissionCodes(target), auth.permissions);
      await this.revokeAllSessions(tx, auth.tenantId, userId);
      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        action: 'user.sessions_revoked',
        entityType: 'user',
        entityId: userId,
        requestId: auth.requestId,
      });
    });
  }

  // ───────────── helpers (toujours bornés au tenant de l'appelant) ─────────────

  private async findMember(tx: TenantTransaction, tenantId: string, userId: string) {
    const member = await tx.membership.findFirst({
      where: { tenantId, userId },
      include: memberInclude,
    });
    if (!member) throw new NotFoundException('Utilisateur introuvable');
    return member;
  }

  private async findRole(tx: TenantTransaction, tenantId: string, roleId: string) {
    const role = await tx.role.findFirst({
      where: { id: roleId, tenantId },
      include: { rolePermissions: { include: { permission: true } } },
    });
    if (!role) throw new NotFoundException('Rôle introuvable');
    return role;
  }

  private async assertBranch(tx: TenantTransaction, tenantId: string, branchId?: string | null) {
    if (!branchId) return;
    const branch = await tx.branch.findFirst({ where: { id: branchId, tenantId } });
    if (!branch) throw new NotFoundException('Succursale introuvable');
  }

  private async assertAnotherActiveOwner(
    tx: TenantTransaction,
    tenantId: string,
    excludedUserId: string,
  ) {
    const others = await tx.membership.count({
      where: {
        tenantId,
        status: 'active',
        userId: { not: excludedUserId },
        role: { code: OWNER_ROLE_CODE },
      },
    });
    if (others === 0) {
      throw new ConflictException({
        code: 'last_owner',
        message: "L'entreprise doit conserver au moins un propriétaire actif.",
      });
    }
  }

  private async revokeAllSessions(tx: TenantTransaction, tenantId: string, userId: string) {
    await tx.refreshSession.updateMany({
      where: { tenantId, userId, revokedAt: null },
      data: { revokedAt: new Date() },
    });
  }
}
