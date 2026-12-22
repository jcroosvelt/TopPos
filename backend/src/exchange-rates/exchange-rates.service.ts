import { Injectable, UnprocessableEntityException } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { AuditService } from '../audit/audit.service';
import { LicenseService } from '../licensing/license.service';
import type { AuthContext } from '../auth/auth.types';
import { dec, roundMoney } from '../common/decimal';
import { pageArgs } from '../common/pagination';
import { PrismaService, TenantTransaction } from '../prisma/prisma.service';
import { CreateRateDto, RateHistoryQuery } from './dto/exchange-rates.dto';

const fail = (code: string, message: string) => new UnprocessableEntityException({ code, message });

type RateRow = {
  id: string;
  currency: string;
  rate: Prisma.Decimal;
  note: string | null;
  createdAt: Date;
};

const present = (r: RateRow) => ({
  id: r.id,
  currency: r.currency,
  rate: dec(r.rate).toFixed(8),
  note: r.note,
  createdAt: r.createdAt,
});

@Injectable()
export class ExchangeRatesService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
    private readonly licenses: LicenseService,
  ) {}

  /** Dernier taux enregistré par devise. */
  latest(auth: AuthContext) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const business = await tx.business.findFirstOrThrow({ where: { tenantId: auth.tenantId } });
      const rows = await tx.exchangeRate.findMany({
        where: { tenantId: auth.tenantId },
        orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
      });
      const seen = new Set<string>();
      const items = rows.filter((r) => (seen.has(r.currency) ? false : !!seen.add(r.currency)));
      return { baseCurrency: business.baseCurrency, items: items.map(present) };
    });
  }

  history(auth: AuthContext, q: RateHistoryQuery) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const rows = await tx.exchangeRate.findMany({
        where: { tenantId: auth.tenantId, ...(q.currency ? { currency: q.currency } : {}) },
        orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
        ...pageArgs(q),
      });
      return { items: rows.map(present) };
    });
  }

  create(auth: AuthContext, dto: CreateRateDto) {
    const rate = dec(dto.rate);
    if (rate.lte(0)) throw fail('invalid_rate', 'Le taux doit être strictement positif.');
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const business = await tx.business.findFirstOrThrow({ where: { tenantId: auth.tenantId } });
      if (dto.currency === business.baseCurrency) {
        throw fail('base_currency', 'La devise de base ne peut pas avoir de taux de change.');
      }
      const row = await tx.exchangeRate.create({
        data: {
          tenantId: auth.tenantId,
          currency: dto.currency,
          rate,
          note: dto.note ?? null,
          actorUserId: auth.userId,
        },
      });
      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        branchId: auth.branchId ?? null,
        action: 'exchange_rate.created',
        entityType: 'exchange_rate',
        entityId: row.id,
        after: present(row),
      });
      return present(row);
    });
  }

  /**
   * Convertit un montant saisi dans `currency` (absente ou égale à la devise de base = inchangé).
   * Renvoie la contre-valeur en devise de base et, le cas échéant, les champs à figer.
   */
  async convert(
    tx: TenantTransaction,
    tenantId: string,
    amount: Prisma.Decimal,
    currency?: string,
  ): Promise<{
    base: Prisma.Decimal;
    currency: string | null;
    foreignAmount: Prisma.Decimal | null;
    exchangeRate: Prisma.Decimal | null;
  }> {
    const business = await tx.business.findFirstOrThrow({ where: { tenantId } });
    if (!currency || currency === business.baseCurrency) {
      return { base: amount, currency: null, foreignAmount: null, exchangeRate: null };
    }
    const rate = await this.currentRate(tx, tenantId, business.baseCurrency, currency);
    const base = roundMoney(amount.times(rate));
    if (base.lte(0)) throw fail('invalid_amount', 'Montant converti nul.');
    return { base, currency, foreignAmount: amount, exchangeRate: rate };
  }

  /** Taux courant d'une devise étrangère ; erreur `rate_missing` s'il n'y en a pas. */
  async currentRate(
    tx: TenantTransaction,
    tenantId: string,
    baseCurrency: string,
    currency: string,
  ): Promise<Prisma.Decimal> {
    if (currency === baseCurrency) {
      throw fail('base_currency', 'Ne précisez pas la devise pour un paiement en devise de base.');
    }
    await this.licenses.assertModule(tx, tenantId, 'multi_currency');
    const row = await tx.exchangeRate.findFirst({
      where: { tenantId, currency },
      orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
    });
    if (!row) {
      throw fail('rate_missing', `Aucun taux de change enregistré pour ${currency}.`);
    }
    return dec(row.rate);
  }
}
