import { ForbiddenException, Injectable } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import type { AuthContext } from '../auth/auth.types';
import { dec } from '../common/decimal';
import { LINES_OF_SALE, PAYMENTS_OF_SALE } from '../common/sql';
import { PrismaService, TenantTransaction } from '../prisma/prisma.service';
import { money } from '../sales/money';
import {
  DashboardQuery,
  AgedDebtsQuery,
  DebtsReportQuery,
  ExpensesReportQuery,
  PeriodQuery,
  PurchasesReportQuery,
  SalesReportQuery,
  StockReportQuery,
} from './dto/reports.dto';
import { MAX_ROWS, ReportCell, ReportColumn, ReportTable } from './report-types';

const dayStart = (d: string) => new Date(`${d}T00:00:00.000Z`);
const isoDay = (d: Date) => d.toISOString().slice(0, 10);

type Dec = Prisma.Decimal;
type Row = Record<string, ReportCell>;
const col = (key: string, label: string, type: ReportColumn['type'] = 'money'): ReportColumn => ({
  key,
  label,
  type,
});
const m = (v: Dec | null | undefined): string => money(dec(v ?? 0));
const q3 = (v: Dec | null | undefined): string => dec(v ?? 0).toFixed(3);

interface Scope {
  tenantId: string;
  branchId: string | null;
  /** Bornes de période en SQL, interprétées dans le fuseau du commerce (jour local entier). */
  from: Prisma.Sql;
  to: Prisma.Sql;
  fromDate: Prisma.Sql;
  toDate: Prisma.Sql;
  tz: string;
  fromStr: string | null;
  toStr: string | null;
}

/**
 * Rapports en LECTURE SEULE (aucune écriture, aucune migration). Toutes les sommes sont
 * calculées en base sur `numeric` puis transmises en chaînes décimales exactes.
 * Les définitions (ce qui est compté, ce qui ne l'est pas) sont dans `notes` de chaque rapport
 * et dans docs/DECISIONS/ADR-009.
 */
@Injectable()
export class ReportsService {
  constructor(private readonly prisma: PrismaService) {}

  private async scope(
    auth: AuthContext,
    q: { from?: string; to?: string; branchId?: string },
  ): Promise<Scope> {
    if (q.branchId && auth.branchId && auth.branchId !== q.branchId) {
      throw new ForbiddenException({
        code: 'branch_forbidden',
        message: "Vous n'avez pas accès à cette succursale.",
      });
    }
    const tz = await this.timezone(auth.tenantId);
    return {
      tenantId: auth.tenantId,
      // Un utilisateur rattaché à une succursale ne voit jamais les autres.
      branchId: q.branchId ?? auth.branchId ?? null,
      tz,
      from: q.from
        ? Prisma.sql`((${q.from}::date)::timestamp AT TIME ZONE ${tz})`
        : Prisma.sql`'1970-01-01T00:00:00Z'::timestamptz`,
      to: q.to
        ? Prisma.sql`(((${q.to}::date + 1))::timestamp AT TIME ZONE ${tz})`
        : Prisma.sql`'2999-01-01T00:00:00Z'::timestamptz`,
      fromDate: q.from ? Prisma.sql`${q.from}::date` : Prisma.sql`'1970-01-01'::date`,
      toDate: q.to ? Prisma.sql`(${q.to}::date + 1)` : Prisma.sql`'2999-01-01'::date`,
      fromStr: q.from ?? null,
      toStr: q.to ?? null,
    };
  }

  /** Fuseau du commerce ; « UTC » si la valeur enregistrée est inconnue de la plateforme. */
  private async timezone(tenantId: string): Promise<string> {
    const b = await this.prisma.withTenant(tenantId, (tx) =>
      tx.business.findFirst({ where: { tenantId }, select: { timezone: true } }),
    );
    const tz = b?.timezone ?? 'UTC';
    try {
      new Intl.DateTimeFormat('fr', { timeZone: tz });
      return tz;
    } catch {
      return 'UTC';
    }
  }

  private async table(
    s: Scope,
    title: string,
    columns: ReportColumn[],
    rows: Row[],
    totalKeys: string[],
    notes: string[],
  ): Promise<ReportTable> {
    const business = await this.prisma.withTenant(s.tenantId, (tx) =>
      tx.business.findFirstOrThrow({ where: { tenantId: s.tenantId } }),
    );
    const totals: Row = {};
    for (const k of totalKeys) {
      const c = columns.find((x) => x.key === k)!;
      const sum = rows.reduce((a, r) => a.plus(dec((r[k] as string | number | null) ?? 0)), dec(0));
      totals[k] =
        c.type === 'money' ? m(sum) : c.type === 'quantity' ? q3(sum) : Number(sum.toFixed(0));
    }
    const truncated = rows.length > MAX_ROWS;
    return {
      title,
      currency: business.baseCurrency,
      period: { from: s.fromStr, to: s.toStr, branchId: s.branchId },
      columns,
      rows: truncated ? rows.slice(0, MAX_ROWS) : rows,
      totals,
      truncated,
      notes,
    };
  }

  // ───────────── Ventes ─────────────

