import { dec } from '../../common/decimal';
import { ean13CheckDigit, parseScaleBarcode } from '../supermarket/scale-barcode';
import { cutLabel, cutQuantity, lineGross, packCount, unitPriceFor } from './pricing';

const source = (sale: string, promo?: string, gros?: string) => ({
  salePrice: dec(sale),
  promoPrice: promo ? dec(promo) : null,
  wholesalePrice: gros ? dec(gros) : null,
});
const tiers = [
  { minQuantity: dec('12'), unitPrice: dec('9') },
  { minQuantity: dec('50'), unitPrice: dec('8') },
];
const price = (s: ReturnType<typeof source>, q: string, wholesaleCustomer = false) => {
  const r = unitPriceFor(s, { wholesaleCustomer, tiers, totalQuantity: dec(q) });
  return [r.price.toFixed(2), r.rule];
};

describe('prix sectoriels', () => {
  it('retient toujours le plus avantageux', () => {
    expect(price(source('10'), '11.999')).toEqual(['10.00', null]);
    expect(price(source('10'), '12')).toEqual(['9.00', 'tier']);
    expect(price(source('10', '7'), '50')).toEqual(['7.00', null]);
    expect(price(source('10', undefined, '8.5'), '12', true)).toEqual(['8.50', 'wholesale']);
    expect(price(source('10', undefined, '8.5'), '50', true)).toEqual(['8.00', 'tier']);
    expect(price(source('10', undefined, '11'), '1', true)).toEqual(['10.00', null]);
  });

  it('conditionnement : multiple entier exigé, y compris pour une unité décimale', () => {
    expect(packCount(dec('7.5'), { name: 'Sac', factor: dec('2.5') }).toFixed()).toBe('3');
    expect(() => packCount(dec('7'), { name: 'Sac', factor: dec('2.5') })).toThrow();
  });

  it('découpe : arrondi au millième, demi vers le haut', () => {
    expect(cutQuantity({ length: '0.5', width: '0.333', pieces: 1 }, 'area').toFixed(3)).toBe(
      '0.167',
    );
    expect(cutQuantity({ length: '2.4', pieces: 3 }, 'length').toFixed(3)).toBe('7.200');
    expect(() => cutQuantity({ length: '0', pieces: 1 }, 'length')).toThrow();
    expect(() => cutQuantity({ length: '1', width: '1', pieces: 1 }, 'length')).toThrow();
    expect(cutLabel({ length: '2.4', width: '1.2', pieces: 3 })).toBe('2.400 × 1.200 × 3');
    expect(lineGross(dec('0.125'), dec('0.5')).toFixed(2)).toBe('0.06');
  });
});

describe('étiquette de balance', () => {
  const label = (s: string) => `${s}${ean13CheckDigit(s)}`;
  const formats = [
    { prefix: '21', decimals: 3 },
    { prefix: '22', decimals: 2 },
  ];
  it('lit le poids selon le format', () => {
    expect(ean13CheckDigit('400638133393')).toBe(1); // exemple EAN-13 connu
    expect(parseScaleBarcode(label('210004201234'), formats)).toEqual({
      ok: true,
      label: { plu: '00042', quantity: '1.234' },
    });
    expect(parseScaleBarcode(label('220004201234'), formats)).toEqual({
      ok: true,
      label: { plu: '00042', quantity: '12.340' },
    });
  });
  it('ignore les autres codes et refuse une étiquette abîmée', () => {
    expect(parseScaleBarcode('4006381333931', formats)).toBeNull();
    expect(parseScaleBarcode('21000420123', formats)).toBeNull();
    expect(parseScaleBarcode(label('210004200000'), formats)).toMatchObject({ ok: false });
    expect(parseScaleBarcode('2100042012340', formats)?.ok).toBe(
      label('210004201234') === '2100042012340',
    );
  });
});
