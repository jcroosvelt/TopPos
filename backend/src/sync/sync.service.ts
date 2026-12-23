import {
  BadRequestException,
  ForbiddenException,
  HttpException,
  Injectable,
  Logger,
} from '@nestjs/common';
import { Prisma, SyncOperationStatus } from '@prisma/client';
import { plainToInstance } from 'class-transformer';
import { validate } from 'class-validator';
import type { AuthContext } from '../auth/auth.types';
import { moneyOut, qtyOut } from '../common/decimal';
import { PrismaService } from '../prisma/prisma.service';
import { CreateSaleDto } from '../sales/dto/sales.dto';
import { SalesService } from '../sales/sales.service';
import { SectorDataService } from '../sectors/sector-data.service';
import { SyncOperationDto, SyncPullQuery, SyncPushDto } from './dto/sync.dto';

export type OperationOutcome = 'synced' | 'needs_review' | 'failed' | 'retry';

export interface OperationResult {
  id: string;
  status: OperationOutcome;
  replayed?: boolean;
  saleId?: string;
  number?: string;
  total?: string;
  code?: string;
  message?: string;
}

/** Une vente saisie hors ligne plus ancienne que cette limite est refusée pour examen. */
const MAX_AGE_MS = 30 * 24 * 3600 * 1000;

/** L'application attend 15 s : répondre avant, avec ce qui est fait, plutôt que d'expirer. */
const PUSH_BUDGET_MS = 10_000;

const errorInfo = (e: unknown): { status: number; code: string; message: string } => {
  if (e instanceof HttpException) {
    const body = e.getResponse();
    const o = typeof body === 'object' && body ? (body as Record<string, unknown>) : {};
    const message = Array.isArray(o.message) ? o.message.join(' ') : (o.message ?? e.message);
    return {
      status: e.getStatus(),
      code: typeof o.code === 'string' ? o.code : 'rejected',
      message: String(message).slice(0, 300),
    };
  }
  return { status: 500, code: 'internal_error', message: 'Erreur interne.' };
};

/** Vente saisie par un autre employé, envoyée par un responsable (caissier suspendu, appareil révoqué). */
const isTakenOver = (auth: AuthContext, op: SyncOperationDto): boolean =>
  op.originalUserId !== undefined && op.originalUserId !== auth.userId;

@Injectable()
export class SyncService {
  private readonly log = new Logger(SyncService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly sales: SalesService,
    private readonly sectors: SectorDataService,
  ) {}

  // ───────────── Envoi des opérations de l'appareil ─────────────

  async push(auth: AuthContext, dto: SyncPushDto) {
    if (!auth.deviceId) {
      throw new BadRequestException({
        code: 'device_required',
        message: 'La synchronisation exige un appareil enregistré à la connexion.',
      });
    }
    const results: OperationResult[] = [];
    // Dans l'ordre d'arrivée : chaque opération est sa propre transaction (erreurs partielles isolées).
    // Au-delà du budget de temps, le reste est rendu à l'appareil, qui le renverra au cycle suivant.
    const deadline = Date.now() + PUSH_BUDGET_MS;
    for (const op of dto.operations) {
      results.push(
        Date.now() < deadline
          ? await this.processOne(auth, op)
          : { id: op.id, status: 'retry', code: 'time_budget', message: 'À renvoyer.' },
      );
    }
    return { results, serverTime: new Date().toISOString() };
  }

