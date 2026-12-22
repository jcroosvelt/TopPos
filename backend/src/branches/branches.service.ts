import { ConflictException, Injectable, NotFoundException } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { AuditService } from '../audit/audit.service';
import { LicenseService } from '../licensing/license.service';
import type { AuthContext } from '../auth/auth.types';
import { PrismaService } from '../prisma/prisma.service';
import { CreateBranchDto, UpdateBranchDto } from './dto/branches.dto';

const present = (b: Prisma.BranchGetPayload<object>) => ({
  id: b.id,
  businessId: b.businessId,
  code: b.code,
  name: b.name,
  isActive: b.isActive,
  version: b.version,
});

@Injectable()
export class BranchesService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
    private readonly licenses: LicenseService,
  ) {}

  async list(auth: AuthContext) {
    const rows = await this.prisma.withTenant(auth.tenantId, (tx) =>
      tx.branch.findMany({ where: { tenantId: auth.tenantId }, orderBy: { code: 'asc' } }),
    );
    return rows.map(present);
  }

  async create(auth: AuthContext, dto: CreateBranchDto) {
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const business = await tx.business.findFirst({
          where: { tenantId: auth.tenantId },
          orderBy: { createdAt: 'asc' },
        });
        if (!business) throw new NotFoundException('Commerce introuvable');
        await this.licenses.assertWithinLimit(tx, auth.tenantId, 'branches');
        const branch = await tx.branch.create({
          data: {
            tenantId: auth.tenantId,
            businessId: business.id,
            code: dto.code,
            name: dto.name.trim(),
          },
        });
        await this.audit.record(tx, {
          tenantId: auth.tenantId,
          actorUserId: auth.userId,
          deviceId: auth.deviceId,
          branchId: branch.id,
          action: 'branch.created',
          entityType: 'branch',
          entityId: branch.id,
          after: { code: branch.code, name: branch.name },
          requestId: auth.requestId,
        });
        return present(branch);
      });
    } catch (error) {
      if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === 'P2002') {
        throw new ConflictException({
          code: 'branch_code_taken',
          message: 'Ce code de succursale existe déjà.',
        });
      }
      throw error;
    }
  }

  async update(auth: AuthContext, id: string, dto: UpdateBranchDto) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const before = await tx.branch.findFirst({ where: { id, tenantId: auth.tenantId } });
      if (!before) throw new NotFoundException('Succursale introuvable');

      const result = await tx.branch.updateMany({
        where: { id, tenantId: auth.tenantId, version: dto.version },
        data: {
          ...(dto.name !== undefined ? { name: dto.name.trim() } : {}),
          ...(dto.isActive !== undefined ? { isActive: dto.isActive } : {}),
          version: { increment: 1 },
        },
      });
      if (result.count !== 1) {
        throw new ConflictException({
          code: 'version_conflict',
          message: 'La succursale a été modifiée entre-temps. Rechargez puis réessayez.',
        });
      }
      const after = await tx.branch.findUniqueOrThrow({ where: { id } });
      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        branchId: id,
        action: 'branch.updated',
        entityType: 'branch',
        entityId: id,
        before: { name: before.name, isActive: before.isActive },
        after: { name: after.name, isActive: after.isActive },
        requestId: auth.requestId,
      });
      return present(after);
    });
  }
}
