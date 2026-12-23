import { Injectable, NotFoundException } from '@nestjs/common';
import type { AuthContext } from '../../auth/auth.types';
import { AuditService } from '../../audit/audit.service';
import { PrismaService, TenantTransaction } from '../../prisma/prisma.service';
import { assertBranch, conflict, fail, isUnique, versionConflict } from '../sector-support';
import {
  AisleProductsDto,
  CreateAisleDto,
  SetScaleFormatsDto,
  UpdateAisleDto,
} from '../sector.dto';
import { parseScaleBarcode } from './scale-barcode';

/** Supermarché : rayons par succursale, codes balance et lecture des étiquettes de poids. */
@Injectable()
export class SupermarketService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
  ) {}

  // ───────────── Rayons ─────────────

  async aisles(auth: AuthContext, branchId: string) {
    assertBranch(auth, branchId);
    const rows = await this.prisma.withTenant(auth.tenantId, (tx) =>
      tx.aisle.findMany({
        where: { tenantId: auth.tenantId, branchId },
        include: { products: { include: { product: true } } },
        orderBy: { code: 'asc' },
      }),
    );
    return rows.map((a) => ({
      id: a.id,
      branchId: a.branchId,
      code: a.code,
      name: a.name,
      isActive: a.isActive,
      version: a.version,
      products: a.products
        .map((p) => ({ id: p.product.id, name: p.product.name }))
        .sort((x, y) => x.name.localeCompare(y.name)),
    }));
  }

  async createAisle(auth: AuthContext, dto: CreateAisleDto) {
    assertBranch(auth, dto.branchId);
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const branch = await tx.branch.findFirst({
          where: { tenantId: auth.tenantId, id: dto.branchId },
        });
        if (!branch) throw new NotFoundException('Succursale introuvable');
        const a = await tx.aisle.create({
          data: {
            tenantId: auth.tenantId,
            branchId: dto.branchId,
            code: dto.code.toUpperCase(),
            name: dto.name.trim(),
          },
        });
        await this.log(tx, auth, 'aisle.created', a.id, { code: a.code, name: a.name });
        return { id: a.id, code: a.code, name: a.name, isActive: a.isActive, version: a.version };
      });
    } catch (e) {
      if (isUnique(e)) throw conflict('aisle_code_taken', 'Ce code de rayon existe déjà.');
      throw e;
    }
  }

  async updateAisle(auth: AuthContext, id: string, dto: UpdateAisleDto) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      await this.aisle(tx, auth, id);
      const r = await tx.aisle.updateMany({
        where: { tenantId: auth.tenantId, id, version: dto.version },
        data: {
          ...(dto.name !== undefined ? { name: dto.name.trim() } : {}),
          ...(dto.isActive !== undefined ? { isActive: dto.isActive } : {}),
          version: { increment: 1 },
        },
      });
      if (r.count !== 1) throw versionConflict();
      const a = await this.aisle(tx, auth, id);
      await this.log(tx, auth, 'aisle.updated', id, { name: a.name, isActive: a.isActive });
      return { id: a.id, code: a.code, name: a.name, isActive: a.isActive, version: a.version };
    });
  }

  /** Place des produits dans le rayon ; un produit déjà placé ailleurs dans la succursale est déplacé. */
  async placeProducts(auth: AuthContext, id: string, dto: AisleProductsDto) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const tenantId = auth.tenantId;
      const aisle = await this.aisle(tx, auth, id);
      const ids = [...new Set(dto.productIds)];
      const found = await tx.product.count({ where: { tenantId, id: { in: ids } } });
      if (found !== ids.length) throw new NotFoundException('Produit introuvable');
      for (const productId of ids.sort()) {
        await tx.aisleProduct.upsert({
          where: {
            tenantId_branchId_productId: { tenantId, branchId: aisle.branchId, productId },
          },
          create: { tenantId, branchId: aisle.branchId, aisleId: id, productId },
          update: { aisleId: id },
        });
      }
      await this.log(tx, auth, 'aisle.products_placed', id, { products: ids.length });
      return { placed: ids.length };
    });
  }

  async removeProduct(auth: AuthContext, id: string, productId: string): Promise<void> {
    await this.prisma.withTenant(auth.tenantId, async (tx) => {
      await this.aisle(tx, auth, id);
      const r = await tx.aisleProduct.deleteMany({
        where: { tenantId: auth.tenantId, aisleId: id, productId },
      });
      if (r.count === 0) throw new NotFoundException('Produit absent de ce rayon');
      await this.log(tx, auth, 'aisle.product_removed', id, { productId });
    });
  }

  private async aisle(tx: TenantTransaction, auth: AuthContext, id: string) {
    const a = await tx.aisle.findFirst({ where: { tenantId: auth.tenantId, id } });
    if (!a) throw new NotFoundException('Rayon introuvable');
    assertBranch(auth, a.branchId);
    return a;
  }

  // ───────────── Balance ─────────────

  async scaleSettings(auth: AuthContext) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const [formats, plus] = await Promise.all([
        tx.scaleFormat.findMany({
          where: { tenantId: auth.tenantId },
          orderBy: { prefix: 'asc' },
        }),
        tx.variantPlu.findMany({
          where: { tenantId: auth.tenantId },
          include: { variant: { include: { product: true } } },
          orderBy: { code: 'asc' },
        }),
      ]);
      return {
        formats: formats.map((f) => ({ prefix: f.prefix, decimals: f.decimals })),
        plus: plus.map((p) => ({
          code: p.code,
          variantId: p.variantId,
          name: [p.variant.product.name, p.variant.name].filter(Boolean).join(' — '),
        })),
      };
    });
  }

  async setFormats(auth: AuthContext, dto: SetScaleFormatsDto) {
    if (new Set(dto.formats.map((f) => f.prefix)).size !== dto.formats.length) {
      throw fail('duplicate_prefix', 'Un préfixe ne peut figurer qu’une fois.');
    }
    await this.prisma.withTenant(auth.tenantId, async (tx) => {
      await tx.scaleFormat.deleteMany({ where: { tenantId: auth.tenantId } });
      await tx.scaleFormat.createMany({
        data: dto.formats.map((f) => ({
          tenantId: auth.tenantId,
          prefix: f.prefix,
          decimals: f.decimals,
        })),
      });
      await this.log(tx, auth, 'scale.formats_changed', null, {
        formats: dto.formats.map((f) => `${f.prefix}:${f.decimals}`),
      });
    });
    return this.scaleSettings(auth);
  }

  async setPlu(auth: AuthContext, variantId: string, code: string | null) {
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const tenantId = auth.tenantId;
        const v = await tx.productVariant.findFirst({
          where: { tenantId, id: variantId },
          include: { product: { include: { unit: true } } },
        });
        if (!v) throw new NotFoundException('Article introuvable');
        await tx.variantPlu.deleteMany({ where: { tenantId, variantId } });
        if (code !== null) {
          if (!v.product.unit.allowDecimal) {
            throw fail(
              'decimal_unit_required',
              `« ${v.product.name} » se vend en « ${v.product.unit.code} » : choisissez une unité de poids.`,
            );
          }
          await tx.variantPlu.create({ data: { tenantId, variantId, code } });
        }
        await this.log(tx, auth, 'scale.plu_changed', variantId, { code });
        return { variantId, code };
      });
    } catch (e) {
      if (isUnique(e)) throw conflict('plu_taken', 'Ce code balance est déjà attribué.');
      throw e;
    }
  }

  /** Résout un code scanné : code-barres ou SKU enregistré, sinon étiquette de balance. */
  async scan(auth: AuthContext, code: string) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const tenantId = auth.tenantId;
      const include = { product: true, plu: true } as const;
      const direct = await tx.productVariant.findFirst({
        where: { tenantId, OR: [{ sku: code }, { barcodes: { some: { code } } }] },
        include,
      });
      const out = (v: NonNullable<typeof direct>, quantity: string, weighed: boolean) => {
        if (!v.isActive || !v.product.isActive) {
          throw conflict('variant_inactive', 'Article désactivé.');
        }
        return {
          variantId: v.id,
          productName: v.product.name,
          variantName: v.name,
          quantity,
          weighed,
        };
      };
      // Un code enregistré tel quel l'emporte toujours sur l'interprétation « balance ».
      if (direct) return out(direct, '1.000', false);
      const formats = await tx.scaleFormat.findMany({ where: { tenantId } });
      const parsed = parseScaleBarcode(code, formats);
      if (parsed && !parsed.ok) throw fail('invalid_scale_label', parsed.reason);
      if (parsed?.ok) {
        const v = await tx.productVariant.findFirst({
          where: { tenantId, plu: { code: parsed.label.plu } },
          include,
        });
        if (!v) {
          throw new NotFoundException(`Aucun article pour le code balance ${parsed.label.plu}`);
        }
        return out(v, parsed.label.quantity, true);
      }
      throw new NotFoundException('Aucun article pour ce code');
    });
  }

  private log(
    tx: TenantTransaction,
    auth: AuthContext,
    action: string,
    entityId: string | null,
    after: Record<string, unknown>,
  ) {
    return this.audit.record(tx, {
      tenantId: auth.tenantId,
      actorUserId: auth.userId,
      deviceId: auth.deviceId,
      action,
      entityType: 'supermarket',
      ...(entityId ? { entityId } : {}),
      after: after as never,
      requestId: auth.requestId,
    });
  }
}
