import { Injectable } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import type { TenantTransaction } from '../prisma/prisma.service';

export interface AuditEntry {
  tenantId: string;
  actorUserId?: string | null;
  deviceId?: string | null;
  branchId?: string | null;
  action: string;
  entityType: string;
  entityId?: string | null;
  before?: Prisma.InputJsonValue;
  after?: Prisma.InputJsonValue;
  requestId?: string;
}

/**
 * Écrit dans le journal d'audit **dans la même transaction** que l'opération auditée :
 * si l'opération est annulée, l'audit l'est aussi ; si elle réussit, l'audit existe forcément.
 * Ne jamais y placer de secret (mot de passe, jeton, hash).
 */
@Injectable()
export class AuditService {
  async record(tx: TenantTransaction, entry: AuditEntry): Promise<void> {
    await tx.auditLog.create({
      data: {
        tenantId: entry.tenantId,
        actorUserId: entry.actorUserId ?? null,
        deviceId: entry.deviceId ?? null,
        branchId: entry.branchId ?? null,
        action: entry.action,
        entityType: entry.entityType,
        entityId: entry.entityId ?? null,
        before: entry.before,
        after: entry.after,
        requestId: entry.requestId ?? null,
      },
    });
  }
}
