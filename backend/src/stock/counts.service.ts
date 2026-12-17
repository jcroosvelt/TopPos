import { ConflictException, Injectable, NotFoundException } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { AuditService } from '../audit/audit.service';
import type { AuthContext } from '../auth/auth.types';
import { dec, qtyOut } from '../common/decimal';
import { pageArgs } from '../common/pagination';
import { PrismaService, TenantTransaction } from '../prisma/prisma.service';
import { CountListQuery, OpenCountDto, SetCountItemsDto } from './dto/stock.dto';
import { StockService } from './stock.service';

const include = { items: true } satisfies Prisma.StockCountInclude;
type CountRow = Prisma.StockCountGetPayload<{ include: typeof include }>;

const present = (c: CountRow) => ({
  id: c.id,
  branchId: c.branchId,
  status: c.status,
  note: c.note,
  openedAt: c.openedAt,
  closedAt: c.closedAt,
  items: c.items.map((i) => ({
    variantId: i.variantId,
    countedQty: qtyOut(i.countedQty),
    expectedQty: i.expectedQty ? qtyOut(i.expectedQty) : null,
    difference: i.difference ? qtyOut(i.difference) : null,
  })),
});

/** Inventaire physique : saisie des quantités comptées, puis clôture qui ne corrige QUE les écarts. */
@Injectable()
export class CountsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
    private readonly stock: StockService,
  ) {}

  async open(auth: AuthContext, dto: OpenCountDto) {
    this.stock.assertBranchAccess(auth, dto.branchId);
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const branch = await tx.branch.findFirst({
          where: { id: dto.branchId, tenantId: auth.tenantId },
        });
        if (!branch) throw new NotFoundException('Succursale introuvable');
        const count = await tx.stockCount.create({
          data: {
            tenantId: auth.tenantId,
            branchId: dto.branchId,
            note: dto.note,
            openedBy: auth.userId,
          },
          include,
        });
        await this.audit.record(tx, {
          tenantId: auth.tenantId,
          actorUserId: auth.userId,
          deviceId: auth.deviceId,
          branchId: dto.branchId,
          action: 'stock_count.opened',
          entityType: 'stock_count',
          entityId: count.id,
          requestId: auth.requestId,
        });
        return present(count);
      });
    } catch (e) {
      if (e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002') {
        throw new ConflictException({
          code: 'count_already_open',
          message: 'Un inventaire est déjà ouvert pour cette succursale.',
        });
      }
      throw e;
    }
  }

  async list(auth: AuthContext, query: CountListQuery) {
    if (query.branchId) this.stock.assertBranchAccess(auth, query.branchId);
    const branchId = query.branchId ?? auth.branchId ?? undefined;
    const where: Prisma.StockCountWhereInput = {
      tenantId: auth.tenantId,
      ...(branchId ? { branchId } : {}),
      ...(query.status ? { status: query.status as 'open' | 'closed' | 'cancelled' } : {}),
    };
    const [rows, total] = await this.prisma.withTenant(auth.tenantId, (tx) =>
      Promise.all([
        tx.stockCount.findMany({
          where,
          include,
          orderBy: { openedAt: 'desc' },
          ...pageArgs(query),
        }),
        tx.stockCount.count({ where }),
      ]),
    );
    return { items: rows.map(present), page: query.page, pageSize: query.pageSize, total };
  }

  async get(auth: AuthContext, id: string) {
    const count = await this.prisma.withTenant(auth.tenantId, (tx) => this.find(tx, auth, id));
    return present(count);
  }

  async setItems(auth: AuthContext, id: string, dto: SetCountItemsDto) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const count = await this.find(tx, auth, id);
      this.assertOpen(count);
      for (const item of dto.items) {
        const variant = await tx.productVariant.findFirst({
          where: { id: item.variantId, tenantId: auth.tenantId },
          include: { product: { include: { unit: true } } },
        });
        if (!variant) throw new NotFoundException('Article introuvable');
        const qty = dec(item.countedQty);
        if (!variant.product.unit.allowDecimal && !qty.mod(1).isZero()) {
          throw new ConflictException({
            code: 'quantity_must_be_integer',
            message: `Quantité décimale refusée pour l'unité « ${variant.product.unit.code} ».`,
          });
        }
        await tx.stockCountItem.upsert({
          where: {
            tenantId_countId_variantId: {
              tenantId: auth.tenantId,
              countId: id,
              variantId: item.variantId,
            },
          },
          create: {
            tenantId: auth.tenantId,
            countId: id,
            variantId: item.variantId,
            countedQty: qty,
          },
          update: { countedQty: qty },
        });
      }
      return present(await this.find(tx, auth, id));
    });
  }

  /**
   * Clôture : pour chaque article compté, le stock théorique est relevé AU MOMENT de la clôture ;
   * l'écart (compté − théorique) devient un mouvement `count_correction`. Les articles non comptés
   * ne sont pas touchés (inventaire partiel).
   */
  async close(auth: AuthContext, id: string) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const count = await this.find(tx, auth, id);
      this.assertOpen(count);
      let corrected = 0;
      for (const item of count.items) {
        const row = await tx.$queryRaw<Array<{ quantity: Prisma.Decimal }>>`
          SELECT quantity FROM inventories
          WHERE tenant_id = ${auth.tenantId}::uuid AND branch_id = ${count.branchId}::uuid
            AND variant_id = ${item.variantId}::uuid FOR UPDATE`;
        const expected = row.length ? dec(row[0].quantity) : dec(0);
        const difference = item.countedQty.minus(expected);
        await tx.stockCountItem.update({
          where: { id: item.id },
          data: { expectedQty: expected, difference },
        });
        if (!difference.isZero()) {
          await this.stock.applyMovement(tx, auth, {
            branchId: count.branchId,
            variantId: item.variantId,
            type: 'count_correction',
            delta: difference,
            reason: `Inventaire ${id}`,
            stockCountId: id,
          });
          corrected += 1;
        }
      }
      await tx.stockCount.update({
        where: { id },
        data: { status: 'closed', closedAt: new Date(), closedBy: auth.userId },
      });
      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        branchId: count.branchId,
        action: 'stock_count.closed',
        entityType: 'stock_count',
        entityId: id,
        after: { items: count.items.length, corrected },
        requestId: auth.requestId,
      });
      return present(await this.find(tx, auth, id));
    });
  }

  async cancel(auth: AuthContext, id: string) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const count = await this.find(tx, auth, id);
      this.assertOpen(count);
      await tx.stockCount.update({ where: { id }, data: { status: 'cancelled' } });
      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        branchId: count.branchId,
        action: 'stock_count.cancelled',
        entityType: 'stock_count',
        entityId: id,
        requestId: auth.requestId,
      });
      return present(await this.find(tx, auth, id));
    });
  }

  private async find(tx: TenantTransaction, auth: AuthContext, id: string) {
    const count = await tx.stockCount.findFirst({
      where: { id, tenantId: auth.tenantId },
      include,
    });
    if (!count) throw new NotFoundException('Inventaire introuvable');
    this.stock.assertBranchAccess(auth, count.branchId);
    return count;
  }

  private assertOpen(count: CountRow): void {
    if (count.status !== 'open') {
      throw new ConflictException({
        code: 'count_not_open',
        message: "Cet inventaire n'est plus ouvert.",
      });
    }
  }
}
