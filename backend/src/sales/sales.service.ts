import {
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
  UnprocessableEntityException,
} from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { randomUUID } from 'node:crypto';
import { AuditService } from '../audit/audit.service';
import { LOYALTY_METHOD_CODE, LoyaltyService } from '../loyalty/loyalty.service';
import type { AuthContext } from '../auth/auth.types';
import { dec, qtyOut, roundMoney } from '../common/decimal';
import { pageArgs } from '../common/pagination';
import { PrismaService, TenantTransaction } from '../prisma/prisma.service';
import { ExchangeRatesService } from '../exchange-rates/exchange-rates.service';
import { IDEMPOTENCY_KEY } from '../stock/dto/stock.dto';
import { cutLabel } from '../sectors/pricing/pricing';
import { SectorPricingService } from '../sectors/pricing/sector-pricing.service';
import { StockService } from '../stock/stock.service';
import { CashService } from './cash.service';
import {
  CreateReturnDto,
  CreateSaleDto,
  SaleLineDto,
  SaleListQuery,
  VoidSaleDto,
} from './dto/sales.dto';
import { money, parseAmount } from './money';

const saleInclude = {
  lines: { orderBy: { position: 'asc' } },
  payments: { orderBy: { createdAt: 'asc' } },
  branch: true,
  returns: { include: { lines: true }, orderBy: { createdAt: 'asc' } },
} satisfies Prisma.SaleInclude;
type SaleFull = Prisma.SaleGetPayload<{ include: typeof saleInclude }>;

const fail = (code: string, message: string) => new UnprocessableEntityException({ code, message });
const conflict = (code: string, message: string) => new ConflictException({ code, message });

function badKey(): never {
  throw fail(
    'idempotency_key_required',
    'En-tête Idempotency-Key obligatoire (8 à 128 caractères : lettres, chiffres, . _ : -).',
  );
}

