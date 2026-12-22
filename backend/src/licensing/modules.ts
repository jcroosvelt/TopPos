/** Modules contractuels activables par installation. Les modules « de base » sont toujours inclus. */
export const OPTIONAL_MODULES = {
  loyalty: 'Fidélité',
  multi_currency: 'Multi-devises',
  purchase_orders: 'Bons de commande',
  exports: 'Exports XLSX/PDF',
} as const;

export type OptionalModule = keyof typeof OPTIONAL_MODULES;
export const OPTIONAL_MODULE_CODES = Object.keys(OPTIONAL_MODULES) as OptionalModule[];
