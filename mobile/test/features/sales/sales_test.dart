import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toppos/app/app.dart';
import 'package:toppos/core/auth/token_store.dart';
import 'package:toppos/core/config/app_config.dart';
import 'package:toppos/features/auth/presentation/auth_controller.dart';
import 'package:toppos/features/catalog/domain/catalog_models.dart';
import 'package:toppos/features/sales/domain/money.dart';
import 'package:toppos/features/sales/presentation/sales_providers.dart';
import 'package:toppos/features/system_status/presentation/system_status_providers.dart';

import '../../support/fake_api.dart';

Map<String, dynamic> receiptJson() => {
  'id': 's1',
  'number': 'V-PRI-000001',
  'status': 'completed',
  'createdAt': '2026-12-17T10:00:00.000Z',
  'business': {'name': 'Acme'},
  'branch': {'id': 'br1', 'code': 'PRI', 'name': 'Principale'},
  'cashier': {'id': 'u1', 'name': 'Jean Caissier'},
  'currency': 'HTG',
  'subtotal': '10.50',
  'discountTotal': '0.00',
  'taxTotal': '1.05',
  'total': '11.55',
  'tendered': '11.55',
  'changeGiven': '0.00',
  'voidReason': null,
  'returns': [],
  'lines': [
    {
      'productName': 'Savon',
      'variantName': null,
      'quantity': '1.000',
      'unitPrice': '10.50',
      'lineTotal': '11.55',
    },
  ],
  'payments': [
    {'methodName': 'Espèces', 'amount': '11.55'},
  ],
};

FakeApi api({int failSalesFirst = 0}) {
  var salesPosts = 0;
  return FakeApi((r, i) {
    final path = r.url.path;
    if (path.endsWith('/auth/refresh')) {
      final s = sessionJson();
      (s['profile'] as Map<String, dynamic>)['permissions'] = [
        'products.view',
        'sales.view',
        'sales.create',
        'cash.manage',
      ];
      return jsonResponse(200, s);
    }
    if (path.endsWith('/cash-sessions/current')) {
      return jsonResponse(200, {
        'session': {
          'id': 'cs1',
          'branchId': 'br1',
          'status': 'open',
          'openingFloat': '0.00',
        },
      });
    }
    if (path.endsWith('/payment-methods')) {
      return jsonResponse(200, [
        {
          'id': 'pm1',
          'code': 'cash',
          'name': 'Espèces',
          'kind': 'cash',
          'isActive': true,
        },
      ]);
    }
    if (path.endsWith('/products')) {
      return jsonResponse(200, {
        'items': [
          {
            'id': 'p1',
            'name': 'Savon',
            'unit': {'id': 'u1', 'code': 'pce', 'allowDecimal': false},
            'trackStock': true,
            'isActive': true,
            'taxRate': '10.0000',
            'variants': [
              {
                'id': 'v1',
                'name': null,
                'sku': 'SAV',
                'barcodes': [],
                'salePrice': '10.5000',
                'costPrice': null,
                'minStock': '0.000',
                'promoPrice': null,
                'wholesalePrice': null,
              },
            ],
          },
        ],
      });
    }
    if (path.endsWith('/sales') && r.method == 'POST') {
      salesPosts++;
      if (salesPosts <= failSalesFirst) {
        return jsonResponse(409, errorJson(409, 'insufficient_stock'));
      }
      return jsonResponse(201, receiptJson());
    }
    if (path.endsWith('/sales/s1')) return jsonResponse(200, receiptJson());
    if (path.endsWith('/sales')) return jsonResponse(200, {'items': []});
    return jsonResponse(404, errorJson(404, 'not_found'));
  });
}

Widget app(FakeApi fake) => ProviderScope(
  overrides: [
    appConfigProvider.overrideWithValue(
      const AppConfig(apiBaseUrl: 'http://x/api/v1'),
    ),
    httpClientProvider.overrideWithValue(fake.client),
    tokenStoreProvider.overrideWithValue(
      MemoryTokenStore()..refreshToken = 'refresh-1',
    ),
  ],
  child: const TopPosApp(),
);

