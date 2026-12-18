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

FakeApi api() {
  var open = false;
  return FakeApi((r, i) {
    final path = r.url.path;
    if (path.endsWith('/auth/refresh')) {
      final s = sessionJson();
      (s['profile'] as Map<String, dynamic>)['permissions'] = [
        'inventory.view',
        'inventory.adjust',
      ];
      return jsonResponse(200, s);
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
            'variantId': 'v1',
            'productName': 'Savon',
            'variantName': null,
            'sku': 'SAV-1',
            'quantity': '10.000',
            'minStock': '2.000',
          },
        ],
      });
    }
    if (path.endsWith('/stock/alerts')) return jsonResponse(200, {'items': []});
    if (path.endsWith('/stock/movements')) {
      return jsonResponse(200, {
        'items': [
          {
            'type': 'sale',
            'quantityDelta': '-2.000',
            'balanceAfter': '10.000',
            'reason': null,
            'reference': 'V-001',
            'createdAt': '2026-12-18T10:00:00.000Z',
          },
        ],
      });
    }
    if (path.endsWith('/stock-counts') && r.method == 'GET') {
      return jsonResponse(200, {
        'items': open
            ? [
                {'id': 'c1', 'status': 'open', 'items': []},
              ]
            : [],
      });
    }
    if (path.endsWith('/stock-counts') && r.method == 'POST') {
      open = true;
      return jsonResponse(201, {'id': 'c1', 'status': 'open', 'items': []});
    }
    if (path.endsWith('/stock-counts/c1/items')) {
      return jsonResponse(200, {'id': 'c1', 'status': 'open', 'items': []});
    }
    if (path.endsWith('/stock-counts/c1/close')) {
      open = false;
      return jsonResponse(200, {'id': 'c1', 'status': 'closed', 'items': []});
    }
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

void main() {
  testWidgets('stock : historique d\'un article et inventaire physique', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fake = api();
    await tester.pumpWidget(app(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stock').first);
    await tester.pumpAndSettle();
    expect(find.text('Savon'), findsOneWidget);

    // Historique
    await tester.tap(find.byTooltip('Historique'));
    await tester.pumpAndSettle();
    expect(find.text('Vente'), findsOneWidget);
    expect(find.textContaining('V-001'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10)); // ferme la feuille
    await tester.pumpAndSettle();

    // Inventaire : ouverture, saisie, clôture
    await tester.tap(find.text('Inventaire'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ouvrir un inventaire'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Compté'), '8');
    await tester.tap(find.text('Clôturer et corriger les écarts'));
    await tester.pumpAndSettle();
    final put = fake.requests.firstWhere(
      (r) => r.method == 'PUT' && r.url.path.endsWith('/items'),
    );
    final body = jsonDecode(put.body) as Map<String, dynamic>;
    expect((body['items'] as List).single, {
      'variantId': 'v1',
      'countedQty': '8',
    });
    expect(fake.count('POST', '/stock-counts/c1/close'), 1);
    expect(find.text('Ouvrir un inventaire'), findsOneWidget);
  });
}
