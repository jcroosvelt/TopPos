import { Injectable } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import type { TenantTransaction } from '../prisma/prisma.service';

export interface PlatformAuditEntry {
  adminId: string | null;
  action: string;
  entityType: string;
  entityId?: string | null;
  installationId?: string | null;
  details?: Prisma.InputJsonValue;
  requestId?: string;
}

/** Journal d'audit de l'éditeur : écrit dans la même transaction que l'action (ajout seul). */
@Injectable()
export class PlatformAuditService {
  async record(tx: TenantTransaction, e: PlatformAuditEntry): Promise<void> {
    await tx.platformAuditLog.create({
      data: {
        adminId: e.adminId,
        action: e.action,
        entityType: e.entityType,
        entityId: e.entityId ?? null,
        installationId: e.installationId ?? null,
        details: e.details,
        requestId: e.requestId ?? null,
      },
    });
  }
}
