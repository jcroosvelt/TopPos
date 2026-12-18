export type ReportCell = string | number | boolean | null;

export interface ReportColumn {
  key: string;
  label: string;
  /** `money` et `quantity` sont des chaînes décimales exactes ; `text` et `integer` sinon. */
  type: 'text' | 'money' | 'quantity' | 'integer';
}

/** Forme commune de tous les rapports : lisible par l'application et exportable en CSV. */
export interface ReportTable {
  title: string;
  currency: string;
  period: { from: string | null; to: string | null; branchId: string | null };
  columns: ReportColumn[];
  rows: Array<Record<string, ReportCell>>;
  /** Totaux sur les lignes retournées, mêmes clés que les colonnes. */
  totals: Record<string, ReportCell>;
  /** Vrai si la limite de lignes a tronqué le résultat. */
  truncated: boolean;
  notes: string[];
}

export const MAX_ROWS = 5000;
