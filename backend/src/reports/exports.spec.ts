import { strFromU8, unzipSync } from 'fflate';
import { toPdf } from './pdf';
import type { ReportTable } from './report-types';
import { toXlsx } from './xlsx';

const table: ReportTable = {
  title: 'Ventes par jour',
  currency: 'XAF',
  period: { from: '2026-12-01', to: '2026-12-31', branchId: null },
  columns: [
    { key: 'label', label: 'Jour', type: 'text' },
    { key: 'total', label: 'Total', type: 'money' },
  ],
  rows: [
    { key: 'a', label: '=SOMME(A1)', total: '1234.5000' },
    { key: 'b', label: 'Café & <thé> (été)', total: '-10.0000' },
  ],
  totals: { total: '1224.5000' },
  truncated: false,
  notes: ['Note \\ avec (parenthèses)'],
};

describe('exports XLSX et PDF', () => {
  it('XLSX : archive valide, nombres exacts, texte jamais interprété comme formule, XML échappé', () => {
    const files = unzipSync(toXlsx(table));
    expect(Object.keys(files).sort()).toEqual([
      '[Content_Types].xml',
      '_rels/.rels',
      'xl/_rels/workbook.xml.rels',
      'xl/styles.xml',
      'xl/workbook.xml',
      'xl/worksheets/sheet1.xml',
    ]);
    const sheet = strFromU8(files['xl/worksheets/sheet1.xml']);
    expect(sheet).toContain('<c r="B2"><v>1234.5000</v></c>');
    expect(sheet).toContain('<c r="B3"><v>-10.0000</v></c>');
    expect(sheet).toContain('<c r="B4"><v>1224.5000</v></c>'); // total
    expect(sheet).toContain('t="inlineStr"'); // « =SOMME » reste du texte
    expect(sheet).toContain('<t xml:space="preserve">=SOMME(A1)</t>');
    expect(sheet).toContain('Café &amp; &lt;thé&gt; (été)');
    expect(sheet).not.toContain('<f>');
  });

  it('PDF : structure valide, texte échappé, plusieurs pages si nécessaire', () => {
    const pdf = toPdf(table).toString('latin1');
    expect(pdf.startsWith('%PDF-1.4')).toBe(true);
    expect(pdf.trimEnd().endsWith('%%EOF')).toBe(true);
    expect(pdf).toContain('(Ventes par jour)');
    expect(pdf).toContain('\\(parenthèses\\)'.replace('è', '\xe8'));
    expect(pdf).toContain('\\\\');
    const startxref = Number(/startxref\n(\d+)/.exec(pdf)![1]);
    expect(pdf.slice(startxref, startxref + 4)).toBe('xref');

    const many: ReportTable = {
      ...table,
      rows: Array.from({ length: 120 }, (_, i) => ({
        key: String(i),
        label: `L${i}`,
        total: '1.0000',
      })),
    };
    const big = toPdf(many).toString('latin1');
    expect(/\/Count (\d+)/.exec(big)![1]).not.toBe('1');
  });
});