  private async processOne(auth: AuthContext, op: SyncOperationDto): Promise<OperationResult> {
    const tenantId = auth.tenantId;
    const existing = await this.prisma.withTenant(tenantId, (tx) =>
      tx.syncOperation.findFirst({ where: { tenantId, idempotencyKey: op.id } }),
    );
    const takenOver = isTakenOver(auth, op);
    if (takenOver && !auth.permissions.has('sales.cancel')) {
      return this.refuse(op.id, 'permission_denied', 'Reprise réservée à un responsable.');
    }
    if (existing && existing.deviceId !== auth.deviceId && !takenOver) {
      return this.refuse(op.id, 'operation_owned_by_other_device', 'Identifiant déjà utilisé.');
    }
    if (existing?.status === 'synced' && existing.result) {
      return { ...(existing.result as object), id: op.id, status: 'synced', replayed: true };
    }

    if (takenOver) {
      const author = await this.prisma.withTenant(tenantId, (tx) =>
        tx.user.findFirst({ where: { tenantId, id: op.originalUserId }, select: { id: true } }),
      );
      if (!author) return this.refuse(op.id, 'unknown_author', 'Employé d’origine inconnu.');
    }

    const payload = plainToInstance(CreateSaleDto, op.payload);
    const problems = await validate(payload, { whitelist: true, forbidNonWhitelisted: true });
    if (problems.length > 0) {
      const message = problems.flatMap((p) => Object.values(p.constraints ?? {})).join(' ');
      return this.record(auth, op, 'failed', { code: 'invalid_payload', message });
    }

    const now = Date.now();
    const created = new Date(op.createdAt).getTime();
    if (now - created > MAX_AGE_MS) {
      return this.record(auth, op, 'needs_review', {
        code: 'operation_too_old',
        message: 'Opération hors ligne trop ancienne : à examiner.',
      });
    }
    // Horloge d'appareil en avance : on borne à « maintenant » plutôt que de dater dans le futur.
    const occurredAt = new Date(Math.min(created, now));

    try {
      const sale = (await this.sales.create(auth, payload, op.id, { occurredAt })) as {
        id: string;
        number: string;
        total: string;
        replayed?: boolean;
      };
      return this.record(auth, op, 'synced', {
        saleId: sale.id,
        number: sale.number,
        total: sale.total,
        replayed: sale.replayed === true,
      });
    } catch (e) {
      const info = errorInfo(e);
      if (info.status >= 500) {
        this.log.error(`sync op ${op.id}: ${(e as Error).message}`);
        return this.record(auth, op, 'retry', { code: info.code, message: info.message });
      }
      // 400 : requête impossible à rejouer telle quelle ; 401/403/404/409/422 : décision humaine.
      const outcome: OperationOutcome = info.status === 400 ? 'failed' : 'needs_review';
      return this.record(auth, op, outcome, { code: info.code, message: info.message });
    }
  }

  private refuse(id: string, code: string, message: string): OperationResult {
    return { id, status: 'failed', code, message };
  }

  /** Enregistre l'état de l'opération (jamais supprimée) et renvoie le résultat à l'appareil. */
  private async record(
    auth: AuthContext,
    op: SyncOperationDto,
    outcome: OperationOutcome,
    detail: Partial<OperationResult>,
  ): Promise<OperationResult> {
    const result: OperationResult = { id: op.id, status: outcome, ...detail };
    const status: SyncOperationStatus =
      outcome === 'retry' ? 'pending' : (outcome as 'synced' | 'needs_review' | 'failed');
    const data = {
      status,
      lastError:
        outcome === 'synced' ? null : `${detail.code ?? ''}: ${detail.message ?? ''}`.slice(0, 500),
      result: result as unknown as Prisma.InputJsonValue,
      processedAt: outcome === 'retry' ? null : new Date(),
      ...(isTakenOver(auth, op) ? { originalUserId: op.originalUserId } : {}),
    };
    const write = () =>
      this.prisma.withTenant(auth.tenantId, async (tx) => {
        const found = await tx.syncOperation.findFirst({
          where: { tenantId: auth.tenantId, idempotencyKey: op.id },
        });
        // Le même lot envoyé deux fois en parallèle : un résultat « synced » n'est jamais dégradé.
        if (found?.status === 'synced' && outcome !== 'synced') return;
        if (found) {
          await tx.syncOperation.update({
            where: { id: found.id },
            data: { ...data, deviceId: auth.deviceId!, attempts: { increment: 1 } },
          });
        } else {
          await tx.syncOperation.create({
            data: {
              tenantId: auth.tenantId,
              branchId: null,
              deviceId: auth.deviceId!,
              idempotencyKey: op.id,
              operationType: op.type,
              schemaVersion: op.schemaVersion,
              payload: op.payload as Prisma.InputJsonValue,
              clientCreatedAt: new Date(op.createdAt),
              attempts: 1,
              ...data,
            },
          });
        }
      });
    try {
      await write();
    } catch (e) {
      // Course entre deux envois du même lot : l'autre vient de créer la ligne, on la met à jour.
      if (!(e instanceof Prisma.PrismaClientKnownRequestError && e.code === 'P2002')) throw e;
      await write();
    }
    return result;
  }

  // ───────────── Téléchargement des changements distants ─────────────

  /** Utilisateur sans succursale attitrée : celle de sa caisse ouverte, sinon l'unique active. */
  private async workingBranch(tx: Prisma.TransactionClient, auth: AuthContext) {
    const { tenantId, userId } = auth;
    const session = await tx.cashSession.findFirst({
      where: { tenantId, cashierUserId: userId, status: 'open' },
      select: { branchId: true },
    });
    if (session) return session.branchId;
    const active = await tx.branch.findMany({
      where: { tenantId, isActive: true },
      select: { id: true },
      take: 2,
    });
    return active.length === 1 ? active[0].id : null;
  }

