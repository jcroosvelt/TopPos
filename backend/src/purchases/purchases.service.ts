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
import { dec, qtyOut, roundMoney } from '../common/decimal';
import { pageArgs, PageQuery } from '../common/pagination';
import { postAccountTransaction } from '../finance/account-posting';
import { PrismaService, TenantTransaction } from '../prisma/prisma.service';
import { money, parseAmount } from '../sales/money';
import { ExchangeRatesService } from '../exchange-rates/exchange-rates.service';
import { IDEMPOTENCY_KEY } from '../stock/dto/stock.dto';
import { StockService } from '../stock/stock.service';
import {
  CreatePurchaseDto,
  CreatePurchaseReturnDto,
  PayPurchaseDto,
  PurchaseListQuery,
  VoidPurchaseDto,
} from './dto/purchases.dto';

const fail = (code: string, message: string) => new UnprocessableEntityException({ code, message });
const conflict = (code: string, message: string) => new ConflictException({ code, message });
const isP2002 = (e: unknown) =>
  e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002';

const purchaseInclude = {
  items: {
    orderBy: { position: 'asc' },
    include: { variant: { select: { product: { select: { trackLots: true } } } } },
  },
  payments: { orderBy: { createdAt: 'asc' } },
  returns: { include: { items: true }, orderBy: { createdAt: 'asc' } },
  branch: true,
  supplier: true,
} satisfies Prisma.PurchaseInclude;
type PurchaseFull = Prisma.PurchaseGetPayload<{ include: typeof purchaseInclude }>;

function badKey(): never {
  throw fail(
    'idempotency_key_required',
    'En-tête Idempotency-Key obligatoire (8 à 128 caractères : lettres, chiffres, . _ : -).',
  );
}

