import { Injectable, NotFoundException } from '@nestjs/common';
import { randomBytes } from 'node:crypto';
import { AuditService } from '../../audit/audit.service';
import type { AuthContext } from '../../auth/auth.types';
import { dec, moneyOut, qtyOut } from '../../common/decimal';
import { PrismaService, TenantTransaction } from '../../prisma/prisma.service';
import { assertBranch, conflict, fail, isUnique } from '../sector-support';
import { SetVariantOptionsDto, VariantMatrixDto } from '../sector.dto';

type Options = Array<{ name: string; value: string }>;

const MAX_COMBINATIONS = 200;
const signature = (o: Options): string =>
  JSON.stringify(
    o
      .map((x) => [x.name.trim().toLowerCase(), x.value.trim().toLowerCase()])
      .sort((a, b) => a[0].localeCompare(b[0])),
  );

/** Boutique : tailles, couleurs et autres caractéristiques, croisées en variantes. */
@Injectable()
export class BoutiqueService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
  ) {}

  /** Grille des variantes avec leur stock (une succursale, ou toutes celles accessibles). */
  async matrix(auth: AuthContext, productId: string, branchId?: string) {
    if (branchId) assertBranch(auth, branchId);
    return this.prisma.withTenant(auth.tenantId, (tx) =>
      this.matrixIn(tx, auth, productId, branchId),
    );
  }

  private async matrixIn(
    tx: TenantTransaction,
    auth: AuthContext,
    productId: string,
    branchId?: string,
  ) {
    const branch = branchId ?? auth.branchId ?? undefined;
    const product = await tx.product.findFirst({
      where: { tenantId: auth.tenantId, id: productId },
      include: {
        variants: {
          orderBy: [{ createdAt: 'asc' }, { sku: 'asc' }],
          include: {
            options: { orderBy: { name: 'asc' } },
            inventories: { where: branch ? { branchId: branch } : {} },
          },
        },
      },
    });
    if (!product) throw new NotFoundException('Produit introuvable');
    const axes = new Map<string, string[]>();
    for (const v of product.variants) {
      for (const o of v.options) {
        const values = axes.get(o.name) ?? [];
        if (!values.includes(o.value)) axes.set(o.name, [...values, o.value]);
      }
    }
    return {
      productId: product.id,
      name: product.name,
      axes: [...axes].map(([name, values]) => ({ name, values })),
      variants: product.variants.map((v) => ({
        id: v.id,
        name: v.name,
        sku: v.sku,
        salePrice: moneyOut(v.salePrice),
        isActive: v.isActive,
        options: v.options.map((o) => ({ name: o.name, value: o.value })),
        stock: qtyOut(v.inventories.reduce((a, i) => a.plus(i.quantity), dec(0))),
      })),
    };
  }

  /** Crée les combinaisons manquantes ; celles qui existent déjà ne sont pas touchées. */
  async generate(auth: AuthContext, productId: string, dto: VariantMatrixDto) {
    const axes = dto.axes.map((a) => ({
      name: a.name.trim(),
      values: a.values.map((v) => v.trim()),
    }));
    if (axes.some((a) => !a.name || a.values.some((v) => !v))) {
      throw fail('invalid_axis', 'Nom ou valeur de caractéristique vide.');
    }
    if (new Set(axes.map((a) => a.name.toLowerCase())).size !== axes.length) {
      throw fail('duplicate_axis', 'Une caractéristique ne peut figurer qu’une fois.');
    }
    const count = axes.reduce((a, x) => a * x.values.length, 1);
    if (count > MAX_COMBINATIONS) {
      throw fail('too_many_variants', `${count} combinaisons : ${MAX_COMBINATIONS} au maximum.`);
    }
    let combos: Options[] = [[]];
    for (const a of axes) {
      combos = combos.flatMap((c) => a.values.map((value) => [...c, { name: a.name, value }]));
    }
    try {
      return await this.prisma.withTenant(auth.tenantId, async (tx) => {
        const tenantId = auth.tenantId;
        // Verrou du produit : deux générations simultanées ne créent pas de doublons.
        const locked = await tx.$queryRaw<Array<{ id: string }>>`
          SELECT id FROM products WHERE id = ${productId}::uuid
            AND tenant_id = ${tenantId}::uuid FOR UPDATE`;
        if (locked.length === 0) throw new NotFoundException('Produit introuvable');
        const existing = await tx.productVariant.findMany({
          where: { tenantId, productId },
          include: { options: true, inventories: true },
        });
        const known = new Set(existing.map((v) => signature(v.options)));
        let created = 0;
        for (const combo of combos) {
          if (known.has(signature(combo))) continue;
          known.add(signature(combo));
          const suffix = randomBytes(3).toString('hex').toUpperCase();
          const variant = await tx.productVariant.create({
            data: {
              tenantId,
              productId,
              name: combo.map((o) => o.value).join(' / '),
              sku: `${dto.skuPrefix ?? 'V'}-${suffix}`,
              salePrice: dec(dto.salePrice),
              costPrice: dec(dto.costPrice ?? '0'),
            },
          });
          await tx.variantOption.createMany({
            data: combo.map((o) => ({ tenantId, variantId: variant.id, ...o })),
          });
          created += 1;
        }
        if (dto.replaceDefault) {
          for (const v of existing.filter((x) => x.options.length === 0 && x.isActive)) {
            if (v.inventories.some((i) => i.quantity.gt(0))) {
              throw conflict(
                'default_variant_has_stock',
                `La variante « ${v.name || v.sku} » a encore du stock : videz-la d'abord.`,
              );
            }
            await tx.productVariant.updateMany({
              where: { tenantId, id: v.id },
              data: { isActive: false, version: { increment: 1 } },
            });
          }
        }
        await tx.product.updateMany({
          where: { tenantId, id: productId },
          data: { updatedAt: new Date() },
        });
        await this.audit.record(tx, {
          tenantId,
          actorUserId: auth.userId,
          deviceId: auth.deviceId,
          action: 'variant.matrix_generated',
          entityType: 'product',
          entityId: productId,
          after: { axes: axes.map((a) => a.name), created, skipped: combos.length - created },
          requestId: auth.requestId,
        });
        return {
          created,
          skipped: combos.length - created,
          ...(await this.matrixIn(tx, auth, productId)),
        };
      });
    } catch (e) {
      if (isUnique(e)) throw conflict('sku_taken', 'SKU déjà utilisé : réessayez.');
      throw e;
    }
  }

  /** Corrige les caractéristiques d'une variante existante. */
  async setOptions(auth: AuthContext, variantId: string, dto: SetVariantOptionsDto) {
    const options = dto.options.map((o) => ({ name: o.name.trim(), value: o.value.trim() }));
    if (new Set(options.map((o) => o.name.toLowerCase())).size !== options.length) {
      throw fail('duplicate_axis', 'Une caractéristique ne peut figurer qu’une fois.');
    }
    return this.prisma.withTenant(auth.tenantId, async (tx) => {
      const tenantId = auth.tenantId;
      const variant = await tx.productVariant.findFirst({
        where: { tenantId, id: variantId },
        include: { options: true },
      });
      if (!variant) throw new NotFoundException('Article introuvable');
      const siblings = await tx.productVariant.findMany({
        where: { tenantId, productId: variant.productId, NOT: { id: variantId } },
        include: { options: true },
      });
      if (options.length && siblings.some((s) => signature(s.options) === signature(options))) {
        throw conflict('variant_exists', 'Une autre variante a déjà ces caractéristiques.');
      }
      await tx.variantOption.deleteMany({ where: { tenantId, variantId } });
      await tx.variantOption.createMany({
        data: options.map((o) => ({ tenantId, variantId, ...o })),
      });
      await this.audit.record(tx, {
        tenantId,
        actorUserId: auth.userId,
        deviceId: auth.deviceId,
        action: 'variant.options_changed',
        entityType: 'variant',
        entityId: variantId,
        before: { options: variant.options.map((o) => `${o.name}: ${o.value}`) },
        after: { options: options.map((o) => `${o.name}: ${o.value}`) },
        requestId: auth.requestId,
      });
      return { variantId, options };
    });
  }
}
