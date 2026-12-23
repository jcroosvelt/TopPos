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
import { postAccountTransaction } from '../finance/account-posting';
import { PrismaService, TenantTransaction } from '../prisma/prisma.service';
import { CashService } from '../sales/cash.service';
import { money, parseAmount } from '../sales/money';
import { IDEMPOTENCY_KEY } from '../stock/dto/stock.dto';
import {
  CreateCustomerDto,
  CustomerListQuery,
  CustomerPaymentDto,
  UpdateCustomerDto,
} from './dto/customers.dto';

const fail = (code: string, message: string) => new UnprocessableEntityException({ code, message });
const conflict = (code: string, message: string) => new ConflictException({ code, message });
const isP2002 = (e: unknown) =>
  e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002';

type CustomerRow = Prisma.CustomerGetPayload<object>;

@Injectable()
export class CustomersService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
    private readonly cash: CashService,
  ) {}

  private present(c: CustomerRow, balance: Prisma.Decimal) {
    const available = c.creditLimit.minus(balance);
    return {
      id: c.id,
      name: c.name,
      phone: c.phone,
      email: c.email,
      address: c.address,
      notes: c.notes,
      creditLimit: money(c.creditLimit),
      priceGroup: c.priceGroup,
      /** Solde dû par le client (négatif = avance en sa faveur). */
      balance: money(balance),
      availableCredit: money(available.lt(0) ? dec(0) : available),
      isActive: c.isActive,
      version: c.version,
      createdAt: c.createdAt,
      updatedAt: c.updatedAt,
    };
  }

  private async balanceOf(tx: TenantTransaction, tenantId: string, customerId: string) {
    const r = await tx.customerLedgerEntry.aggregate({
      where: { tenantId, customerId },
      _sum: { amount: true },
    });
    return dec(r._sum.amount ?? 0);
  }

  async list(auth: AuthContext, q: CustomerListQuery) {
    const where: Prisma.CustomerWhereInput = {
      tenantId: auth.tenantId,
      ...(q.q
        ? {
            OR: [
              { name: { contains: q.q, mode: 'insensitive' } },
              { phone: { contains: q.q } },
              { email: { contains: q.q, mode: 'insensitive' } },
            ],
          }
        : {}),
      ...(q.activeOnly === 'true' ? { isActive: true } : {}),
    };
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const [rows, total] = await Promise.all([
        tx.customer.findMany({ where, orderBy: [{ name: 'asc' }, { id: 'asc' }], ...pageArgs(q) }),
        tx.customer.count({ where }),
      ]);
      const sums = await tx.customerLedgerEntry.groupBy({
        by: ['customerId'],
        where: { tenantId: auth.tenantId, customerId: { in: rows.map((r) => r.id) } },
        _sum: { amount: true },
      });
      const bal = new Map(sums.map((s) => [s.customerId, dec(s._sum.amount ?? 0)]));
      return {
        items: rows.map((c) => this.present(c, bal.get(c.id) ?? dec(0))),
        page: q.page,
        pageSize: q.pageSize,
        total,
      };
    });
  }

  async get(auth: AuthContext, id: string) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const c = await tx.customer.findFirst({ where: { id, tenantId: auth.tenantId } });
      if (!c) throw new NotFoundException('Client introuvable');
      return this.present(c, await this.balanceOf(tx, auth.tenantId, id));
    });
  }

  async create(auth: AuthContext, dto: CreateCustomerDto) {
    const limit = dto.creditLimit ? parseAmount(dto.creditLimit, 'Limite', true) : dec(0);
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const c = await tx.customer.create({
        data: {
          tenantId: auth.tenantId,
          name: dto.name.trim(),
          phone: dto.phone?.trim() ?? null,
          email: dto.email?.trim().toLowerCase() ?? null,
          address: dto.address?.trim() ?? null,
          notes: dto.notes?.trim() ?? null,
          creditLimit: limit,
        },
      });
      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        action: 'customer.created',
        entityType: 'customer',
        entityId: c.id,
        after: { name: c.name, creditLimit: money(limit) },
      });
      return this.present(c, dec(0));
    });
  }

  async update(auth: AuthContext, id: string, dto: UpdateCustomerDto) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const before = await tx.customer.findFirst({ where: { id, tenantId: auth.tenantId } });
      if (!before) throw new NotFoundException('Client introuvable');
      const limit =
        dto.creditLimit !== undefined ? parseAmount(dto.creditLimit, 'Limite', true) : undefined;
      const r = await tx.customer.updateMany({
        where: { id, tenantId: auth.tenantId, version: dto.version },
        data: {
          ...(dto.name !== undefined ? { name: dto.name.trim() } : {}),
          ...(dto.phone !== undefined ? { phone: dto.phone.trim() } : {}),
          ...(dto.email !== undefined ? { email: dto.email.trim().toLowerCase() } : {}),
          ...(dto.address !== undefined ? { address: dto.address.trim() } : {}),
          ...(dto.notes !== undefined ? { notes: dto.notes.trim() } : {}),
          ...(limit !== undefined ? { creditLimit: limit } : {}),
          ...(dto.isActive !== undefined ? { isActive: dto.isActive } : {}),
          version: { increment: 1 },
        },
      });
      if (r.count === 0) {
        throw conflict(
          'version_conflict',
          'Le client a été modifié entre-temps. Rechargez puis réessayez.',
        );
      }
      const c = await tx.customer.findFirstOrThrow({ where: { id, tenantId: auth.tenantId } });
      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        action: 'customer.updated',
        entityType: 'customer',
        entityId: id,
        before: {
          name: before.name,
          creditLimit: money(before.creditLimit),
          isActive: before.isActive,
        },
        after: { name: c.name, creditLimit: money(c.creditLimit), isActive: c.isActive },
      });
      return this.present(c, await this.balanceOf(tx, auth.tenantId, id));
    });
  }

  async ledger(auth: AuthContext, id: string, q: PageQuery) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const c = await tx.customer.findFirst({ where: { id, tenantId: auth.tenantId } });
      if (!c) throw new NotFoundException('Client introuvable');
      const where = { tenantId: auth.tenantId, customerId: id };
      const [rows, total] = await Promise.all([
        tx.customerLedgerEntry.findMany({
          where,
          orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
          ...pageArgs(q),
        }),
        tx.customerLedgerEntry.count({ where }),
      ]);
      return {
        items: rows.map((e) => ({
          id: e.id,
          type: e.type,
          amount: money(e.amount),
          saleId: e.saleId,
          methodId: e.methodId,
          accountId: e.accountId,
          note: e.note,
          createdAt: e.createdAt,
        })),
        page: q.page,
        pageSize: q.pageSize,
        total,
        balance: money(await this.balanceOf(tx, auth.tenantId, id)),
      };
    });
  }

  // ───────────── Règlement d'une créance ─────────────

  async pay(auth: AuthContext, id: string, dto: CustomerPaymentDto, key: string | undefined) {
    if (!key || !IDEMPOTENCY_KEY.test(key)) {
      throw fail(
        'idempotency_key_required',
        'En-tête Idempotency-Key obligatoire (8 à 128 caractères : lettres, chiffres, . _ : -).',
      );
    }
    const amount = parseAmount(dto.amount, 'Règlement');
    const run = () =>
      this.prisma.withTenant(auth.tenantId, (tx) => this.payInTx(tx, auth, id, dto, amount, key));
    try {
      return await run();
    } catch (e) {
      if (isP2002(e)) return run();
      throw e;
    }
  }

  private async payInTx(
    tx: TenantTransaction,
    auth: AuthContext,
    id: string,
    dto: CustomerPaymentDto,
    amount: Prisma.Decimal,
    key: string,
  ) {
    const tenantId = auth.tenantId;
    const prior = await tx.customerLedgerEntry.findFirst({
      where: { tenantId, idempotencyKey: key },
    });
    if (prior) {
      if (prior.customerId !== id || !prior.amount.neg().equals(amount)) {
        throw fail(
          'idempotency_conflict',
          'Cette Idempotency-Key a déjà servi pour une autre opération.',
        );
      }
      const c = await tx.customer.findFirstOrThrow({ where: { id, tenantId } });
      return {
        entry: { id: prior.id, amount: money(prior.amount), createdAt: prior.createdAt },
        customer: this.present(c, await this.balanceOf(tx, tenantId, id)),
        replayed: true,
      };
    }

    const locked = await tx.$queryRaw<Array<{ id: string }>>`
      SELECT id FROM customers WHERE id = ${id}::uuid AND tenant_id = ${tenantId}::uuid FOR UPDATE`;
    if (!locked[0]) throw new NotFoundException('Client introuvable');
    const customer = await tx.customer.findFirstOrThrow({ where: { id, tenantId } });

    const method = await tx.paymentMethod.findFirst({ where: { id: dto.methodId, tenantId } });
    if (!method) throw new NotFoundException('Moyen de paiement introuvable');
    if (!method.isActive) {
      throw conflict('payment_method_inactive', `« ${method.name} » est désactivé.`);
    }

    const balance = await this.balanceOf(tx, tenantId, id);
    if (balance.lte(0)) throw conflict('nothing_due', 'Ce client ne doit rien.');
    if (amount.gt(balance)) {
      throw fail(
        'payment_exceeds_balance',
        `Le règlement (${money(amount)}) dépasse le solde dû (${money(balance)}).`,
      );
    }

    const entry = await tx.customerLedgerEntry.create({
      data: {
        tenantId,
        customerId: id,
        type: 'payment',
        amount: amount.neg(),
        methodId: method.id,
        accountId: method.kind === 'cash' ? null : (dto.accountId ?? null),
        note: dto.note?.trim() ?? null,
        idempotencyKey: key,
        actorUserId: auth.userId,
      },
    });

    if (method.kind === 'cash') {
      if (!auth.permissions.has('cash.manage')) {
        throw new ForbiddenException({
          code: 'permission_denied',
          message: "Vous n'avez pas l'autorisation d'encaisser des espèces.",
        });
      }
      const session = await this.cash.findOpenFor(tx, auth);
      if (!session) {
        throw conflict('no_open_session', 'Ouvrez votre caisse pour encaisser des espèces.');
      }
      await tx.cashMovement.create({
        data: {
          tenantId,
          sessionId: session.id,
          type: 'deposit',
          amount,
          reason: `règlement client ${customer.name}`,
          actorUserId: auth.userId,
        },
      });
    } else {
      if (!auth.permissions.has('customers.manage') && !auth.permissions.has('cash.manage')) {
        throw new ForbiddenException({
          code: 'permission_denied',
          message: "Vous n'avez pas l'autorisation d'enregistrer un règlement.",
        });
      }
      if (!dto.accountId) {
        throw fail('account_required', 'Un compte de trésorerie est requis pour ce moyen.');
      }
      await postAccountTransaction(tx, {
        tenantId,
        accountId: dto.accountId,
        kind: 'customer_payment',
        amount,
        refType: 'customer',
        refId: id,
        note: dto.note?.trim() ?? null,
        actorUserId: auth.userId,
      });
    }

    await this.audit.record(tx, {
      tenantId,
      actorUserId: auth.userId,
      deviceId: auth.deviceId,
      action: 'customer.payment',
      entityType: 'customer',
      entityId: id,
      after: { amount: money(amount), method: method.code, balanceBefore: money(balance) },
    });
    return {
      entry: { id: entry.id, amount: money(entry.amount), createdAt: entry.createdAt },
      customer: this.present(customer, balance.minus(amount)),
      replayed: false,
    };
  }
}
