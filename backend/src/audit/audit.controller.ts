import { Controller, Get, Query } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import { IsOptional, IsString, MaxLength } from 'class-validator';
import type { AuthContext } from '../auth/auth.types';
import { CurrentAuth, RequirePermissions } from '../auth/decorators';
import { Page, PageQuery, pageArgs } from '../common/pagination';
import { PrismaService } from '../prisma/prisma.service';

class AuditQuery extends PageQuery {
  @IsOptional() @IsString() @MaxLength(100) action?: string;
  @IsOptional() @IsString() @MaxLength(64) entityType?: string;
  @IsOptional() @IsString() @MaxLength(64) entityId?: string;
}

@ApiTags('audit')
@ApiBearerAuth()
@Controller('audit-logs')
export class AuditController {
  constructor(private readonly prisma: PrismaService) {}

  @Get()
  @RequirePermissions('audit.view')
  async list(@CurrentAuth() auth: AuthContext, @Query() query: AuditQuery) {
    const where = {
      tenantId: auth.tenantId,
      ...(query.action ? { action: query.action } : {}),
      ...(query.entityType ? { entityType: query.entityType } : {}),
      ...(query.entityId ? { entityId: query.entityId } : {}),
    };
    const [rows, total] = await this.prisma.withTenant(auth.tenantId, (tx) =>
      Promise.all([
        tx.auditLog.findMany({
          where,
          orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
          ...pageArgs(query),
        }),
        tx.auditLog.count({ where }),
      ]),
    );
    const page: Page<unknown> = {
      items: rows.map((r) => ({
        id: r.id,
        action: r.action,
        entityType: r.entityType,
        entityId: r.entityId,
        actorUserId: r.actorUserId,
        deviceId: r.deviceId,
        branchId: r.branchId,
        before: r.before,
        after: r.after,
        requestId: r.requestId,
        createdAt: r.createdAt,
      })),
      page: query.page,
      pageSize: query.pageSize,
      total,
    };
    return page;
  }
}
