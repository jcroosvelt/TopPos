import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toppos/features/catalog/domain/catalog_models.dart';
import 'package:toppos/features/customers/domain/customer_models.dart';
import 'package:toppos/features/sales/domain/sales_models.dart';
import 'package:toppos/features/sales/presentation/sales_providers.dart';
import 'package:toppos/features/sectors/domain/order_bill.dart';
import 'package:toppos/features/sectors/domain/scan_resolver.dart';
import 'package:toppos/features/sectors/domain/sector_models.dart';
import 'package:toppos/features/sectors/domain/sector_pricing.dart';
import 'package:toppos/features/sectors/presentation/lot_fields.dart';
import 'package:toppos/features/sectors/presentation/sector_providers.dart';

/// Les cas marqués « serveur » reprennent `backend/src/sectors/pricing/pricing.spec.ts` :
/// la caisse et le serveur doivent donner exactement les mêmes résultats.
const _tiers = [
  PriceTier(minQuantity: '12', unitPrice: '9'),
  PriceTier(minQuantity: '50', unitPrice: '8'),
];

Product _product({
  String id = '1',
  String price = '10.0000',
  String? wholesale,
  bool decimal = false,
}) => Product(
  id: 'p$id',
  name: 'Article $id',
  unit: UnitRef(id: 'u', code: decimal ? 'm' : 'pce', allowDecimal: decimal),
  trackStock: true,
  isActive: true,
  variants: [
    Variant(
      id: 'v$id',
      name: null,
      sku: 'S$id',
      barcodes: ['4006381333931'],
      salePrice: price,
      wholesalePrice: wholesale,
      costPrice: null,
      minStock: '0',
    ),
  ],
);

SectorData _sectors({List<Map<String, dynamic>> units = const []}) =>
    SectorData.fromJson({
      'modules': ['wholesale', 'supermarket', 'hardware'],
      'saleUnits': units,
      'priceTiers': [
        {'variantId': 'v1', 'minQuantity': '12.000', 'unitPrice': '9.0000'},
      ],
      'scaleFormats': [
        {'prefix': '21', 'decimals': 3},
        {'prefix': '22', 'decimals': 2},
      ],
      'plus': [
        {'code': '00042', 'variantId': 'v1'},
      ],
    });

const _carton = {
  'id': 'su1',
  'variantId': 'v1',
  'name': 'Carton',
  'factor': '6.000',
  'salePrice': null,
  'barcode': 'CART-6',
};

Customer _customer(String group) => Customer.fromJson({
  'id': 'c1',
  'code': 'C1',
  'name': 'Marie',
  'phone': null,
  'isActive': true,
  'creditLimit': '0.00',
  'balance': '0.00',
  'availableCredit': '0.00',
  'priceGroup': group,
});