  async sales(auth: AuthContext, q: SalesReportQuery): Promise<ReportTable> {
    const s = await this.scope(auth, q);
    const group = q.groupBy ?? 'day';
    const T = s.tenantId;
    const br = s.branchId;
    const base = Prisma.sql`s.tenant_id = ${T}::uuid AND s.status = 'completed'
      AND s.occurred_at >= ${s.from} AND s.occurred_at < ${s.to}
      AND (${br}::uuid IS NULL OR s.branch_id = ${br}::uuid)`;
    const notes = [
      'Ventes terminées uniquement ; les ventes annulées sont exclues.',
      'Les retours ne sont pas déduits ici : voir le rapport « Retours ».',
    ];

    return this.prisma.withTenant(T, async (tx) => {
      if (group === 'day' || group === 'cashier' || group === 'branch') {
        const key =
          group === 'day'
            ? Prisma.sql`to_char(x.occurred_at AT TIME ZONE ${s.tz}, 'YYYY-MM-DD')`
            : group === 'cashier'
              ? Prisma.sql`x.cashier_user_id::text`
              : Prisma.sql`x.branch_id::text`;
        const label =
          group === 'day'
            ? Prisma.sql`MAX(to_char(x.occurred_at AT TIME ZONE ${s.tz}, 'YYYY-MM-DD'))`
            : group === 'cashier'
              ? Prisma.sql`COALESCE(MAX(u.full_name), '—')`
              : Prisma.sql`COALESCE(MAX(b.name), '—')`;
        const joins =
          group === 'cashier'
            ? Prisma.sql`LEFT JOIN users u ON u.tenant_id = x.tenant_id AND u.id = x.cashier_user_id`
            : group === 'branch'
              ? Prisma.sql`LEFT JOIN branches b ON b.tenant_id = x.tenant_id AND b.id = x.branch_id`
              : Prisma.empty;
        const rows = await tx.$queryRaw<
          Array<{
            k: string;
            label: string;
            n: number;
            subtotal: Dec;
            discount: Dec;
            net: Dec;
            tax: Dec;
            total: Dec;
            credit: Dec;
          }>
        >(Prisma.sql`
          WITH x AS (
            SELECT s.*, (SELECT COALESCE(SUM(l.net_amount), 0) FROM sale_lines l
                         WHERE l.tenant_id = s.tenant_id AND l.sale_id = s.id) AS net
            FROM sales s WHERE ${base})
          SELECT ${key} AS k, ${label} AS label, COUNT(*)::int AS n,
                 SUM(x.subtotal) AS subtotal, SUM(x.discount_total) AS discount,
                 SUM(x.net) AS net, SUM(x.tax_total) AS tax, SUM(x.total) AS total,
                 SUM(x.credit_amount) AS credit
          FROM x ${joins}
          GROUP BY 1
          ORDER BY ${group === 'day' ? Prisma.sql`1 ASC` : Prisma.sql`SUM(x.total) DESC`}`);
        return this.table(
          s,
          `Ventes par ${group === 'day' ? 'jour' : group === 'cashier' ? 'employé' : 'succursale'}`,
          [
            col(
              'label',
              group === 'day' ? 'Jour' : group === 'cashier' ? 'Employé' : 'Succursale',
              'text',
            ),
            col('count', 'Ventes', 'integer'),
            col('subtotal', 'Sous-total'),
            col('discount', 'Remises'),
            col('netExTax', 'Net hors taxe'),
            col('tax', 'Taxes'),
            col('total', 'Total TTC'),
            col('credit', 'Dont à crédit'),
          ],
          rows.map((r) => ({
            key: r.k,
            label: r.label,
            count: r.n,
            subtotal: m(r.subtotal),
            discount: m(r.discount),
            netExTax: m(r.net),
            tax: m(r.tax),
            total: m(r.total),
            credit: m(r.credit),
          })),
          ['count', 'subtotal', 'discount', 'netExTax', 'tax', 'total', 'credit'],
          notes,
        );
      }

      if (group === 'product' || group === 'category') {
        // Agrégat par article d'abord : le catalogue n'est lu qu'une fois par article vendu.
        const sold = Prisma.sql`
          SELECT l.variant_id,
                 MAX(l.product_name || CASE WHEN l.variant_name = '' THEN '' ELSE ' — ' || l.variant_name END) AS label,
                 MAX(l.sku) AS sku,
                 SUM(l.quantity) AS qty, SUM(l.net_amount) AS net, SUM(l.tax_amount) AS tax,
                 SUM(l.line_total) AS total, SUM(l.cost_price * l.quantity) AS cost
          FROM sales s ${LINES_OF_SALE}
          WHERE ${base}
          GROUP BY 1`;
        const rows = await tx.$queryRaw<
          Array<{
            k: string;
            label: string;
            sku: string | null;
            qty: Dec;
            net: Dec;
            tax: Dec;
            total: Dec;
            cost: Dec;
          }>
        >(
          group === 'product'
            ? Prisma.sql`
          WITH sold AS MATERIALIZED (${sold})
          SELECT variant_id::text AS k, label, sku, qty, net, tax, total, cost
          FROM sold ORDER BY net DESC, label ASC`
            : Prisma.sql`
          WITH sold AS MATERIALIZED (${sold})
          SELECT COALESCE(c.id::text, '') AS k, COALESCE(MAX(c.name), 'Sans catégorie') AS label,
                 NULL::text AS sku, SUM(qty) AS qty, SUM(net) AS net, SUM(tax) AS tax,
                 SUM(total) AS total, SUM(cost) AS cost
          FROM sold
          LEFT JOIN LATERAL (
            SELECT k.id, k.name FROM product_variants v
            JOIN products p ON p.tenant_id = v.tenant_id AND p.id = v.product_id
            JOIN categories k ON k.tenant_id = p.tenant_id AND k.id = p.category_id
            WHERE v.tenant_id = ${T}::uuid AND v.id = sold.variant_id OFFSET 0) c ON true
          GROUP BY 1 ORDER BY 5 DESC, 2 ASC`,
        );
        const columns = [
          col('label', group === 'product' ? 'Article' : 'Catégorie', 'text'),
          ...(group === 'product' ? [col('sku', 'SKU', 'text')] : []),
          col('quantity', 'Quantité', 'quantity'),
          col('netExTax', 'Net hors taxe'),
          col('tax', 'Taxes'),
          col('total', 'Total TTC'),
          col('cost', 'Coût'),
          col('margin', 'Marge brute'),
        ];
        return this.table(
          s,
          `Ventes par ${group === 'product' ? 'article' : 'catégorie'}`,
          columns,
          rows.map((r) => ({
            key: r.k,
            label: r.label,
            ...(group === 'product' ? { sku: r.sku } : {}),
            quantity: q3(r.qty),
            netExTax: m(r.net),
            tax: m(r.tax),
            total: m(r.total),
            cost: m(r.cost),
            margin: m(dec(r.net).minus(dec(r.cost))),
          })),
          ['quantity', 'netExTax', 'tax', 'total', 'cost', 'margin'],
          [
            ...notes,
            'Coût = prix de revient figé sur la ligne de vente × quantité (coût au moment de la vente).',
            'Marge brute = net hors taxe − coût, avant retours.',
          ],
        );
      }

      // group === 'payment'
      const rows = await tx.$queryRaw<
        Array<{ code: string; name: string | null; n: number; amount: Dec }>
      >(
        Prisma.sql`
          SELECT p.method_code AS code, MAX(pm.name) AS name,
                 COUNT(DISTINCT s.id)::int AS n, SUM(p.amount) AS amount
          FROM sales s ${PAYMENTS_OF_SALE}
          LEFT JOIN payment_methods pm ON pm.tenant_id = p.tenant_id AND pm.id = p.method_id
          WHERE ${base}
          GROUP BY p.method_code
          ORDER BY SUM(p.amount) DESC`,
      );
      const change = (
        await tx.$queryRaw<Array<{ v: Dec | null }>>(Prisma.sql`
          SELECT COALESCE(SUM(s.change_given), 0) AS v FROM sales s WHERE ${base}`)
      )[0]!.v;
      const out: Row[] = rows.map((r) => ({
        key: r.code,
        label: r.name ?? r.code,
        count: r.n,
        received: m(r.amount),
      }));
      if (!dec(change ?? 0).isZero()) {
        out.push({
          key: '__change',
          label: 'Monnaie rendue',
          count: null,
          received: m(dec(change ?? 0).negated()),
        });
      }
      return this.table(
        s,
        'Paiements par mode',
        [
          col('label', 'Mode de paiement', 'text'),
          col('count', 'Ventes', 'integer'),
          col('received', 'Encaissé'),
        ],
        out,
        ['received'],
        [
          ...notes,
          'Encaissé net = paiements reçus − monnaie rendue ; il égale le total des ventes moins la part à crédit.',
          'Les règlements de créances clients ne sont pas des ventes : voir « Créances et dettes ».',
        ],
      );
    });
  }