  /**
   * Catalogue modifié depuis le curseur, références et soldes de la succursale.
   * Les prix d'achat ne sont jamais envoyés aux appareils de vente.
   * Le curseur est un horodatage : un produit en bordure peut être renvoyé (le client fusionne par id).
   */
  async pull(auth: AuthContext, q: SyncPullQuery) {
    const requested = q.branchId ?? auth.branchId ?? null;
    if (auth.branchId && q.branchId && q.branchId !== auth.branchId) {
      throw new ForbiddenException({
        code: 'branch_forbidden',
        message: 'Accès refusé à cette succursale.',
      });
    }
    const since = q.cursor ? new Date(q.cursor) : new Date(0);
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const state = await tx.systemState.findUniqueOrThrow({ where: { id: 1 } });
      const known =
        !q.lastOp ||
        (await tx.syncOperation.count({
          where: { tenantId: auth.tenantId, idempotencyKey: q.lastOp, status: 'synced' },
        })) > 0;
      const branchId = requested ?? (await this.workingBranch(tx, auth));
      const rows = await tx.product.findMany({
        where: { tenantId: auth.tenantId, updatedAt: { gte: since } },
        orderBy: [{ updatedAt: 'asc' }, { id: 'asc' }],
        take: q.limit + 1,
        include: {
          variants: { include: { barcodes: true }, orderBy: { createdAt: 'asc' } },
          unit: true,
        },
      });
      const hasMore = rows.length > q.limit;
      const page = rows.slice(0, q.limit);
      const cursor = (hasMore ? rows[q.limit] : page[page.length - 1])?.updatedAt ?? since;

      const [business, branch, categories, methods, inventories] = await Promise.all([
        tx.business.findFirstOrThrow({ where: { tenantId: auth.tenantId } }),
        branchId
          ? tx.branch.findFirst({ where: { tenantId: auth.tenantId, id: branchId } })
          : Promise.resolve(null),
        tx.category.findMany({ where: { tenantId: auth.tenantId }, orderBy: { name: 'asc' } }),
        tx.paymentMethod.findMany({ where: { tenantId: auth.tenantId }, orderBy: { name: 'asc' } }),
        branchId
          ? tx.inventory.findMany({ where: { tenantId: auth.tenantId, branchId } })
          : Promise.resolve([]),
      ]);
      return {
        products: page.map((p) => ({
          id: p.id,
          name: p.name,
          categoryId: p.categoryId,
          unit: { id: p.unit.id, code: p.unit.code, allowDecimal: p.unit.allowDecimal },
          trackStock: p.trackStock,
          trackLots: p.trackLots,
          measureKind: p.measureKind,
          taxRate: p.taxRate.toFixed(4),
          isActive: p.isActive,
          variants: p.variants.map((v) => ({
            id: v.id,
            name: v.name,
            sku: v.sku,
            barcodes: v.barcodes.map((b) => ({ id: b.id, code: b.code })),
            salePrice: moneyOut(v.salePrice),
            wholesalePrice: moneyOut(v.wholesalePrice),
            promoPrice: moneyOut(v.promoPrice),
            minStock: qtyOut(v.minStock),
            isActive: v.isActive,
          })),
        })),
        categories: categories.map((c) => ({ id: c.id, name: c.name, isActive: c.isActive })),
        paymentMethods: methods.map((m) => ({
          id: m.id,
          code: m.code,
          name: m.name,
          kind: m.kind,
          isActive: m.isActive,
        })),
        // Soldes complets de la succursale : connus à `serverTime`, indicatifs hors ligne.
        balances: branchId
          ? inventories.map((i) => ({ variantId: i.variantId, quantity: qtyOut(i.quantity) }))
          : null,
        business: { name: business.tradeName ?? business.name, currency: business.baseCurrency },
        branch: branch ? { id: branch.id, name: branch.name } : null,
        // Réglages des extensions actives (jeu complet à chaque fois) ; null sans extension.
        sectors: await this.sectors.posData(tx, auth.tenantId, branchId),
        branchId,
        cursor: cursor.toISOString(),
        dataEpoch: state.dataEpoch,
        lostOperations: !known,
        hasMore,
        serverTime: new Date().toISOString(),
      };
    });
  }
}