void main() {
  (String, String?) price(
    String base,
    int milli, {
    String? gros,
    bool client = false,
  }) {
    final r = unitPriceFor(
      basePrice: base,
      wholesalePrice: gros,
      wholesaleCustomer: client,
      tiers: _tiers,
      totalMilli: milli,
    );
    return (r.price, r.rule);
  }

  test('serveur : le prix le plus avantageux est retenu', () {
    expect(price('10', 11999), ('10', null));
    expect(price('10', 12000), ('9', 'tier'));
    expect(price('7', 50000), ('7', null)); // promotion plus basse
    expect(price('10', 12000, gros: '8.5', client: true), ('8.5', 'wholesale'));
    expect(price('10', 50000, gros: '8.5', client: true), ('8', 'tier'));
    expect(price('10', 1000, gros: '11', client: true), ('10', null));
  });

  test('serveur : découpe arrondie au millième, demi vers le haut', () {
    expect(cutMilli(const Cut(length: '0.5', width: '0.333', pieces: 1)), 167);
    expect(cutMilli(const Cut(length: '2.4', pieces: 3)), 7200);
    expect(cutMilli(const Cut(length: '0', pieces: 1)), isNull);
    expect(
      cutLabel(const Cut(length: '2.4', width: '1.2', pieces: 3)),
      '2.400 × 1.200 × 3',
    );
  });

  test('serveur : étiquette de balance', () {
    String label(String s) => '$s${ean13CheckDigit(s)}';
    final p = [_product(decimal: true)];
    expect(ean13CheckDigit('400638133393'), 1);
    ScanResult? scan(String c) => resolveScan(c, p, _sectors());
    expect((scan(label('210004201234'))! as ScanHit).quantity, '1.234');
    expect((scan(label('220004201234'))! as ScanHit).quantity, '12.340');
    expect(scan(label('210004200000')), isA<ScanProblem>());
    expect(scan(label('219999901234')), isA<ScanProblem>());
    final good = label('210004201234');
    final wrong = '${good.substring(0, 12)}${(int.parse(good[12]) + 1) % 10}';
    expect(scan(wrong), isA<ScanProblem>());
    expect(scan('21000420123'), isNull);
    // Un code-barres enregistré passe toujours en premier.
    expect((scan('4006381333931')! as ScanHit).quantity, isNull);
  });

  group('panier', () {
    late ProviderContainer c;
    late CartNotifier cart;
    setUp(() {
      c = ProviderContainer();
      cart = c.read(cartProvider.notifier);
    });
    tearDown(() => c.dispose());
    CartState state() => c.read(cartProvider);

    test('palier : unités et cartons du même article se cumulent', () {
      final s = _sectors(units: [_carton]);
      final p = _product();
      cart.useSectors(s);
      cart.add(p, p.variants.first, quantity: '6');
      expect(state().totalCents, 6000);
      cart.add(p, p.variants.first, unit: s.units['v1']!.single);
      expect(state().lines, hasLength(2));
      expect(state().lines.map((l) => l.quantityMilli), [6000, 6000]);
      expect(state().totalCents, 12 * 900); // 12 unités : prix du palier
      expect(state().lines[1].detail, '1 × Carton');
      cart.step(state().lines[1].key, 1);
      expect(state().lines[1].quantityMilli, 12000);
      cart.step(state().lines[1].key, -2);
      expect(state().lines, hasLength(1));
      expect(state().totalCents, 6000); // sous le seuil : prix normal
    });

    test('conditionnement à prix propre : facturé au carton', () {
      final s = _sectors(
        units: [
          {..._carton, 'salePrice': '50.0000'},
        ],
      );
      final p = _product();
      cart.useSectors(s);
      cart.add(p, p.variants.first, unit: s.units['v1']!.single);
      cart.step(state().lines.single.key, 1);
      expect(state().totalCents, 10000);
      expect(state().lines.single.effectivePrice, '8.3333');
    });

    test('client grossiste : son tarif s’applique puis se retire', () {
      final p = _product(wholesale: '8.5000');
      cart.useSectors(_sectors());
      cart.add(p, p.variants.first);
      cart.setCustomer(_customer('wholesale'));
      expect(state().totalCents, 850);
      cart.setCustomer(_customer('retail'));
      expect(state().totalCents, 1000);
    });

    test('découpes : mêmes dimensions cumulées en pièces', () {
      final p = _product(id: '2', price: '10.0000', decimal: true);
      const cut = Cut(length: '2.4', width: '1.2', pieces: 1);
      cart.addCut(p, p.variants.first, cut);
      cart.addCut(p, p.variants.first, cut);
      expect(state().lines.single.cut!.pieces, 2);
      expect(state().lines.single.quantity, '5.760');
      expect(state().totalCents, 5760);
      cart.step(state().lines.single.key, -1);
      expect(state().lines.single.quantity, '2.880');
    });

    test('la clé d’idempotence survit à une resynchronisation des règles', () {
      final p = _product();
      cart.add(p, p.variants.first);
      final key = cart.keyForAttempt();
      cart.useSectors(_sectors());
      expect(cart.keyForAttempt(), key);
      cart.add(p, p.variants.first);
      expect(cart.keyForAttempt(), isNot(key));
    });
  });

  test('sans extension grossiste, aucun palier ne s’applique', () {
    final p = _product();
    const line = CartLine(
      variantId: 'v1',
      name: 'A',
      unitPrice: '10',
      taxRate: '0',
      quantity: '20',
      allowDecimal: false,
    );
    expect(
      repriceLines(
        [line],
        SectorData.none,
        wholesaleCustomer: true,
      ).single.totalCents,
      20000,
    );
    expect(p.variants, hasLength(1));
  });

  test('addition partagée : montant calculé, ou inconnu si article absent', () {
    final item = {
      'status': 'sent',
      'quantity': '3.000',
      'paidQuantity': '1.000',
    };
    expect(dueMilli(item), 2000);
    expect(dueMilli({...item, 'status': 'cancelled'}), 0);
    final p = [_product()];
    expect(
      partialBillCents(
        [(variantId: 'v1', quantity: '2.000')],
        p,
        SectorData.none,
      ),
      2000,
    );
    expect(
      partialBillCents(
        [(variantId: 'zz', quantity: '1.000')],
        p,
        SectorData.none,
      ),
      isNull,
    );
  });

  test('reçu : conditionnement et découpe détaillés', () {
    ReceiptLine line(Map<String, dynamic> extra) => ReceiptLine.fromJson({
      'productName': 'Eau',
      'variantName': '',
      'quantity': '12.000',
      'unitPrice': '9.0000',
      'lineTotal': '108.00',
      ...extra,
    });
    String same(String v) => v;
    expect(
      line({
        'saleUnit': {'name': 'Carton', 'quantity': '2.000', 'price': '54.0000'},
      }).detail(same),
      '2 Carton × 54.0000',
    );
    expect(
      line({'dimensions': '2.400 × 5'}).detail(same),
      '2.400 × 5 = 12.000 × 9.0000',
    );
  });

  test('dates réelles et identifiants v4', () {
    expect(isRealDate('2027-02-28'), isTrue);
    expect(isRealDate('2027-02-30'), isFalse);
    expect(isRealDate('28/02/2027'), isFalse);
    final id = newUuid();
    expect(
      id,
      matches(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ),
      ),
    );
    expect(newUuid(), isNot(id));
  });
}
