import {
  ConflictException,
  ForbiddenException,
  UnprocessableEntityException,
} from '@nestjs/common';
import { Prisma } from '@prisma/client';
import type { AuthContext } from '../auth/auth.types';
import type { TenantTransaction } from '../prisma/prisma.service';

export const fail = (code: string, message: string) =>
  new UnprocessableEntityException({ code, message });
export const conflict = (code: string, message: string) => new ConflictException({ code, message });
export const versionConflict = () =>
  conflict('version_conflict', 'Élément modifié entre-temps. Rechargez puis réessayez.');

export const isUnique = (e: unknown): boolean =>
  e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002';

export function assertBranch(auth: AuthContext, branchId: string): void {
  if (auth.branchId && auth.branchId !== branchId) {
    throw new ForbiddenException({
      code: 'branch_forbidden',
      message: "Vous n'avez pas accès à cette succursale.",
    });
  }
}

export function assertPermission(auth: AuthContext, code: string, message: string): void {
  if (!auth.permissions.has(code)) {
    throw new ForbiddenException({ code: 'permission_denied', message });
  }
}

/** Un code scanné ne doit désigner qu'une chose : article, ou conditionnement. */
export async function assertCodeFree(
  tx: TenantTransaction,
  tenantId: string,
  code: string,
): Promise<void> {
  const [barcode, sku, unit] = await Promise.all([
    tx.barcode.findFirst({ where: { tenantId, code } }),
    tx.productVariant.findFirst({ where: { tenantId, sku: code } }),
    tx.variantUnit.findFirst({ where: { tenantId, barcode: code } }),
  ]);
  if (barcode || sku || unit) throw conflict('barcode_taken', 'Ce code-barres existe déjà.');
}

/** Numéro séquentiel par succursale (`C-PRINCIPALE-000012`). */
export async function nextDocumentNumber(
  tx: TenantTransaction,
  tenantId: string,
  branch: { id: string; code: string },
  kind: string,
  prefix: string,
): Promise<string> {
  const rows = await tx.$queryRaw<Array<{ last_value: number }>>`
    INSERT INTO document_sequences (tenant_id, branch_id, kind, last_value)
    VALUES (${tenantId}::uuid, ${branch.id}::uuid, ${kind}, 1)
    ON CONFLICT (tenant_id, branch_id, kind)
    DO UPDATE SET last_value = document_sequences.last_value + 1
    RETURNING last_value`;
  return `${prefix}-${branch.code}-${String(rows[0].last_value).padStart(6, '0')}`;
}
