import {
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { AuditService } from '../audit/audit.service';
import type { AuthContext } from '../auth/auth.types';
import { dec } from '../common/decimal';
import { pageArgs } from '../common/pagination';
import { PrismaService, TenantTransaction } from '../prisma/prisma.service';
import {
  CashMovementDto,
  CloseSessionDto,
  CreatePaymentMethodDto,
  OpenSessionDto,
  SessionListQuery,
  UpdatePaymentMethodDto,
} from './dto/sales.dto';
import { money, parseAmount } from './money';

type Session = Prisma.CashSessionGetPayload<object>;

const presentSession = (s: Session) => ({
  id: s.id,
  branchId: s.branchId,
  cashierUserId: s.cashierUserId,
  status: s.status,
  openingFloat: money(s.openingFloat),
  openedAt: s.openedAt,
  closedAt: s.closedAt,
  countedCash: s.countedCash ? money(s.countedCash) : null,
  expectedCash: s.expectedCash ? money(s.expectedCash) : null,
  difference: s.difference ? money(s.difference) : null,
  note: s.note,
});

@Injectable()
export class CashService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
  ) {}

  private assertBranch(auth: AuthContext, branchId: string): void {
    if (auth.branchId && auth.branchId !== branchId) {
      throw new ForbiddenException({
        code: 'branch_forbidden',
        message: "Vous n'avez pas accès à cette succursale.",
      });
    }
  }

  /** Le caissier de la session ou un responsable (droit d'annulation) peut la manipuler. */
  private assertCanManage(auth: AuthContext, s: Session): void {
    if (s.cashierUserId !== auth.userId && !auth.permissions.has('sales.cancel')) {
      throw new ForbiddenException({
        code: 'permission_denied',
        message: 'Cette caisse est affectée à un autre caissier.',
      });
    }
  }

  // ───────────── Moyens de paiement ─────────────

  listMethods(auth: AuthContext) {
    return this.prisma.withTenant(auth.tenantId, (tx) =>
      tx.paymentMethod.findMany({
        where: { tenantId: auth.tenantId },
        orderBy: { name: 'asc' },
      }),
    );
  }

  async createMethod(auth: AuthContext, dto: CreatePaymentMethodDto) {
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const m = await tx.paymentMethod.create({
          data: { tenantId: auth.tenantId, code: dto.code, name: dto.name.trim(), kind: dto.kind },
        });
        await this.audit.record(tx, {
          tenantId: auth.tenantId,
          actorUserId: auth.userId,
          deviceId: auth.deviceId,
          action: 'payment_method.created',
          entityType: 'payment_method',
          entityId: m.id,
          after: { code: m.code, kind: m.kind },
        });
        return m;
      });
    } catch (e) {
      if (e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002') {
        throw new ConflictException({
          code: 'payment_method_code_taken',
          message: 'Ce code de moyen de paiement existe déjà.',
        });
      }
      throw e;
    }
  }

  async updateMethod(auth: AuthContext, id: string, dto: UpdatePaymentMethodDto) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const res = await tx.paymentMethod.updateMany({
        where: { id, tenantId: auth.tenantId, version: dto.version },
        data: {
          ...(dto.name !== undefined ? { name: dto.name.trim() } : {}),
          ...(dto.isActive !== undefined ? { isActive: dto.isActive } : {}),
          version: { increment: 1 },
        },
      });
      if (res.count === 0) {
        const exists = await tx.paymentMethod.findFirst({ where: { id, tenantId: auth.tenantId } });
        if (!exists) throw new NotFoundException('Moyen de paiement introuvable');
        throw new ConflictException({
          code: 'version_conflict',
          message: 'Modifié entre-temps : rechargez puis réessayez.',
        });
      }
      return tx.paymentMethod.findFirstOrThrow({ where: { id, tenantId: auth.tenantId } });
    });
  }

  // ───────────── Sessions de caisse ─────────────

  async open(auth: AuthContext, dto: OpenSessionDto) {
    this.assertBranch(auth, dto.branchId);
    const float = parseAmount(dto.openingFloat, 'Fond initial', true);
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const branch = await tx.branch.findFirst({
          where: { id: dto.branchId, tenantId: auth.tenantId },
        });
        if (!branch) throw new NotFoundException('Succursale introuvable');
        if (!branch.isActive) {
          throw new ConflictException({
            code: 'branch_inactive',
            message: 'Succursale désactivée.',
          });
        }
        const session = await tx.cashSession.create({
          data: {
            tenantId: auth.tenantId,
            branchId: dto.branchId,
            cashierUserId: auth.userId,
            openingFloat: float,
          },
        });
        await this.audit.record(tx, {
          tenantId: auth.tenantId,
          actorUserId: auth.userId,
          deviceId: auth.deviceId,
          branchId: dto.branchId,
          action: 'cash_session.opened',
          entityType: 'cash_session',
          entityId: session.id,
          after: { openingFloat: money(float) },
        });
        return presentSession(session);
      });
    } catch (e) {
      if (e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002') {
        throw new ConflictException({
          code: 'session_already_open',
          message: 'Vous avez déjà une caisse ouverte dans cette succursale.',
        });
      }
      throw e;
    }
  }

  /** Session ouverte du caissier connecté (optionnellement dans une succursale donnée). */
  async current(auth: AuthContext, branchId?: string) {
    const session = await this.prisma.withTenant(auth.tenantId, (tx) =>
      this.findOpenFor(tx, auth, branchId),
    );
    return { session: session ? presentSession(session) : null };
  }

  async findOpenFor(tx: TenantTransaction, auth: AuthContext, branchId?: string) {
    return tx.cashSession.findFirst({
      where: {
        tenantId: auth.tenantId,
        cashierUserId: auth.userId,
        status: 'open',
        ...((branchId ?? auth.branchId) ? { branchId: branchId ?? auth.branchId! } : {}),
      },
      orderBy: { openedAt: 'desc' },
    });
  }

  async list(auth: AuthContext, q: SessionListQuery) {
    if (q.branchId) this.assertBranch(auth, q.branchId);
    const ownOnly = !auth.permissions.has('reports.view') && !auth.permissions.has('sales.cancel');
    const where: Prisma.CashSessionWhereInput = {
      tenantId: auth.tenantId,
      ...((q.branchId ?? auth.branchId) ? { branchId: q.branchId ?? auth.branchId! } : {}),
      ...(q.status ? { status: q.status as 'open' | 'closed' } : {}),
      ...(ownOnly ? { cashierUserId: auth.userId } : {}),
    };
    const [rows, total] = await this.prisma.withTenant(auth.tenantId, (tx) =>
      Promise.all([
        tx.cashSession.findMany({ where, orderBy: { openedAt: 'desc' }, ...pageArgs(q) }),
        tx.cashSession.count({ where }),
      ]),
    );
    return { items: rows.map(presentSession), page: q.page, pageSize: q.pageSize, total };
  }

  /** Rapport de caisse : espèces attendues, ventes, encaissements par moyen. */
  async report(auth: AuthContext, id: string) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const s = await this.load(tx, auth, id);
      return this.buildReport(tx, auth, s);
    });
  }

  private async load(tx: TenantTransaction, auth: AuthContext, id: string): Promise<Session> {
    const s = await tx.cashSession.findFirst({ where: { id, tenantId: auth.tenantId } });
    if (!s) throw new NotFoundException('Session de caisse introuvable');
    this.assertBranch(auth, s.branchId);
    const ownOnly = !auth.permissions.has('reports.view') && !auth.permissions.has('sales.cancel');
    if (ownOnly && s.cashierUserId !== auth.userId) {
      throw new NotFoundException('Session de caisse introuvable');
    }
    return s;
  }

  private async buildReport(tx: TenantTransaction, auth: AuthContext, s: Session) {
    const movements = await tx.cashMovement.groupBy({
      by: ['type'],
      where: { tenantId: auth.tenantId, sessionId: s.id },
      _sum: { amount: true },
    });
    const sumOf = (t: string) => dec(movements.find((m) => m.type === t)?._sum.amount ?? 0);
    const net = movements.reduce((acc, m) => acc.plus(m._sum.amount ?? 0), dec(0));
    const expected = s.openingFloat.plus(net);
    const sales = await tx.sale.aggregate({
      where: { tenantId: auth.tenantId, sessionId: s.id, status: 'completed' },
      _count: true,
      _sum: { total: true, changeGiven: true },
    });
    const voided = await tx.sale.count({
      where: { tenantId: auth.tenantId, sessionId: s.id, status: 'voided' },
    });
    const payments = await tx.salePayment.groupBy({
      by: ['methodCode'],
      where: { tenantId: auth.tenantId, sale: { sessionId: s.id, status: 'completed' } },
      _sum: { amount: true },
    });
    return {
      session: presentSession(s),
      salesCount: sales._count,
      voidedCount: voided,
      salesTotal: money(dec(sales._sum.total ?? 0)),
      changeGiven: money(dec(sales._sum.changeGiven ?? 0)),
      paymentsByMethod: payments.map((p) => ({
        method: p.methodCode,
        tendered: money(dec(p._sum.amount ?? 0)),
      })),
      cash: {
        openingFloat: money(s.openingFloat),
        salesIn: money(sumOf('sale')),
        refundsOut: money(sumOf('refund')),
        deposits: money(sumOf('deposit')),
        withdrawals: money(sumOf('withdrawal')),
        expenses: money(sumOf('expense')),
        expected: money(expected),
      },
    };
  }

  async addMovement(auth: AuthContext, id: string, dto: CashMovementDto) {
    const amount = parseAmount(dto.amount, 'Montant');
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const s = await this.load(tx, auth, id);
      this.assertCanManage(auth, s);
      if (s.status !== 'open') {
        throw new ConflictException({
          code: 'session_closed',
          message: 'Cette caisse est clôturée.',
        });
      }
      const signed = dto.type === 'deposit' ? amount : amount.neg();
      if (signed.lt(0)) {
        const report = await this.buildReport(tx, auth, s);
        if (dec(report.cash.expected).lt(amount)) {
          throw new ConflictException({
            code: 'insufficient_cash',
            message: 'Les espèces attendues en caisse sont insuffisantes pour cette sortie.',
          });
        }
      }
      const m = await tx.cashMovement.create({
        data: {
          tenantId: auth.tenantId,
          sessionId: s.id,
          type: dto.type,
          amount: signed,
          reason: dto.reason.trim(),
          actorUserId: auth.userId,
        },
      });
      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        branchId: s.branchId,
        action: `cash.${dto.type}`,
        entityType: 'cash_session',
        entityId: s.id,
        after: { amount: money(signed), reason: dto.reason.trim() },
      });
      return {
        id: m.id,
        type: m.type,
        amount: money(m.amount),
        reason: m.reason,
        createdAt: m.createdAt,
      };
    });
  }

  async close(auth: AuthContext, id: string, dto: CloseSessionDto) {
    const counted = parseAmount(dto.countedCash, 'Espèces comptées', true);
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const s = await this.load(tx, auth, id);
      this.assertCanManage(auth, s);
      if (s.status !== 'open') {
        throw new ConflictException({
          code: 'session_closed',
          message: 'Cette caisse est déjà clôturée.',
        });
      }
      const before = await this.buildReport(tx, auth, s);
      const expected = dec(before.cash.expected);
      const closed = await tx.cashSession.update({
        where: { tenantId_id: { tenantId: auth.tenantId, id: s.id } },
        data: {
          status: 'closed',
          closedAt: new Date(),
          closedBy: auth.userId,
          countedCash: counted,
          expectedCash: expected,
          difference: counted.minus(expected),
          note: dto.note?.trim() ?? null,
        },
      });
      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        branchId: s.branchId,
        action: 'cash_session.closed',
        entityType: 'cash_session',
        entityId: s.id,
        after: {
          expected: money(expected),
          counted: money(counted),
          difference: money(counted.minus(expected)),
        },
      });
      return this.buildReport(tx, auth, closed);
    });
  }
}