  // ───────────── Retours ─────────────

  async returns(auth: AuthContext, q: PeriodQuery): Promise<ReportTable> {
    const s = await this.scope(auth, q);
    const rows = await this.prisma.withTenant(s.tenantId, (tx) =>
      tx.$queryRaw<Array<{ k: string; n: number; refund: Dec }>>(Prisma.sql`
        SELECT to_char(r.created_at AT TIME ZONE ${s.tz}, 'YYYY-MM-DD') AS k,
               COUNT(*)::int AS n, SUM(r.refund_total) AS refund
        FROM sale_returns r
        JOIN sales s ON s.tenant_id = r.tenant_id AND s.id = r.sale_id
        WHERE r.tenant_id = ${s.tenantId}::uuid
          AND r.created_at >= ${s.from} AND r.created_at < ${s.to}
          AND (${s.branchId}::uuid IS NULL OR s.branch_id = ${s.branchId}::uuid)
        GROUP BY 1 ORDER BY 1`),
    );
    return this.table(
      s,
      'Retours par jour',
      [
        col('label', 'Jour', 'text'),
        col('count', 'Retours', 'integer'),
        col('refund', 'Remboursé'),
      ],
      rows.map((r) => ({ key: r.k, label: r.k, count: r.n, refund: m(r.refund) })),
      ['count', 'refund'],
      ['Daté du jour du retour (et non de la vente d’origine). Montants TTC remboursés.'],
    );
  }

  // ───────────── Stocks ─────────────

