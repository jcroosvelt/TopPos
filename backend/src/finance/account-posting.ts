import { ConflictException, NotFoundException } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import type { TenantTransaction } from '../prisma/prisma.service';

/**
 * Inscrit un mouvement signé (positif = entrée) sur un compte de trésorerie.
 * Le compte doit exister, être actif et tenu dans la devise de l'entreprise (le multi-devises
 * est hors périmètre de la Phase 5 : une seule devise de base, voir ADR-008).
 */
export async function postAccountTransaction(
  tx: TenantTransaction,
  input: {
    tenantId: string;
    accountId: string;
    kind:
      | 'supplier_payment'
      | 'customer_payment'
      | 'expense'
      | 'expense_void'
      | 'adjustment'
      | 'supplier_refund'
      | 'transfer_in'
      | 'transfer_out';
    amount: Prisma.Decimal;
    refType?: string;
    refId?: string;
    note?: string | null;
    idempotencyKey?: string | null;
    actorUserId?: string | null;
  },
): Promise<void> {
  const account = await tx.financialAccount.findFirst({
    where: { id: input.accountId, tenantId: input.tenantId },
  });
  if (!account) throw new NotFoundException('Compte introuvable');
  if (!account.isActive) {
    throw new ConflictException({ code: 'account_inactive', message: 'Compte désactivé.' });
  }
  const business = await tx.business.findFirstOrThrow({ where: { tenantId: input.tenantId } });
  if (account.currency !== business.baseCurrency) {
    throw new ConflictException({
      code: 'account_currency_mismatch',
      message: `Ce compte est en ${account.currency} ; seule la devise de base (${business.baseCurrency}) est gérée.`,
    });
  }
  await tx.financialTransaction.create({
    data: {
      tenantId: input.tenantId,
      accountId: input.accountId,
      kind: input.kind,
      amount: input.amount,
      refType: input.refType ?? null,
      refId: input.refId ?? null,
      note: input.note ?? null,
      idempotencyKey: input.idempotencyKey ?? null,
      actorUserId: input.actorUserId ?? null,
    },
  });
}
