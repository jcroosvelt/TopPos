import {
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
  UnprocessableEntityException,
} from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { AuditService } from '../audit/audit.service';
import type { AuthContext } from '../auth/auth.types';
import { dec } from '../common/decimal';
import { pageArgs, PageQuery } from '../common/pagination';
import { PrismaService, TenantTransaction } from '../prisma/prisma.service';
import { money, parseAmount } from '../sales/money';
import { ExchangeRatesService } from '../exchange-rates/exchange-rates.service';
import { IDEMPOTENCY_KEY } from '../stock/dto/stock.dto';
import { postAccountTransaction } from './account-posting';
import {
  CreateAccountDto,
  CreateCategoryDto,
  CreateExpenseDto,
  CreateTransferDto,
  ExpenseListQuery,
  SummaryQuery,
  UpdateAccountDto,
  UpdateCategoryDto,
  VoidExpenseDto,
} from './dto/finance.dto';

const fail = (code: string, message: string) => new UnprocessableEntityException({ code, message });
const conflict = (code: string, message: string) => new ConflictException({ code, message });
const isP2002 = (e: unknown) =>
  e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002';

const dayStart = (d: string) => new Date(`${d}T00:00:00.000Z`);
const dayAfter = (d: string) => new Date(dayStart(d).getTime() + 86_400_000);