  async stock(auth: AuthContext, q: StockReportQuery): Promise<ReportTable> {
    const s = await this.scope(auth, { branchId: q.branchId });
    const lowOnly = q.lowOnly === 'true';
    const rows = await this.prisma.withTenant(s.tenantId, (tx) =>
      tx.$queryRaw<
        Array<{ vid: string; sku: string; label: string; qty: Dec; min: Dec; cost: Dec }>
      >(Prisma.sql`
        SELECT v.id::text AS vid, v.sku AS sku,
               p.name || CASE WHEN v.name = '' THEN '' ELSE ' — ' || v.name END AS label,
               SUM(i.quantity) AS qty, v.min_stock AS min, v.cost_price AS cost
        FROM inventories i
        JOIN product_variants v ON v.tenant_id = i.tenant_id AND v.id = i.variant_id
        JOIN products p ON p.tenant_id = v.tenant_id AND p.id = v.product_id
        WHERE i.tenant_id = ${s.tenantId}::uuid AND p.track_stock AND v.is_active
          AND (${s.branchId}::uuid IS NULL OR i.branch_id = ${s.branchId}::uuid)
        GROUP BY v.id, v.sku, p.name, v.name, v.min_stock, v.cost_price
        ${lowOnly ? Prisma.sql`HAVING SUM(i.quantity) <= v.min_stock` : Prisma.empty}
        ORDER BY label ASC`),
    );
    return this.table(
      s,
      lowOnly ? 'Stock bas' : 'État du stock',
      [
        col('label', 'Article', 'text'),
        col('sku', 'SKU', 'text'),
        col('quantity', 'Quantité', 'quantity'),
        col('minStock', 'Seuil minimum', 'quantity'),
        col('cost', 'Coût unitaire'),
        col('value', 'Valeur au coût'),
        col('low', 'Sous le seuil', 'text'),
      ],
      rows.map((r) => ({
        key: r.vid,
        label: r.label,
        sku: r.sku,
        quantity: q3(r.qty),
        minStock: q3(r.min),
        cost: m(r.cost),
        value: m(dec(r.qty).gt(0) ? dec(r.qty).times(r.cost) : dec(0)),
        low: dec(r.qty).lte(r.min) ? 'oui' : 'non',
      })),
      ['quantity', 'value'],
      [
        'Articles à stock suivi et actifs, ayant au moins une ligne de stock.',
        'Valeur au coût = quantité positive × prix de revient actuel de la variante (pas un coût moyen).',
        'Sous le seuil : quantité ≤ seuil minimum (un article à 0 sans seuil est donc signalé).',
      ],
    );
  }

  // ───────────── Achats ─────────────

  async purchases(auth: AuthContext, q: PurchasesReportQuery): Promise<ReportTable> {
    const s = await this.scope(auth, q);
    const group = q.groupBy ?? 'day';
    const key =
      group === 'day'
        ? Prisma.sql`to_char(x.created_at AT TIME ZONE ${s.tz}, 'YYYY-MM-DD')`
        : Prisma.sql`x.supplier_id::text`;
    const label =
      group === 'day'
        ? Prisma.sql`MAX(to_char(x.created_at AT TIME ZONE ${s.tz}, 'YYYY-MM-DD'))`
        : Prisma.sql`COALESCE(MAX(sp.name), '—')`;
    const join =
      group === 'supplier'
        ? Prisma.sql`LEFT JOIN suppliers sp ON sp.tenant_id = x.tenant_id AND sp.id = x.supplier_id`
        : Prisma.empty;
    const rows = await this.prisma.withTenant(s.tenantId, (tx) =>
      tx.$queryRaw<
        Array<{ k: string; label: string; n: number; total: Dec; paid: Dec; returned: Dec }>
      >(Prisma.sql`
        WITH x AS (
          SELECT p.*, (SELECT COALESCE(SUM(pp.amount), 0) FROM purchase_payments pp
                       WHERE pp.tenant_id = p.tenant_id AND pp.purchase_id = p.id)
                      - (SELECT COALESCE(SUM(r.refund_amount), 0) FROM purchase_returns r
                         WHERE r.tenant_id = p.tenant_id AND r.purchase_id = p.id) AS paid,
                      (SELECT COALESCE(SUM(r.total), 0) FROM purchase_returns r
                       WHERE r.tenant_id = p.tenant_id AND r.purchase_id = p.id) AS returned
          FROM purchases p
          WHERE p.tenant_id = ${s.tenantId}::uuid
            AND p.created_at >= ${s.from} AND p.created_at < ${s.to}
            AND (${s.branchId}::uuid IS NULL OR p.branch_id = ${s.branchId}::uuid))
        SELECT ${key} AS k, ${label} AS label, COUNT(*)::int AS n,
               SUM(x.total) AS total, SUM(x.paid) AS paid, SUM(x.returned) AS returned
        FROM x ${join} GROUP BY 1
        ORDER BY ${group === 'day' ? Prisma.sql`1 ASC` : Prisma.sql`SUM(x.total) DESC`}`),
    );
    return this.table(
      s,
      `Achats par ${group === 'day' ? 'jour' : 'fournisseur'}`,
      [
        col('label', group === 'day' ? 'Jour' : 'Fournisseur', 'text'),
        col('count', 'Achats', 'integer'),
        col('total', 'Total'),
        col('returned', 'Retourné'),
        col('paid', 'Payé net'),
        col('due', 'Reste dû'),
      ],
      rows.map((r) => ({
        key: r.k,
        label: r.label,
        count: r.n,
        total: m(r.total),
        returned: m(r.returned),
        paid: m(r.paid),
        due: m(Prisma.Decimal.max(dec(r.total).minus(r.returned).minus(r.paid), dec(0))),
      })),
      ['count', 'total', 'returned', 'paid', 'due'],
      [
        '« Payé net » = paiements − remboursements fournisseur, y compris postérieurs à la période : le reste dû est l’état actuel.',
        '« Retourné » : valeur des retours fournisseur et annulations d’achat.',
      ],
    );
  }

  // ───────────── Dépenses ─────────────

