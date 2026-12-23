/**
 * Catalogue des permissions et rôles système.
 * Les permissions sont des données de référence insérées par migration (table `permissions`) ;
 * ce fichier doit rester identique à la migration (vérifié par test d'intégration).
 */
export const PERMISSIONS = [
  'sales.view',
  'sales.create',
  'sales.refund',
  'sales.cancel',
  'sales.discount',
  'products.view',
  'products.create',
  'products.edit',
  'products.edit_price',
  'inventory.view',
  'inventory.adjust',
  'purchases.manage',
  'expenses.manage',
  'customers.manage',
  'customers.view',
  'sales.credit',
  'cash.manage',
  'reports.view',
  'users.manage',
  'roles.manage',
  'branches.manage',
  'devices.manage',
  'settings.manage',
  'audit.view',
  'kitchen.manage',
] as const;

export type PermissionCode = (typeof PERMISSIONS)[number];

export function isPermissionCode(value: string): value is PermissionCode {
  return (PERMISSIONS as readonly string[]).includes(value);
}

export interface SystemRoleDefinition {
  code: string;
  name: string;
  permissions: readonly PermissionCode[];
}

const except = (excluded: PermissionCode[]): PermissionCode[] =>
  PERMISSIONS.filter((p) => !excluded.includes(p));

/**
 * Rôles créés pour chaque entreprise à son installation (master prompt §6.2).
 * Ce sont des valeurs par défaut : un administrateur peut les ajuster, SAUF `owner`.
 * Le rôle « Super administrateur de plateforme » n'existe pas ici : il appartient à l'éditeur
 * et n'est jamais attribuable dans un tenant (Phase 7).
 */
export const SYSTEM_ROLES: readonly SystemRoleDefinition[] = [
  { code: 'owner', name: 'Propriétaire', permissions: PERMISSIONS },
  { code: 'admin', name: 'Administrateur', permissions: except(['roles.manage']) },
  {
    code: 'manager',
    name: 'Manager',
    permissions: [
      'sales.view',
      'sales.create',
      'sales.refund',
      'sales.cancel',
      'sales.discount',
      'products.view',
      'products.create',
      'products.edit',
      'products.edit_price',
      'inventory.view',
      'inventory.adjust',
      'purchases.manage',
      'expenses.manage',
      'customers.manage',
      'customers.view',
      'sales.credit',
      'cash.manage',
      'reports.view',
      'devices.manage',
      'kitchen.manage',
    ],
  },
  {
    code: 'cashier',
    name: 'Caissier',
    permissions: ['sales.view', 'sales.create', 'products.view', 'customers.view', 'cash.manage'],
  },
  {
    code: 'storekeeper',
    name: 'Magasinier',
    permissions: [
      'products.view',
      'products.create',
      'products.edit',
      'inventory.view',
      'inventory.adjust',
      'purchases.manage',
    ],
  },
  {
    code: 'accountant',
    name: 'Comptable',
    permissions: [
      'sales.view',
      'reports.view',
      'expenses.manage',
      'purchases.manage',
      'customers.view',
    ],
  },
  {
    code: 'waiter',
    name: 'Serveur',
    permissions: ['sales.view', 'sales.create', 'products.view', 'kitchen.manage'],
  },
];

export const OWNER_ROLE_CODE = 'owner';
