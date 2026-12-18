import type { ReportCell, ReportTable } from './report-types';

/**
 * Neutralise l'injection de formules des tableurs : une cellule texte qui commence par
 * `=`, `+`, `-`, `@`, tabulation ou retour chariot est préfixée d'une apostrophe.
 * Les nombres natifs ne sont pas touchés (un montant négatif reste lisible).
 */
function cell(value: ReportCell): string {
  if (value === null || value === undefined) return '';
  let s = String(value);
  if (typeof value === 'string' && /^[=+\-@\t\r]/.test(s)) s = `'${s}`;
  return /[";\n\r]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
}

/** CSV UTF-8 avec BOM (Excel), séparateur « ; » (usage francophone), fins de ligne CRLF. */
export function toCsv(table: ReportTable): string {
  const head = table.columns.map((c) => cell(c.label)).join(';');
  const lines = table.rows.map((r) => table.columns.map((c) => cell(r[c.key] ?? null)).join(';'));
  return `\uFEFF${[head, ...lines].join('\r\n')}\r\n`;
}
