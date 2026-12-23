import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { randomBytes } from 'node:crypto';
import { AuditService } from '../audit/audit.service';
import type { AuthContext } from '../auth/auth.types';
import { dec, moneyOut, qtyOut } from '../common/decimal';
import { pageArgs } from '../common/pagination';
import { PrismaService, TenantTransaction } from '../prisma/prisma.service';
import {
  AddBarcodeDto,
  CreateProductDto,
  ProductListQuery,
  UpdateProductDto,
  UpdateVariantDto,
  VariantInputDto,
} from './dto/products.dto';

const productInclude = {
  variants: { include: { barcodes: true }, orderBy: { createdAt: 'asc' } },
  unit: true,
} satisfies Prisma.ProductInclude;
type ProductRow = Prisma.ProductGetPayload<{ include: typeof productInclude }>;
type VariantRow = ProductRow['variants'][number];

function presentVariant(v: VariantRow) {
  return {
    id: v.id,
    productId: v.productId,
    name: v.name,
    sku: v.sku,
    barcodes: v.barcodes.map((b) => ({ id: b.id, code: b.code })),
    costPrice: moneyOut(v.costPrice),
    salePrice: moneyOut(v.salePrice),
    wholesalePrice: moneyOut(v.wholesalePrice),
    promoPrice: moneyOut(v.promoPrice),
    minStock: qtyOut(v.minStock),
    isActive: v.isActive,
    version: v.version,
  };
}

function presentProduct(p: ProductRow) {
  return {
    id: p.id,
    name: p.name,
    description: p.description,
    categoryId: p.categoryId,
    brandId: p.brandId,
    supplierId: p.supplierId,
    unit: { id: p.unit.id, code: p.unit.code, allowDecimal: p.unit.allowDecimal },
    imageUrl: p.imageUrl,
    trackStock: p.trackStock,
    trackLots: p.trackLots,
    measureKind: p.measureKind,
    taxRate: p.taxRate.toFixed(4),
    isActive: p.isActive,
    version: p.version,
    variants: p.variants.map(presentVariant),
  };
}

const PRICE_FIELDS = ['costPrice', 'salePrice', 'wholesalePrice', 'promoPrice'] as const;

const conflict = (code: string, message: string) => new ConflictException({ code, message });
const unique = (e: unknown, field: string): boolean =>
  e instanceof Prisma.PrismaClientKnownRequestError &&
  e.code === 'P2002' &&
  JSON.stringify(e.meta ?? {}).includes(field);

