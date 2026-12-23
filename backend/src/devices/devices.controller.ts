import {
  Controller,
  Get,
  HttpCode,
  NotFoundException,
  Param,
  ParseUUIDPipe,
  Post,
  Query,
} from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { AuthContext } from '../auth/auth.types';
import { AuditService } from '../audit/audit.service';
import { CurrentAuth, RequirePermissions } from '../auth/decorators';
import { PageQuery, pageArgs } from '../common/pagination';
import { LicenseService } from '../licensing/license.service';
import { PrismaService } from '../prisma/prisma.service';

@ApiTags('devices')
@ApiBearerAuth()
@Controller('devices')
@RequirePermissions('devices.manage')
export class DevicesController {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
    private readonly licenses: LicenseService,
  ) {}

  @Get()
  async list(@CurrentAuth() auth: AuthContext, @Query() query: PageQuery) {
    const [rows, total] = await this.prisma.withTenant(auth.tenantId, (tx) =>
      Promise.all([
        tx.device.findMany({
          where: { tenantId: auth.tenantId },
          orderBy: { createdAt: 'desc' },
          ...pageArgs(query),
        }),
        tx.device.count({ where: { tenantId: auth.tenantId } }),
      ]),
    );
    return {
      items: rows.map((d) => ({
        id: d.id,
        name: d.name,
        platform: d.platform,
        status: d.status,
        branchId: d.branchId,
        lastSeenAt: d.lastSeenAt,
        revokedAt: d.revokedAt,
      })),
      page: query.page,
      pageSize: query.pageSize,
      total,
    };
  }

  /** Révoque l'appareil ET toutes ses sessions : il ne peut plus ni se connecter ni se rafraîchir. */
  @Post(':id/revoke')
  @HttpCode(204)
  async revoke(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
  ): Promise<void> {
    await this.prisma.withTenant(auth.tenantId, async (tx) => {
      const device = await tx.device.findFirst({ where: { id, tenantId: auth.tenantId } });
      if (!device) throw new NotFoundException('Appareil introuvable');
      if (device.status === 'revoked') return; // idempotent
      const now = new Date();
      await tx.device.update({ where: { id }, data: { status: 'revoked', revokedAt: now } });
      await tx.refreshSession.updateMany({
        where: { tenantId: auth.tenantId, deviceId: id, revokedAt: null },
        data: { revokedAt: now },
      });
      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        branchId: device.branchId,
        action: 'device.revoked',
        entityType: 'device',
        entityId: id,
        before: { status: device.status },
        after: { status: 'revoked' },
        requestId: auth.requestId,
      });
    });
  }

  /** Appareil retrouvé : il peut de nouveau se connecter (les anciennes sessions restent fermées). */
  @Post(':id/reactivate')
  @HttpCode(204)
  async reactivate(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
  ): Promise<void> {
    await this.prisma.withTenant(auth.tenantId, async (tx) => {
      const device = await tx.device.findFirst({ where: { id, tenantId: auth.tenantId } });
      if (!device) throw new NotFoundException('Appareil introuvable');
      if (device.status === 'active') return; // idempotent
      await this.licenses.assertWithinLimit(tx, auth.tenantId, 'devices');
      await tx.device.update({ where: { id }, data: { status: 'active', revokedAt: null } });
      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        branchId: device.branchId,
        action: 'device.reactivated',
        entityType: 'device',
        entityId: id,
        before: { status: device.status },
        after: { status: 'active' },
        requestId: auth.requestId,
      });
    });
  }
}
