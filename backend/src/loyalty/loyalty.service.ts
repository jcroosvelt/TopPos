import {
  ConflictException,
  Injectable,
  NotFoundException,
  UnprocessableEntityException,
} from '@nestjs/common';
import { AuditService } from '../audit/audit.service';
import { LicenseService } from '../licensing/license.service';
import type { AuthContext } from '../auth/auth.types';
import { dec } from '../common/decimal';
import { pageArgs } from '../common/pagination';
import { PrismaService, TenantTransaction } from '../prisma/prisma.service';
import { money, parseAmount } from '../sales/money';
import { AdjustPointsDto, LoyaltyHistoryQuery, UpdateProgramDto } from './dto/loyalty.dto';

const fail = (code: string, message: string) => new UnprocessableEntityException({ code, message });

/** Code du moyen de paiement « Points fidélité » (créé à l'activation du programme). */
export const LOYALTY_METHOD_CODE = 'loyalty';

@Injectable()
export class LoyaltyService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
    private readonly licenses: LicenseService,
  ) {}

  // ───────────── Programme ─────────────

  private presentProgram(
    p: { enabled: boolean; spendPerPoint: unknown; pointValue: unknown; version: number } | null,
  ) {
    return p
      ? {
          enabled: p.enabled,
          spendPerPoint: money(dec(p.spendPerPoint as string)),
          pointValue: money(dec(p.pointValue as string)),
          version: p.version,
        }
      : { enabled: false, spendPerPoint: null, pointValue: null, version: 0 };
  }

  getProgram(auth: AuthContext) {
    return this.prisma.withTenant(auth.tenantId, async (tx) =>
      this.presentProgram(
        await tx.loyaltyProgram.findFirst({ where: { tenantId: auth.tenantId } }),
      ),
    );
  }

  updateProgram(auth: AuthContext, dto: UpdateProgramDto) {
    const spend = parseAmount(dto.spendPerPoint, 'Dépense par point');
    const value = parseAmount(dto.pointValue, 'Valeur du point');
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const tenantId = auth.tenantId;
      const prior = await tx.loyaltyProgram.findFirst({ where: { tenantId } });
      const row = prior
        ? await tx.loyaltyProgram.update({
            where: { id: prior.id },
            data: {
              enabled: dto.enabled,
              spendPerPoint: spend,
              pointValue: value,
              version: { increment: 1 },
              updatedAt: new Date(),
            },
          })
        : await tx.loyaltyProgram.create({
            data: { tenantId, enabled: dto.enabled, spendPerPoint: spend, pointValue: value },
          });
      // Le moyen de paiement « points » n'existe que tant que le programme est actif.
      const method = await tx.paymentMethod.findFirst({
        where: { tenantId, code: LOYALTY_METHOD_CODE },
      });
      if (method) {
        if (method.isActive !== dto.enabled) {
          await tx.paymentMethod.update({
            where: { id: method.id },
            data: { isActive: dto.enabled, version: { increment: 1 } },
          });
        }
      } else if (dto.enabled) {
        await tx.paymentMethod.create({
          data: { tenantId, code: LOYALTY_METHOD_CODE, name: 'Points fidélité', kind: 'other' },
        });
      }
      await this.audit.record(tx, {
        tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        branchId: auth.branchId ?? null,
        action: 'loyalty.program_updated',
        entityType: 'loyalty_program',
        entityId: row.id,
        ...(prior ? { before: this.presentProgram(prior) } : {}),
        after: this.presentProgram(row),
      });
      return this.presentProgram(row);
    });
  }

  // ───────────── Solde et historique ─────────────

  async balanceIn(tx: TenantTransaction, tenantId: string, customerId: string): Promise<number> {
    const r = await tx.loyaltyEntry.aggregate({
      where: { tenantId, customerId },
      _sum: { points: true },
    });
    return r._sum.points ?? 0;
  }

  customer(auth: AuthContext, customerId: string, q: LoyaltyHistoryQuery) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const tenantId = auth.tenantId;
      const c = await tx.customer.findFirst({ where: { id: customerId, tenantId } });
      if (!c) throw new NotFoundException('Client introuvable');
      const program = await tx.loyaltyProgram.findFirst({ where: { tenantId } });
      const where = { tenantId, customerId };
      const [rows, total, balance] = await Promise.all([
        tx.loyaltyEntry.findMany({
          where,
          orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
          ...pageArgs(q),
        }),
        tx.loyaltyEntry.count({ where }),
        this.balanceIn(tx, tenantId, customerId),
      ]);
      return {
        customer: { id: c.id, name: c.name },
        balance,
        /** Valeur en monnaie des points disponibles (si le programme est actif). */
        balanceValue:
          program?.enabled && balance > 0 ? money(dec(program.pointValue).mul(balance)) : null,
        items: rows.map((e) => ({
          id: e.id,
          type: e.type,
          points: e.points,
          saleId: e.saleId,
          note: e.note,
          createdAt: e.createdAt,
        })),
        page: q.page,
        pageSize: q.pageSize,
        total,
      };
    });
  }

  adjust(auth: AuthContext, customerId: string, dto: AdjustPointsDto) {
    if (dto.points === 0) throw fail('invalid_points', 'Le nombre de points ne peut pas être nul.');
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const tenantId = auth.tenantId;
      const locked = await tx.$queryRaw<Array<{ id: string }>>`
        SELECT id FROM customers WHERE id = ${customerId}::uuid AND tenant_id = ${tenantId}::uuid FOR UPDATE`;
      if (locked.length === 0) throw new NotFoundException('Client introuvable');
      const balance = await this.balanceIn(tx, tenantId, customerId);
      if (balance + dto.points < 0) {
        throw new ConflictException({
          code: 'insufficient_points',
          message: `Solde de points insuffisant (${balance}).`,
        });
      }
      const e = await tx.loyaltyEntry.create({
        data: {
          tenantId,
          customerId,
          type: 'adjustment',
          points: dto.points,
          note: dto.note.trim(),
          actorUserId: auth.userId,
        },
      });
      await this.audit.record(tx, {
        tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        branchId: auth.branchId ?? null,
        action: 'loyalty.adjusted',
        entityType: 'customer',
        entityId: customerId,
        after: { points: dto.points, note: dto.note.trim() },
      });
      return { id: e.id, balance: balance + dto.points };
    });
  }

  // ───────────── Crochets appelés par les ventes (dans leur transaction) ─────────────

  /**
   * Vente créée : utilisation de points (moyen « loyalty ») puis gain sur le reste payé autrement.
   * Le client est déjà verrouillé (FOR UPDATE) par la vente quand `customerId` est fourni.
   */
  async onSaleCreated(
    tx: TenantTransaction,
    auth: AuthContext,
    s: {
      saleId: string;
      number: string;
      customerId: string | null;
      total: ReturnType<typeof dec>;
      loyaltyPaid: ReturnType<typeof dec>;
    },
  ): Promise<{ earned: number; redeemed: number }> {
    const tenantId = auth.tenantId;
    // Module hors contrat : le programme est traité comme inexistant (aucun gain, aucun paiement en points).
    const program = (await this.licenses.moduleEnabled(tx, tenantId, 'loyalty'))
      ? await tx.loyaltyProgram.findFirst({ where: { tenantId } })
      : null;
    let redeemed = 0;
    if (s.loyaltyPaid.gt(0)) {
      if (!program?.enabled) {
        throw fail('loyalty_disabled', "Le programme de fidélité n'est pas actif.");
      }
      if (!s.customerId) {
        throw fail('customer_required', 'Un client est obligatoire pour payer avec des points.');
      }
      const pts = s.loyaltyPaid.div(program.pointValue);
      if (!pts.isInteger()) {
        throw fail(
          'loyalty_amount_invalid',
          `Le montant payé en points doit être un multiple de ${money(dec(program.pointValue))}.`,
        );
      }
      redeemed = pts.toNumber();
      const balance = await this.balanceIn(tx, tenantId, s.customerId);
      if (balance < redeemed) {
        throw new ConflictException({
          code: 'insufficient_points',
          message: `Solde de points insuffisant (${balance} < ${redeemed}).`,
        });
      }
      await tx.loyaltyEntry.create({
        data: {
          tenantId,
          customerId: s.customerId,
          type: 'redeem',
          points: -redeemed,
          saleId: s.saleId,
          note: s.number,
          actorUserId: auth.userId,
        },
      });
    }
    let earned = 0;
    if (program?.enabled && s.customerId) {
      earned = s.total.minus(s.loyaltyPaid).div(program.spendPerPoint).floor().toNumber();
      if (earned > 0) {
        await tx.loyaltyEntry.create({
          data: {
            tenantId,
            customerId: s.customerId,
            type: 'earn',
            points: earned,
            saleId: s.saleId,
            note: s.number,
            actorUserId: auth.userId,
          },
        });
      }
    }
    return { earned, redeemed };
  }

  /** Annulation d'une vente : gains retirés, points utilisés restitués. */
  async onSaleVoided(
    tx: TenantTransaction,
    auth: AuthContext,
    s: { saleId: string; number: string; customerId: string | null },
  ): Promise<void> {
    if (!s.customerId) return;
    const tenantId = auth.tenantId;
    const entries = await tx.loyaltyEntry.findMany({ where: { tenantId, saleId: s.saleId } });
    const earn = entries.find((e) => e.type === 'earn');
    const redeem = entries.find((e) => e.type === 'redeem');
    if (earn) {
      await tx.loyaltyEntry.create({
        data: {
          tenantId,
          customerId: s.customerId,
          type: 'earn_void',
          points: -earn.points,
          saleId: s.saleId,
          note: `annulation ${s.number}`,
          actorUserId: auth.userId,
        },
      });
    }
    if (redeem) {
      await tx.loyaltyEntry.create({
        data: {
          tenantId,
          customerId: s.customerId,
          type: 'redeem_void',
          points: -redeem.points,
          saleId: s.saleId,
          note: `annulation ${s.number}`,
          actorUserId: auth.userId,
        },
      });
    }
  }

  /**
   * Retour : les gains sont retirés au prorata de la valeur retournée (plafonnés à ce qui reste gagné
   * sur cette vente) ; un remboursement « en points » restitue des points.
   */
  async onSaleReturned(
    tx: TenantTransaction,
    auth: AuthContext,
    s: {
      saleId: string;
      number: string;
      customerId: string | null;
      refundTotal: ReturnType<typeof dec>;
      refundedInPoints: ReturnType<typeof dec>;
      returnNumber: string;
    },
  ): Promise<void> {
    const tenantId = auth.tenantId;
    const program = await tx.loyaltyProgram.findFirst({ where: { tenantId } });
    if (s.refundedInPoints.gt(0)) {
      if (!program?.enabled || !s.customerId) {
        throw fail(
          'loyalty_refund_unavailable',
          'Un remboursement en points exige un programme actif et un client sur la vente.',
        );
      }
      const pts = s.refundedInPoints.div(program.pointValue).floor().toNumber();
      if (pts > 0) {
        await tx.loyaltyEntry.create({
          data: {
            tenantId,
            customerId: s.customerId,
            type: 'redeem_refund',
            points: pts,
            saleId: s.saleId,
            note: `retour ${s.returnNumber}`,
            actorUserId: auth.userId,
          },
        });
      }
    }
    if (!s.customerId || !program) return;
    const entries = await tx.loyaltyEntry.findMany({ where: { tenantId, saleId: s.saleId } });
    const earned = entries.filter((e) => e.type === 'earn').reduce((a, e) => a + e.points, 0);
    if (earned <= 0) return;
    const reversed = entries
      .filter((e) => e.type === 'earn_void' || e.type === 'earn_return')
      .reduce((a, e) => a - e.points, 0);
    const want = s.refundTotal.div(program.spendPerPoint).floor().toNumber();
    const pts = Math.min(want, earned - reversed);
    if (pts > 0) {
      await tx.loyaltyEntry.create({
        data: {
          tenantId,
          customerId: s.customerId,
          type: 'earn_return',
          points: -pts,
          saleId: s.saleId,
          note: `retour ${s.returnNumber}`,
          actorUserId: auth.userId,
        },
      });
    }
  }
}
