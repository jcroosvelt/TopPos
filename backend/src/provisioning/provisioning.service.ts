import { ConflictException, Injectable } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { randomUUID } from 'node:crypto';
import { SYSTEM_ROLES } from '../access/catalog';
import { AuditService } from '../audit/audit.service';
import { PasswordService } from '../auth/password.service';
import { PrismaService } from '../prisma/prisma.service';

export interface ProvisionTenantInput {
  slug: string;
  legalName: string;
  baseCurrency: string;
  ownerEmail: string;
  ownerFullName: string;
  timezone?: string;
  locale?: string;
  firstBranchName?: string;
}

export interface ProvisionTenantResult {
  tenantId: string;
  slug: string;
  ownerUserId: string;
  /** Mot de passe temporaire : affiché une seule fois, jamais stocké en clair. */
  temporaryPassword: string;
}

const SLUG = /^[a-z0-9]+(-[a-z0-9]+)*$/;

/**
 * Création d'une entreprise cliente. Réservée à l'éditeur de la plateforme (pas d'inscription
 * publique) : appelée par le script `provision:tenant`, jamais exposée en HTTP dans cette phase.
 */
@Injectable()
export class ProvisioningService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly passwords: PasswordService,
    private readonly audit: AuditService,
  ) {}

  async provisionTenant(input: ProvisionTenantInput): Promise<ProvisionTenantResult> {
    const slug = input.slug.trim().toLowerCase();
    const email = input.ownerEmail.trim().toLowerCase();
    if (!SLUG.test(slug) || slug.length > 63) {
      throw new Error('Code entreprise invalide (minuscules, chiffres et tirets, 63 max).');
    }
    if (!/^[A-Z]{3}$/.test(input.baseCurrency)) {
      throw new Error('Devise invalide : code ISO 4217 en majuscules attendu (ex. USD).');
    }
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) throw new Error('E-mail propriétaire invalide.');

    const tenantId = randomUUID();
    const temporaryPassword = this.passwords.generateTemporary();
    const passwordHash = await this.passwords.hash(temporaryPassword);

    try {
      const ownerUserId = await this.prisma.withTenant(tenantId, async (tx) => {
        await tx.tenant.create({ data: { id: tenantId, slug, legalName: input.legalName.trim() } });
        const business = await tx.business.create({
          data: {
            tenantId,
            name: input.legalName.trim(),
            baseCurrency: input.baseCurrency,
            timezone: input.timezone ?? 'UTC',
            locale: input.locale ?? 'fr',
          },
        });
        await tx.branch.create({
          data: {
            tenantId,
            businessId: business.id,
            code: 'PRINCIPALE',
            name: input.firstBranchName?.trim() || 'Succursale principale',
          },
        });

        // Unités de base ; l'entreprise peut en ajouter ou les désactiver.
        await tx.unit.createMany({
          data: [
            { tenantId, code: 'pce', name: 'Pièce', allowDecimal: false },
            { tenantId, code: 'kg', name: 'Kilogramme', allowDecimal: true },
            { tenantId, code: 'l', name: 'Litre', allowDecimal: true },
            { tenantId, code: 'm', name: 'Mètre', allowDecimal: true },
          ],
        });

        // Moyens de paiement de base (saisie manuelle : aucune confirmation automatique de prestataire).
        await tx.paymentMethod.createMany({
          data: [
            { tenantId, code: 'cash', name: 'Espèces', kind: 'cash' },
            { tenantId, code: 'card', name: 'Carte', kind: 'card' },
            { tenantId, code: 'moncash', name: 'MonCash', kind: 'mobile' },
            { tenantId, code: 'natcash', name: 'NatCash', kind: 'mobile' },
            { tenantId, code: 'transfer', name: 'Virement', kind: 'transfer' },
            { tenantId, code: 'other', name: 'Autre moyen', kind: 'other' },
          ],
        });

        const permissions = await tx.permission.findMany();
        const permissionId = new Map(permissions.map((p) => [p.code, p.id]));
        let ownerRoleId = '';
        for (const def of SYSTEM_ROLES) {
          const role = await tx.role.create({
            data: { tenantId, code: def.code, name: def.name, isSystem: true },
          });
          if (def.code === 'owner') ownerRoleId = role.id;
          await tx.rolePermission.createMany({
            data: def.permissions.map((code) => {
              const id = permissionId.get(code);
              if (!id) throw new Error(`Permission absente du catalogue en base : ${code}`);
              return { tenantId, roleId: role.id, permissionId: id };
            }),
          });
        }

        const user = await tx.user.create({
          data: {
            tenantId,
            email,
            passwordHash,
            fullName: input.ownerFullName.trim(),
            mustChangePassword: true,
          },
        });
        await tx.membership.create({
          data: {
            tenantId,
            userId: user.id,
            roleId: ownerRoleId,
            branchId: null, // le propriétaire n'est rattaché à aucune succursale : accès à toutes
            status: 'active',
          },
        });
        await this.audit.record(tx, {
          tenantId,
          action: 'tenant.provisioned',
          entityType: 'tenant',
          entityId: tenantId,
          after: { slug, baseCurrency: input.baseCurrency, ownerUserId: user.id },
        });
        return user.id;
      });
      return { tenantId, slug, ownerUserId, temporaryPassword };
    } catch (error) {
      if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === 'P2002') {
        throw new ConflictException('Code entreprise ou e-mail déjà utilisé.');
      }
      throw error;
    }
  }
}
