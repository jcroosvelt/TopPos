import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toppos/app/app.dart';
import 'package:toppos/core/auth/token_store.dart';
import 'package:toppos/core/config/app_config.dart';
import 'package:toppos/features/auth/presentation/auth_controller.dart';
import 'package:toppos/features/system_status/presentation/system_status_providers.dart';

import '../../support/fake_api.dart';

FakeApi api() {
  var status = 'draft';
  return FakeApi((r, i) {
    final path = r.url.path;
    if (path.endsWith('/auth/refresh')) {
      final s = sessionJson();
      (s['profile'] as Map<String, dynamic>)['permissions'] = [
        'purchases.manage',
        'settings.manage',
        'expenses.manage',
        'reports.view',
      ];
      return jsonResponse(200, s);
    }
    if (path.endsWith('/purchase-orders/o1/send')) {
      status = 'ordered';
      return jsonResponse(200, {'id': 'o1', 'status': status});
    }
    if (path.endsWith('/purchase-orders')) {
      return jsonResponse(200, {
        'items': [
          {
            'id': 'o1',
            'number': 'BC-001',
            'status': status,
            'supplier': {'id': 's1', 'name': 'Grossiste'},
            'total': '50.0000',
          },
        ],
      });
    }
    if (path.endsWith('/stock-transfers') ||
        path.endsWith('/finance/transfers')) {
      return jsonResponse(200, {'items': []});
    }
    if (path.endsWith('/finance/accounts')) {
      return jsonResponse(200, [
        {'id': 'a1', 'name': 'Caisse', 'kind': 'cash', 'balance': '10.0000'},
        {'id': 'a2', 'name': 'Banque', 'kind': 'bank', 'balance': '0.0000'},
      ]);
    }
    if (path.endsWith('/loyalty/program')) {
      return jsonResponse(200, {
        'enabled': false,
        'spendPerPoint': null,
        'pointValue': null,
        'version': 0,
      });
    }
    if (path.endsWith('/exchange-rates') && r.method == 'GET') {
      return jsonResponse(200, {'baseCurrency': 'HTG', 'items': []});
    }
    if (path.endsWith('/exchange-rates') && r.method == 'POST') {
      return jsonResponse(201, {
        'id': 'x',
        'currency': 'USD',
        'rate': '132.00000000',
      });
    }
    if (path.endsWith('/business')) {
      return jsonResponse(200, {
        'name': 'Boutique',
        'tradeName': null,
        'timezone': 'America/Port-au-Prince',
        'baseCurrency': 'HTG',
        'locale': 'fr',
        'version': 1,
      });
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
  testWidgets('bons de commande : liste puis passage en « Commandé »', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fake = api();
    await tester.pumpWidget(app(fake));
    await tester.pumpAndSettle();
    final ctx = tester.element(find.byType(Scaffold).first);
    GoRouterHelper(ctx).go('/purchase-orders');
    await tester.pumpAndSettle();
    expect(find.textContaining('BC-001 · Grossiste'), findsOneWidget);
    await tester.tap(find.text('Commander'));
    await tester.pumpAndSettle();
    expect(fake.count('POST', '/purchase-orders/o1/send'), 1);
    expect(find.text('Réceptionner'), findsOneWidget);
  });

  testWidgets('virement : deux comptes et un montant', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fake = api();
    await tester.pumpWidget(app(fake));
    await tester.pumpAndSettle();
    GoRouterHelper(tester.element(find.byType(Scaffold).first))
        .go('/transfers');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Virement'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Virer'));
    await tester.pumpAndSettle();
    expect(find.text('Deux comptes et un montant valide.'), findsOneWidget);
    expect(fake.count('POST', '/finance/transfers'), 0);
  });

  testWidgets('paramètres : fidélité et taux de change', (tester) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fake = api();
    await tester.pumpWidget(app(fake));
    await tester.pumpAndSettle();
    GoRouterHelper(tester.element(find.byType(Scaffold).first)).go('/settings');
    await tester.pumpAndSettle();
    expect(find.text('Fidélité'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Devise'), 'usd');
    await tester.enterText(find.widgetWithText(TextField, 'Taux'), '132');
    await tester.ensureVisible(find.text('Ajouter'));
    await tester.tap(find.text('Ajouter'));
    await tester.pumpAndSettle();
    final post = fake.requests.firstWhere(
      (r) => r.method == 'POST' && r.url.path.endsWith('/exchange-rates'),
    );
    expect(jsonDecode(post.body), {'currency': 'USD', 'rate': '132'});
  });
}