  async expenses(auth: AuthContext, q: ExpensesReportQuery): Promise<ReportTable> {
    const s = await this.scope(auth, q);
    const group = q.groupBy ?? 'category';
    const key =
      group === 'day'
        ? Prisma.sql`to_char(e.expense_date, 'YYYY-MM-DD')`
        : Prisma.sql`e.category_id::text`;
    const label =
      group === 'day'
        ? Prisma.sql`MAX(to_char(e.expense_date, 'YYYY-MM-DD'))`
        : Prisma.sql`COALESCE(MAX(c.name), '—')`;
    const join =
      group === 'category'
        ? Prisma.sql`LEFT JOIN expense_categories c ON c.tenant_id = e.tenant_id AND c.id = e.category_id`
        : Prisma.empty;
    const rows = await this.prisma.withTenant(s.tenantId, (tx) =>
      tx.$queryRaw<Array<{ k: string; label: string; n: number; amount: Dec }>>(Prisma.sql`
        SELECT ${key} AS k, ${label} AS label, COUNT(*)::int AS n, SUM(e.amount) AS amount
        FROM expenses e ${join}
        WHERE e.tenant_id = ${s.tenantId}::uuid AND e.status = 'recorded'
          AND e.expense_date >= ${s.fromDate} AND e.expense_date < ${s.toDate}
          AND (${s.branchId}::uuid IS NULL OR e.branch_id = ${s.branchId}::uuid)
        GROUP BY 1
        ORDER BY ${group === 'day' ? Prisma.sql`1 ASC` : Prisma.sql`SUM(e.amount) DESC`}`),
    );
    return this.table(
      s,
      `Dépenses par ${group === 'day' ? 'jour' : 'catégorie'}`,
      [
        col('label', group === 'day' ? 'Jour' : 'Catégorie', 'text'),
        col('count', 'Dépenses', 'integer'),
        col('amount', 'Montant'),
      ],
      rows.map((r) => ({ key: r.k, label: r.label, count: r.n, amount: m(r.amount) })),
      ['count', 'amount'],
      ['Dépenses enregistrées uniquement ; les dépenses annulées sont exclues.'],
    );
  }

  // ───────────── Créances et dettes ─────────────

  async debts(auth: AuthContext, q: DebtsReportQuery): Promise<ReportTable> {
    const s = await this.scope(auth, {});
    const kind = q.kind ?? 'customers';
    const rows = await this.prisma.withTenant(s.tenantId, (tx) =>
      kind === 'customers'
        ? tx.$queryRaw<
            Array<{
              id: string;
              name: string;
              phone: string | null;
              bal: Dec;
              lim: Dec | null;
              last: Date | null;
            }>
          >(Prisma.sql`
            SELECT c.id::text AS id, c.name, c.phone, SUM(e.amount) AS bal,
                   MAX(c.credit_limit) AS lim, MAX(e.created_at) AS last
            FROM customer_ledger_entries e
            JOIN customers c ON c.tenant_id = e.tenant_id AND c.id = e.customer_id
            WHERE e.tenant_id = ${s.tenantId}::uuid
            GROUP BY c.id, c.name, c.phone HAVING SUM(e.amount) > 0
            ORDER BY SUM(e.amount) DESC, c.name ASC`)
        : tx.$queryRaw<
            Array<{
              id: string;
              name: string;
              phone: string | null;
              bal: Dec;
              lim: Dec | null;
              last: Date | null;
            }>
          >(Prisma.sql`
            SELECT sp.id::text AS id, sp.name, sp.phone, SUM(e.amount) AS bal,
                   NULL::numeric AS lim, MAX(e.created_at) AS last
            FROM supplier_ledger_entries e
            JOIN suppliers sp ON sp.tenant_id = e.tenant_id AND sp.id = e.supplier_id
            WHERE e.tenant_id = ${s.tenantId}::uuid
            GROUP BY sp.id, sp.name, sp.phone HAVING SUM(e.amount) > 0
            ORDER BY SUM(e.amount) DESC, sp.name ASC`),
    );
    const isC = kind === 'customers';
    return this.table(
      s,
      isC ? 'Créances clients' : 'Dettes fournisseurs',
      [
        col('label', isC ? 'Client' : 'Fournisseur', 'text'),
        col('phone', 'Téléphone', 'text'),
        col('balance', isC ? 'Solde dû par le client' : 'Solde dû au fournisseur'),
        ...(isC ? [col('creditLimit', 'Plafond de crédit')] : []),
        col('lastMovement', 'Dernier mouvement', 'text'),
      ],
      rows.map((r) => ({
        key: r.id,
        label: r.name,
        phone: r.phone,
        balance: m(r.bal),
        ...(isC ? { creditLimit: m(r.lim) } : {}),
        lastMovement: r.last ? isoDay(r.last) : null,
      })),
      ['balance'],
      [
        'État à la date de la requête (soldes issus du grand livre), pas de balance âgée : les règlements ne sont pas rattachés à une facture précise.',
        'Seuls les soldes positifs sont listés ; les avoirs/trop-perçus ne sont pas compensés avec d’autres tiers.',
      ],
    );
  }

  // ───────────── Balance âgée ─────────────