@Injectable()
export class FinanceService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
    private readonly rates: ExchangeRatesService,
  ) {}

  private assertBranch(auth: AuthContext, branchId: string | null | undefined): void {
    if (branchId && auth.branchId && auth.branchId !== branchId) {
      throw new ForbiddenException({
        code: 'branch_forbidden',
        message: "Vous n'avez pas accès à cette succursale.",
      });
    }
  }

  // ───────────── Comptes de trésorerie ─────────────

  private presentAccount(a: Prisma.FinancialAccountGetPayload<object>, movement: Prisma.Decimal) {
    return {
      id: a.id,
      name: a.name,
      kind: a.kind,
      currency: a.currency,
      openingBalance: money(a.openingBalance),
      balance: money(a.openingBalance.plus(movement)),
      isActive: a.isActive,
      version: a.version,
      createdAt: a.createdAt,
    };
  }

  async listAccounts(auth: AuthContext) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const rows = await tx.financialAccount.findMany({
        where: { tenantId: auth.tenantId },
        orderBy: { name: 'asc' },
      });
      const sums = await tx.financialTransaction.groupBy({
        by: ['accountId'],
        where: { tenantId: auth.tenantId },
        _sum: { amount: true },
      });
      const m = new Map(sums.map((s) => [s.accountId, dec(s._sum.amount ?? 0)]));
      return rows.map((a) => this.presentAccount(a, m.get(a.id) ?? dec(0)));
    });
  }

  async createAccount(auth: AuthContext, dto: CreateAccountDto) {
    const opening = dto.openingBalance ? parseAmount(dto.openingBalance, 'Solde', true) : dec(0);
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const business = await tx.business.findFirstOrThrow({ where: { tenantId: auth.tenantId } });
        const a = await tx.financialAccount.create({
          data: {
            tenantId: auth.tenantId,
            name: dto.name.trim(),
            kind: dto.kind,
            currency: business.baseCurrency,
            openingBalance: opening,
          },
        });
        await this.audit.record(tx, {
          tenantId: auth.tenantId,
          actorUserId: auth.userId,
          deviceId: auth.deviceId,
          action: 'account.created',
          entityType: 'financial_account',
          entityId: a.id,
          after: { name: a.name, kind: a.kind, openingBalance: money(opening) },
        });
        return this.presentAccount(a, dec(0));
      });
    } catch (e) {
      if (isP2002(e)) throw conflict('account_name_taken', 'Ce nom de compte existe déjà.');
      throw e;
    }
  }

  async updateAccount(auth: AuthContext, id: string, dto: UpdateAccountDto) {
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const exists = await tx.financialAccount.findFirst({
          where: { id, tenantId: auth.tenantId },
        });
        if (!exists) throw new NotFoundException('Compte introuvable');
        const r = await tx.financialAccount.updateMany({
          where: { id, tenantId: auth.tenantId, version: dto.version },
          data: {
            ...(dto.name !== undefined ? { name: dto.name.trim() } : {}),
            ...(dto.isActive !== undefined ? { isActive: dto.isActive } : {}),
            version: { increment: 1 },
          },
        });
        if (r.count === 0) {
          throw conflict(
            'version_conflict',
            'Compte modifié entre-temps. Rechargez puis réessayez.',
          );
        }
        const a = await tx.financialAccount.findFirstOrThrow({
          where: { id, tenantId: auth.tenantId },
        });
        const sum = await tx.financialTransaction.aggregate({
          where: { tenantId: auth.tenantId, accountId: id },
          _sum: { amount: true },
        });
        await this.audit.record(tx, {
          tenantId: auth.tenantId,
          actorUserId: auth.userId,
          deviceId: auth.deviceId,
          action: 'account.updated',
          entityType: 'financial_account',
          entityId: id,
          before: { name: exists.name, isActive: exists.isActive },
          after: { name: a.name, isActive: a.isActive },
        });
        return this.presentAccount(a, dec(sum._sum.amount ?? 0));
      });
    } catch (e) {
      if (isP2002(e)) throw conflict('account_name_taken', 'Ce nom de compte existe déjà.');
      throw e;
    }
  }

  // ───────────── Catégories de dépenses ─────────────

  listCategories(auth: AuthContext) {
    return this.prisma.withTenant(auth.tenantId, (tx) =>
      tx.expenseCategory.findMany({
        where: { tenantId: auth.tenantId },
        orderBy: { name: 'asc' },
        select: { id: true, name: true, isActive: true },
      }),
    );
  }

  async createCategory(auth: AuthContext, dto: CreateCategoryDto) {
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const c = await tx.expenseCategory.create({
          data: { tenantId: auth.tenantId, name: dto.name.trim() },
        });
        await this.audit.record(tx, {
          tenantId: auth.tenantId,
          actorUserId: auth.userId,
          deviceId: auth.deviceId,
          action: 'expense_category.created',
          entityType: 'expense_category',
          entityId: c.id,
          after: { name: c.name },
        });
        return { id: c.id, name: c.name, isActive: c.isActive };
      });
    } catch (e) {
      if (isP2002(e)) throw conflict('category_name_taken', 'Cette catégorie existe déjà.');
      throw e;
    }
  }

  async updateCategory(auth: AuthContext, id: string, dto: UpdateCategoryDto) {
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const r = await tx.expenseCategory.updateMany({
          where: { id, tenantId: auth.tenantId },
          data: {
            ...(dto.name !== undefined ? { name: dto.name.trim() } : {}),
            ...(dto.isActive !== undefined ? { isActive: dto.isActive } : {}),
          },
        });
        if (r.count === 0) throw new NotFoundException('Catégorie introuvable');
        const c = await tx.expenseCategory.findFirstOrThrow({
          where: { id, tenantId: auth.tenantId },
        });
        await this.audit.record(tx, {
          tenantId: auth.tenantId,
          actorUserId: auth.userId,
          deviceId: auth.deviceId,
          action: 'expense_category.updated',
          entityType: 'expense_category',
          entityId: id,
          after: { name: c.name, isActive: c.isActive },
        });
        return { id: c.id, name: c.name, isActive: c.isActive };
      });
    } catch (e) {
      if (isP2002(e)) throw conflict('category_name_taken', 'Cette catégorie existe déjà.');
      throw e;
    }
  }

  // ───────────── Dépenses ─────────────

  private presentExpense(e: Prisma.ExpenseGetPayload<object>) {
    return {
      id: e.id,
      branchId: e.branchId,
      categoryId: e.categoryId,
      accountId: e.accountId,
      amount: money(e.amount),
      ...(e.currency
        ? {
            currency: e.currency,
            foreignAmount: money(e.foreignAmount!),
            exchangeRate: e.exchangeRate!.toFixed(8),
          }
        : {}),
      description: e.description,
      expenseDate: e.expenseDate.toISOString().slice(0, 10),
      status: e.status,
      voidReason: e.voidReason,
      voidedAt: e.voidedAt,
      createdAt: e.createdAt,
    };
  }

  async createExpense(auth: AuthContext, dto: CreateExpenseDto, key: string | undefined) {
    if (!key || !IDEMPOTENCY_KEY.test(key)) {
      throw fail(
        'idempotency_key_required',
        'En-tête Idempotency-Key obligatoire (8 à 128 caractères : lettres, chiffres, . _ : -).',
      );
    }
    this.assertBranch(auth, dto.branchId);
    const entered = parseAmount(dto.amount, 'Dépense');
    const run = () =>
      this.prisma.withTenant(auth.tenantId, (tx) => this.expenseInTx(tx, auth, dto, entered, key));
    try {
      return await run();
    } catch (e) {
      if (isP2002(e)) return run();
      throw e;
    }
  }

  private async expenseInTx(
    tx: TenantTransaction,
    auth: AuthContext,
    dto: CreateExpenseDto,
    entered: Prisma.Decimal,
    key: string,
  ) {
    const tenantId = auth.tenantId;
    const prior = await tx.expense.findFirst({ where: { tenantId, idempotencyKey: key } });
    if (prior) {
      // Rejeu : on compare le montant saisi (le taux a pu changer depuis).
      const sameAmount = dto.currency
        ? prior.currency === dto.currency && !!prior.foreignAmount?.equals(entered)
        : !prior.currency && prior.amount.equals(entered);
      if (!sameAmount || prior.categoryId !== dto.categoryId || prior.accountId !== dto.accountId) {
        throw fail(
          'idempotency_conflict',
          'Cette Idempotency-Key a déjà servi pour une autre opération.',
        );
      }
      return { ...this.presentExpense(prior), replayed: true };
    }
    const category = await tx.expenseCategory.findFirst({
      where: { id: dto.categoryId, tenantId },
    });
    if (!category) throw new NotFoundException('Catégorie introuvable');
    if (!category.isActive) throw conflict('category_inactive', 'Catégorie désactivée.');
    if (dto.branchId) {
      const b = await tx.branch.findFirst({ where: { id: dto.branchId, tenantId } });
      if (!b) throw new NotFoundException('Succursale introuvable');
    }
    const account = await tx.financialAccount.findFirst({ where: { id: dto.accountId, tenantId } });
    if (!account) throw new NotFoundException('Compte introuvable');
    const today = new Date().toISOString().slice(0, 10);
    const conv = await this.rates.convert(tx, tenantId, entered, dto.currency);
    const amount = conv.base;
    const expense = await tx.expense.create({
      data: {
        tenantId,
        branchId: dto.branchId ?? auth.branchId ?? null,
        categoryId: category.id,
        accountId: dto.accountId,
        amount,
        currency: conv.currency,
        foreignAmount: conv.foreignAmount,
        exchangeRate: conv.exchangeRate,
        description: dto.description.trim(),
        expenseDate: dayStart(dto.expenseDate ?? today),
        idempotencyKey: key,
        actorUserId: auth.userId,
      },
    });
    await postAccountTransaction(tx, {
      tenantId,
      accountId: dto.accountId,
      kind: 'expense',
      amount: amount.neg(),
      refType: 'expense',
      refId: expense.id,
      note: expense.description,
      actorUserId: auth.userId,
    });
    await this.audit.record(tx, {
      tenantId,
      actorUserId: auth.userId,
      deviceId: auth.deviceId,
      branchId: expense.branchId,
      action: 'expense.created',
      entityType: 'expense',
      entityId: expense.id,
      after: { amount: money(amount), category: category.name },
    });
    return { ...this.presentExpense(expense), replayed: false };
  }

  async voidExpense(auth: AuthContext, id: string, dto: VoidExpenseDto) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const e = await tx.expense.findFirst({ where: { id, tenantId: auth.tenantId } });
      if (!e) throw new NotFoundException('Dépense introuvable');
      this.assertBranch(auth, e.branchId);
      // La transition recorded → voided n'a lieu qu'une fois (compare-and-set) : un seul contre-passement.
      const r = await tx.expense.updateMany({
        where: { id, tenantId: auth.tenantId, status: 'recorded' },
        data: {
          status: 'voided',
          voidedAt: new Date(),
          voidedBy: auth.userId,
          voidReason: dto.reason.trim(),
        },
      });
      if (r.count === 0) throw conflict('expense_already_voided', 'Dépense déjà annulée.');
      await postAccountTransaction(tx, {
        tenantId: auth.tenantId,
        accountId: e.accountId,
        kind: 'expense_void',
        amount: e.amount,
        refType: 'expense',
        refId: e.id,
        note: `annulation : ${dto.reason.trim()}`,
        actorUserId: auth.userId,
      });
      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        branchId: e.branchId,
        action: 'expense.voided',
        entityType: 'expense',
        entityId: id,
        before: { status: 'recorded', amount: money(e.amount) },
        after: { status: 'voided', reason: dto.reason.trim() },
      });
      return this.presentExpense(await tx.expense.findFirstOrThrow({ where: { id } }));
    });
  }

  async listExpenses(auth: AuthContext, q: ExpenseListQuery) {
    const where: Prisma.ExpenseWhereInput = {
      tenantId: auth.tenantId,
      ...(auth.branchId ? { OR: [{ branchId: auth.branchId }, { branchId: null }] } : {}),
      ...(q.categoryId ? { categoryId: q.categoryId } : {}),
      ...(q.status ? { status: q.status } : {}),
      ...(q.from || q.to
        ? {
            expenseDate: {
              ...(q.from ? { gte: dayStart(q.from) } : {}),
              ...(q.to ? { lte: dayStart(q.to) } : {}),
            },
          }
        : {}),
    };
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const [rows, total] = await Promise.all([
        tx.expense.findMany({
          where,
          orderBy: [{ expenseDate: 'desc' }, { createdAt: 'desc' }, { id: 'desc' }],
          ...pageArgs(q),
        }),
        tx.expense.count({ where }),
      ]);
      return {
        items: rows.map((e) => this.presentExpense(e)),
        page: q.page,
        pageSize: q.pageSize,
        total,
      };
    });
  }

  // ───────────── Synthèse financière ─────────────

  /**
   * Synthèse de gestion (PAS une comptabilité réglementaire) :
   * résultat estimé = marge brute − dépenses. Ventes retenues : non annulées, dont la date réelle
   * (`occurred_at`) tombe dans la période ; retours rattachés à la vente d'origine.
   */
  async summary(auth: AuthContext, q: SummaryQuery) {
    const branchId = q.branchId ?? auth.branchId ?? null;
    this.assertBranch(auth, q.branchId);
    const from = q.from ? dayStart(q.from) : new Date('1970-01-01T00:00:00.000Z');
    const to = q.to ? dayAfter(q.to) : new Date('2999-01-01T00:00:00.000Z');
    const tenantId = auth.tenantId;
    return this.prisma.withTenant(tenantId, async (tx) => {
      const business = await tx.business.findFirstOrThrow({ where: { tenantId } });
      type Row = { v: Prisma.Decimal | null };
      const one = async (rows: Promise<Row[]>) => dec((await rows)[0]?.v ?? 0);

      const grossNet = await one(tx.$queryRaw<Row[]>`
        SELECT COALESCE(SUM(l.net_amount), 0) AS v
        FROM sale_lines l JOIN sales s ON s.tenant_id = l.tenant_id AND s.id = l.sale_id
        WHERE s.tenant_id = ${tenantId}::uuid AND s.status = 'completed'
          AND s.occurred_at >= ${from} AND s.occurred_at < ${to}
          AND (${branchId}::uuid IS NULL OR s.branch_id = ${branchId}::uuid)`);
      const returnedNet = await one(tx.$queryRaw<Row[]>`
        SELECT COALESCE(SUM(r.amount * l.net_amount / NULLIF(l.line_total, 0)), 0) AS v
        FROM sale_return_lines r
        JOIN sale_lines l ON l.tenant_id = r.tenant_id AND l.id = r.sale_line_id
        JOIN sales s ON s.tenant_id = l.tenant_id AND s.id = l.sale_id
        WHERE s.tenant_id = ${tenantId}::uuid AND s.status = 'completed'
          AND s.occurred_at >= ${from} AND s.occurred_at < ${to}
          AND (${branchId}::uuid IS NULL OR s.branch_id = ${branchId}::uuid)`);
      const cogsSold = await one(tx.$queryRaw<Row[]>`
        SELECT COALESCE(SUM(l.cost_price * l.quantity), 0) AS v
        FROM sale_lines l JOIN sales s ON s.tenant_id = l.tenant_id AND s.id = l.sale_id
        WHERE s.tenant_id = ${tenantId}::uuid AND s.status = 'completed'
          AND s.occurred_at >= ${from} AND s.occurred_at < ${to}
          AND (${branchId}::uuid IS NULL OR s.branch_id = ${branchId}::uuid)`);
      const cogsReturned = await one(tx.$queryRaw<Row[]>`
        SELECT COALESCE(SUM(l.cost_price * r.quantity), 0) AS v
        FROM sale_return_lines r
        JOIN sale_lines l ON l.tenant_id = r.tenant_id AND l.id = r.sale_line_id
        JOIN sales s ON s.tenant_id = l.tenant_id AND s.id = l.sale_id
        WHERE s.tenant_id = ${tenantId}::uuid AND s.status = 'completed'
          AND s.occurred_at >= ${from} AND s.occurred_at < ${to}
          AND (${branchId}::uuid IS NULL OR s.branch_id = ${branchId}::uuid)`);
      const expenses = await one(tx.$queryRaw<Row[]>`
        SELECT COALESCE(SUM(amount), 0) AS v FROM expenses
        WHERE tenant_id = ${tenantId}::uuid AND status = 'recorded'
          AND expense_date >= ${from}::date AND expense_date < ${to}::date
          AND (${branchId}::uuid IS NULL OR branch_id = ${branchId}::uuid)`);
      const receivables = await one(tx.$queryRaw<Row[]>`
        SELECT COALESCE(SUM(b), 0) AS v FROM (
          SELECT SUM(amount) AS b FROM customer_ledger_entries
          WHERE tenant_id = ${tenantId}::uuid GROUP BY customer_id HAVING SUM(amount) > 0) x`);
      const payables = await one(tx.$queryRaw<Row[]>`
        SELECT COALESCE(SUM(b), 0) AS v FROM (
          SELECT SUM(amount) AS b FROM supplier_ledger_entries
          WHERE tenant_id = ${tenantId}::uuid GROUP BY supplier_id HAVING SUM(amount) > 0) x`);
      const stockValue = await one(tx.$queryRaw<Row[]>`
        SELECT COALESCE(SUM(i.quantity * v.cost_price), 0) AS v
        FROM inventories i JOIN product_variants v ON v.tenant_id = i.tenant_id AND v.id = i.variant_id
        WHERE i.tenant_id = ${tenantId}::uuid AND i.quantity > 0
          AND (${branchId}::uuid IS NULL OR i.branch_id = ${branchId}::uuid)`);

      const accounts = await this.listAccountsIn(tx, tenantId);
      const revenue = grossNet.minus(returnedNet);
      const cogs = cogsSold.minus(cogsReturned);
      const margin = revenue.minus(cogs);
      return {
        currency: business.baseCurrency,
        period: { from: q.from ?? null, to: q.to ?? null, branchId },
        revenueExTax: money(revenue),
        costOfGoodsSold: money(cogs),
        grossMargin: money(margin),
        expenses: money(expenses),
        estimatedResult: money(margin.minus(expenses)),
        receivables: money(receivables),
        payables: money(payables),
        stockValueAtCost: money(stockValue),
        accounts,
        accountsTotal: money(accounts.reduce((a, x) => a.plus(dec(x.balance)), dec(0))),
        notice:
          'Synthèse de gestion estimative : elle ne remplace pas une comptabilité réglementaire.',
      };
    });
  }

  // ───────────── Virements entre comptes ─────────────

  async transfer(auth: AuthContext, dto: CreateTransferDto, key: string | undefined) {
    if (!key || !IDEMPOTENCY_KEY.test(key)) {
      throw fail(
        'idempotency_key_required',
        'En-tête Idempotency-Key obligatoire (8 à 128 caractères : lettres, chiffres, . _ : -).',
      );
    }
    const amount = parseAmount(dto.amount, 'Virement');
    if (dto.fromAccountId === dto.toAccountId) {
      throw fail('same_account', 'Les comptes source et destination doivent différer.');
    }
    const run = () =>
      this.prisma.withTenant(auth.tenantId, async (tx) => {
        const tenantId = auth.tenantId;
        const prior = await tx.accountTransfer.findFirst({
          where: { tenantId, idempotencyKey: key },
        });
        if (prior) {
          if (
            prior.fromAccountId !== dto.fromAccountId ||
            prior.toAccountId !== dto.toAccountId ||
            !prior.amount.equals(amount)
          ) {
            throw fail(
              'idempotency_conflict',
              'Cette Idempotency-Key a déjà servi pour une autre opération.',
            );
          }
          return { ...this.presentTransfer(prior), replayed: true };
        }
        // Verrou des deux comptes (ordre stable) : le contrôle du solde ne peut pas être doublé.
        const ids = [dto.fromAccountId, dto.toAccountId].sort();
        const locked = await tx.$queryRaw<Array<{ id: string }>>`
          SELECT id FROM financial_accounts
          WHERE tenant_id = ${tenantId}::uuid AND id IN (${ids[0]}::uuid, ${ids[1]}::uuid)
          ORDER BY id FOR UPDATE`;
        if (locked.length !== 2) throw new NotFoundException('Compte introuvable');
        const from = await tx.financialAccount.findFirstOrThrow({
          where: { id: dto.fromAccountId, tenantId },
        });
        const moved = await tx.financialTransaction.aggregate({
          where: { tenantId, accountId: from.id },
          _sum: { amount: true },
        });
        const balance = from.openingBalance.plus(dec(moved._sum.amount ?? 0));
        if (balance.lt(amount)) {
          throw conflict(
            'insufficient_funds',
            `Solde insuffisant sur « ${from.name} » (${money(balance)}).`,
          );
        }
        const row = await tx.accountTransfer.create({
          data: {
            tenantId,
            fromAccountId: dto.fromAccountId,
            toAccountId: dto.toAccountId,
            amount,
            note: dto.note?.trim() ?? null,
            idempotencyKey: key,
            actorUserId: auth.userId,
          },
        });
        await postAccountTransaction(tx, {
          tenantId,
          accountId: dto.fromAccountId,
          kind: 'transfer_out',
          amount: amount.neg(),
          refType: 'transfer',
          refId: row.id,
          note: dto.note?.trim() ?? null,
          actorUserId: auth.userId,
        });
        await postAccountTransaction(tx, {
          tenantId,
          accountId: dto.toAccountId,
          kind: 'transfer_in',
          amount,
          refType: 'transfer',
          refId: row.id,
          note: dto.note?.trim() ?? null,
          actorUserId: auth.userId,
        });
        await this.audit.record(tx, {
          tenantId,
          actorUserId: auth.userId,
          deviceId: auth.deviceId,
          branchId: auth.branchId ?? null,
          action: 'finance.transfer',
          entityType: 'account_transfer',
          entityId: row.id,
          after: { from: dto.fromAccountId, to: dto.toAccountId, amount: money(amount) },
        });
        return { ...this.presentTransfer(row), replayed: false };
      });
    try {
      return await run();
    } catch (e) {
      if (isP2002(e)) return run();
      throw e;
    }
  }

  private presentTransfer(t: Prisma.AccountTransferGetPayload<object>) {
    return {
      id: t.id,
      fromAccountId: t.fromAccountId,
      toAccountId: t.toAccountId,
      amount: money(t.amount),
      note: t.note,
      createdAt: t.createdAt,
    };
  }

  async listTransfers(auth: AuthContext, q: PageQuery) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const where = { tenantId: auth.tenantId };
      const [rows, total] = await Promise.all([
        tx.accountTransfer.findMany({
          where,
          orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
          ...pageArgs(q),
        }),
        tx.accountTransfer.count({ where }),
      ]);
      return {
        items: rows.map((r) => this.presentTransfer(r)),
        page: q.page,
        pageSize: q.pageSize,
        total,
      };
    });
  }

  private async listAccountsIn(tx: TenantTransaction, tenantId: string) {
    const rows = await tx.financialAccount.findMany({
      where: { tenantId, isActive: true },
      orderBy: { name: 'asc' },
    });
    const sums = await tx.financialTransaction.groupBy({
      by: ['accountId'],
      where: { tenantId },
      _sum: { amount: true },
    });
    const m = new Map(sums.map((s) => [s.accountId, dec(s._sum.amount ?? 0)]));
    return rows.map((a) => ({
      id: a.id,
      name: a.name,
      kind: a.kind,
      balance: money(a.openingBalance.plus(m.get(a.id) ?? dec(0))),
    }));
  }
}
