import { Injectable, NotFoundException } from '@nestjs/common';
import type { Prisma } from '@prisma/client';
import { AuditService } from '../../audit/audit.service';
import type { AuthContext } from '../../auth/auth.types';
import { dec, moneyOut, qtyOut } from '../../common/decimal';
import { PrismaService, TenantTransaction } from '../../prisma/prisma.service';
import {
  assertCodeFree,
  assertPermission,
  conflict,
  fail,
  isUnique,
  versionConflict,
} from '../sector-support';
import {
  CreateSaleUnitDto,
  SetMeasureDto,
  SetPriceGroupDto,
  SetPriceTiersDto,
  UpdateSaleUnitDto,
} from '../sector.dto';

const PRICE_RIGHT = 'Modifier les prix exige la permission products.edit_price.';

const presentUnit = (u: Prisma.VariantUnitGetPayload<object>) => ({
  id: u.id,
  variantId: u.variantId,
  name: u.name,
  factor: qtyOut(u.factor),
  salePrice: moneyOut(u.salePrice),
  barcode: u.barcode,
  isActive: u.isActive,
  version: u.version,
});

/** Quincaillerie et grossiste : conditionnements, vente à la dimension, paliers et tarif client. */
@Injectable()
export class TradeService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
  ) {}

  // ───────────── Conditionnements ─────────────

  async units(auth: AuthContext, variantId?: string) {
    const rows = await this.prisma.withTenant(auth.tenantId, (tx) =>
      tx.variantUnit.findMany({
        where: { tenantId: auth.tenantId, ...(variantId ? { variantId } : {}) },
        orderBy: [{ variantId: 'asc' }, { factor: 'asc' }],
      }),
    );
    return rows.map(presentUnit);
  }

  async createUnit(auth: AuthContext, dto: CreateSaleUnitDto) {
    if (dto.salePrice !== undefined) assertPermission(auth, 'products.edit_price', PRICE_RIGHT);
    const factor = dec(dto.factor);
    if (factor.lte(0)) throw fail('invalid_factor', 'Le contenu doit être > 0.');
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const variant = await this.variant(tx, auth, dto.variantId);
        if (!variant.product.unit.allowDecimal && !factor.mod(1).isZero()) {
          throw fail(
            'quantity_must_be_integer',
            `L'unité « ${variant.product.unit.code} » n'accepte que des quantités entières.`,
          );
        }
        if (dto.barcode) await assertCodeFree(tx, auth.tenantId, dto.barcode);
        const u = await tx.variantUnit.create({
          data: {
            tenantId: auth.tenantId,
            variantId: dto.variantId,
            name: dto.name.trim(),
            factor,
            salePrice: dto.salePrice !== undefined ? dec(dto.salePrice) : null,
            barcode: dto.barcode ?? null,
          },
        });
        await this.log(tx, auth, 'sale_unit.created', 'variant', dto.variantId, null, {
          name: u.name,
          factor: qtyOut(u.factor),
          salePrice: moneyOut(u.salePrice),
        });
        return presentUnit(u);
      });
    } catch (e) {
      if (isUnique(e)) throw conflict('sale_unit_exists', 'Ce conditionnement existe déjà.');
      throw e;
    }
  }

  /** Le contenu (facteur) ne se modifie pas : désactiver puis créer un autre conditionnement. */
  async updateUnit(auth: AuthContext, id: string, dto: UpdateSaleUnitDto) {
    if (dto.salePrice !== undefined) assertPermission(auth, 'products.edit_price', PRICE_RIGHT);
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const tenantId = auth.tenantId;
        const before = await tx.variantUnit.findFirst({ where: { tenantId, id } });
        if (!before) throw new NotFoundException('Conditionnement introuvable');
        const r = await tx.variantUnit.updateMany({
          where: { tenantId, id, version: dto.version },
          data: {
            ...(dto.name !== undefined ? { name: dto.name.trim() } : {}),
            ...(dto.salePrice !== undefined
              ? { salePrice: dto.salePrice === '' ? null : dec(dto.salePrice) }
              : {}),
            ...(dto.isActive !== undefined ? { isActive: dto.isActive } : {}),
            version: { increment: 1 },
          },
        });
        if (r.count !== 1) throw versionConflict();
        const after = await tx.variantUnit.findUniqueOrThrow({ where: { id } });
        await this.log(
          tx,
          auth,
          'sale_unit.updated',
          'variant',
          before.variantId,
          { name: before.name, salePrice: moneyOut(before.salePrice), isActive: before.isActive },
          { name: after.name, salePrice: moneyOut(after.salePrice), isActive: after.isActive },
        );
        return presentUnit(after);
      });
    } catch (e) {
      if (isUnique(e)) throw conflict('sale_unit_exists', 'Ce conditionnement existe déjà.');
      throw e;
    }
  }

  // ───────────── Vente à la dimension ─────────────

  async setMeasure(auth: AuthContext, productId: string, kind: SetMeasureDto['kind']) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const tenantId = auth.tenantId;
      const p = await tx.product.findFirst({
        where: { tenantId, id: productId },
        include: { unit: true },
      });
      if (!p) throw new NotFoundException('Produit introuvable');
      if (kind !== null && !p.unit.allowDecimal) {
        throw fail(
          'decimal_unit_required',
          `« ${p.name} » se vend en « ${p.unit.code} » : choisissez une unité décimale (m, m²).`,
        );
      }
      await tx.product.updateMany({
        where: { tenantId, id: productId },
        data: { measureKind: kind, version: { increment: 1 } },
      });
      await this.log(
        tx,
        auth,
        'product.measure_changed',
        'product',
        productId,
        { measureKind: p.measureKind },
        { measureKind: kind },
      );
      return { productId, measureKind: kind };
    });
  }

  // ───────────── Paliers et tarif client ─────────────

  async tiers(auth: AuthContext, variantId: string) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      await this.variant(tx, auth, variantId);
      return this.tiersIn(tx, auth.tenantId, variantId);
    });
  }

  private async tiersIn(tx: TenantTransaction, tenantId: string, variantId: string) {
    const rows = await tx.priceTier.findMany({
      where: { tenantId, variantId },
      orderBy: { minQuantity: 'asc' },
    });
    return rows.map((t) => ({
      minQuantity: qtyOut(t.minQuantity),
      unitPrice: moneyOut(t.unitPrice),
    }));
  }

  async setTiers(auth: AuthContext, variantId: string, dto: SetPriceTiersDto) {
    const tiers = dto.tiers
      .map((t) => ({ minQuantity: dec(t.minQuantity), unitPrice: dec(t.unitPrice) }))
      .sort((a, b) => a.minQuantity.comparedTo(b.minQuantity));
    for (const [i, t] of tiers.entries()) {
      if (t.minQuantity.lte(0)) throw fail('invalid_tier', 'La quantité doit être > 0.');
      const prev = tiers[i - 1];
      if (prev?.minQuantity.equals(t.minQuantity)) {
        throw fail('duplicate_tier', 'Deux paliers ont la même quantité.');
      }
      if (prev && t.unitPrice.gte(prev.unitPrice)) {
        throw fail('tier_not_decreasing', 'Le prix doit baisser à chaque palier.');
      }
    }
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const tenantId = auth.tenantId;
      await this.variant(tx, auth, variantId);
      // Verrou de l'article : deux enregistrements simultanés ne se mélangent pas.
      await tx.$queryRaw`SELECT id FROM product_variants
        WHERE id = ${variantId}::uuid AND tenant_id = ${tenantId}::uuid FOR UPDATE`;
      const before = await this.tiersIn(tx, tenantId, variantId);
      await tx.priceTier.deleteMany({ where: { tenantId, variantId } });
      await tx.priceTier.createMany({ data: tiers.map((t) => ({ tenantId, variantId, ...t })) });
      const after = await this.tiersIn(tx, tenantId, variantId);
      const flat = (l: typeof after) => ({
        tiers: l.map((t) => `${t.minQuantity} → ${t.unitPrice}`),
      });
      await this.log(
        tx,
        auth,
        'variant.price_tiers_changed',
        'variant',
        variantId,
        flat(before),
        flat(after),
      );
      return after;
    });
  }

  async setPriceGroup(auth: AuthContext, customerId: string, dto: SetPriceGroupDto) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const tenantId = auth.tenantId;
      const c = await tx.customer.findFirst({ where: { tenantId, id: customerId } });
      if (!c) throw new NotFoundException('Client introuvable');
      await tx.customer.updateMany({
        where: { tenantId, id: customerId },
        data: { priceGroup: dto.priceGroup, version: { increment: 1 } },
      });
      await this.log(
        tx,
        auth,
        'customer.price_group_changed',
        'customer',
        customerId,
        { priceGroup: c.priceGroup },
        { priceGroup: dto.priceGroup },
      );
      return { customerId, priceGroup: dto.priceGroup };
    });
  }

  private async variant(tx: TenantTransaction, auth: AuthContext, id: string) {
    const v = await tx.productVariant.findFirst({
      where: { tenantId: auth.tenantId, id },
      include: { product: { include: { unit: true } } },
    });
    if (!v) throw new NotFoundException('Article introuvable');
    return v;
  }

  private log(
    tx: TenantTransaction,
    auth: AuthContext,
    action: string,
    entityType: string,
    entityId: string,
    before: Record<string, unknown> | null,
    after: Record<string, unknown>,
  ) {
    return this.audit.record(tx, {
      tenantId: auth.tenantId,
      actorUserId: auth.userId,
      deviceId: auth.deviceId,
      action,
      entityType,
      entityId,
      ...(before ? { before: before as never } : {}),
      after: after as never,
      requestId: auth.requestId,
    });
  }
}