void tall(WidgetTester tester) {
  tester.view.physicalSize = const Size(1000, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> addSavonAndPay(WidgetTester tester) async {
  await tester.tap(find.text('Vente (caisse)'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField).first, 'Savon');
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await tester.pumpAndSettle();
  expect(find.text('Savon'), findsNWidgets(2)); // tuile + ligne du panier
  await tester.tap(find.byKey(const Key('pay-button')));
  await tester.pumpAndSettle();
}

void main() {
  test('arithmétique monétaire entière, arrondi demi vers le haut', () {
    expect(parseScaled('10.5000', 4), 105000);
    expect(parseScaled('2,5', 3), 2500);
    expect(parseScaled('abc', 2), isNull);
    expect(formatCents(1155), '11.55');
    expect(formatCents(5), '0.05');
    // 0,125 × 1 = 0,125 → 0,13 (demi vers le haut) ; pas de dérive flottante.
    expect(lineGrossCents(1250, 1000), 13);
    expect(lineGrossCents(1249, 1000), 12);
    expect(lineGrossCents(105000, 1000), 1050);
    expect(taxCents(1050, 100000), 105); // 10 % de 10,50
    expect(taxCents(5, 50000), 0);
    expect(taxCents(10, 50000), 1); // 0,5 → 1
  });

  test('la clé d\'idempotence est stable tant que le panier ne change pas', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final cart = container.read(cartProvider.notifier);
    final product = Product(
      id: 'p',
      name: 'X',
      unit: const UnitRef(id: 'u', code: 'pce', allowDecimal: false),
      trackStock: true,
      isActive: true,
      variants: const [],
    );
    const variant = Variant(
      id: 'v',
      name: null,
      sku: 'S',
      barcodes: [],
      salePrice: '2.0000',
      costPrice: null,
      minStock: '0',
    );
    cart.add(product, variant);
    final k1 = cart.keyForAttempt();
    expect(cart.keyForAttempt(), k1);
    expect(RegExp(r'^[A-Za-z0-9._:-]{8,128}$').hasMatch(k1), isTrue);
    cart.add(product, variant); // quantité 2 : nouvelle vente
    expect(container.read(cartProvider).lines.single.quantity, '2');
    expect(cart.keyForAttempt(), isNot(k1));
    expect(container.read(cartProvider).totalCents, 400);
  });

  testWidgets('vente complète : panier, total estimé, paiement, reçu', (
    tester,
  ) async {
    tall(tester);
    final fake = api();
    await tester.pumpWidget(app(fake));
    await tester.pumpAndSettle();
    await addSavonAndPay(tester);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Encaisser 11.55'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Valider la vente'));
    await tester.pumpAndSettle();

    final post = fake.requests.firstWhere(
      (r) => r.method == 'POST' && r.url.path.endsWith('/sales'),
    );
    expect(post.headers['Idempotency-Key'], isNotEmpty);
    final body = jsonDecode(post.body) as Map<String, dynamic>;
    expect(body.containsKey('tenantId'), isFalse);
    expect(body.containsKey('total'), isFalse); // le serveur seul calcule
    final line = (body['lines'] as List).single as Map<String, dynamic>;
    expect(line['quantity'], '1'); // chaîne
    final pay = (body['payments'] as List).single as Map<String, dynamic>;
    expect(pay, {'methodId': 'pm1', 'amount': '11.55'});
    expect(find.text('Reçu'), findsOneWidget);
    expect(find.text('Acme'), findsOneWidget);
    expect(find.textContaining('V-PRI-000001'), findsOneWidget);
  });

  testWidgets('échec puis nouvel essai : même clé d\'idempotence', (
    tester,
  ) async {
    tall(tester);
    final fake = api(failSalesFirst: 1);
    await tester.pumpWidget(app(fake));
    await tester.pumpAndSettle();
    await addSavonAndPay(tester);
    await tester.tap(find.text('Valider la vente'));
    await tester.pumpAndSettle();
    expect(find.text('Stock insuffisant pour cette sortie.'), findsOneWidget);
    await tester.tap(find.text('Valider la vente'));
    await tester.pumpAndSettle();

    final posts = fake.requests
        .where((r) => r.method == 'POST' && r.url.path.endsWith('/sales'))
        .toList();
    expect(posts, hasLength(2));
    expect(
      posts[0].headers['Idempotency-Key'],
      posts[1].headers['Idempotency-Key'],
    );
    expect(find.text('Reçu'), findsOneWidget);
  });

  testWidgets('montant insuffisant refusé côté client, sans appel réseau', (
    tester,
  ) async {
    tall(tester);
    final fake = api();
    await tester.pumpWidget(app(fake));
    await tester.pumpAndSettle();
    await addSavonAndPay(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Montant'), '5');
    await tester.pump();
    expect(find.text('Reste à payer : 6.55'), findsOneWidget);
    await tester.tap(find.text('Valider la vente'));
    await tester.pumpAndSettle();
    expect(find.text('Le montant encaissé est insuffisant.'), findsOneWidget);
    expect(fake.count('POST', '/sales'), 0);
  });
}
