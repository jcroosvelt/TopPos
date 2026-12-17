import {
  BadRequestException,
  Body,
  ConflictException,
  Controller,
  Get,
  NotFoundException,
  Patch,
} from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { AuthContext } from '../auth/auth.types';
import { AuditService } from '../audit/audit.service';
import { CurrentAuth, RequirePermissions } from '../auth/decorators';
import { PrismaService } from '../prisma/prisma.service';
import { UpdateBusinessDto } from './dto/business.dto';

@ApiTags('business')
@ApiBearerAuth()
@Controller('business')
export class BusinessController {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
  ) {}

  @Get()
  async get(@CurrentAuth() auth: AuthContext) {
    const business = await this.prisma.withTenant(auth.tenantId, (tx) =>
      tx.business.findFirst({ where: { tenantId: auth.tenantId }, orderBy: { createdAt: 'asc' } }),
    );
    if (!business) throw new NotFoundException('Commerce introuvable');
    return this.present(business);
  }

  /** La devise de base n'est pas modifiable : elle conditionne toutes les écritures financières. */
  @Patch()
  @RequirePermissions('settings.manage')
  async update(@CurrentAuth() auth: AuthContext, @Body() dto: UpdateBusinessDto) {
    if (dto.timezone !== undefined) {
      try {
        new Intl.DateTimeFormat('fr', { timeZone: dto.timezone });
      } catch {
        throw new BadRequestException({
          code: 'invalid_timezone',
          message: 'Fuseau horaire inconnu',
        });
      }
    }
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const before = await tx.business.findFirst({
        where: { tenantId: auth.tenantId },
        orderBy: { createdAt: 'asc' },
      });
      if (!before) throw new NotFoundException('Commerce introuvable');
      const result = await tx.business.updateMany({
        where: { id: before.id, tenantId: auth.tenantId, version: dto.version },
        data: {
          ...(dto.name !== undefined ? { name: dto.name.trim() } : {}),
          ...(dto.tradeName !== undefined ? { tradeName: dto.tradeName.trim() } : {}),
          ...(dto.timezone !== undefined ? { timezone: dto.timezone } : {}),
          ...(dto.locale !== undefined ? { locale: dto.locale } : {}),
          version: { increment: 1 },
        },
      });
      if (result.count !== 1) {
        throw new ConflictException({
          code: 'version_conflict',
          message: 'Les paramètres ont été modifiés entre-temps. Rechargez puis réessayez.',
        });
      }
      const after = await tx.business.findUniqueOrThrow({ where: { id: before.id } });
      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        action: 'business.updated',
        entityType: 'business',
        entityId: before.id,
        before: {
          name: before.name,
          tradeName: before.tradeName,
          timezone: before.timezone,
          locale: before.locale,
        },
        after: {
          name: after.name,
          tradeName: after.tradeName,
          timezone: after.timezone,
          locale: after.locale,
        },
        requestId: auth.requestId,
      });
      return this.present(after);
    });
  }

  private present(b: {
    id: string;
    name: string;
    tradeName: string | null;
    baseCurrency: string;
    timezone: string;
    locale: string;
    version: number;
  }) {
    return {
      id: b.id,
      name: b.name,
      tradeName: b.tradeName,
      baseCurrency: b.baseCurrency,
      timezone: b.timezone,
      locale: b.locale,
      version: b.version,
    };
  }
}