  /**
   * Ancienneté des créances / dettes. Le grand livre n'attache pas les règlements à une facture :
   * les règlements (écritures négatives) sont imputés sur les plus anciennes écritures positives
   * (méthode FIFO). Un trop-perçu n'est pas compensé avec d'autres tiers.
   */
  async agedDebts(auth: AuthContext, q: AgedDebtsQuery): Promise<ReportTable> {
    const s = await this.scope(auth, {});
    const kind = q.kind ?? 'customers';
    const isC = kind === 'customers';
    const asOf = q.asOf
      ? Prisma.sql`${q.asOf}::date`
      : Prisma.sql`(now() AT TIME ZONE ${s.tz})::date`;
    type Entry = { pid: string; name: string; phone: string | null; amount: Dec; age: number };
    const entries = await this.prisma.withTenant(s.tenantId, (tx) =>
      isC
        ? tx.$queryRaw<Entry[]>(Prisma.sql`
            SELECT c.id::text AS pid, c.name, c.phone, e.amount,
                   (${asOf} - (e.created_at AT TIME ZONE ${s.tz})::date)::int AS age
            FROM customer_ledger_entries e
            JOIN customers c ON c.tenant_id = e.tenant_id AND c.id = e.customer_id
            WHERE e.tenant_id = ${s.tenantId}::uuid
              AND (e.created_at AT TIME ZONE ${s.tz})::date <= ${asOf}
            ORDER BY c.id, e.created_at ASC, e.id ASC`)
        : tx.$queryRaw<Entry[]>(Prisma.sql`
            SELECT sp.id::text AS pid, sp.name, sp.phone, e.amount,
                   (${asOf} - (e.created_at AT TIME ZONE ${s.tz})::date)::int AS age
            FROM supplier_ledger_entries e
            JOIN suppliers sp ON sp.tenant_id = e.tenant_id AND sp.id = e.supplier_id
            WHERE e.tenant_id = ${s.tenantId}::uuid
              AND (e.created_at AT TIME ZONE ${s.tz})::date <= ${asOf}
            ORDER BY sp.id, e.created_at ASC, e.id ASC`),
    );
    const byParty = new Map<string, { name: string; phone: string | null; list: Entry[] }>();
    for (const e of entries) {
      const p = byParty.get(e.pid) ?? { name: e.name, phone: e.phone, list: [] };
      p.list.push(e);
      byParty.set(e.pid, p);
    }
    const bucketOf = (age: number) => (age <= 30 ? 0 : age <= 60 ? 1 : age <= 90 ? 2 : 3);
    const rows: Row[] = [];
    for (const [pid, p] of byParty) {
      // Charges ouvertes (plus anciennes d'abord) ; les règlements les soldent dans l'ordre.
      const open: Array<{ left: Dec; age: number }> = [];
      let credit = dec(0);
      for (const e of p.list) {
        const a = dec(e.amount);
        if (a.gt(0)) open.push({ left: a, age: e.age });
        else credit = credit.plus(a.neg());
      }
      for (const o of open) {
        if (credit.lte(0)) break;
        const used = Prisma.Decimal.min(o.left, credit);
        o.left = o.left.minus(used);
        credit = credit.minus(used);
      }
      const b = [dec(0), dec(0), dec(0), dec(0)];
      for (const o of open) b[bucketOf(o.age)] = b[bucketOf(o.age)].plus(o.left);
      const total = b.reduce((a, x) => a.plus(x), dec(0));
      if (total.lte(0)) continue;
      rows.push({
        key: pid,
        label: p.name,
        phone: p.phone,
        b0: m(b[0]),
        b1: m(b[1]),
        b2: m(b[2]),
        b3: m(b[3]),
        total: m(total),
      });
    }
    rows.sort((a, b) => dec(b.total as string).comparedTo(dec(a.total as string)));
    return this.table(
      s,
      isC ? 'Balance âgée des créances clients' : 'Balance âgée des dettes fournisseurs',
      [
        col('label', isC ? 'Client' : 'Fournisseur', 'text'),
        col('phone', 'Téléphone', 'text'),
        col('b0', '0–30 j'),
        col('b1', '31–60 j'),
        col('b2', '61–90 j'),
        col('b3', '> 90 j'),
        col('total', 'Total dû'),
      ],
      rows,
      ['b0', 'b1', 'b2', 'b3', 'total'],
      [
        `Arrêté au ${q.asOf ?? 'jour courant'} (jour du commerce). Âge = jours depuis l’écriture.`,
        'Règlements imputés sur les écritures les plus anciennes (FIFO) : le grand livre ne rattache pas un règlement à une facture.',
      ],
    );
  }

  // ───────────── Sessions de caisse ─────────────

