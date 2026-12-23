import { HttpException, Injectable, NotFoundException } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { AuditService } from '../../audit/audit.service';
import type { AuthContext } from '../../auth/auth.types';
import { dec, moneyOut, qtyOut } from '../../common/decimal';
import { PrismaService, TenantTransaction } from '../../prisma/prisma.service';
import type { CreateSaleDto, SaleLineDto } from '../../sales/dto/sales.dto';
import { SalesService } from '../../sales/sales.service';
import {
  AddOrderItemsDto,
  BillOrderDto,
  CreateTableDto,
  MoveOrderDto,
  OpenOrderDto,
  OrderListQuery,
  TicketStatusDto,
  UpdateTableDto,
} from '../sector.dto';
import {
  assertBranch,
  assertPermission,
  conflict,
  fail,
  isUnique,
  nextDocumentNumber,
  versionConflict,
} from '../sector-support';

const orderInclude = {
  table: true,
  items: { orderBy: [{ createdAt: 'asc' }, { id: 'asc' }] },
  tickets: { orderBy: { createdAt: 'asc' } },
  bills: { include: { sale: true }, orderBy: { createdAt: 'asc' } },
} satisfies Prisma.RestaurantOrderInclude;
type OrderRow = Prisma.RestaurantOrderGetPayload<{ include: typeof orderInclude }>;

const TICKET_FLOW = ['queued', 'preparing', 'ready', 'served'];

/**
 * Restaurant : tables, commandes, cuisine et additions.
 *
 * Une commande n'est PAS une vente : ni stock ni caisse ne bougent avant le paiement. Chaque
 * addition crée une vente ordinaire dans la même transaction ; rapports, reçus, retours et caisse
 * restent donc ceux du noyau.
 */
