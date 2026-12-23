/**
 * Étiquette de balance EAN-13 : `PP AAAAA QQQQQ C` — préfixe (20 à 29), code article, poids, clé.
 * La caisse Flutter décode la même structure hors ligne (`mobile/lib/features/sectors`).
 */
export function ean13CheckDigit(first12: string): number {
  let sum = 0;
  for (let i = 0; i < 12; i += 1) sum += Number(first12[i]) * (i % 2 === 0 ? 1 : 3);
  return (10 - (sum % 10)) % 10;
}

export interface ScaleLabel {
  plu: string;
  /** Quantité en unité de base, 3 décimales. */
  quantity: string;
}

export type ScaleParse = { ok: true; label: ScaleLabel } | { ok: false; reason: string } | null;

/** `null` : ce n'est pas une étiquette de balance configurée. */
export function parseScaleBarcode(
  code: string,
  formats: ReadonlyArray<{ prefix: string; decimals: number }>,
): ScaleParse {
  if (!/^\d{13}$/.test(code)) return null;
  const format = formats.find((f) => code.startsWith(f.prefix));
  if (!format) return null;
  if (ean13CheckDigit(code.slice(0, 12)) !== Number(code[12])) {
    return { ok: false, reason: 'Clé de contrôle incorrecte : rescannez l’étiquette.' };
  }
  const milli = Number(code.slice(7, 12)) * 10 ** (3 - format.decimals);
  if (milli === 0) return { ok: false, reason: 'Étiquette de poids nul.' };
  const quantity = `${Math.floor(milli / 1000)}.${String(milli % 1000).padStart(3, '0')}`;
  return { ok: true, label: { plu: code.slice(2, 7), quantity } };
}