  async cashSessions(auth: AuthContext, q: PeriodQuery): Promise<ReportTable> {
    const s = await this.scope(auth, q);
    const rows = await this.prisma.withTenant(s.tenantId, (tx) =>
      tx.$queryRaw<
        Array<{
          id: string;
          cashier: string | null;
          branch: string | null;
          status: string;
          opened: Date;
          closed: Date | null;
          float: Dec;
          sales: Dec;
          n: number;
          expected: Dec | null;
          counted: Dec | null;
          diff: Dec | null;
        }>
      >(Prisma.sql`
        SELECT cs.id::text AS id, u.full_name AS cashier, b.name AS branch, cs.status::text AS status,
               cs.opened_at AS opened, cs.closed_at AS closed, cs.opening_float AS float,
               COALESCE((SELECT SUM(s.total) FROM sales s WHERE s.tenant_id = cs.tenant_id
                         AND s.session_id = cs.id AND s.status = 'completed'), 0) AS sales,
               (SELECT COUNT(*)::int FROM sales s WHERE s.tenant_id = cs.tenant_id
                         AND s.session_id = cs.id AND s.status = 'completed') AS n,
               cs.expected_cash AS expected, cs.counted_cash AS counted, cs.difference AS diff
        FROM cash_sessions cs
        LEFT JOIN users u ON u.tenant_id = cs.tenant_id AND u.id = cs.cashier_user_id
        LEFT JOIN branches b ON b.tenant_id = cs.tenant_id AND b.id = cs.branch_id
        WHERE cs.tenant_id = ${s.tenantId}::uuid
          AND cs.opened_at >= ${s.from} AND cs.opened_at < ${s.to}
          AND (${s.branchId}::uuid IS NULL OR cs.branch_id = ${s.branchId}::uuid)
        ORDER BY cs.opened_at DESC`),
    );
    return this.table(
      s,
      'Sessions de caisse',
      [
        col('opened', 'Ouverture', 'text'),
        col('closed', 'Clôture', 'text'),
        col('cashier', 'Caissier', 'text'),
        col('branch', 'Succursale', 'text'),
        col('status', 'Statut', 'text'),
        col('count', 'Ventes', 'integer'),
        col('sales', 'Total des ventes'),
        col('float', 'Fond de caisse'),
        col('expected', 'Espèces attendues'),
        col('counted', 'Espèces comptées'),
        col('difference', 'Écart'),
      ],
      rows.map((r) => ({
        key: r.id,
        opened: r.opened.toISOString(),
        closed: r.closed ? r.closed.toISOString() : null,
        cashier: r.cashier,
        branch: r.branch,
        status: r.status === 'open' ? 'ouverte' : 'clôturée',
        count: r.n,
        sales: m(r.sales),
        float: m(r.float),
        expected: r.expected === null ? null : m(r.expected),
        counted: r.counted === null ? null : m(r.counted),
        difference: r.diff === null ? null : m(r.diff),
      })),
      ['count', 'sales'],
      [
        'Sessions ouvertes dans la période. Espèces attendues/comptées/écart : renseignés à la clôture seulement.',
      ],
    );
  }

  // ───────────── Tableau de bord ─────────────

  async dashboard(auth: AuthContext, q: DashboardQuery) {
    const tz0 = await this.timezone(auth.tenantId);
    const today = q.date ?? new Intl.DateTimeFormat('en-CA', { timeZone: tz0 }).format(new Date());
    const s = await this.scope(auth, { branchId: q.branchId, from: today, to: today });
    const week = await this.scope(auth, {
      branchId: q.branchId,
      from: isoDay(new Date(dayStart(today).getTime() - 6 * 86_400_000)),
      to: today,
    });
    const T = s.tenantId;
    const br = s.branchId;
    return this.prisma.withTenant(T, async (tx) => {
      const business = await tx.business.findFirstOrThrow({ where: { tenantId: T } });
      const one = async (p: Promise<Array<{ v: Dec | number | null }>>) => (await p)[0]?.v ?? 0;
      const dayAgg = (sc: Scope) =>
        tx.$queryRaw<Array<{ k: string; n: number; total: Dec }>>(Prisma.sql`
          SELECT to_char(s.occurred_at AT TIME ZONE ${s.tz}, 'YYYY-MM-DD') AS k,
                 COUNT(*)::int AS n, SUM(s.total) AS total
          FROM sales s
          WHERE s.tenant_id = ${T}::uuid AND s.status = 'completed'
            AND s.occurred_at >= ${sc.from} AND s.occurred_at < ${sc.to}
            AND (${br}::uuid IS NULL OR s.branch_id = ${br}::uuid)
          GROUP BY 1 ORDER BY 1`);
      const series = await dayAgg(week);
      const byDay = new Map(series.map((r) => [r.k, r]));
      const last7: Array<{ day: string; count: number; total: string }> = [];
      for (let i = 6; i >= 0; i--) {
        const d = isoDay(new Date(dayStart(today).getTime() - i * 86_400_000));
        const r = byDay.get(d);
        last7.push({ day: d, count: r?.n ?? 0, total: m(r?.total) });
      }
      const todayRow = byDay.get(today);
      const expensesToday = dec(
        await one(
          tx.$queryRaw(Prisma.sql`
          SELECT COALESCE(SUM(amount), 0) AS v FROM expenses
          WHERE tenant_id = ${T}::uuid AND status = 'recorded' AND expense_date = ${today}::date
            AND (${br}::uuid IS NULL OR branch_id = ${br}::uuid)`),
        ),
      );
      const returnsToday = dec(
        await one(
          tx.$queryRaw(Prisma.sql`
          SELECT COALESCE(SUM(r.refund_total), 0) AS v FROM sale_returns r
          JOIN sales s ON s.tenant_id = r.tenant_id AND s.id = r.sale_id
          WHERE r.tenant_id = ${T}::uuid AND r.created_at >= ${s.from} AND r.created_at < ${s.to}
            AND (${br}::uuid IS NULL OR s.branch_id = ${br}::uuid)`),
        ),
      );
      const receivables = dec(
        await one(
          tx.$queryRaw(Prisma.sql`
          SELECT COALESCE(SUM(b), 0) AS v FROM (SELECT SUM(amount) AS b FROM customer_ledger_entries
            WHERE tenant_id = ${T}::uuid GROUP BY customer_id HAVING SUM(amount) > 0) x`),
        ),
      );
      const payables = dec(
        await one(
          tx.$queryRaw(Prisma.sql`
          SELECT COALESCE(SUM(b), 0) AS v FROM (SELECT SUM(amount) AS b FROM supplier_ledger_entries
            WHERE tenant_id = ${T}::uuid GROUP BY supplier_id HAVING SUM(amount) > 0) x`),
        ),
      );
      const lowStock = Number(await this.lowStockCount(tx, T, br));
      const openSessions = Number(
        await one(
          tx.$queryRaw(Prisma.sql`
          SELECT COUNT(*)::int AS v FROM cash_sessions
          WHERE tenant_id = ${T}::uuid AND status = 'open'
            AND (${br}::uuid IS NULL OR branch_id = ${br}::uuid)`),
        ),
      );
      const top = await tx.$queryRaw<Array<{ label: string; qty: Dec; net: Dec }>>(Prisma.sql`
        SELECT MAX(l.product_name || CASE WHEN l.variant_name = '' THEN '' ELSE ' — ' || l.variant_name END) AS label,
               SUM(l.quantity) AS qty, SUM(l.net_amount) AS net
        FROM sales s ${LINES_OF_SALE}
        WHERE s.tenant_id = ${T}::uuid AND s.status = 'completed'
          AND s.occurred_at >= ${s.from} AND s.occurred_at < ${s.to}
          AND (${br}::uuid IS NULL OR s.branch_id = ${br}::uuid)
        GROUP BY l.variant_id ORDER BY SUM(l.net_amount) DESC, 1 ASC LIMIT 5`);
      return {
        currency: business.baseCurrency,
        date: today,
        branchId: br,
        salesCount: todayRow?.n ?? 0,
        salesTotal: m(todayRow?.total),
        returnsTotal: m(returnsToday),
        expensesTotal: m(expensesToday),
        receivables: m(receivables),
        payables: m(payables),
        lowStockCount: lowStock,
        openCashSessions: openSessions,
        last7Days: last7,
        topProducts: top.map((t) => ({ label: t.label, quantity: q3(t.qty), netExTax: m(t.net) })),
        timezone: s.tz,
        notice: 'Les jours sont calculés dans le fuseau horaire du commerce (Paramètres).',
      };
    });
  }

