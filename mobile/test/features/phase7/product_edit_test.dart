import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toppos/app/app.dart';
import 'package:toppos/core/auth/token_store.dart';
import 'package:toppos/core/config/app_config.dart';
import 'package:toppos/features/auth/presentation/auth_controller.dart';
import 'package:toppos/features/system_status/presentation/system_status_providers.dart';

import '../../support/fake_api.dart';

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

Map<String, dynamic> productJson(String name, int version) => {
  'id': 'p1',
  'name': name,
  'unit': {'id': 'u1', 'code': 'pce', 'allowDecimal': false},
  'trackStock': true,
  'isActive': true,
  'taxRate': '0',
  'version': version,
  'variants': [
    {
      'id': 'v1',
      'name': null,
      'sku': 'SAV-1',
      'barcodes': [],
      'salePrice': '10.00',
      'costPrice': null,
      'minStock': '0',
      'version': 3,
    },
  ],
};

void main() {
  testWidgets('catalogue : modifier un produit et ajouter une variante', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var name = 'Savon';
    var version = 1;
    final fake = FakeApi((r, i) {
      final path = r.url.path;
      if (path.endsWith('/auth/refresh')) {
        final s = sessionJson();
        (s['profile'] as Map<String, dynamic>)['permissions'] = [
          'products.view',
          'products.create',
          'products.edit',
          'products.edit_price',
        ];
        return jsonResponse(200, s);
      }
      if (path.endsWith('/products') && r.method == 'GET') {
        return jsonResponse(200, {
          'items': [productJson(name, version)],
        });
      }
      if (path.endsWith('/products/p1') && r.method == 'GET') {
        return jsonResponse(200, productJson(name, version));
      }
      if (path.endsWith('/products/p1') && r.method == 'PATCH') {
        name = (jsonDecode(r.body) as Map<String, dynamic>)['name'] as String;
        version++;
        return jsonResponse(200, productJson(name, version));
      }
      if (path.endsWith('/products/p1/variants')) {
        return jsonResponse(201, productJson(name, version));
      }
      return jsonResponse(404, errorJson(404, 'not_found'));
    });
    await tester.pumpWidget(app(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Produits').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Savon'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Modifier le produit'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Nom'), 'Savon bio');
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    final patch = fake.requests.firstWhere((r) => r.method == 'PATCH');
    expect((jsonDecode(patch.body) as Map<String, dynamic>)['version'], 1);
    expect(find.text('Savon bio'), findsOneWidget);

    await tester.tap(find.text('Ajouter une variante'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Prix de vente'),
      '12.50',
    );
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    final post = fake.requests.firstWhere(
      (r) => r.method == 'POST' && r.url.path.endsWith('/variants'),
    );
    expect(
      (jsonDecode(post.body) as Map<String, dynamic>)['salePrice'],
      '12.50',
    );
  });
}