@Injectable()
export class ProductsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
  ) {}

  // ───────────── Lecture ─────────────

  async list(auth: AuthContext, query: ProductListQuery) {
    const q = query.q?.trim();
    const where: Prisma.ProductWhereInput = {
      tenantId: auth.tenantId,
      ...(query.categoryId ? { categoryId: query.categoryId } : {}),
      ...(query.brandId ? { brandId: query.brandId } : {}),
      ...(query.active ? { isActive: query.active === 'true' } : {}),
      ...(q
        ? {
            OR: [
              { name: { contains: q, mode: 'insensitive' } },
              { variants: { some: { sku: { contains: q, mode: 'insensitive' } } } },
              { variants: { some: { barcodes: { some: { code: q } } } } },
            ],
          }
        : {}),
    };
    const [rows, total] = await this.prisma.withTenant(auth.tenantId, (tx) =>
      Promise.all([
        tx.product.findMany({
          where,
          include: productInclude,
          orderBy: [{ name: 'asc' }, { id: 'asc' }],
          ...pageArgs(query),
        }),
        tx.product.count({ where }),
      ]),
    );
    return { items: rows.map(presentProduct), page: query.page, pageSize: query.pageSize, total };
  }

  async get(auth: AuthContext, id: string) {
    const row = await this.prisma.withTenant(auth.tenantId, (tx) =>
      tx.product.findFirst({ where: { id, tenantId: auth.tenantId }, include: productInclude }),
    );
    if (!row) throw new NotFoundException('Produit introuvable');
    return presentProduct(row);
  }

  /** Recherche exacte par code-barres ou SKU (scan en caisse). */
  async lookup(auth: AuthContext, code: string) {
    const variant = await this.prisma.withTenant(auth.tenantId, (tx) =>
      tx.productVariant.findFirst({
        where: {
          tenantId: auth.tenantId,
          OR: [{ sku: code }, { barcodes: { some: { code } } }],
        },
        include: { barcodes: true, product: { include: { unit: true } } },
      }),
    );
    if (!variant) throw new NotFoundException('Aucun article pour ce code');
    return {
      ...presentVariant(variant),
      product: {
        id: variant.product.id,
        name: variant.product.name,
        isActive: variant.product.isActive,
        trackStock: variant.product.trackStock,
        unit: { code: variant.product.unit.code, allowDecimal: variant.product.unit.allowDecimal },
      },
    };
  }

  // ───────────── Création ─────────────

  async create(auth: AuthContext, dto: CreateProductDto) {
    const codes = dto.variants.flatMap((v) => v.barcodes ?? []);
    if (new Set(codes).size !== codes.length) {
      throw new BadRequestException({
        code: 'duplicate_barcode',
        message: 'Code-barres en double.',
      });
    }
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        await this.assertReferences(tx, auth.tenantId, dto);
        const product = await tx.product.create({
          data: {
            tenantId: auth.tenantId,
            name: dto.name.trim(),
            description: dto.description,
            categoryId: dto.categoryId,
            brandId: dto.brandId,
            unitId: dto.unitId,
            supplierId: dto.supplierId,
            imageUrl: dto.imageUrl,
            trackStock: dto.trackStock ?? true,
            ...(dto.taxRate !== undefined ? { taxRate: dec(dto.taxRate) } : {}),
          },
        });
        for (const v of dto.variants) await this.createVariant(tx, auth.tenantId, product.id, v);
        await this.audit.record(tx, {
          tenantId: auth.tenantId,
          actorUserId: auth.userId,
          deviceId: auth.deviceId,
          action: 'product.created',
          entityType: 'product',
          entityId: product.id,
          after: { name: product.name, variants: dto.variants.length },
          requestId: auth.requestId,
        });
        return presentProduct(
          await tx.product.findUniqueOrThrow({
            where: { id: product.id },
            include: productInclude,
          }),
        );
      });
    } catch (e) {
      this.rethrowUnique(e);
      throw e;
    }
  }

  async addVariant(auth: AuthContext, productId: string, dto: VariantInputDto) {
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const product = await tx.product.findFirst({
          where: { id: productId, tenantId: auth.tenantId },
        });
        if (!product) throw new NotFoundException('Produit introuvable');
        const variantId = await this.createVariant(tx, auth.tenantId, productId, dto);
        await this.touchProduct(tx, auth.tenantId, productId);
        await this.audit.record(tx, {
          tenantId: auth.tenantId,
          actorUserId: auth.userId,
          deviceId: auth.deviceId,
          action: 'variant.created',
          entityType: 'variant',
          entityId: variantId,
          after: { productId },
          requestId: auth.requestId,
        });
        const row = await tx.productVariant.findUniqueOrThrow({
          where: { id: variantId },
          include: { barcodes: true },
        });
        return presentVariant(row);
      });
    } catch (e) {
      this.rethrowUnique(e);
      throw e;
    }
  }

  // ───────────── Modification ─────────────

  async update(auth: AuthContext, id: string, dto: UpdateProductDto) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const before = await tx.product.findFirst({ where: { id, tenantId: auth.tenantId } });
      if (!before) throw new NotFoundException('Produit introuvable');
      if (dto.trackStock === false && before.trackLots) {
        throw conflict('lots_tracked', 'Retirez le suivi par lots avant le suivi de stock.');
      }
      if (dto.unitId !== undefined && dto.unitId !== before.unitId) {
        await this.assertUnitChange(tx, before, dto.unitId);
      }
      await this.assertReferences(tx, auth.tenantId, dto);
      const r = await tx.product.updateMany({
        where: { id, tenantId: auth.tenantId, version: dto.version },
        data: {
          ...(dto.name !== undefined ? { name: dto.name.trim() } : {}),
          ...(dto.description !== undefined ? { description: dto.description } : {}),
          ...(dto.categoryId !== undefined ? { categoryId: dto.categoryId } : {}),
          ...(dto.brandId !== undefined ? { brandId: dto.brandId } : {}),
          ...(dto.supplierId !== undefined ? { supplierId: dto.supplierId } : {}),
          ...(dto.unitId !== undefined ? { unitId: dto.unitId } : {}),
          ...(dto.imageUrl !== undefined ? { imageUrl: dto.imageUrl } : {}),
          ...(dto.trackStock !== undefined ? { trackStock: dto.trackStock } : {}),
          ...(dto.taxRate !== undefined ? { taxRate: dec(dto.taxRate) } : {}),
          ...(dto.isActive !== undefined ? { isActive: dto.isActive } : {}),
          version: { increment: 1 },
        },
      });
      if (r.count !== 1) {
        throw conflict(
          'version_conflict',
          'Le produit a été modifié entre-temps. Rechargez puis réessayez.',
        );
      }
      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        action: 'product.updated',
        entityType: 'product',
        entityId: id,
        before: { name: before.name, isActive: before.isActive, unitId: before.unitId },
        after: {
          name: dto.name?.trim() ?? before.name,
          isActive: dto.isActive ?? before.isActive,
          unitId: dto.unitId ?? before.unitId,
        },
        requestId: auth.requestId,
      });
      return presentProduct(
        await tx.product.findUniqueOrThrow({ where: { id }, include: productInclude }),
      );
    });
  }

  async updateVariant(auth: AuthContext, id: string, dto: UpdateVariantDto) {
    const changesPrice = PRICE_FIELDS.some((f) => dto[f] !== undefined);
    if (changesPrice && !auth.permissions.has('products.edit_price')) {
      throw new ForbiddenException({
        code: 'permission_denied',
        message: 'Modifier les prix exige la permission products.edit_price.',
      });
    }
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const before = await tx.productVariant.findFirst({ where: { id, tenantId: auth.tenantId } });
      if (!before) throw new NotFoundException('Article introuvable');
      const optional = (v: string | undefined) =>
        v === undefined ? undefined : v === '' ? null : dec(v);
      const r = await tx.productVariant.updateMany({
        where: { id, tenantId: auth.tenantId, version: dto.version },
        data: {
          ...(dto.name !== undefined ? { name: dto.name } : {}),
          ...(dto.costPrice !== undefined ? { costPrice: dec(dto.costPrice) } : {}),
          ...(dto.salePrice !== undefined ? { salePrice: dec(dto.salePrice) } : {}),
          ...(dto.wholesalePrice !== undefined
            ? { wholesalePrice: optional(dto.wholesalePrice) }
            : {}),
          ...(dto.promoPrice !== undefined ? { promoPrice: optional(dto.promoPrice) } : {}),
          ...(dto.minStock !== undefined ? { minStock: dec(dto.minStock) } : {}),
          ...(dto.isActive !== undefined ? { isActive: dto.isActive } : {}),
          version: { increment: 1 },
        },
      });
      if (r.count !== 1) {
        throw conflict(
          'version_conflict',
          "L'article a été modifié entre-temps. Rechargez puis réessayez.",
        );
      }
      await this.touchProduct(tx, auth.tenantId, before.productId);
      const after = await tx.productVariant.findUniqueOrThrow({
        where: { id },
        include: { barcodes: true },
      });
      const prices = (v: VariantRow | typeof before) => ({
        costPrice: moneyOut(v.costPrice),
        salePrice: moneyOut(v.salePrice),
        wholesalePrice: moneyOut(v.wholesalePrice),
        promoPrice: moneyOut(v.promoPrice),
      });
      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        action: changesPrice ? 'variant.price_changed' : 'variant.updated',
        entityType: 'variant',
        entityId: id,
        before: prices(before),
        after: prices(after),
        requestId: auth.requestId,
      });
      return presentVariant(after);
    });
  }

  async addBarcode(auth: AuthContext, variantId: string, dto: AddBarcodeDto) {
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const variant = await tx.productVariant.findFirst({
          where: { id: variantId, tenantId: auth.tenantId },
        });
        if (!variant) throw new NotFoundException('Article introuvable');
        await this.assertNotSaleUnitCode(tx, auth.tenantId, dto.code);
        const barcode = await tx.barcode.create({
          data: { tenantId: auth.tenantId, variantId, code: dto.code },
        });
        await this.touchProduct(tx, auth.tenantId, variant.productId);
        await this.audit.record(tx, {
          tenantId: auth.tenantId,
          actorUserId: auth.userId,
          deviceId: auth.deviceId,
          action: 'barcode.added',
          entityType: 'variant',
          entityId: variantId,
          after: { code: dto.code },
          requestId: auth.requestId,
        });
        return { id: barcode.id, code: barcode.code };
      });
    } catch (e) {
      this.rethrowUnique(e);
      throw e;
    }
  }

  async removeBarcode(auth: AuthContext, variantId: string, barcodeId: string): Promise<void> {
    await this.prisma.withTenant(auth.tenantId, async (tx) => {
      const r = await tx.barcode.deleteMany({
        where: { id: barcodeId, variantId, tenantId: auth.tenantId },
      });
      if (r.count !== 1) throw new NotFoundException('Code-barres introuvable');
      const owner = await tx.productVariant.findFirst({
        where: { id: variantId, tenantId: auth.tenantId },
      });
      if (owner) await this.touchProduct(tx, auth.tenantId, owner.productId);
      await this.audit.record(tx, {
        tenantId: auth.tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        action: 'barcode.removed',
        entityType: 'variant',
        entityId: variantId,
        before: { barcodeId },
        requestId: auth.requestId,
      });
    });
  }

  // ───────────── Outils internes ─────────────

  /** Fait avancer le curseur de synchronisation du produit (appareils hors ligne). */
  private async touchProduct(tx: TenantTransaction, tenantId: string, productId: string) {
    await tx.product.updateMany({
      where: { id: productId, tenantId },
      data: { updatedAt: new Date() },
    });
  }

  private async createVariant(
    tx: TenantTransaction,
    tenantId: string,
    productId: string,
    v: VariantInputDto,
  ): Promise<string> {
    const sku = v.sku ?? `P${randomBytes(5).toString('hex').toUpperCase()}`;
    const variant = await tx.productVariant.create({
      data: {
        tenantId,
        productId,
        name: v.name ?? '',
        sku,
        costPrice: dec(v.costPrice ?? '0'),
        salePrice: dec(v.salePrice),
        wholesalePrice: v.wholesalePrice !== undefined ? dec(v.wholesalePrice) : null,
        promoPrice: v.promoPrice !== undefined ? dec(v.promoPrice) : null,
        minStock: dec(v.minStock ?? '0'),
      },
    });
    for (const code of v.barcodes ?? []) {
      await this.assertNotSaleUnitCode(tx, tenantId, code);
      await tx.barcode.create({ data: { tenantId, variantId: variant.id, code } });
    }
    return variant.id;
  }

  /** Un code déjà porté par un conditionnement (« boîte de 100 ») ne peut pas désigner l'article. */
  private async assertNotSaleUnitCode(tx: TenantTransaction, tenantId: string, code: string) {
    if (await tx.variantUnit.findFirst({ where: { tenantId, barcode: code } })) {
      throw conflict('barcode_taken', 'Ce code-barres existe déjà (conditionnement).');
    }
  }

  /** La vente au poids ou à la dimension exige une unité décimale. */
  private async assertUnitChange(
    tx: TenantTransaction,
    product: { id: string; tenantId: string; measureKind: string | null },
    unitId: string,
  ) {
    const unit = await tx.unit.findFirst({ where: { id: unitId, tenantId: product.tenantId } });
    if (!unit || unit.allowDecimal) return;
    const weighed = await tx.variantPlu.count({
      where: { tenantId: product.tenantId, variant: { productId: product.id } },
    });
    if (product.measureKind !== null || weighed > 0) {
      throw conflict(
        'decimal_unit_required',
        'Article vendu au poids ou à la dimension : une unité décimale est requise.',
      );
    }
  }

  /** Les identifiants référencés doivent appartenir à CE tenant (sinon 404, jamais de fuite). */
  private async assertReferences(
    tx: TenantTransaction,
    tenantId: string,
    refs: {
      categoryId?: string | null;
      brandId?: string | null;
      unitId?: string;
      supplierId?: string | null;
    },
  ): Promise<void> {
    const checks: Array<[string | null | undefined, () => Promise<unknown>, string]> = [
      [
        refs.categoryId,
        () => tx.category.findFirst({ where: { id: refs.categoryId!, tenantId } }),
        'Catégorie',
      ],
      [
        refs.brandId,
        () => tx.brand.findFirst({ where: { id: refs.brandId!, tenantId } }),
        'Marque',
      ],
      [refs.unitId, () => tx.unit.findFirst({ where: { id: refs.unitId!, tenantId } }), 'Unité'],
      [
        refs.supplierId,
        () => tx.supplier.findFirst({ where: { id: refs.supplierId!, tenantId } }),
        'Fournisseur',
      ],
    ];
    for (const [id, find, label] of checks) {
      if (id && !(await find())) throw new NotFoundException(`${label} introuvable`);
    }
  }

  private rethrowUnique(e: unknown): void {
    if (unique(e, 'sku')) throw conflict('sku_taken', 'Ce SKU existe déjà.');
    if (unique(e, 'code')) throw conflict('barcode_taken', 'Ce code-barres existe déjà.');
  }
}
