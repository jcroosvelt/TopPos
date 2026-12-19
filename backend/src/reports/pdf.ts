import type { ReportTable } from './report-types';

/**
 * PDF tabulaire minimal (A4 paysage, Helvetica standard, aucune dépendance). Le texte est converti en
 * Latin-1 (WinAnsi) ; un caractère hors Latin-1 devient « ? ». Largeurs de colonnes estimées à partir
 * du contenu (police à chasse moyenne), cellules tronquées avec « … » plutôt que débordantes.
 */
const W = 842;
const H = 595;
const MARGIN = 28;
const FS = 8;
const LEADING = 12;
const CHAR = FS * 0.5; // largeur moyenne estimée d'un caractère Helvetica

const latin1 = (s: string): string =>
  [...s].map((ch) => (ch.charCodeAt(0) <= 0xff ? ch : '?')).join('');

function pdfString(s: string): string {
  return `(${latin1(s)
    .replace(/\\/g, '\\\\')
    .replace(/\(/g, '\\(')
    .replace(/\)/g, '\\)')
    .replace(/[\r\n\t]/g, ' ')})`;
}

export function toPdf(t: ReportTable): Buffer {
  const cols = t.columns;
  const text = (r: Record<string, unknown>, k: string): string => {
    const v = r[k];
    return v === null || v === undefined ? '' : String(v);
  };
  const body = [
    ...t.rows,
    ...(Object.keys(t.totals).length > 0 ? [{ ...t.totals, [cols[0].key]: 'Total' }] : []),
  ];
  // Largeur de chaque colonne : plus long contenu (borné), puis mise à l'échelle sur la largeur utile.
  const natural = cols.map((c) =>
    Math.min(
      40,
      Math.max(c.label.length, ...body.slice(0, 200).map((r) => text(r, c.key).length), 4),
    ),
  );
  const usable = W - 2 * MARGIN;
  const sum = natural.reduce((a, b) => a + b, 0);
  const widths = natural.map((n) => (n / sum) * usable);
  const x0: number[] = [];
  widths.reduce((acc, w, i) => ((x0[i] = acc), acc + w), MARGIN);
  const right = (i: number) => cols[i].type !== 'text';

  const fit = (s: string, w: number): string => {
    const max = Math.max(1, Math.floor((w - 4) / CHAR));
    return s.length <= max ? s : `${s.slice(0, Math.max(1, max - 1))}…`;
  };

  const pages: string[] = [];
  let ops: string[] = [];
  let y = H - MARGIN;
  const line = (i: number, s: string, yy: number, bold: boolean) => {
    const str = fit(latin1(s), widths[i]);
    const w = str.length * CHAR;
    const x = right(i) ? x0[i] + widths[i] - 2 - w : x0[i] + 2;
    ops.push(
      `BT /${bold ? 'F2' : 'F1'} ${FS} Tf ${x.toFixed(1)} ${yy.toFixed(1)} Td ${pdfString(str)} Tj ET`,
    );
  };
  const header = () => {
    ops.push(`BT /F2 13 Tf ${MARGIN} ${H - MARGIN} Td ${pdfString(t.title)} Tj ET`);
    const period = `Période : ${t.period.from ?? '…'} → ${t.period.to ?? '…'}   Devise : ${t.currency}`;
    ops.push(`BT /F1 8 Tf ${MARGIN} ${H - MARGIN - 14} Td ${pdfString(period)} Tj ET`);
    y = H - MARGIN - 34;
    cols.forEach((c, i) => line(i, c.label, y, true));
    ops.push(`${MARGIN} ${y - 3} m ${W - MARGIN} ${y - 3} l S`);
    y -= LEADING + 2;
  };
  const flush = () => {
    pages.push(ops.join('\n'));
    ops = [];
  };
  header();
  body.forEach((r, ri) => {
    if (y < MARGIN + 30) {
      flush();
      header();
    }
    const isTotal = ri === t.rows.length && Object.keys(t.totals).length > 0;
    cols.forEach((c, i) => line(i, text(r, c.key), y, isTotal));
    y -= LEADING;
  });
  if (t.truncated) {
    ops.push(
      `BT /F1 8 Tf ${MARGIN} ${y - 6} Td ${pdfString('Résultat tronqué (limite de lignes atteinte).')} Tj ET`,
    );
    y -= LEADING;
  }
  for (const n of t.notes) {
    if (y < MARGIN + 14) {
      flush();
      y = H - MARGIN;
    }
    ops.push(`BT /F1 7 Tf ${MARGIN} ${y - 6} Td ${pdfString(`• ${n}`.slice(0, 190))} Tj ET`);
    y -= 10;
  }
  flush();

  // Assemblage : 1 catalogue, 2 pages, 3 police, 4 police grasse, puis (contenu, page) par page.
  const objects: string[] = [];
  objects[1] = '<< /Type /Catalog /Pages 2 0 R >>';
  const pageIds = pages.map((_, i) => 5 + i * 2 + 1);
  objects[2] = `<< /Type /Pages /Kids [${pageIds.map((id) => `${id} 0 R`).join(' ')}] /Count ${pages.length} >>`;
  objects[3] = '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>';
  objects[4] =
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>';
  pages.forEach((content, i) => {
    const contentId = 5 + i * 2;
    const bytes = Buffer.from(content, 'latin1');
    objects[contentId] = `<< /Length ${bytes.length} >>\nstream\n${content}\nendstream`;
    objects[contentId + 1] =
      `<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${W} ${H}] /Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> /Contents ${contentId} 0 R >>`;
  });
  let out = '%PDF-1.4\n';
  const offsets: number[] = [];
  for (let id = 1; id < objects.length; id++) {
    offsets[id] = Buffer.byteLength(out, 'latin1');
    out += `${id} 0 obj\n${objects[id]}\nendobj\n`;
  }
  const xref = Buffer.byteLength(out, 'latin1');
  out += `xref\n0 ${objects.length}\n0000000000 65535 f \n`;
  for (let id = 1; id < objects.length; id++)
    out += `${String(offsets[id]).padStart(10, '0')} 00000 n \n`;
  out += `trailer\n<< /Size ${objects.length} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF\n`;
  return Buffer.from(out, 'latin1');
}
