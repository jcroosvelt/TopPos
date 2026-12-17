import { ConflictException, Injectable, NotFoundException } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { AuditService } from '../audit/audit.service';
import type { AuthContext } from '../auth/auth.types';
import { PrismaService } from '../prisma/prisma.service';
import {
  CreateBrandDto,
  CreateCategoryDto,
  CreateSupplierDto,
  CreateUnitDto,
  UpdateBrandDto,
  UpdateCategoryDto,
  UpdateSupplierDto,
  UpdateUnitDto,
} from './dto/reference.dto';

const conflict = (code: string, message: string) => new ConflictException({ code, message });
const staleVersion = () =>
  conflict('version_conflict', "L'élément a été modifié entre-temps. Rechargez puis réessayez.");

function isUniqueViolation(error: unknown): boolean {
  return error instanceof Prisma.PrismaClientKnownRequestError && error.code === 'P2002';
}

/** Données de référence du catalogue : unités, catégories, marques, fournisseurs. */
@Injectable()
export class ReferenceService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
  ) {}

  private log(
    auth: AuthContext,
    tx: Prisma.TransactionClient,
    action: string,
    entityType: string,
    entityId: string,
    before: Prisma.InputJsonValue | undefined,
    after: Prisma.InputJsonValue,
  ) {
    return this.audit.record(tx, {
      tenantId: auth.tenantId,
      actorUserId: auth.userId,
      deviceId: auth.deviceId,
      action,
      entityType,
      entityId,
      before,
      after,
      requestId: auth.requestId,
    });
  }

  // ───────────── Unités ─────────────
  listUnits(auth: AuthContext) {
    return this.prisma.withTenant(auth.tenantId, (tx) =>
      tx.unit.findMany({ where: { tenantId: auth.tenantId }, orderBy: { code: 'asc' } }),
    );
  }

  async createUnit(auth: AuthContext, dto: CreateUnitDto) {
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const unit = await tx.unit.create({
          data: {
            tenantId: auth.tenantId,
            code: dto.code,
            name: dto.name.trim(),
            allowDecimal: dto.allowDecimal ?? false,
          },
        });
        await this.log(auth, tx, 'unit.created', 'unit', unit.id, undefined, { code: unit.code });
        return unit;
      });
    } catch (e) {
      if (isUniqueViolation(e)) throw conflict('unit_code_taken', 'Ce code existe déjà.');
      throw e;
    }
  }

  updateUnit(auth: AuthContext, id: string, dto: UpdateUnitDto) {
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const r = await tx.unit.updateMany({
        where: { id, tenantId: auth.tenantId, version: dto.version },
        data: {
          ...(dto.name !== undefined ? { name: dto.name.trim() } : {}),
          ...(dto.isActive !== undefined ? { isActive: dto.isActive } : {}),
          version: { increment: 1 },
        },
      });
      if (r.count !== 1)
        await this.explain(tx.unit.findFirst({ where: { id, tenantId: auth.tenantId } }));
      const unit = await tx.unit.findUniqueOrThrow({ where: { id } });
      await this.log(auth, tx, 'unit.updated', 'unit', id, undefined, {
        name: unit.name,
        isActive: unit.isActive,
      });
      return unit;
    });
  }

  // ───────────── Catégories ─────────────
  listCategories(auth: AuthContext) {
    return this.prisma.withTenant(auth.tenantId, (tx) =>
      tx.category.findMany({ where: { tenantId: auth.tenantId }, orderBy: { name: 'asc' } }),
    );
  }

  async createCategory(auth: AuthContext, dto: CreateCategoryDto) {
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        if (dto.parentId) {
          const parent = await tx.category.findFirst({
            where: { id: dto.parentId, tenantId: auth.tenantId },
          });
          if (!parent) throw new NotFoundException('Catégorie parente introuvable');
        }
        const category = await tx.category.create({
          data: { tenantId: auth.tenantId, name: dto.name.trim(), parentId: dto.parentId ?? null },
        });
        await this.log(auth, tx, 'category.created', 'category', category.id, undefined, {
          name: category.name,
        });
        return category;
      });
    } catch (e) {
      if (isUniqueViolation(e)) throw conflict('category_name_taken', 'Ce nom existe déjà.');
      throw e;
    }
  }

  async updateCategory(auth: AuthContext, id: string, dto: UpdateCategoryDto) {
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const r = await tx.category.updateMany({
          where: { id, tenantId: auth.tenantId, version: dto.version },
          data: {
            ...(dto.name !== undefined ? { name: dto.name.trim() } : {}),
            ...(dto.isActive !== undefined ? { isActive: dto.isActive } : {}),
            version: { increment: 1 },
          },
        });
        if (r.count !== 1) {
          await this.explain(tx.category.findFirst({ where: { id, tenantId: auth.tenantId } }));
        }
        const category = await tx.category.findUniqueOrThrow({ where: { id } });
        await this.log(auth, tx, 'category.updated', 'category', id, undefined, {
          name: category.name,
          isActive: category.isActive,
        });
        return category;
      });
    } catch (e) {
      if (isUniqueViolation(e)) throw conflict('category_name_taken', 'Ce nom existe déjà.');
      throw e;
    }
  }

  // ───────────── Marques ─────────────
  listBrands(auth: AuthContext) {
    return this.prisma.withTenant(auth.tenantId, (tx) =>
      tx.brand.findMany({ where: { tenantId: auth.tenantId }, orderBy: { name: 'asc' } }),
    );
  }

  async createBrand(auth: AuthContext, dto: CreateBrandDto) {
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const brand = await tx.brand.create({
          data: { tenantId: auth.tenantId, name: dto.name.trim() },
        });
        await this.log(auth, tx, 'brand.created', 'brand', brand.id, undefined, {
          name: brand.name,
        });
        return brand;
      });
    } catch (e) {
      if (isUniqueViolation(e)) throw conflict('brand_name_taken', 'Ce nom existe déjà.');
      throw e;
    }
  }

  async updateBrand(auth: AuthContext, id: string, dto: UpdateBrandDto) {
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const r = await tx.brand.updateMany({
          where: { id, tenantId: auth.tenantId, version: dto.version },
          data: {
            ...(dto.name !== undefined ? { name: dto.name.trim() } : {}),
            ...(dto.isActive !== undefined ? { isActive: dto.isActive } : {}),
            version: { increment: 1 },
          },
        });
        if (r.count !== 1) {
          await this.explain(tx.brand.findFirst({ where: { id, tenantId: auth.tenantId } }));
        }
        const brand = await tx.brand.findUniqueOrThrow({ where: { id } });
        await this.log(auth, tx, 'brand.updated', 'brand', id, undefined, {
          name: brand.name,
          isActive: brand.isActive,
        });
        return brand;
      });
    } catch (e) {
      if (isUniqueViolation(e)) throw conflict('brand_name_taken', 'Ce nom existe déjà.');
      throw e;
    }
  }

  // ───────────── Fournisseurs ─────────────
  listSuppliers(auth: AuthContext) {
    return this.prisma.withTenant(auth.tenantId, (tx) =>
      tx.supplier.findMany({ where: { tenantId: auth.tenantId }, orderBy: { name: 'asc' } }),
    );
  }

  async createSupplier(auth: AuthContext, dto: CreateSupplierDto) {
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const supplier = await tx.supplier.create({
          data: {
            tenantId: auth.tenantId,
            name: dto.name.trim(),
            phone: dto.phone,
            email: dto.email?.toLowerCase(),
            address: dto.address,
            notes: dto.notes,
          },
        });
        await this.log(auth, tx, 'supplier.created', 'supplier', supplier.id, undefined, {
          name: supplier.name,
        });
        return supplier;
      });
    } catch (e) {
      if (isUniqueViolation(e)) throw conflict('supplier_name_taken', 'Ce nom existe déjà.');
      throw e;
    }
  }

  async updateSupplier(auth: AuthContext, id: string, dto: UpdateSupplierDto) {
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const r = await tx.supplier.updateMany({
          where: { id, tenantId: auth.tenantId, version: dto.version },
          data: {
            ...(dto.name !== undefined ? { name: dto.name.trim() } : {}),
            ...(dto.phone !== undefined ? { phone: dto.phone } : {}),
            ...(dto.email !== undefined ? { email: dto.email.toLowerCase() } : {}),
            ...(dto.address !== undefined ? { address: dto.address } : {}),
            ...(dto.notes !== undefined ? { notes: dto.notes } : {}),
            ...(dto.isActive !== undefined ? { isActive: dto.isActive } : {}),
            version: { increment: 1 },
          },
        });
        if (r.count !== 1) {
          await this.explain(tx.supplier.findFirst({ where: { id, tenantId: auth.tenantId } }));
        }
        const supplier = await tx.supplier.findUniqueOrThrow({ where: { id } });
        await this.log(auth, tx, 'supplier.updated', 'supplier', id, undefined, {
          name: supplier.name,
          isActive: supplier.isActive,
        });
        return supplier;
      });
    } catch (e) {
      if (isUniqueViolation(e)) throw conflict('supplier_name_taken', 'Ce nom existe déjà.');
      throw e;
    }
  }

  /** Mise à jour sans effet : l'élément n'existe pas (404) ou la version est périmée (409). */
  private async explain(lookup: Promise<unknown>): Promise<never> {
    if (!(await lookup)) throw new NotFoundException('Élément introuvable');
    throw staleVersion();
  }
}
