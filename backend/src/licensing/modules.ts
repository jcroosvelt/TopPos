/** Modules généraux activables par installation. Les modules « de base » sont toujours inclus. */
export const GENERAL_MODULES = {
  loyalty: 'Fidélité',
  multi_currency: 'Multi-devises',
  purchase_orders: 'Bons de commande',
  exports: 'Exports XLSX/PDF',
} as const;

/** Extensions sectorielles (ADR-017) : jamais activées d'office, la caisse standard reste légère. */
export const SECTOR_MODULES = {
  boutique: 'Boutique (tailles, couleurs, variantes)',
  supermarket: 'Supermarché (rayons, balance, scan rapide)',
  restaurant: 'Restaurant (tables, commandes, cuisine)',
  pharmacy: 'Pharmacie (lots, péremption, traçabilité)',
  hardware: 'Quincaillerie (conditionnements, dimensions)',
  wholesale: 'Grossiste (prix par quantité, tarifs de gros)',
} as const;

export const OPTIONAL_MODULES = { ...GENERAL_MODULES, ...SECTOR_MODULES } as const;

export type SectorModule = keyof typeof SECTOR_MODULES;
export type OptionalModule = keyof typeof OPTIONAL_MODULES;
export const GENERAL_MODULE_CODES = Object.keys(GENERAL_MODULES) as OptionalModule[];
export const SECTOR_MODULE_CODES = Object.keys(SECTOR_MODULES) as SectorModule[];
export const OPTIONAL_MODULE_CODES = Object.keys(OPTIONAL_MODULES) as OptionalModule[];
