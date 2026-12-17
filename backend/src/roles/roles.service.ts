import {
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { assertWithinOwnPermissions } from '../access/access';
import { OWNER_ROLE_CODE } from '../access/catalog';
import { AuditService } from '../audit/audit.service';
import type { AuthContext } from '../auth/auth.types';
import { PrismaService, TenantTransaction } from '../prisma/prisma.service';
import { CreateRoleDto, SetRolePermissionsDto } from './dto/roles.dto';

const roleInclude = {
  rolePermissions: { include: { permission: true } },
  _count: { select: { memberships: true } },
} satisfies Prisma.RoleInclude;
type RoleRow = Prisma.RoleGetPayload<{ include: typeof roleInclude }>;

function present(role: RoleRow) {
  return {
    id: role.id,
    code: role.code,
    name: role.name,
    isSystem: role.isSystem,
    memberCount: role._count.memberships,
    permissions: role.rolePermissions.map((rp) => rp.permission.code).sort(),
  };
}

function slugify(name: string): string {
  const slug = name
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '_')
    .replace(/^_+|_+$/g, '')
    .slice(0, 50);
  return `custom_${slug || 'role'}`;
}

@Injectable()
export class RolesService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
  ) {}

  async list(auth: AuthContext) {
    const roles = await this.prisma.withTenant(auth.tenantId, (tx) =>
      tx.role.findMany({
        where: { tenantId: auth.tenantId },
        include: roleInclude,
        orderBy: [{ isSystem: 'desc' }, { name: 'asc' }],
      }),
    );
    return roles.map(present);
  }

  async catalog(auth: AuthContext) {
    const permissions = await this.prisma.withTenant(auth.tenantId, (tx) =>
      tx.permission.findMany({ orderBy: { code: 'asc' } }),
    );
    return permissions.map((p) => ({ code: p.code, description: p.description }));
  }

  async create(auth: AuthContext, dto: CreateRoleDto) {
    assertWithinOwnPermissions(dto.permissions, auth.permissions);
    const code = slugify(dto.name);
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const role = await tx.role.create({
          data: { tenantId: auth.tenantId, code, name: dto.name.trim(), isSystem: false },
        });
        await this.replacePermissions(tx, auth.tenantId, role.id, dto.permissions);
        await this.audit.record(tx, {
          tenantId: auth.tenantId,
          actorUserId: auth.userId,
          deviceId: auth.deviceId,
          action: 'role.created',
          entityType: 'role',
          entityId: role.id,
          after: { code, permissions: [...dto.permissions].sort() },
          requestId: auth.requestId,
        });
        return present(
          await tx.role.findUniqueOrThrow({ where: { id: role.id }, include: roleInclude }),
        );
      });
    } catch (error) {
      if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === 'P2002') {
        throw new ConflictException({
          code: 'role_exists',
          message: 'Un rôle similaire existe déjà.',
        });
      }
      throw error;
    }
  }

  async setPermissions(auth: AuthContext, roleId: string, dto: SetRolePermissionsDto) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const role = await this.find(tx, auth.tenantId, roleId);
      if (role.code === OWNER_ROLE_CODE) {
        throw new ForbiddenException({
          code: 'role_immutable',
          message: 'Le rôle Propriétaire ne peut pas être modifié.',
        });
      }
      assertWithinOwnPermissions(dto.permissions, auth.permissions);
      const before = role.rolePermissions.map((rp) => rp.permission.code).sort();
      await this.replacePermissions(tx, auth.tenantId, role.id, dto.permissions);
      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        action: 'role.permissions_changed',
        entityType: 'role',
        entityId: role.id,
        before: { permissions: before },
        after: { permissions: [...dto.permissions].sort() },
        requestId: auth.requestId,
      });
      return present(
        await tx.role.findUniqueOrThrow({ where: { id: role.id }, include: roleInclude }),
      );
    });
  }

  async remove(auth: AuthContext, roleId: string): Promise<void> {
    await this.prisma.withTenant(auth.tenantId, async (tx) => {
      const role = await this.find(tx, auth.tenantId, roleId);
      if (role.isSystem) {
        throw new ForbiddenException({
          code: 'role_immutable',
          message: 'Un rôle système ne peut pas être supprimé.',
        });
      }
      if (role._count.memberships > 0) {
        throw new ConflictException({
          code: 'role_in_use',
          message: 'Ce rôle est encore attribué à des utilisateurs.',
        });
      }
      await tx.role.delete({ where: { id: role.id } });
      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        action: 'role.deleted',
        entityType: 'role',
        entityId: role.id,
        before: { code: role.code },
        requestId: auth.requestId,
      });
    });
  }

  private async find(tx: TenantTransaction, tenantId: string, roleId: string) {
    const role = await tx.role.findFirst({ where: { id: roleId, tenantId }, include: roleInclude });
    if (!role) throw new NotFoundException('Rôle introuvable');
    return role;
  }

  private async replacePermissions(
    tx: TenantTransaction,
    tenantId: string,
    roleId: string,
    codes: string[],
  ) {
    const permissions = await tx.permission.findMany({ where: { code: { in: codes } } });
    await tx.rolePermission.deleteMany({ where: { tenantId, roleId } });
    if (permissions.length > 0) {
      await tx.rolePermission.createMany({
        data: permissions.map((p) => ({ tenantId, roleId, permissionId: p.id })),
      });
    }
  }
}