  private async lowStockCount(tx: TenantTransaction, tenantId: string, branchId: string | null) {
    const r = await tx.$queryRaw<Array<{ v: number }>>(Prisma.sql`
      SELECT COUNT(*)::int AS v FROM (
        SELECT v.id FROM inventories i
        JOIN product_variants v ON v.tenant_id = i.tenant_id AND v.id = i.variant_id
        JOIN products p ON p.tenant_id = v.tenant_id AND p.id = v.product_id
        WHERE i.tenant_id = ${tenantId}::uuid AND p.track_stock AND v.is_active
          AND (${branchId}::uuid IS NULL OR i.branch_id = ${branchId}::uuid)
        GROUP BY v.id, v.min_stock HAVING SUM(i.quantity) <= v.min_stock) x`);
    return r[0]?.v ?? 0;
  }

  // ───────────── Notifications (calculées, sans état) ─────────────

  async notifications(auth: AuthContext) {
    const T = auth.tenantId;
    const br = auth.branchId ?? null;
    return this.prisma.withTenant(T, async (tx) => {
      const items: Array<{
        code: string;
        severity: 'info' | 'warning';
        message: string;
        count: number;
      }> = [];
      const low = await this.lowStockCount(tx, T, br);
      if (low > 0) {
        items.push({
          code: 'low_stock',
          severity: 'warning',
          message: `${low} article(s) sous leur seuil de stock.`,
          count: low,
        });
      }
      const over = (
        await tx.$queryRaw<Array<{ v: number }>>(Prisma.sql`
          SELECT COUNT(*)::int AS v FROM (
            SELECT c.id FROM customers c
            JOIN customer_ledger_entries e ON e.tenant_id = c.tenant_id AND e.customer_id = c.id
            WHERE c.tenant_id = ${T}::uuid
            GROUP BY c.id, c.credit_limit HAVING SUM(e.amount) > c.credit_limit) x`)
      )[0]!.v;
      if (over > 0) {
        items.push({
          code: 'credit_over_limit',
          severity: 'warning',
          message: `${over} client(s) au-dessus de leur plafond de crédit.`,
          count: over,
        });
      }
      const stale = (
        await tx.$queryRaw<Array<{ v: number }>>(Prisma.sql`
          SELECT COUNT(*)::int AS v FROM cash_sessions
          WHERE tenant_id = ${T}::uuid AND status = 'open'
            AND opened_at < now() - interval '24 hours'
            AND (${br}::uuid IS NULL OR branch_id = ${br}::uuid)`)
      )[0]!.v;
      if (stale > 0) {
        items.push({
          code: 'stale_cash_session',
          severity: 'warning',
          message: `${stale} session(s) de caisse ouverte(s) depuis plus de 24 h.`,
          count: stale,
        });
      }
      const review = (
        await tx.$queryRaw<Array<{ v: number }>>(Prisma.sql`
          SELECT COUNT(*)::int AS v FROM sync_operations
          WHERE tenant_id = ${T}::uuid AND status::text = 'needs_review'`)
      )[0]!.v;
      if (review > 0) {
        items.push({
          code: 'sync_needs_review',
          severity: 'warning',
          message: `${review} opération(s) synchronisée(s) à vérifier.`,
          count: review,
        });
      }
      return {
        items,
        notice: 'Alertes calculées à la demande : pas d’historique ni d’état lu/non lu.',
      };
    });
  }
}