@Injectable()
export class SalesService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
    private readonly stock: StockService,
    private readonly cash: CashService,
    private readonly loyalty: LoyaltyService,
    private readonly rates: ExchangeRatesService,
    private readonly pricing: SectorPricingService,
  ) {}

  /** Rejeu : un paiement en devise est comparé à son équivalent enregistré (le taux a pu changer). */
  private replayBaseAmount(
    stored: Array<{
      amount: Prisma.Decimal;
      currency: string | null;
      foreignAmount: Prisma.Decimal | null;
    }>,
    p: { amount: string; currency?: string },
  ): Prisma.Decimal {
    if (!p.currency) return dec(p.amount);
    const hit = stored.find(
      (r) =>
        r.currency === p.currency &&
        r.foreignAmount !== null &&
        r.foreignAmount.equals(dec(p.amount)),
    );
    return hit ? hit.amount : dec(p.amount);
  }

  private assertBranch(auth: AuthContext, branchId: string): void {
    if (auth.branchId && auth.branchId !== branchId) {
      throw new ForbiddenException({
        code: 'branch_forbidden',
        message: "Vous n'avez pas accès à cette succursale.",
      });
    }
  }

  /** Numérotation atomique par succursale et par type de document. */
  private async nextNumber(
    tx: TenantTransaction,
    tenantId: string,
    branch: { id: string; code: string },
    kind: 'sale' | 'return',
  ): Promise<string> {
    const rows = await tx.$queryRaw<Array<{ last_value: number }>>`
      INSERT INTO document_sequences (tenant_id, branch_id, kind, last_value)
      VALUES (${tenantId}::uuid, ${branch.id}::uuid, ${kind}, 1)
      ON CONFLICT (tenant_id, branch_id, kind)
      DO UPDATE SET last_value = document_sequences.last_value + 1
      RETURNING last_value`;
    const prefix = kind === 'sale' ? 'V' : 'R';
    return `${prefix}-${branch.code}-${String(rows[0].last_value).padStart(6, '0')}`;
  }

  // ───────────── Création ─────────────

  async create(
    auth: AuthContext,
    dto: CreateSaleDto,
    key: string | undefined,
    opts: { occurredAt?: Date } = {},
  ) {
    this.assertCreatable(auth, dto, key);
    const run = () =>
      this.prisma.withTenant(auth.tenantId, (tx) =>
        this.createInTx(tx, auth, dto, key, opts.occurredAt),
      );
    try {
      return await run();
    } catch (e) {
      if (e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002') {
        return run(); // course sur la même clé : la seconde requête retrouve la vente
      }
      throw e;
    }
  }

  /** Contrôles sans accès à la base : clé, droits de remise et de crédit, paiement présent. */
  assertCreatable(
    auth: AuthContext,
    dto: CreateSaleDto,
    key: string | undefined,
  ): asserts key is string {
    if (!key || !IDEMPOTENCY_KEY.test(key)) badKey();
    const wantsDiscount = dto.lines.some(
      (l) => l.discountAmount !== undefined || l.discountPercent !== undefined,
    );
    if (wantsDiscount && !auth.permissions.has('sales.discount')) {
      throw new ForbiddenException({
        code: 'permission_denied',
        message: "Vous n'avez pas l'autorisation d'accorder une remise.",
      });
    }
    if (dto.onCredit && !auth.permissions.has('sales.credit')) {
      throw new ForbiddenException({
        code: 'permission_denied',
        message: "Vous n'avez pas l'autorisation de vendre à crédit.",
      });
    }
    if (dto.payments.length === 0 && !dto.onCredit) {
      throw fail('payment_required', 'Au moins un paiement est requis (ou vente à crédit).');
    }
  }

  /** Prix, remises et taxes des lignes, sans rien enregistrer (vente ou aperçu d'addition). */
  async priceLines(
    tx: TenantTransaction,
    tenantId: string,
    dto: { lines: SaleLineDto[]; customerId?: string },
  ) {
    // ── Lignes : prix, remise, taxe (arrondi demi vers le haut à 2 décimales, ligne par ligne) ──
    const priceLine = await this.pricing.forSale(tx, tenantId, dto.lines, dto.customerId);
    const lines: Array<Prisma.SaleLineUncheckedCreateWithoutSaleInput & { id: string }> = [];
    let subtotal = dec(0);
    let discountTotal = dec(0);
    let taxTotal = dec(0);
    let position = 0;
    for (const l of dto.lines) {
      const variant = await tx.productVariant.findFirst({
        where: { id: l.variantId, tenantId },
        include: { product: { include: { unit: true } } },
      });
      if (!variant || !variant.isActive || !variant.product.isActive) {
        throw new NotFoundException('Article introuvable ou inactif');
      }
      const qty = dec(l.quantity);
      if (qty.lte(0)) throw fail('invalid_quantity', 'La quantité doit être > 0.');
      if (!variant.product.unit.allowDecimal && !qty.mod(1).isZero()) {
        throw fail(
          'quantity_must_be_integer',
          `L'unité « ${variant.product.unit.code} » n'accepte que des quantités entières.`,
        );
      }
      const priced = priceLine(l, {
        salePrice: variant.salePrice,
        promoPrice: variant.promoPrice,
        wholesalePrice: variant.wholesalePrice,
        productName: variant.product.name,
        measureKind: variant.product.measureKind,
      });
      if (l.discountAmount !== undefined && l.discountPercent !== undefined) {
        throw fail('discount_conflict', 'Remise en montant et en pourcentage : choisissez-en une.');
      }
      const gross = priced.gross;
      let discount = dec(0);
      if (l.discountAmount !== undefined) discount = parseAmount(l.discountAmount, 'Remise', true);
      if (l.discountPercent !== undefined) {
        discount = roundMoney(gross.mul(dec(l.discountPercent)).div(100));
      }
      if (discount.gt(gross))
        throw fail('discount_too_high', 'La remise dépasse le montant de la ligne.');
      const net = gross.minus(discount);
      const tax = roundMoney(net.mul(variant.product.taxRate).div(100));
      subtotal = subtotal.plus(gross);
      discountTotal = discountTotal.plus(discount);
      taxTotal = taxTotal.plus(tax);
      lines.push({
        id: randomUUID(),
        position: position++,
        variantId: variant.id,
        productName: variant.product.name,
        variantName: variant.name,
        sku: variant.sku,
        trackStock: variant.product.trackStock,
        quantity: qty,
        unitPrice: priced.unitPrice,
        saleUnitName: priced.saleUnit?.name ?? null,
        saleUnitQuantity: priced.saleUnit?.quantity ?? null,
        saleUnitPrice: priced.saleUnit?.price ?? null,
        dimensions: priced.dimensions,
        priceRule: priced.rule,
        costPrice: variant.costPrice,
        discountAmount: discount,
        taxRate: variant.product.taxRate,
        netAmount: net,
        taxAmount: tax,
        lineTotal: net.plus(tax),
      });
    }
    const total = subtotal.minus(discountTotal).plus(taxTotal);
    return { lines, subtotal, discountTotal, taxTotal, total };
  }

  /** Enregistre la vente dans la transaction de l'appelant (après `assertCreatable`). */
  async createInTx(
    tx: TenantTransaction,
    auth: AuthContext,
    dto: CreateSaleDto,
    key: string,
    occurredAt?: Date,
  ) {
    const tenantId = auth.tenantId;

    const existing = await tx.sale.findFirst({
      where: { tenantId, idempotencyKey: key },
      include: saleInclude,
    });
    if (existing) {
      // Même clé : même contenu exigé (articles, quantités, montant remis), sinon refus explicite.
      const sig = (rows: Array<{ variantId: string; quantity: string; mode: string }>) =>
        rows
          .map((r) => `${r.variantId}:${dec(r.quantity).toFixed(3)}:${r.mode}`)
          .sort()
          .join('|');
      const same =
        sig(
          existing.lines.map((l) => ({
            variantId: l.variantId,
            quantity: l.quantity.toString(),
            mode: l.saleUnitName ? 'unit' : (l.dimensions ?? ''),
          })),
        ) ===
          sig(
            dto.lines.map((l) => ({
              variantId: l.variantId,
              quantity: l.quantity,
              mode: l.saleUnitId ? 'unit' : l.cut ? cutLabel(l.cut) : '',
            })),
          ) &&
        existing.tendered.equals(
          dto.payments.reduce(
            (a, p) => a.plus(this.replayBaseAmount(existing.payments, p)),
            dec(0),
          ),
        );
      if (!same) {
        throw fail(
          'idempotency_conflict',
          'Cette Idempotency-Key a déjà servi pour une vente différente.',
        );
      }
      return { ...(await this.present(tx, existing)), replayed: true };
    }

    const session = await this.cash.findOpenFor(tx, auth);
    if (!session) {
      throw conflict('no_open_session', "Ouvrez d'abord votre caisse pour enregistrer une vente.");
    }
    const branch = await tx.branch.findFirstOrThrow({ where: { id: session.branchId, tenantId } });
    if (!branch.isActive) throw conflict('branch_inactive', 'Succursale désactivée.');
    const business = await tx.business.findFirstOrThrow({ where: { tenantId } });

    const { lines, subtotal, discountTotal, taxTotal, total } = await this.priceLines(
      tx,
      tenantId,
      dto,
    );
    if (total.lte(0)) throw fail('total_must_be_positive', 'Le total de la vente doit être > 0.');

    // ── Paiements : équilibrés ; la monnaie n'est rendue qu'en espèces ──
    const methods = await tx.paymentMethod.findMany({
      where: { tenantId, id: { in: dto.payments.map((p) => p.methodId) } },
    });
    const methodById = new Map(methods.map((m) => [m.id, m]));
    let tendered = dec(0);
    let cashTendered = dec(0);
    let loyaltyPaid = dec(0);
    const converted: Array<{
      currency: string | null;
      foreignAmount: Prisma.Decimal | null;
      exchangeRate: Prisma.Decimal | null;
      base: Prisma.Decimal;
    }> = [];
    for (const p of dto.payments) {
      const m = methodById.get(p.methodId);
      if (!m) throw new NotFoundException('Moyen de paiement introuvable');
      if (!m.isActive) throw conflict('payment_method_inactive', `« ${m.name} » est désactivé.`);
      const entered = parseAmount(p.amount, 'Paiement');
      let amount = entered;
      if (p.currency && p.currency !== business.baseCurrency) {
        const rate = await this.rates.currentRate(tx, tenantId, business.baseCurrency, p.currency);
        amount = roundMoney(entered.times(rate));
        if (amount.lte(0)) throw fail('invalid_amount', 'Paiement : montant converti nul.');
        converted.push({
          currency: p.currency,
          foreignAmount: entered,
          exchangeRate: rate,
          base: amount,
        });
      } else {
        converted.push({ currency: null, foreignAmount: null, exchangeRate: null, base: amount });
      }
      tendered = tendered.plus(amount);
      if (m.kind === 'cash') cashTendered = cashTendered.plus(amount);
      if (m.code === LOYALTY_METHOD_CODE) loyaltyPaid = loyaltyPaid.plus(amount);
    }
    const credit = tendered.lt(total) ? total.minus(tendered) : dec(0);
    if (credit.gt(0) && !dto.onCredit) {
      throw fail(
        'payment_insufficient',
        `Paiement insuffisant : reste ${money(total.minus(tendered))}.`,
      );
    }
    const change = tendered.gt(total) ? tendered.minus(total) : dec(0);
    if (change.gt(cashTendered)) {
      throw fail('change_requires_cash', "La monnaie ne peut être rendue qu'en espèces.");
    }

    // ── Client et créance : verrou de la fiche client pour sérialiser les ventes à crédit ──
    let customer: { id: string; name: string } | null = null;
    if (dto.customerId) {
      const locked = await tx.$queryRaw<
        Array<{ id: string; name: string; credit_limit: Prisma.Decimal; is_active: boolean }>
      >`SELECT id, name, credit_limit, is_active FROM customers
         WHERE id = ${dto.customerId}::uuid AND tenant_id = ${tenantId}::uuid FOR UPDATE`;
      const c = locked[0];
      if (!c) throw new NotFoundException('Client introuvable');
      if (!c.is_active) throw conflict('customer_inactive', 'Client désactivé.');
      customer = { id: c.id, name: c.name };
      if (credit.gt(0)) {
        const limit = dec(c.credit_limit);
        if (limit.lte(0)) {
          throw fail('credit_not_allowed', "Ce client n'a aucun crédit autorisé.");
        }
        const bal = await tx.customerLedgerEntry.aggregate({
          where: { tenantId, customerId: c.id },
          _sum: { amount: true },
        });
        const balance = dec(bal._sum.amount ?? 0);
        if (balance.plus(credit).gt(limit)) {
          throw fail(
            'credit_limit_exceeded',
            `Limite de crédit dépassée : solde ${money(balance)}, crédit ${money(credit)}, limite ${money(limit)}.`,
          );
        }
      }
    } else if (credit.gt(0)) {
      throw fail('customer_required', 'Un client est obligatoire pour une vente à crédit.');
    }

    const number = await this.nextNumber(tx, tenantId, branch, 'sale');
    const sale = await tx.sale.create({
      data: {
        tenantId,
        branchId: branch.id,
        sessionId: session.id,
        cashierUserId: auth.userId,
        number,
        currency: business.baseCurrency,
        exchangeRate: 1,
        subtotal,
        discountTotal,
        taxTotal,
        total,
        tendered,
        changeGiven: change,
        creditAmount: credit,
        customerId: customer?.id ?? null,
        note: dto.note?.trim() ?? null,
        idempotencyKey: key,
        ...(occurredAt ? { occurredAt } : {}),
      },
    });

    await tx.saleLine.createMany({
      data: lines.map((l) => ({ ...l, tenantId, saleId: sale.id })),
    });
    if (credit.gt(0) && customer) {
      await tx.customerLedgerEntry.create({
        data: {
          tenantId,
          customerId: customer.id,
          type: 'sale_credit',
          amount: credit,
          saleId: sale.id,
          note: number,
          actorUserId: auth.userId,
        },
      });
    }
    await tx.salePayment.createMany({
      data: dto.payments.map((p, i) => {
        const m = methodById.get(p.methodId)!;
        const c = converted[i]!;
        return {
          tenantId,
          saleId: sale.id,
          methodId: m.id,
          methodCode: m.code,
          methodKind: m.kind,
          amount: c.base,
          currency: c.currency,
          foreignAmount: c.foreignAmount,
          exchangeRate: c.exchangeRate,
        };
      }),
    });

    await this.loyalty.onSaleCreated(tx, auth, {
      saleId: sale.id,
      number,
      customerId: customer?.id ?? null,
      total,
      loyaltyPaid,
    });

    // ── Stock : une sortie par ligne suivie (ordre stable : pas d'interblocage) ──
    const stockLines = [...lines]
      .filter((l) => l.trackStock)
      .sort((a, b) => a.variantId.localeCompare(b.variantId));
    for (const l of stockLines) {
      await this.stock.applyMovement(tx, auth, {
        branchId: branch.id,
        variantId: l.variantId,
        type: 'issue',
        delta: dec(l.quantity as Prisma.Decimal).neg(),
        unitCost: l.costPrice as Prisma.Decimal,
        reference: number,
        reason: null,
        lots: { saleLineId: l.id },
      });
    }

    // ── Écriture de caisse : espèces nettes encaissées ──
    const cashNet = cashTendered.minus(change);
    if (cashNet.gt(0)) {
      await tx.cashMovement.create({
        data: {
          tenantId,
          sessionId: session.id,
          type: 'sale',
          amount: cashNet,
          saleId: sale.id,
          actorUserId: auth.userId,
        },
      });
    }

    await this.audit.record(tx, {
      tenantId,
      actorUserId: auth.userId,
      deviceId: auth.deviceId,
      branchId: branch.id,
      action: 'sale.created',
      entityType: 'sale',
      entityId: sale.id,
      after: {
        number,
        total: money(total),
        discount: money(discountTotal),
        lines: lines.length,
        ...(credit.gt(0) ? { credit: money(credit), customerId: customer?.id } : {}),
      },
    });

    const full = await tx.sale.findFirstOrThrow({
      where: { id: sale.id, tenantId },
      include: saleInclude,
    });
    return { ...(await this.present(tx, full)), replayed: false };
  }

  // ───────────── Lecture ─────────────

  async list(auth: AuthContext, q: SaleListQuery) {
    if (q.branchId) this.assertBranch(auth, q.branchId);
    const where: Prisma.SaleWhereInput = {
      tenantId: auth.tenantId,
      ...((q.branchId ?? auth.branchId) ? { branchId: q.branchId ?? auth.branchId! } : {}),
      ...(q.sessionId ? { sessionId: q.sessionId } : {}),
      ...(q.status ? { status: q.status as 'completed' | 'voided' } : {}),
      ...(q.from || q.to
        ? {
            createdAt: {
              ...(q.from ? { gte: new Date(`${q.from}T00:00:00.000Z`) } : {}),
              ...(q.to
                ? { lt: new Date(new Date(`${q.to}T00:00:00.000Z`).getTime() + 86_400_000) }
                : {}),
            },
          }
        : {}),
    };
    const [rows, total] = await this.prisma.withTenant(auth.tenantId, (tx) =>
      Promise.all([
        tx.sale.findMany({
          where,
          orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
          ...pageArgs(q),
        }),
        tx.sale.count({ where }),
      ]),
    );
    return {
      items: rows.map((s) => ({
        id: s.id,
        number: s.number,
        status: s.status,
        branchId: s.branchId,
        cashierUserId: s.cashierUserId,
        currency: s.currency,
        total: money(s.total),
        createdAt: s.createdAt,
      })),
      page: q.page,
      pageSize: q.pageSize,
      total,
    };
  }

  async get(auth: AuthContext, id: string) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const sale = await this.load(tx, auth, id);
      return this.present(tx, sale);
    });
  }

  private async load(tx: TenantTransaction, auth: AuthContext, id: string): Promise<SaleFull> {
    const sale = await tx.sale.findFirst({
      where: { id, tenantId: auth.tenantId },
      include: saleInclude,
    });
    if (!sale) throw new NotFoundException('Vente introuvable');
    this.assertBranch(auth, sale.branchId);
    return sale;
  }

  /** Vue « reçu » : tout ce qu'il faut pour imprimer, issu de l'instantané enregistré (jamais recalculé). */
  /** Relit une vente dans la transaction de l'appelant, qui a déjà contrôlé l'accès. */
  async presentById(tx: TenantTransaction, tenantId: string, id: string) {
    const sale = await tx.sale.findFirstOrThrow({
      where: { tenantId, id },
      include: saleInclude,
    });
    return this.present(tx, sale);
  }

  private async present(tx: TenantTransaction, s: SaleFull) {
    const business = await tx.business.findFirstOrThrow({ where: { tenantId: s.tenantId } });
    const cashier = await tx.user.findFirst({
      where: { tenantId: s.tenantId, id: s.cashierUserId },
      select: { id: true, fullName: true },
    });
    const methodName = new Map(
      (await tx.paymentMethod.findMany({ where: { tenantId: s.tenantId } })).map((m) => [
        m.id,
        m.name,
      ]),
    );
    return {
      id: s.id,
      number: s.number,
      status: s.status,
      createdAt: s.createdAt,
      occurredAt: s.occurredAt,
      business: { name: business.tradeName ?? business.name },
      branch: { id: s.branch.id, code: s.branch.code, name: s.branch.name },
      cashier: cashier ? { id: cashier.id, name: cashier.fullName } : null,
      sessionId: s.sessionId,
      currency: s.currency,
      exchangeRate: s.exchangeRate.toFixed(8),
      subtotal: money(s.subtotal),
      discountTotal: money(s.discountTotal),
      taxTotal: money(s.taxTotal),
      total: money(s.total),
      tendered: money(s.tendered),
      changeGiven: money(s.changeGiven),
      creditAmount: money(s.creditAmount),
      customer: s.customerId
        ? ((await tx.customer.findFirst({
            where: { tenantId: s.tenantId, id: s.customerId },
            select: { id: true, name: true },
          })) ?? null)
        : null,
      note: s.note,
      voidedAt: s.voidedAt,
      voidReason: s.voidReason,
      lines: s.lines.map((l) => ({
        id: l.id,
        variantId: l.variantId,
        productName: l.productName,
        variantName: l.variantName,
        sku: l.sku,
        quantity: qtyOut(l.quantity),
        unitPrice: money(l.unitPrice),
        discountAmount: money(l.discountAmount),
        taxRate: l.taxRate.toFixed(4),
        netAmount: money(l.netAmount),
        taxAmount: money(l.taxAmount),
        lineTotal: money(l.lineTotal),
        ...(l.saleUnitName
          ? {
              saleUnit: {
                name: l.saleUnitName,
                quantity: qtyOut(l.saleUnitQuantity!),
                price: money(l.saleUnitPrice!),
              },
            }
          : {}),
        ...(l.dimensions ? { dimensions: l.dimensions } : {}),
        ...(l.priceRule ? { priceRule: l.priceRule } : {}),
      })),
      payments: s.payments.map((p) => ({
        method: p.methodCode,
        methodName: methodName.get(p.methodId) ?? p.methodCode,
        kind: p.methodKind,
        amount: money(p.amount),
        ...(p.currency
          ? {
              currency: p.currency,
              foreignAmount: money(dec(p.foreignAmount!)),
              exchangeRate: dec(p.exchangeRate!).toFixed(8),
            }
          : {}),
        entry: p.entry, // `manual` : saisi par le caissier, non confirmé par un prestataire
      })),
      returns: s.returns.map((r) => ({
        id: r.id,
        number: r.number,
        reason: r.reason,
        refundTotal: money(r.refundTotal),
        createdAt: r.createdAt,
        lines: r.lines.map((l) => ({
          saleLineId: l.saleLineId,
          quantity: qtyOut(l.quantity),
          amount: money(l.amount),
        })),
      })),
    };
  }

  // ───────────── Annulation contrôlée ─────────────

  async voidSale(auth: AuthContext, id: string, dto: VoidSaleDto) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const sale = await this.load(tx, auth, id);
      if (sale.status === 'voided') throw conflict('sale_already_voided', 'Vente déjà annulée.');
      if (sale.returns.length > 0) {
        throw conflict('sale_has_returns', 'Une vente avec retours ne peut pas être annulée.');
      }
      const session = await tx.cashSession.findFirstOrThrow({
        where: { id: sale.sessionId, tenantId: auth.tenantId },
      });
      if (session.status !== 'open') {
        throw conflict(
          'session_closed',
          'La caisse de cette vente est clôturée : utilisez un retour avec remboursement.',
        );
      }
      // Remise en stock (ordre stable), puis contre-passation des espèces encaissées.
      const tracked = sale.lines
        .filter((l) => l.trackStock)
        .sort((a, b) => a.variantId.localeCompare(b.variantId));
      for (const l of tracked) {
        await this.stock.applyMovement(tx, auth, {
          branchId: sale.branchId,
          variantId: l.variantId,
          type: 'receipt',
          delta: l.quantity,
          unitCost: l.costPrice,
          reference: `annulation ${sale.number}`,
          lots: { saleLineId: l.id },
          reason: dto.reason.trim(),
        });
      }
      const saleCash = await tx.cashMovement.findFirst({
        where: { tenantId: auth.tenantId, saleId: sale.id, type: 'sale' },
      });
      if (saleCash) {
        await tx.cashMovement.create({
          data: {
            tenantId: auth.tenantId,
            sessionId: sale.sessionId,
            type: 'refund',
            amount: saleCash.amount.neg(),
            saleId: sale.id,
            reason: `annulation ${sale.number}`,
            actorUserId: auth.userId,
          },
        });
      }
      if (sale.creditAmount.gt(0) && sale.customerId) {
        // Verrou client puis contre-passation de la créance (le solde peut devenir créditeur si le
        // client a déjà réglé : c'est alors une avance en sa faveur, jamais une perte silencieuse).
        await tx.$queryRaw`SELECT id FROM customers WHERE id = ${sale.customerId}::uuid
          AND tenant_id = ${auth.tenantId}::uuid FOR UPDATE`;
        await tx.customerLedgerEntry.create({
          data: {
            tenantId: auth.tenantId,
            customerId: sale.customerId,
            type: 'void_credit',
            amount: sale.creditAmount.neg(),
            saleId: sale.id,
            note: `annulation ${sale.number}`,
            actorUserId: auth.userId,
          },
        });
      }
      if (sale.customerId) {
        await tx.$queryRaw`SELECT id FROM customers WHERE id = ${sale.customerId}::uuid
          AND tenant_id = ${auth.tenantId}::uuid FOR UPDATE`;
        await this.loyalty.onSaleVoided(tx, auth, {
          saleId: sale.id,
          number: sale.number,
          customerId: sale.customerId,
        });
      }
      await tx.sale.update({
        where: { tenantId_id: { tenantId: auth.tenantId, id: sale.id } },
        data: {
          status: 'voided',
          voidedAt: new Date(),
          voidedBy: auth.userId,
          voidReason: dto.reason.trim(),
        },
      });
      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        branchId: sale.branchId,
        action: 'sale.voided',
        entityType: 'sale',
        entityId: sale.id,
        before: { status: 'completed', total: money(sale.total) },
        after: { status: 'voided', reason: dto.reason.trim() },
      });
      return this.present(tx, await this.load(tx, auth, id));
    });
  }

  // ───────────── Retours et remboursements ─────────────

  async createReturn(auth: AuthContext, id: string, dto: CreateReturnDto, key: string | undefined) {
    if (!key || !IDEMPOTENCY_KEY.test(key)) badKey();
    const run = () =>
      this.prisma.withTenant(auth.tenantId, (tx) => this.returnInTx(tx, auth, id, dto, key));
    try {
      return await run();
    } catch (e) {
      if (e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002') return run();
      throw e;
    }
  }

  private async returnInTx(
    tx: TenantTransaction,
    auth: AuthContext,
    id: string,
    dto: CreateReturnDto,
    key: string,
  ) {
    const tenantId = auth.tenantId;
    const sale = await this.load(tx, auth, id);

    const prior = await tx.saleReturn.findFirst({
      where: { tenantId, idempotencyKey: key },
      include: { lines: true },
    });
    if (prior) {
      if (prior.saleId !== sale.id) {
        throw fail(
          'idempotency_conflict',
          'Cette Idempotency-Key a déjà servi pour une autre opération.',
        );
      }
      const earlier = await tx.customerLedgerEntry.findFirst({
        where: { tenantId, saleId: sale.id, type: 'return_credit', note: `retour ${prior.number}` },
      });
      return this.presentReturn(prior, true, dec(earlier?.amount ?? 0).neg());
    }

    if (sale.status === 'voided') throw conflict('sale_voided', 'Cette vente est annulée.');
    const method = await tx.paymentMethod.findFirst({
      where: { id: dto.refundMethodId, tenantId },
    });
    if (!method) throw new NotFoundException('Moyen de remboursement introuvable');
    if (!method.isActive)
      throw conflict('payment_method_inactive', `« ${method.name} » est désactivé.`);

    const returned = await tx.saleReturnLine.groupBy({
      by: ['saleLineId'],
      where: { tenantId, ret: { saleId: sale.id } },
      _sum: { quantity: true, amount: true },
    });
    const soFar = new Map(returned.map((r) => [r.saleLineId, r._sum]));

    const seen = new Set<string>();
    const out: Array<{
      line: (typeof sale.lines)[number];
      qty: Prisma.Decimal;
      amount: Prisma.Decimal;
    }> = [];
    let refundTotal = dec(0);
    for (const l of dto.lines) {
      if (seen.has(l.saleLineId))
        throw fail('duplicate_line', "Une ligne ne peut figurer qu'une fois par retour.");
      seen.add(l.saleLineId);
      const line = sale.lines.find((x) => x.id === l.saleLineId);
      if (!line) throw new NotFoundException('Ligne de vente introuvable');
      const qty = dec(l.quantity);
      if (qty.lte(0)) throw fail('invalid_quantity', 'La quantité doit être > 0.');
      const done = soFar.get(line.id);
      const doneQty = dec(done?.quantity ?? 0);
      const doneAmount = dec(done?.amount ?? 0);
      const eligible = line.quantity.minus(doneQty);
      if (qty.gt(eligible)) {
        throw fail(
          'return_exceeds_sold',
          `« ${line.productName} » : ${qtyOut(eligible)} retournable(s), ${qtyOut(qty)} demandé(s).`,
        );
      }
      // Le dernier retour d'une ligne reçoit le reliquat exact : jamais de dérive d'arrondi.
      const amount = qty.equals(eligible)
        ? line.lineTotal.minus(doneAmount)
        : roundMoney(line.lineTotal.mul(qty).div(line.quantity));
      out.push({ line, qty, amount });
      refundTotal = refundTotal.plus(amount);
    }
    if (refundTotal.lte(0))
      throw fail('refund_must_be_positive', 'Le remboursement doit être > 0.');

    // Plafond global : jamais plus que le total encaissé de la vente.
    const alreadyRefunded = sale.returns.reduce((a, r) => a.plus(r.refundTotal), dec(0));
    if (alreadyRefunded.plus(refundTotal).gt(sale.total)) {
      throw fail('refund_exceeds_paid', 'Le remboursement dépasse le montant encaissé.');
    }

    // Vente à crédit : la valeur retournée réduit d'abord la créance restante du client ;
    // seul le reste est remboursé. Verrou client : deux retours simultanés ne comptent pas deux fois.
    let creditReduction = dec(0);
    if (sale.creditAmount.gt(0) && sale.customerId) {
      await tx.$queryRaw`SELECT id FROM customers WHERE id = ${sale.customerId}::uuid
        AND tenant_id = ${tenantId}::uuid FOR UPDATE`;
      const applied = await tx.customerLedgerEntry.aggregate({
        where: { tenantId, saleId: sale.id, type: 'return_credit' },
        _sum: { amount: true },
      });
      const remaining = sale.creditAmount.plus(dec(applied._sum.amount ?? 0));
      creditReduction = remaining.gt(0) ? Prisma.Decimal.min(remaining, refundTotal) : dec(0);
    }
    const cashOut = refundTotal.minus(creditReduction);

    const branch = sale.branch;
    let session = await this.cash.findOpenFor(tx, auth, sale.branchId);
    if (method.kind === 'cash' && cashOut.gt(0)) {
      if (!session) {
        throw conflict('no_open_session', 'Ouvrez votre caisse pour rembourser en espèces.');
      }
      const report = await this.cash.report(auth, session.id);
      if (dec(report.cash.expected).lt(cashOut)) {
        throw conflict(
          'insufficient_cash',
          'Espèces insuffisantes en caisse pour ce remboursement.',
        );
      }
    }
    session = session ?? null;

    const number = await this.nextNumber(tx, tenantId, branch, 'return');
    const ret = await tx.saleReturn.create({
      data: {
        tenantId,
        saleId: sale.id,
        number,
        reason: dto.reason.trim(),
        refundTotal,
        refundMethodId: method.id,
        sessionId: session?.id ?? null,
        createdBy: auth.userId,
        idempotencyKey: key,
      },
    });
    await tx.saleReturnLine.createMany({
      data: out.map((o) => ({
        tenantId,
        returnId: ret.id,
        saleLineId: o.line.id,
        quantity: o.qty,
        amount: o.amount,
      })),
    });

    const tracked = out
      .filter((o) => o.line.trackStock)
      .sort((a, b) => a.line.variantId.localeCompare(b.line.variantId));
    for (const o of tracked) {
      await this.stock.applyMovement(tx, auth, {
        branchId: sale.branchId,
        variantId: o.line.variantId,
        type: 'receipt',
        delta: o.qty,
        unitCost: o.line.costPrice,
        reference: `retour ${number}`,
        reason: dto.reason.trim(),
        lots: { saleLineId: o.line.id },
      });
    }
    if (creditReduction.gt(0) && sale.customerId) {
      await tx.customerLedgerEntry.create({
        data: {
          tenantId,
          customerId: sale.customerId,
          type: 'return_credit',
          amount: creditReduction.neg(),
          saleId: sale.id,
          note: `retour ${number}`,
          actorUserId: auth.userId,
        },
      });
    }
    await this.loyalty.onSaleReturned(tx, auth, {
      saleId: sale.id,
      number: sale.number,
      customerId: sale.customerId,
      refundTotal,
      refundedInPoints: method.code === LOYALTY_METHOD_CODE ? cashOut : dec(0),
      returnNumber: number,
    });
    if (method.kind === 'cash' && session && cashOut.gt(0)) {
      await tx.cashMovement.create({
        data: {
          tenantId,
          sessionId: session.id,
          type: 'refund',
          amount: cashOut.neg(),
          saleId: sale.id,
          returnId: ret.id,
          reason: `retour ${number}`,
          actorUserId: auth.userId,
        },
      });
    }
    await this.audit.record(tx, {
      tenantId,
      actorUserId: auth.userId,
      deviceId: auth.deviceId,
      branchId: sale.branchId,
      action: 'sale.returned',
      entityType: 'sale',
      entityId: sale.id,
      after: {
        returnNumber: number,
        refundTotal: money(refundTotal),
        creditReduction: money(creditReduction),
        method: method.code,
        reason: dto.reason.trim(),
      },
    });
    return this.presentReturn(
      {
        ...ret,
        lines: await tx.saleReturnLine.findMany({ where: { tenantId, returnId: ret.id } }),
      },
      false,
      creditReduction,
    );
  }

  private presentReturn(
    r: Prisma.SaleReturnGetPayload<{ include: { lines: true } }>,
    replayed: boolean,
    creditReduction: Prisma.Decimal,
  ) {
    return {
      // Part de la valeur retournée qui a réduit la créance du client (vente à crédit) ; le reste est remboursé.
      creditReduction: money(creditReduction),
      cashRefund: money(r.refundTotal.minus(creditReduction)),
      id: r.id,
      saleId: r.saleId,
      number: r.number,
      reason: r.reason,
      refundTotal: money(r.refundTotal),
      createdAt: r.createdAt,
      lines: r.lines.map((l) => ({
        saleLineId: l.saleLineId,
        quantity: qtyOut(l.quantity),
        amount: money(l.amount),
      })),
      replayed,
    };
  }
}
