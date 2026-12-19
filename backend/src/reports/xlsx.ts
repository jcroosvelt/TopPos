import { strToU8, zipSync } from 'fflate';
import type { ReportTable } from './report-types';

/** Retire les caractères de contrôle interdits en XML 1.0, puis échappe le balisage. */
const esc = (s: string): string =>
  [...s]
    .filter((ch) => {
      const c = ch.charCodeAt(0);
      return c >= 0x20 || c === 0x09 || c === 0x0a || c === 0x0d;
    })
    .join('')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');

/** Lettre(s) de colonne : 0 → A, 26 → AA. */
function colName(i: number): string {
  let n = i;
  let s = '';
  do {
    s = String.fromCharCode(65 + (n % 26)) + s;
    n = Math.floor(n / 26) - 1;
  } while (n >= 0);
  return s;
}

/**
 * Classeur XLSX minimal (une feuille). Les montants et quantités sont écrits comme nombres à partir de
 * leur chaîne décimale exacte (aucun calcul en virgule flottante côté serveur) ; le texte est en
 * « inline string », jamais interprété comme une formule.
 */
export function toXlsx(t: ReportTable): Buffer {
  const numeric = new Set(t.columns.filter((c) => c.type !== 'text').map((c) => c.key));
  const cell = (ref: string, key: string, v: unknown, header = false): string => {
    if (v === null || v === undefined || v === '') return `<c r="${ref}"/>`;
    if (!header && numeric.has(key) && /^-?\d+(\.\d+)?$/.test(String(v))) {
      return `<c r="${ref}"><v>${String(v)}</v></c>`;
    }
    return `<c r="${ref}" t="inlineStr"${header ? ' s="1"' : ''}><is><t xml:space="preserve">${esc(String(v))}</t></is></c>`;
  };
  const rows: string[] = [];
  rows.push(
    `<row r="1">${t.columns.map((c, i) => cell(`${colName(i)}1`, c.key, c.label, true)).join('')}</row>`,
  );
  t.rows.forEach((r, ri) => {
    const n = ri + 2;
    rows.push(
      `<row r="${n}">${t.columns.map((c, i) => cell(`${colName(i)}${n}`, c.key, r[c.key])).join('')}</row>`,
    );
  });
  if (Object.keys(t.totals).length > 0) {
    const n = t.rows.length + 2;
    rows.push(
      `<row r="${n}">${t.columns
        .map((c, i) =>
          i === 0
            ? cell(`${colName(i)}${n}`, c.key, 'Total', true)
            : cell(`${colName(i)}${n}`, c.key, t.totals[c.key]),
        )
        .join('')}</row>`,
    );
  }
  const sheet = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>${rows.join('')}</sheetData></worksheet>`;
  const name = esc(t.title.replace(/[\\/?*[\]:]/g, ' ').slice(0, 31) || 'Rapport');
  const files = {
    '[Content_Types].xml': strToU8(
      `<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/></Types>`,
    ),
    '_rels/.rels': strToU8(
      `<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>`,
    ),
    'xl/workbook.xml': strToU8(
      `<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="${name}" sheetId="1" r:id="rId1"/></sheets></workbook>`,
    ),
    'xl/_rels/workbook.xml.rels': strToU8(
      `<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>`,
    ),
    'xl/styles.xml': strToU8(
      `<?xml version="1.0" encoding="UTF-8" standalone="yes"?><styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts><fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/></cellXfs></styleSheet>`,
    ),
    'xl/worksheets/sheet1.xml': strToU8(sheet),
  };
  return Buffer.from(zipSync(files, { level: 6 }));
}
