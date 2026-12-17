import { Injectable } from '@nestjs/common';
import { PrismaService } from '../prisma/prisma.service';
import type { AccessTokenClaims, AuthContext } from './auth.types';

/**
 * Reconstruit le contexte d'autorisation à partir d'un jeton valide, en relisant la base à chaque
 * requête : suspension d'un utilisateur, révocation d'une session/d'un appareil, changement de
 * rôle ou de permissions prennent effet immédiatement (pas d'attente de l'expiration du jeton).
 */
@Injectable()
export class SessionContextService {
  constructor(private readonly prisma: PrismaService) {}

  async load(claims: AccessTokenClaims): Promise<AuthContext | null> {
    const now = new Date();
    return this.prisma.withTenant(claims.tid, async (tx) => {
      const tenantId = claims.tid;
      const session = await tx.refreshSession.findFirst({
        where: {
          id: claims.sid,
          tenantId,
          userId: claims.sub,
          revokedAt: null,
          expiresAt: { gt: now },
        },
        include: { device: { select: { id: true, status: true } } },
      });
      if (!session) return null;
      if (session.device && session.device.status !== 'active') return null;

      const membership = await tx.membership.findFirst({
        where: {
          id: claims.mid,
          tenantId,
          userId: claims.sub,
          status: 'active',
          user: { status: 'active' },
          tenant: { status: 'active' },
        },
        include: {
          user: true,
          role: { include: { rolePermissions: { include: { permission: true } } } },
        },
      });
      if (!membership) return null;

      const overrides = await tx.userPermission.findMany({
        where: { tenantId, userId: claims.sub },
        include: { permission: true },
      });
      const permissions = new Set(membership.role.rolePermissions.map((rp) => rp.permission.code));
      for (const override of overrides) {
        if (override.granted) permissions.add(override.permission.code);
        else permissions.delete(override.permission.code);
      }

      return {
        userId: membership.userId,
        tenantId,
        membershipId: membership.id,
        sessionId: session.id,
        familyId: session.familyId,
        deviceId: session.deviceId,
        roleId: membership.roleId,
        roleCode: membership.role.code,
        branchId: membership.branchId,
        email: membership.user.email,
        fullName: membership.user.fullName,
        mustChangePassword: membership.user.mustChangePassword,
        permissions,
      };
    });
  }
}