@Injectable()
export class RestaurantService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
    private readonly sales: SalesService,
  ) {}

  // ───────────── Tables ─────────────

  async tables(auth: AuthContext, branchId: string) {
    assertBranch(auth, branchId);
    const rows = await this.prisma.withTenant(auth.tenantId, (tx) =>
      tx.diningTable.findMany({
        where: { tenantId: auth.tenantId, branchId },
        include: { orders: { where: { status: 'open' }, include: { tickets: true } } },
        orderBy: [{ area: 'asc' }, { name: 'asc' }],
      }),
    );
    return rows.map((t) => {
      const order = t.orders[0];
      return {
        ...this.presentTable(t),
        openOrder: order
          ? {
              id: order.id,
              number: order.number,
              guests: order.guests,
              openedAt: order.createdAt,
              ready: order.tickets.some((k) => k.status === 'ready'),
            }
          : null,
      };
    });
  }

  private presentTable(t: Prisma.DiningTableGetPayload<object>) {
    return {
      id: t.id,
      branchId: t.branchId,
      name: t.name,
      area: t.area,
      seats: t.seats,
      isActive: t.isActive,
      version: t.version,
    };
  }

  async createTable(auth: AuthContext, dto: CreateTableDto) {
    assertBranch(auth, dto.branchId);
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        await this.branch(tx, auth.tenantId, dto.branchId);
        const t = await tx.diningTable.create({
          data: {
            tenantId: auth.tenantId,
            branchId: dto.branchId,
            name: dto.name.trim(),
            area: dto.area?.trim() ?? null,
            seats: dto.seats ?? 2,
          },
        });
        await this.log(tx, auth, 'table.created', t.id, { name: t.name });
        return this.presentTable(t);
      });
    } catch (e) {
      if (isUnique(e)) throw conflict('table_name_taken', 'Une table porte déjà ce nom.');
      throw e;
    }
  }

  async updateTable(auth: AuthContext, id: string, dto: UpdateTableDto) {
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const tenantId = auth.tenantId;
        // Même verrou que l'ouverture d'une commande : pas de commande sur une table désactivée.
        const table = await this.lockTable(tx, auth, id);
        if (dto.isActive === false) {
          const open = await tx.restaurantOrder.count({
            where: { tenantId, tableId: id, status: 'open' },
          });
          if (open > 0) throw conflict('table_occupied', 'Une commande est ouverte à cette table.');
        }
        const r = await tx.diningTable.updateMany({
          where: { tenantId, id, version: dto.version },
          data: {
            ...(dto.name !== undefined ? { name: dto.name.trim() } : {}),
            ...(dto.area !== undefined ? { area: dto.area.trim() } : {}),
            ...(dto.seats !== undefined ? { seats: dto.seats } : {}),
            ...(dto.isActive !== undefined ? { isActive: dto.isActive } : {}),
            version: { increment: 1 },
          },
        });
        if (r.count !== 1) throw versionConflict();
        const after = await tx.diningTable.findFirstOrThrow({ where: { tenantId, id: table.id } });
        await this.log(tx, auth, 'table.updated', id, {
          name: after.name,
          isActive: after.isActive,
        });
        return this.presentTable(after);
      });
    } catch (e) {
      if (isUnique(e)) throw conflict('table_name_taken', 'Une table porte déjà ce nom.');
      throw e;
    }
  }

  // ───────────── Commandes ─────────────

  async open(auth: AuthContext, dto: OpenOrderDto) {
    assertBranch(auth, dto.branchId);
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const tenantId = auth.tenantId;
        const branch = await this.branch(tx, tenantId, dto.branchId);
        if (dto.tableId) {
          const table = await this.lockTable(tx, auth, dto.tableId);
          if (table.branchId !== dto.branchId) throw new NotFoundException('Table introuvable');
          if (!table.isActive) throw conflict('table_inactive', 'Table désactivée.');
        }
        const order = await tx.restaurantOrder.create({
          data: {
            tenantId,
            branchId: dto.branchId,
            tableId: dto.tableId ?? null,
            kind: dto.tableId ? 'dine_in' : 'takeaway',
            number: await nextDocumentNumber(tx, tenantId, branch, 'restaurant_order', 'C'),
            guests: dto.guests ?? 1,
            note: dto.note?.trim() ?? null,
            openedBy: auth.userId,
          },
        });
        return this.presentById(tx, auth, order.id);
      });
    } catch (e) {
      if (isUnique(e)) throw conflict('table_occupied', 'Une commande est déjà ouverte ici.');
      throw e;
    }
  }

  async list(auth: AuthContext, q: OrderListQuery) {
    assertBranch(auth, q.branchId);
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const where = {
        tenantId: auth.tenantId,
        branchId: q.branchId,
        ...(q.status ? { status: q.status } : {}),
      };
      const [rows, total] = await Promise.all([
        tx.restaurantOrder.findMany({
          where,
          include: { table: true, items: true },
          orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
          skip: (q.page - 1) * q.pageSize,
          take: q.pageSize,
        }),
        tx.restaurantOrder.count({ where }),
      ]);
      return {
        items: rows.map((o) => ({
          id: o.id,
          number: o.number,
          kind: o.kind,
          status: o.status,
          tableName: o.table?.name ?? null,
          guests: o.guests,
          items: o.items.filter((i) => i.status !== 'cancelled').length,
          createdAt: o.createdAt,
        })),
        page: q.page,
        pageSize: q.pageSize,
        total,
      };
    });
  }

  async get(auth: AuthContext, id: string) {
    return this.prisma.withTenant(auth.tenantId, (tx) => this.presentById(tx, auth, id));
  }

  async addItems(auth: AuthContext, id: string, dto: AddOrderItemsDto) {
    if (new Set(dto.items.map((i) => i.id)).size !== dto.items.length) {
      throw fail('duplicate_item', 'Une ligne figure deux fois dans la demande.');
    }
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const tenantId = auth.tenantId;
      const order = await this.lockOpen(tx, auth, id);
      for (const i of dto.items) {
        const known = order.items.find((x) => x.id === i.id);
        if (known) {
          if (known.variantId !== i.variantId || !known.quantity.equals(dec(i.quantity))) {
            throw fail('idempotency_conflict', 'Cette ligne a déjà été ajoutée différemment.');
          }
          continue; // renvoi après une coupure : déjà enregistrée
        }
        const v = await tx.productVariant.findFirst({
          where: { tenantId, id: i.variantId },
          include: { product: { include: { unit: true } } },
        });
        if (!v || !v.isActive || !v.product.isActive) {
          throw new NotFoundException('Article introuvable ou inactif');
        }
        const quantity = dec(i.quantity);
        if (quantity.lte(0)) throw fail('invalid_quantity', 'La quantité doit être > 0.');
        if (!v.product.unit.allowDecimal && !quantity.mod(1).isZero()) {
          throw fail(
            'quantity_must_be_integer',
            `« ${v.product.name} » n'accepte que des quantités entières.`,
          );
        }
        // Insertion sans erreur si l'identifiant existe ailleurs : la transaction reste utilisable.
        const r = await tx.restaurantOrderItem.createMany({
          data: [
            {
              id: i.id,
              tenantId,
              orderId: id,
              variantId: v.id,
              productName: [v.product.name, v.name].filter(Boolean).join(' — ').slice(0, 200),
              quantity,
              note: i.note?.trim() ?? null,
              createdBy: auth.userId,
            },
          ],
          skipDuplicates: true,
        });
        if (r.count !== 1) throw conflict('item_id_taken', 'Identifiant de ligne déjà utilisé.');
      }
      return this.presentById(tx, auth, id);
    });
  }

  /** Envoie en cuisine les lignes en attente : un bon par envoi. */
  async send(auth: AuthContext, id: string) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const order = await this.lockOpen(tx, auth, id);
      if (!(await this.sendPending(tx, auth, order))) {
        throw conflict('nothing_to_send', 'Rien de nouveau à envoyer en cuisine.');
      }
      return this.presentById(tx, auth, id);
    });
  }

  private async sendPending(tx: TenantTransaction, auth: AuthContext, order: OrderRow) {
    const pending = order.items.filter((i) => i.status === 'pending');
    if (pending.length === 0) return false;
    const tenantId = auth.tenantId;
    const branch = await this.branch(tx, tenantId, order.branchId);
    const ticket = await tx.kitchenTicket.create({
      data: {
        tenantId,
        branchId: order.branchId,
        orderId: order.id,
        number: await nextDocumentNumber(tx, tenantId, branch, 'kitchen_ticket', 'K'),
      },
    });
    await tx.restaurantOrderItem.updateMany({
      where: { tenantId, id: { in: pending.map((i) => i.id) } },
      data: { status: 'sent', ticketId: ticket.id },
    });
    return true;
  }

  /** Retire une ligne. Déjà en cuisine : motif conservé et droit d'annulation exigé. */
  async cancelItem(auth: AuthContext, id: string, itemId: string, reason: string) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const tenantId = auth.tenantId;
      const order = await this.lockOpen(tx, auth, id);
      const item = order.items.find((i) => i.id === itemId);
      if (!item) throw new NotFoundException('Ligne introuvable');
      if (item.status === 'cancelled') return this.presentById(tx, auth, id);
      if (item.paidQuantity.gt(0)) {
        throw conflict('item_paid', 'Ligne déjà réglée : passez par un retour de vente.');
      }
      if (item.status === 'sent') this.assertCanCancel(auth);
      await tx.restaurantOrderItem.updateMany({
        where: { tenantId, id: itemId },
        data: { status: 'cancelled', cancelReason: reason.trim() },
      });
      if (item.ticketId) await this.closeEmptyTicket(tx, tenantId, item.ticketId);
      await this.log(tx, auth, 'order.item_cancelled', id, {
        number: order.number,
        item: item.productName,
        quantity: qtyOut(item.quantity),
        sent: item.status === 'sent',
        reason: reason.trim(),
      });
      await this.closeIfSettled(tx, auth, id);
      return this.presentById(tx, auth, id);
    });
  }

  async cancel(auth: AuthContext, id: string, reason: string) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const tenantId = auth.tenantId;
      const order = await this.lockOpen(tx, auth, id);
      if (order.bills.length > 0) {
        throw conflict('order_partly_paid', 'Commande déjà réglée en partie.');
      }
      if (order.items.some((i) => i.status === 'sent')) this.assertCanCancel(auth);
      await tx.restaurantOrderItem.updateMany({
        where: { tenantId, orderId: id, status: { not: 'cancelled' } },
        data: { status: 'cancelled', cancelReason: reason.trim() },
      });
      await tx.kitchenTicket.updateMany({
        where: { tenantId, orderId: id, status: { not: 'served' } },
        data: { status: 'cancelled', version: { increment: 1 } },
      });
      await tx.restaurantOrder.updateMany({
        where: { tenantId, id },
        data: {
          status: 'cancelled',
          cancelReason: reason.trim(),
          closedAt: new Date(),
          version: { increment: 1 },
        },
      });
      await this.log(tx, auth, 'order.cancelled', id, {
        number: order.number,
        reason: reason.trim(),
      });
      return this.presentById(tx, auth, id);
    });
  }

  async move(auth: AuthContext, id: string, dto: MoveOrderDto) {
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const tenantId = auth.tenantId;
        const order = await this.lockOpen(tx, auth, id);
        const table = await this.lockTable(tx, auth, dto.tableId);
        if (table.branchId !== order.branchId) throw new NotFoundException('Table introuvable');
        if (!table.isActive) throw conflict('table_inactive', 'Table désactivée.');
        const r = await tx.restaurantOrder.updateMany({
          where: { tenantId, id, version: dto.version },
          data: { tableId: table.id, kind: 'dine_in', version: { increment: 1 } },
        });
        if (r.count !== 1) throw versionConflict();
        await this.log(tx, auth, 'order.moved', id, {
          number: order.number,
          from: order.table?.name ?? null,
          to: table.name,
        });
        return this.presentById(tx, auth, id);
      });
    } catch (e) {
      if (isUnique(e)) throw conflict('table_occupied', 'Une commande est déjà ouverte ici.');
      throw e;
    }
  }

  // ───────────── Addition ─────────────

  /**
   * Encaisse tout ou partie de la commande : la vente et les quantités réglées sont enregistrées
   * ensemble ou pas du tout. Rejouer la même clé renvoie la même addition.
   */
  async bill(auth: AuthContext, id: string, dto: BillOrderDto, key: string | undefined) {
    const run = () =>
      this.prisma.withTenant(auth.tenantId, async (tx) => {
        const tenantId = auth.tenantId;
        const order = await this.lock(tx, auth, id);
        const done = key
          ? await tx.sale.findFirst({ where: { tenantId, idempotencyKey: key } })
          : null;
        if (done) {
          if (!order.bills.some((b) => b.saleId === done.id)) {
            throw fail(
              'idempotency_conflict',
              'Cette Idempotency-Key a déjà servi pour une autre vente.',
            );
          }
          return {
            order: await this.presentById(tx, auth, id),
            sale: await this.sales.presentById(tx, tenantId, done.id),
            replayed: true,
          };
        }
        this.assertOpen(order);
        const lines = this.billable(order, dto.items);
        const sale: CreateSaleDto = {
          lines: lines.map((l) => ({
            variantId: l.item.variantId,
            quantity: l.quantity.toFixed(3),
          })) as SaleLineDto[],
          payments: dto.payments,
          customerId: dto.customerId,
          onCredit: dto.onCredit,
          note: `Commande ${order.number}${order.table ? ` · ${order.table.name}` : ''}`,
        };
        this.sales.assertCreatable(auth, sale, key);
        const created = await this.sales.createInTx(tx, auth, sale, key);
        if (created.branch.id !== order.branchId) {
          throw conflict(
            'wrong_branch',
            'Votre caisse est ouverte dans une autre succursale que cette commande.',
          );
        }
        for (const l of lines) {
          await tx.restaurantOrderItem.updateMany({
            where: { tenantId, id: l.item.id },
            data: { paidQuantity: { increment: l.quantity } },
          });
        }
        await tx.restaurantBill.create({ data: { tenantId, orderId: id, saleId: created.id } });
        await this.closeIfSettled(tx, auth, id);
        return { order: await this.presentById(tx, auth, id), sale: created, replayed: false };
      });
    try {
      return await run();
    } catch (e) {
      if (isUnique(e)) return run();
      throw e;
    }
  }

  private billable(order: OrderRow, wanted: BillOrderDto['items']) {
    const due = order.items
      .filter((i) => i.status !== 'cancelled')
      .map((item) => ({ item, quantity: item.quantity.minus(item.paidQuantity) }))
      .filter((l) => l.quantity.gt(0));
    if (due.length === 0) throw conflict('nothing_to_pay', 'Rien à régler sur cette commande.');
    if (!wanted) return due;
    if (new Set(wanted.map((w) => w.itemId)).size !== wanted.length) {
      throw fail('duplicate_item', 'Une ligne ne peut figurer qu’une fois par addition.');
    }
    return wanted.map((w) => {
      const line = due.find((l) => l.item.id === w.itemId);
      if (!line) throw conflict('item_not_payable', 'Ligne absente, annulée ou déjà réglée.');
      const quantity = dec(w.quantity);
      if (quantity.lte(0)) throw fail('invalid_quantity', 'La quantité doit être > 0.');
      if (quantity.gt(line.quantity)) {
        throw conflict(
          'exceeds_remaining',
          `« ${line.item.productName} » : il reste ${qtyOut(line.quantity)} à régler.`,
        );
      }
      return { item: line.item, quantity };
    });
  }

  /** Tout est réglé : la commande se ferme. Ce qui n'était pas encore envoyé part en cuisine. */
  private async closeIfSettled(tx: TenantTransaction, auth: AuthContext, id: string) {
    const order = await this.load(tx, auth, id);
    const live = order.items.filter((i) => i.status !== 'cancelled');
    if (order.bills.length === 0 || live.some((i) => i.paidQuantity.lt(i.quantity))) return;
    await this.sendPending(tx, auth, order);
    await tx.restaurantOrder.updateMany({
      where: { tenantId: auth.tenantId, id },
      data: { status: 'closed', closedAt: new Date(), version: { increment: 1 } },
    });
  }

  // ───────────── Cuisine ─────────────

  /** Bons à préparer, du plus ancien au plus récent (servis et annulés exclus). */
  async tickets(auth: AuthContext, branchId: string) {
    assertBranch(auth, branchId);
    const rows = await this.prisma.withTenant(auth.tenantId, (tx) =>
      tx.kitchenTicket.findMany({
        where: {
          tenantId: auth.tenantId,
          branchId,
          status: { in: ['queued', 'preparing', 'ready'] },
        },
        include: { items: true, order: { include: { table: true } } },
        orderBy: [{ createdAt: 'asc' }, { number: 'asc' }],
        take: 200,
      }),
    );
    return rows.map((t) => ({
      id: t.id,
      number: t.number,
      status: t.status,
      version: t.version,
      createdAt: t.createdAt,
      orderNumber: t.order.number,
      orderNote: t.order.note,
      tableName: t.order.table?.name ?? null,
      items: t.items.map((i) => ({
        id: i.id,
        name: i.productName,
        quantity: qtyOut(i.quantity),
        note: i.note,
        cancelled: i.status === 'cancelled',
      })),
    }));
  }

  /** Avance un bon : en attente → en préparation → prêt → servi (jamais en arrière). */
  async setTicketStatus(auth: AuthContext, id: string, dto: TicketStatusDto) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const tenantId = auth.tenantId;
      const t = await tx.kitchenTicket.findFirst({ where: { tenantId, id } });
      if (!t) throw new NotFoundException('Bon introuvable');
      assertBranch(auth, t.branchId);
      if (t.status === dto.status) return { id, status: t.status, version: t.version };
      if (
        TICKET_FLOW.indexOf(dto.status) <= TICKET_FLOW.indexOf(t.status) ||
        t.status === 'cancelled'
      ) {
        throw conflict('invalid_transition', 'Ce bon a déjà dépassé cette étape.');
      }
      const r = await tx.kitchenTicket.updateMany({
        where: { tenantId, id, version: dto.version },
        data: { status: dto.status, version: { increment: 1 } },
      });
      if (r.count !== 1) throw versionConflict();
      return { id, status: dto.status, version: dto.version + 1 };
    });
  }

  private async closeEmptyTicket(tx: TenantTransaction, tenantId: string, ticketId: string) {
    const left = await tx.restaurantOrderItem.count({
      where: { tenantId, ticketId, status: { not: 'cancelled' } },
    });
    if (left > 0) return;
    await tx.kitchenTicket.updateMany({
      where: { tenantId, id: ticketId, status: { not: 'served' } },
      data: { status: 'cancelled', version: { increment: 1 } },
    });
  }

  // ───────────── Outils ─────────────

  private assertCanCancel(auth: AuthContext) {
    assertPermission(
      auth,
      'sales.cancel',
      "Déjà en cuisine : l'annulation exige l'autorisation d'un responsable.",
    );
  }

  private async branch(tx: TenantTransaction, tenantId: string, id: string) {
    const b = await tx.branch.findFirst({ where: { tenantId, id } });
    if (!b) throw new NotFoundException('Succursale introuvable');
    if (!b.isActive) throw conflict('branch_inactive', 'Succursale désactivée.');
    return b;
  }

  private async lockTable(tx: TenantTransaction, auth: AuthContext, id: string) {
    await tx.$queryRaw`SELECT id FROM dining_tables
      WHERE id = ${id}::uuid AND tenant_id = ${auth.tenantId}::uuid FOR UPDATE`;
    const t = await tx.diningTable.findFirst({ where: { tenantId: auth.tenantId, id } });
    if (!t) throw new NotFoundException('Table introuvable');
    assertBranch(auth, t.branchId);
    return t;
  }

  private async load(tx: TenantTransaction, auth: AuthContext, id: string): Promise<OrderRow> {
    const o = await tx.restaurantOrder.findFirst({
      where: { tenantId: auth.tenantId, id },
      include: orderInclude,
    });
    if (!o) throw new NotFoundException('Commande introuvable');
    assertBranch(auth, o.branchId);
    return o;
  }

  /** Verrou de la commande : ajouts, envois, annulations et paiements s'exécutent un par un. */
  private async lock(tx: TenantTransaction, auth: AuthContext, id: string) {
    await tx.$queryRaw`SELECT id FROM restaurant_orders
      WHERE id = ${id}::uuid AND tenant_id = ${auth.tenantId}::uuid FOR UPDATE`;
    return this.load(tx, auth, id);
  }

  private assertOpen(order: OrderRow) {
    if (order.status !== 'open') throw conflict('order_not_open', 'Cette commande est terminée.');
  }

  private async lockOpen(tx: TenantTransaction, auth: AuthContext, id: string) {
    const order = await this.lock(tx, auth, id);
    this.assertOpen(order);
    return order;
  }

  private async presentById(tx: TenantTransaction, auth: AuthContext, id: string) {
    const o = await this.load(tx, auth, id);
    const due = o.items
      .filter((i) => i.status !== 'cancelled' && i.paidQuantity.lt(i.quantity))
      .map((i) => ({
        variantId: i.variantId,
        quantity: i.quantity.minus(i.paidQuantity).toFixed(3),
      }));
    let totalDue: string | null = '0.00';
    if (o.status !== 'open') totalDue = '0.00';
    else if (due.length > 0) {
      try {
        // Mêmes règles que la vente : l'aperçu est exactement ce qui sera encaissé.
        const priced = await this.sales.priceLines(tx, auth.tenantId, { lines: due });
        totalDue = priced.total.toFixed(2);
      } catch (e) {
        if (!(e instanceof HttpException)) throw e;
        totalDue = null; // article désactivé depuis la commande : à annuler avant l'addition
      }
    }
    const prices = new Map(
      (
        await tx.productVariant.findMany({
          where: { tenantId: auth.tenantId, id: { in: o.items.map((i) => i.variantId) } },
        })
      ).map((v) => [v.id, v.promoPrice ?? v.salePrice]),
    );
    return {
      id: o.id,
      number: o.number,
      branchId: o.branchId,
      kind: o.kind,
      status: o.status,
      table: o.table ? { id: o.table.id, name: o.table.name } : null,
      guests: o.guests,
      note: o.note,
      cancelReason: o.cancelReason,
      createdAt: o.createdAt,
      closedAt: o.closedAt,
      version: o.version,
      totalDue,
      items: o.items.map((i) => ({
        id: i.id,
        variantId: i.variantId,
        name: i.productName,
        quantity: qtyOut(i.quantity),
        paidQuantity: qtyOut(i.paidQuantity),
        unitPrice: moneyOut(prices.get(i.variantId) ?? null),
        note: i.note,
        status: i.status,
        cancelReason: i.cancelReason,
      })),
      tickets: o.tickets.map((t) => ({ id: t.id, number: t.number, status: t.status })),
      bills: o.bills.map((b) => ({
        saleId: b.saleId,
        number: b.sale.number,
        total: b.sale.total.toFixed(2),
        status: b.sale.status,
      })),
    };
  }

  private log(
    tx: TenantTransaction,
    auth: AuthContext,
    action: string,
    entityId: string,
    after: Record<string, unknown>,
  ) {
    return this.audit.record(tx, {
      tenantId: auth.tenantId,
      actorUserId: auth.userId,
      deviceId: auth.deviceId,
      action,
      entityType: 'restaurant',
      entityId,
      after: after as never,
      requestId: auth.requestId,
    });
  }
}