@Injectable()
export class PurchasesService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
    private readonly stock: StockService,
    private readonly rates: ExchangeRatesService,
  ) {}

  private assertBranch(auth: AuthContext, branchId: string): void {
    if (auth.branchId && auth.branchId !== branchId) {
      throw new ForbiddenException({
        code: 'branch_forbidden',
        message: "Vous n'avez pas accès à cette succursale.",
      });
    }
  }

  /** Chiffres nets : payé net des remboursements, reste dû net des retours. */
  private figures(p: {
    total: Prisma.Decimal;
    payments: Array<{ amount: Prisma.Decimal }>;
    returns: Array<{ total: Prisma.Decimal; refundAmount: Prisma.Decimal }>;
  }) {
    const gross = p.payments.reduce((a, x) => a.plus(x.amount), dec(0));
    const returned = p.returns.reduce((a, x) => a.plus(x.total), dec(0));
    const refunded = p.returns.reduce((a, x) => a.plus(x.refundAmount), dec(0));
    const paid = gross.minus(refunded);
    const due = Prisma.Decimal.max(p.total.minus(returned).minus(paid), dec(0));
    return { paid, returned, refunded, due };
  }

  private present(p: PurchaseFull) {
    const { paid, returned, refunded, due } = this.figures(p);
    const status = p.returns.some((r) => r.isVoid)
      ? 'voided'
      : p.returns.length > 0
        ? 'returned'
        : 'active';
    return {
      id: p.id,
      number: p.number,
      invoiceRef: p.invoiceRef,
      branch: { id: p.branch.id, code: p.branch.code, name: p.branch.name },
      supplier: { id: p.supplier.id, name: p.supplier.name },
      currency: p.currency,
      total: money(p.total),
      paid: money(paid),
      returned: money(returned),
      refunded: money(refunded),
      due: money(due),
      status,
      note: p.note,
      createdAt: p.createdAt,
      returns: p.returns.map((r) => ({
        id: r.id,
        number: r.number,
        isVoid: r.isVoid,
        reason: r.reason,
        total: money(r.total),
        debtReduction: money(r.debtReduction),
        refundAmount: money(r.refundAmount),
        createdAt: r.createdAt,
        items: r.items.map((i) => ({
          variantId: i.variantId,
          quantity: qtyOut(i.quantity),
          unitCost: money(i.unitCost),
          lineTotal: money(i.lineTotal),
        })),
      })),
      items: p.items.map((i) => ({
        id: i.id,
        variantId: i.variantId,
        productName: i.productName,
        variantName: i.variantName,
        sku: i.sku,
        trackLots: i.variant.product.trackLots,
        quantity: qtyOut(i.quantity),
        unitCost: money(i.unitCost),
        lineTotal: money(i.lineTotal),
      })),
      payments: p.payments.map((x) => ({
        id: x.id,
        accountId: x.accountId,
        amount: money(x.amount),
        note: x.note,
        createdAt: x.createdAt,
      })),
    };
  }

  // ───────────── Création ─────────────

  async create(auth: AuthContext, dto: CreatePurchaseDto, key: string | undefined) {
    if (!key || !IDEMPOTENCY_KEY.test(key)) badKey();
    this.assertBranch(auth, dto.branchId);
    const run = () =>
      this.prisma.withTenant(auth.tenantId, (tx) => this.createInTx(tx, auth, dto, key));
    try {
      return await run();
    } catch (e) {
      if (isP2002(e)) return run();
      throw e;
    }
  }

  async createInTx(tx: TenantTransaction, auth: AuthContext, dto: CreatePurchaseDto, key: string) {
    const tenantId = auth.tenantId;

    // ── Lignes (calcul avant tout accès concurrent) ──
    let total = dec(0);
    const lines: Array<{
      variantId: string;
      qty: Prisma.Decimal;
      unitCost: Prisma.Decimal;
      lineTotal: Prisma.Decimal;
    }> = [];
    const seen = new Set<string>();
    for (const it of dto.items) {
      if (seen.has(it.variantId)) {
        throw fail('duplicate_item', 'Un article ne peut figurer qu’une fois par achat.');
      }
      seen.add(it.variantId);
      const qty = dec(it.quantity);
      if (qty.lte(0)) throw fail('invalid_quantity', 'La quantité doit être > 0.');
      const unitCost = dec(it.unitCost);
      const lineTotal = roundMoney(qty.mul(unitCost));
      total = total.plus(lineTotal);
      lines.push({ variantId: it.variantId, qty, unitCost, lineTotal });
    }
    if (total.lte(0)) throw fail('total_must_be_positive', "Le total de l'achat doit être > 0.");
    const payments: Array<{
      accountId: string;
      amount: Prisma.Decimal;
      fx: {
        currency: string | null;
        foreignAmount: Prisma.Decimal | null;
        exchangeRate: Prisma.Decimal | null;
      };
    }> = [];
    for (const p of dto.payments ?? []) {
      const c = await this.rates.convert(
        tx,
        tenantId,
        parseAmount(p.amount, 'Paiement'),
        p.currency,
      );
      payments.push({
        accountId: p.accountId,
        amount: c.base,
        fx: { currency: c.currency, foreignAmount: c.foreignAmount, exchangeRate: c.exchangeRate },
      });
    }
    const paidNow = payments.reduce((a, p) => a.plus(p.amount), dec(0));
    if (paidNow.gt(total)) {
      throw fail('payment_exceeds_total', "Les paiements dépassent le total de l'achat.");
    }

    const prior = await tx.purchase.findFirst({
      where: { tenantId, idempotencyKey: key },
      include: purchaseInclude,
    });
    if (prior) {
      const sig = (rows: Array<{ variantId: string; quantity: string }>) =>
        rows
          .map((r) => `${r.variantId}:${dec(r.quantity).toFixed(3)}`)
          .sort()
          .join('|');
      if (
        prior.supplierId !== dto.supplierId ||
        prior.branchId !== dto.branchId ||
        !prior.total.equals(total) ||
        sig(
          prior.items.map((i) => ({ variantId: i.variantId, quantity: i.quantity.toString() })),
        ) !== sig(dto.items)
      ) {
        throw fail(
          'idempotency_conflict',
          'Cette Idempotency-Key a déjà servi pour un achat différent.',
        );
      }
      return { ...this.present(prior), replayed: true };
    }

    const branch = await tx.branch.findFirst({ where: { id: dto.branchId, tenantId } });
    if (!branch) throw new NotFoundException('Succursale introuvable');
    if (!branch.isActive) throw conflict('branch_inactive', 'Succursale désactivée.');
    const supplier = await tx.supplier.findFirst({ where: { id: dto.supplierId, tenantId } });
    if (!supplier) throw new NotFoundException('Fournisseur introuvable');
    if (!supplier.isActive) throw conflict('supplier_inactive', 'Fournisseur désactivé.');
    const business = await tx.business.findFirstOrThrow({ where: { tenantId } });

    const variants = await tx.productVariant.findMany({
      where: { tenantId, id: { in: lines.map((l) => l.variantId) } },
      include: { product: true },
    });
    const byId = new Map(variants.map((v) => [v.id, v]));
    for (const l of lines) {
      const v = byId.get(l.variantId);
      if (!v || !v.isActive || !v.product.isActive) {
        throw new NotFoundException('Article introuvable ou inactif');
      }
    }

    const rows = await tx.$queryRaw<Array<{ last_value: number }>>`
      INSERT INTO document_sequences (tenant_id, branch_id, kind, last_value)
      VALUES (${tenantId}::uuid, ${branch.id}::uuid, 'purchase', 1)
      ON CONFLICT (tenant_id, branch_id, kind)
      DO UPDATE SET last_value = document_sequences.last_value + 1
      RETURNING last_value`;
    const number = `A-${branch.code}-${String(rows[0].last_value).padStart(6, '0')}`;

    const purchase = await tx.purchase.create({
      data: {
        tenantId,
        branchId: branch.id,
        supplierId: supplier.id,
        number,
        invoiceRef: dto.invoiceRef?.trim() ?? null,
        currency: business.baseCurrency,
        total,
        note: dto.note?.trim() ?? null,
        idempotencyKey: key,
        actorUserId: auth.userId,
      },
    });
    await tx.purchaseItem.createMany({
      data: lines.map((l, i) => {
        const v = byId.get(l.variantId)!;
        return {
          tenantId,
          purchaseId: purchase.id,
          position: i,
          variantId: v.id,
          productName: v.product.name,
          variantName: v.name,
          sku: v.sku,
          quantity: l.qty,
          unitCost: l.unitCost,
          lineTotal: l.lineTotal,
        };
      }),
    });
    await tx.supplierLedgerEntry.create({
      data: {
        tenantId,
        supplierId: supplier.id,
        type: 'purchase',
        amount: total,
        purchaseId: purchase.id,
        note: number,
        actorUserId: auth.userId,
      },
    });

    const lotsOf = new Map(dto.items.map((i) => [i.variantId, i.lots]));
    // ── Stock : entrée par ligne suivie (ordre stable), coût unitaire de l'achat ──
    const tracked = lines
      .filter((l) => byId.get(l.variantId)!.product.trackStock)
      .sort((a, b) => a.variantId.localeCompare(b.variantId));
    for (const l of tracked) {
      await this.stock.applyMovement(tx, auth, {
        branchId: branch.id,
        variantId: l.variantId,
        type: 'receipt',
        delta: l.qty,
        unitCost: l.unitCost,
        reference: number,
        lots: { lots: lotsOf.get(l.variantId) },
        reason: null,
      });
    }
    if (dto.updateCostPrice) {
      for (const l of lines) {
        const v = byId.get(l.variantId)!;
        if (!v.costPrice.equals(l.unitCost)) {
          await tx.productVariant.updateMany({
            where: { id: v.id, tenantId },
            data: { costPrice: l.unitCost, version: { increment: 1 } },
          });
          await this.audit.record(tx, {
            tenantId,
            actorUserId: auth.userId,
            deviceId: auth.deviceId,
            branchId: branch.id,
            action: 'variant.cost_price_updated',
            entityType: 'product_variant',
            entityId: v.id,
            before: { costPrice: money(v.costPrice) },
            after: { costPrice: money(l.unitCost), purchase: number },
          });
        }
      }
    }

    // ── Paiements à la réception ──
    for (let i = 0; i < payments.length; i++) {
      await this.pay(
        tx,
        auth,
        purchase.id,
        supplier.id,
        payments[i],
        `purchase:${purchase.id}:${i}`,
      );
    }

    await this.audit.record(tx, {
      tenantId,
      actorUserId: auth.userId,
      deviceId: auth.deviceId,
      branchId: branch.id,
      action: 'purchase.created',
      entityType: 'purchase',
      entityId: purchase.id,
      after: {
        number,
        supplier: supplier.name,
        total: money(total),
        paid: money(paidNow),
        lines: lines.length,
      },
    });
    const full = await tx.purchase.findFirstOrThrow({
      where: { id: purchase.id, tenantId },
      include: purchaseInclude,
    });
    return { ...this.present(full), replayed: false };
  }

  /** Enregistre un paiement fournisseur : ligne de paiement, mouvement du compte et journal fournisseur. */
  private async pay(
    tx: TenantTransaction,
    auth: AuthContext,
    purchaseId: string,
    supplierId: string,
    p: {
      accountId: string;
      amount: Prisma.Decimal;
      note?: string | null;
      fx?: {
        currency: string | null;
        foreignAmount: Prisma.Decimal | null;
        exchangeRate: Prisma.Decimal | null;
      };
    },
    key: string,
  ) {
    const tenantId = auth.tenantId;
    await postAccountTransaction(tx, {
      tenantId,
      accountId: p.accountId,
      kind: 'supplier_payment',
      amount: p.amount.neg(),
      refType: 'purchase',
      refId: purchaseId,
      note: p.note ?? null,
      actorUserId: auth.userId,
    });
    await tx.purchasePayment.create({
      data: {
        tenantId,
        purchaseId,
        accountId: p.accountId,
        amount: p.amount,
        note: p.note ?? null,
        ...(p.fx ?? {}),
        idempotencyKey: key,
        actorUserId: auth.userId,
      },
    });
    await tx.supplierLedgerEntry.create({
      data: {
        tenantId,
        supplierId,
        type: 'payment',
        amount: p.amount.neg(),
        purchaseId,
        accountId: p.accountId,
        note: p.note ?? null,
        actorUserId: auth.userId,
      },
    });
  }

  // ───────────── Règlement ultérieur d'une dette ─────────────

  async payLater(auth: AuthContext, id: string, dto: PayPurchaseDto, key: string | undefined) {
    if (!key || !IDEMPOTENCY_KEY.test(key)) badKey();
    const entered = parseAmount(dto.amount, 'Règlement');
    const run = () =>
      this.prisma.withTenant(auth.tenantId, async (tx) => {
        const tenantId = auth.tenantId;
        const prior = await tx.purchasePayment.findFirst({
          where: { tenantId, idempotencyKey: key },
        });
        if (prior) {
          // Rejeu : on compare le montant saisi (le taux a pu changer depuis).
          const sameAmount =
            dto.currency && prior.currency === dto.currency
              ? prior.foreignAmount?.equals(entered)
              : !dto.currency && !prior.currency && prior.amount.equals(entered);
          if (prior.purchaseId !== id || !sameAmount) {
            throw fail(
              'idempotency_conflict',
              'Cette Idempotency-Key a déjà servi pour une autre opération.',
            );
          }
          return { ...(await this.getIn(tx, auth, id)), replayed: true };
        }
        const purchase = await tx.purchase.findFirst({ where: { id, tenantId } });
        if (!purchase) throw new NotFoundException('Achat introuvable');
        this.assertBranch(auth, purchase.branchId);
        const conv = await this.rates.convert(tx, tenantId, entered, dto.currency);
        const amount = conv.base;
        // `purchases` est en ajout seul (pas de droit UPDATE) : on sérialise les règlements en
        // verrouillant la fiche du fournisseur, puis on relit les paiements déjà faits.
        await tx.$queryRaw`SELECT id FROM suppliers
          WHERE id = ${purchase.supplierId}::uuid AND tenant_id = ${tenantId}::uuid FOR UPDATE`;
        const [paid, rets] = await Promise.all([
          tx.purchasePayment.aggregate({
            where: { tenantId, purchaseId: id },
            _sum: { amount: true },
          }),
          tx.purchaseReturn.findMany({ where: { tenantId, purchaseId: id } }),
        ]);
        const due = this.figures({
          total: purchase.total,
          payments: [{ amount: dec(paid._sum.amount ?? 0) }],
          returns: rets,
        }).due;
        if (due.lte(0)) throw conflict('nothing_due', 'Cet achat est déjà soldé.');
        if (amount.gt(due)) {
          throw fail(
            'payment_exceeds_due',
            `Le règlement (${money(amount)}) dépasse le reste dû (${money(due)}).`,
          );
        }
        await this.pay(
          tx,
          auth,
          id,
          purchase.supplierId,
          {
            accountId: dto.accountId,
            amount,
            note: dto.note?.trim() ?? null,
            fx: {
              currency: conv.currency,
              foreignAmount: conv.foreignAmount,
              exchangeRate: conv.exchangeRate,
            },
          },
          key,
        );
        await this.audit.record(tx, {
          tenantId,
          actorUserId: auth.userId,
          deviceId: auth.deviceId,
          branchId: purchase.branchId,
          action: 'purchase.payment',
          entityType: 'purchase',
          entityId: id,
          after: { number: purchase.number, amount: money(amount), dueBefore: money(due) },
        });
        return { ...(await this.getIn(tx, auth, id)), replayed: false };
      });
    try {
      return await run();
    } catch (e) {
      if (isP2002(e)) return run();
      throw e;
    }
  }

  // ───────────── Retours fournisseur et annulation ─────────────

  async createReturn(
    auth: AuthContext,
    purchaseId: string,
    dto: CreatePurchaseReturnDto,
    key: string | undefined,
  ) {
    if (!key || !IDEMPOTENCY_KEY.test(key)) badKey();
    return this.runReturn(auth, purchaseId, key, dto.reason, dto.refundAccountId, false, dto.items);
  }

  async voidPurchase(
    auth: AuthContext,
    purchaseId: string,
    dto: VoidPurchaseDto,
    key: string | undefined,
  ) {
    if (!key || !IDEMPOTENCY_KEY.test(key)) badKey();
    return this.runReturn(auth, purchaseId, key, dto.reason, dto.refundAccountId, true, null);
  }

  private async runReturn(
    auth: AuthContext,
    purchaseId: string,
    key: string,
    reason: string,
    refundAccountId: string | undefined,
    isVoid: boolean,
    requested: Array<{ variantId: string; quantity: string; lotId?: string }> | null,
  ) {
    const run = () =>
      this.prisma.withTenant(auth.tenantId, (tx) =>
        this.returnInTx(
          tx,
          auth,
          purchaseId,
          key,
          reason.trim(),
          refundAccountId,
          isVoid,
          requested,
        ),
      );
    try {
      return await run();
    } catch (e) {
      if (isP2002(e)) return run();
      throw e;
    }
  }

  private async returnInTx(
    tx: TenantTransaction,
    auth: AuthContext,
    purchaseId: string,
    key: string,
    reason: string,
    refundAccountId: string | undefined,
    isVoid: boolean,
    requested: Array<{ variantId: string; quantity: string; lotId?: string }> | null,
  ) {
    const tenantId = auth.tenantId;
    if (reason.length === 0) throw fail('reason_required', 'Le motif est obligatoire.');
    const prior = await tx.purchaseReturn.findFirst({ where: { tenantId, idempotencyKey: key } });
    if (prior) {
      if (prior.purchaseId !== purchaseId || prior.isVoid !== isVoid) {
        throw fail(
          'idempotency_conflict',
          'Cette Idempotency-Key a déjà servi pour une autre opération.',
        );
      }
      return { ...(await this.getIn(tx, auth, purchaseId)), replayed: true };
    }
    const purchase = await tx.purchase.findFirst({
      where: { id: purchaseId, tenantId },
      include: purchaseInclude,
    });
    if (!purchase) throw new NotFoundException('Achat introuvable');
    this.assertBranch(auth, purchase.branchId);
    // Les tables d'achat sont en ajout seul : on sérialise les opérations en verrouillant le fournisseur.
    await tx.$queryRaw`SELECT id FROM suppliers
      WHERE id = ${purchase.supplierId}::uuid AND tenant_id = ${tenantId}::uuid FOR UPDATE`;
    const fresh = await tx.purchase.findFirstOrThrow({
      where: { id: purchaseId, tenantId },
      include: purchaseInclude,
    });
    if (fresh.returns.some((r) => r.isVoid)) {
      throw conflict('purchase_voided', 'Cet achat est déjà annulé.');
    }

    // Quantités encore retournables par article.
    const remaining = new Map<string, Prisma.Decimal>();
    const unitCost = new Map<string, Prisma.Decimal>();
    for (const it of fresh.items) {
      remaining.set(it.variantId, (remaining.get(it.variantId) ?? dec(0)).plus(it.quantity));
      unitCost.set(it.variantId, it.unitCost);
    }
    for (const r of fresh.returns) {
      for (const it of r.items) {
        remaining.set(it.variantId, (remaining.get(it.variantId) ?? dec(0)).minus(it.quantity));
      }
    }
    const wanted: Array<{ variantId: string; qty: Prisma.Decimal; lotId?: string }> = [];
    if (isVoid) {
      for (const [variantId, qty] of remaining) if (qty.gt(0)) wanted.push({ variantId, qty });
      if (wanted.length === 0) {
        throw conflict('nothing_to_return', 'Tout a déjà été retourné.');
      }
    } else {
      const seen = new Set<string>();
      for (const it of requested ?? []) {
        if (seen.has(it.variantId)) {
          throw fail('duplicate_item', 'Un article ne peut figurer qu’une fois par retour.');
        }
        seen.add(it.variantId);
        const qty = dec(it.quantity);
        if (qty.lte(0)) throw fail('invalid_quantity', 'La quantité doit être > 0.');
        const left = remaining.get(it.variantId);
        if (!left) throw fail('item_not_in_purchase', 'Article absent de cet achat.');
        if (qty.gt(left)) {
          throw fail(
            'return_exceeds_purchased',
            `Quantité retournée (${qtyOut(qty)}) supérieure au restant (${qtyOut(left)}).`,
          );
        }
        wanted.push({ variantId: it.variantId, qty, lotId: it.lotId });
      }
    }

    let value = dec(0);
    const lines = wanted.map((w) => {
      const cost = unitCost.get(w.variantId)!;
      const lineTotal = roundMoney(w.qty.mul(cost));
      value = value.plus(lineTotal);
      return { ...w, cost, lineTotal };
    });
    if (value.lte(0)) throw fail('total_must_be_positive', 'La valeur retournée doit être > 0.');

    // La valeur retournée efface d'abord la dette ; le reste est remboursé par le fournisseur.
    const { due } = this.figures(fresh);
    const debtReduction = Prisma.Decimal.min(due, value);
    const refund = value.minus(debtReduction);
    if (refund.gt(0) && !refundAccountId) {
      throw fail(
        'refund_account_required',
        `Le fournisseur doit rembourser ${money(refund)} : indiquez le compte à créditer.`,
      );
    }
    if (refund.lte(0) && refundAccountId) {
      throw fail('refund_not_expected', 'Aucun remboursement attendu : retirez le compte.');
    }

    const branch = await tx.branch.findFirstOrThrow({
      where: { id: purchase.branchId, tenantId },
    });
    const seq = await tx.$queryRaw<Array<{ last_value: number }>>`
      INSERT INTO document_sequences (tenant_id, branch_id, kind, last_value)
      VALUES (${tenantId}::uuid, ${branch.id}::uuid, 'purchase_return', 1)
      ON CONFLICT (tenant_id, branch_id, kind)
      DO UPDATE SET last_value = document_sequences.last_value + 1
      RETURNING last_value`;
    const number = `RA-${branch.code}-${String(seq[0].last_value).padStart(6, '0')}`;

    const ret = await tx.purchaseReturn.create({
      data: {
        tenantId,
        purchaseId,
        branchId: branch.id,
        supplierId: purchase.supplierId,
        number,
        isVoid,
        reason,
        total: value,
        debtReduction,
        refundAmount: refund,
        refundAccountId: refund.gt(0) ? refundAccountId! : null,
        idempotencyKey: key,
        actorUserId: auth.userId,
      },
    });
    await tx.purchaseReturnItem.createMany({
      data: lines.map((l) => ({
        tenantId,
        returnId: ret.id,
        variantId: l.variantId,
        quantity: l.qty,
        unitCost: l.cost,
        lineTotal: l.lineTotal,
      })),
    });
    await tx.supplierLedgerEntry.create({
      data: {
        tenantId,
        supplierId: purchase.supplierId,
        type: 'return',
        amount: value.neg(),
        purchaseId,
        note: number,
        actorUserId: auth.userId,
      },
    });
    if (refund.gt(0)) {
      await postAccountTransaction(tx, {
        tenantId,
        accountId: refundAccountId!,
        kind: 'supplier_refund',
        amount: refund,
        refType: 'purchase_return',
        refId: ret.id,
        note: number,
        actorUserId: auth.userId,
      });
      await tx.supplierLedgerEntry.create({
        data: {
          tenantId,
          supplierId: purchase.supplierId,
          type: 'refund',
          amount: refund,
          purchaseId,
          accountId: refundAccountId!,
          note: number,
          actorUserId: auth.userId,
        },
      });
    }

    // Stock : sortie par ligne suivie (ordre stable) ; échoue si la marchandise a déjà été vendue.
    const variants = await tx.productVariant.findMany({
      where: { tenantId, id: { in: lines.map((l) => l.variantId) } },
      include: { product: true },
    });
    const tracked = new Set(variants.filter((v) => v.product.trackStock).map((v) => v.id));
    for (const l of [...lines].sort((a, b) => a.variantId.localeCompare(b.variantId))) {
      if (!tracked.has(l.variantId)) continue;
      await this.stock.applyMovement(tx, auth, {
        branchId: branch.id,
        variantId: l.variantId,
        type: 'supplier_return',
        delta: l.qty.neg(),
        unitCost: l.cost,
        reference: number,
        reason,
        lots: { lotId: l.lotId, purchaseNumber: purchase.number },
      });
    }

    await this.audit.record(tx, {
      tenantId,
      actorUserId: auth.userId,
      deviceId: auth.deviceId,
      branchId: branch.id,
      action: isVoid ? 'purchase.voided' : 'purchase.returned',
      entityType: 'purchase',
      entityId: purchaseId,
      after: {
        number: purchase.number,
        return: number,
        total: money(value),
        debtReduction: money(debtReduction),
        refund: money(refund),
        reason,
      },
    });
    return { ...(await this.getIn(tx, auth, purchaseId)), replayed: false };
  }

  // ───────────── Lecture ─────────────

  async getIn(tx: TenantTransaction, auth: AuthContext, id: string) {
    const p = await tx.purchase.findFirst({
      where: { id, tenantId: auth.tenantId },
      include: purchaseInclude,
    });
    if (!p) throw new NotFoundException('Achat introuvable');
    this.assertBranch(auth, p.branchId);
    return this.present(p);
  }

  get(auth: AuthContext, id: string) {
    return this.prisma.withTenant(auth.tenantId, (tx) => this.getIn(tx, auth, id));
  }

  async list(auth: AuthContext, q: PurchaseListQuery) {
    if (q.branchId) this.assertBranch(auth, q.branchId);
    const day = (d: string) => new Date(`${d}T00:00:00.000Z`);
    const where: Prisma.PurchaseWhereInput = {
      tenantId: auth.tenantId,
      ...((q.branchId ?? auth.branchId) ? { branchId: q.branchId ?? auth.branchId! } : {}),
      ...(q.supplierId ? { supplierId: q.supplierId } : {}),
      ...(q.from || q.to
        ? {
            createdAt: {
              ...(q.from ? { gte: day(q.from) } : {}),
              ...(q.to ? { lt: new Date(day(q.to).getTime() + 86_400_000) } : {}),
            },
          }
        : {}),
    };
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const [rows, total] = await Promise.all([
        tx.purchase.findMany({
          where,
          include: { supplier: true, payments: true, returns: true },
          orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
          ...pageArgs(q),
        }),
        tx.purchase.count({ where }),
      ]);
      return {
        items: rows.map((p) => {
          const f = this.figures(p);
          return {
            id: p.id,
            number: p.number,
            invoiceRef: p.invoiceRef,
            supplier: { id: p.supplier.id, name: p.supplier.name },
            total: money(p.total),
            paid: money(f.paid),
            returned: money(f.returned),
            due: money(f.due),
            status: p.returns.some((r) => r.isVoid)
              ? 'voided'
              : p.returns.length > 0
                ? 'returned'
                : 'active',
            createdAt: p.createdAt,
          };
        }),
        page: q.page,
        pageSize: q.pageSize,
        total,
      };
    });
  }

  // ───────────── Dettes fournisseurs ─────────────

  async supplierBalances(auth: AuthContext) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const sums = await tx.supplierLedgerEntry.groupBy({
        by: ['supplierId'],
        where: { tenantId: auth.tenantId },
        _sum: { amount: true },
      });
      const suppliers = await tx.supplier.findMany({
        where: { tenantId: auth.tenantId },
        orderBy: { name: 'asc' },
      });
      const m = new Map(sums.map((s) => [s.supplierId, dec(s._sum.amount ?? 0)]));
      return suppliers.map((s) => ({
        id: s.id,
        name: s.name,
        isActive: s.isActive,
        /** Positif : nous devons ce montant au fournisseur. */
        balance: money(m.get(s.id) ?? dec(0)),
      }));
    });
  }

  async supplierLedger(auth: AuthContext, supplierId: string, q: PageQuery) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const s = await tx.supplier.findFirst({ where: { id: supplierId, tenantId: auth.tenantId } });
      if (!s) throw new NotFoundException('Fournisseur introuvable');
      const where = { tenantId: auth.tenantId, supplierId };
      const [rows, total, sum] = await Promise.all([
        tx.supplierLedgerEntry.findMany({
          where,
          orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
          ...pageArgs(q),
        }),
        tx.supplierLedgerEntry.count({ where }),
        tx.supplierLedgerEntry.aggregate({ where, _sum: { amount: true } }),
      ]);
      return {
        supplier: { id: s.id, name: s.name },
        items: rows.map((e) => ({
          id: e.id,
          type: e.type,
          amount: money(e.amount),
          purchaseId: e.purchaseId,
          accountId: e.accountId,
          note: e.note,
          createdAt: e.createdAt,
        })),
        page: q.page,
        pageSize: q.pageSize,
        total,
        balance: money(dec(sum._sum.amount ?? 0)),
      };
    });
  }
}
