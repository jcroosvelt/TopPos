import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toppos/app/app.dart';
import 'package:toppos/core/auth/token_store.dart';
import 'package:toppos/core/config/app_config.dart';
import 'package:toppos/features/auth/presentation/auth_controller.dart';
import 'package:toppos/features/catalog/domain/catalog_models.dart';
import 'package:toppos/features/system_status/presentation/system_status_providers.dart';

import '../../support/fake_api.dart';

Map<String, dynamic> product(String name) => {
  'id': 'p-$name',
  'name': name,
  'unit': {'id': 'u1', 'code': 'pce', 'allowDecimal': false},
  'trackStock': true,
  'isActive': true,
  'variants': [
    {
      'id': 'v-$name',
      'name': null,
      'sku': 'SKU-$name',
      'barcodes': [
        {'id': 'b1', 'code': '123'},
      ],
      'salePrice': '10.5000',
      'costPrice': '6.0000',
      'minStock': '2.000',
    },
  ],
};

FakeApi api({
  List<String> permissions = const [
    'products.view',
    'products.create',
    'inventory.view',
    'inventory.adjust',
  ],
}) => FakeApi((r, i) {
  final path = r.url.path;
  if (path.endsWith('/auth/refresh')) {
    final s = sessionJson();
    (s['profile'] as Map<String, dynamic>)['permissions'] = permissions;
    return jsonResponse(200, s);
  }
  if (path.endsWith('/products') && r.method == 'GET') {
    return jsonResponse(200, {
      'items': [product('Savon')],
    });
  }
  if (path.endsWith('/products') && r.method == 'POST') {
    return jsonResponse(201, product('Nouveau'));
  }
  if (path.endsWith('/units')) {
    return jsonResponse(200, [
      {'id': 'u1', 'code': 'pce', 'allowDecimal': false},
    ]);
  }
  if (path.endsWith('/branches')) {
    return jsonResponse(200, [
      {'id': 'br1', 'name': 'Principale'},
    ]);
  }
  if (path.endsWith('/stock/balances')) {
    return jsonResponse(200, {
      'items': [
        {
          'branchId': 'br1',
          'variantId': 'v-Savon',
          'sku': 'SKU-Savon',
          'variantName': null,
          'productId': 'p-Savon',
          'productName': 'Savon',
          'quantity': '12.000',
          'minStock': '2.000',
        },
      ],
    });
  }
  if (path.endsWith('/stock/alerts')) return jsonResponse(200, []);
  if (path.endsWith('/stock/movements')) {
    return jsonResponse(201, {'id': 'm1'});
  }
  return jsonResponse(404, errorJson(404, 'not_found'));
});

/// Grande surface : les listes ne masquent aucun élément hors écran.
void tall(WidgetTester tester) {
  tester.view.physicalSize = const Size(1000, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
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

void main() {
  test('les motifs et sens des mouvements', () {
    expect(MovementKind.decrease.direction, 'decrease');
    expect(MovementKind.decrease.apiType, 'adjustment');
    expect(MovementKind.loss.needsReason, isTrue);
    expect(MovementKind.receipt.needsReason, isFalse);
    expect(moneyPattern.hasMatch('12.50'), isTrue);
    expect(moneyPattern.hasMatch('12.12345'), isFalse);
    expect(moneyPattern.hasMatch('-1'), isFalse);
    expect(quantityPattern.hasMatch('2.375'), isTrue);
    expect(quantityPattern.hasMatch('2.3755'), isFalse);
  });

  testWidgets('liste les produits et envoie un prix en chaîne décimale', (
    tester,
  ) async {
    tall(tester);
    final fake = api();
    await tester.pumpWidget(app(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Produits').first);
    await tester.pumpAndSettle();
    expect(find.text('Savon'), findsOneWidget);
    expect(find.text('10.5000'), findsOneWidget);

    await tester.tap(find.text('Nouveau produit'));
    await tester.pumpAndSettle();
    // Validation : champs obligatoires.
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.text('Obligatoire'), findsWidgets);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nom *'),
      'Nouveau',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Prix de vente *'),
      '12.5',
    );
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('pce').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();

    final post = fake.requests.firstWhere(
      (r) => r.method == 'POST' && r.url.path.endsWith('/products'),
    );
    final body = jsonDecode(post.body) as Map<String, dynamic>;
    expect(body.containsKey('tenantId'), isFalse);
    final variant = (body['variants'] as List).first as Map<String, dynamic>;
    expect(variant['salePrice'], '12.5'); // chaîne, jamais un nombre
    expect(find.text('Savon'), findsOneWidget); // retour à la liste
  });

  testWidgets('un caissier sans droit stock ne voit pas le menu Stock', (
    tester,
  ) async {
    tall(tester);
    await tester.pumpWidget(app(api(permissions: ['products.view'])));
    await tester.pumpAndSettle();
    expect(find.text('Produits'), findsNWidgets(2)); // menu latéral + tuile
    expect(find.text('Stock'), findsNothing);
    await tester.tap(find.text('Produits').first);
    await tester.pumpAndSettle();
    expect(find.text('Nouveau produit'), findsNothing);
  });

  testWidgets('saisie de mouvement avec clé d\'idempotence', (tester) async {
    tall(tester);
    final fake = api();
    await tester.pumpWidget(app(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stock').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Principale').last);
    await tester.pumpAndSettle();
    expect(find.text('12.000'), findsOneWidget);

    await tester.tap(find.text('Savon'));
    await tester.pumpAndSettle();
    // Quantité invalide refusée côté client.
    await tester.enterText(
      find.widgetWithText(TextField, 'Quantité'),
      '1.2345',
    );
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Quantité invalide'), findsOneWidget);
    expect(fake.count('POST', '/stock/movements'), 0);

    await tester.enterText(find.widgetWithText(TextField, 'Quantité'), '5');
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    final post = fake.requests.firstWhere(
      (r) => r.method == 'POST' && r.url.path.endsWith('/stock/movements'),
    );
    expect(post.headers['Idempotency-Key'], isNotEmpty);
    final body = jsonDecode(post.body) as Map<String, dynamic>;
    expect(body['type'], 'receipt');
    expect(body['quantity'], '5');
  });
}
