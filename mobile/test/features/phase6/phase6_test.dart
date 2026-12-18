import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toppos/app/app.dart';
import 'package:toppos/core/auth/token_store.dart';
import 'package:toppos/core/config/app_config.dart';
import 'package:toppos/features/auth/presentation/auth_controller.dart';
import 'package:toppos/features/system_status/presentation/system_status_providers.dart';
import 'package:toppos/features/reports/domain/report_models.dart';
import 'package:toppos/features/reports/presentation/reports_providers.dart';

import '../../support/fake_api.dart';

Map<String, dynamic> tableJson(String title) => {
  'title': title,
  'currency': 'HTG',
  'period': {'from': null, 'to': null, 'branchId': null},
  'columns': [
    {'key': 'label', 'label': 'Jour', 'type': 'text'},
    {'key': 'count', 'label': 'Ventes', 'type': 'integer'},
    {'key': 'total', 'label': 'Total TTC', 'type': 'money'},
  ],
  'rows': [
    {
      'key': '2026-12-18',
      'label': '2026-12-18',
      'count': 3,
      'total': '130.0000',
    },
  ],
  'totals': {'count': 3, 'total': '130.0000'},
  'truncated': false,
  'notes': ['Ventes terminées uniquement.'],
};

FakeApi api({List<String> permissions = const []}) => FakeApi((r, i) {
  final path = r.url.path;
  if (path.endsWith('/auth/refresh')) {
    final s = sessionJson();
    (s['profile'] as Map<String, dynamic>)['permissions'] = permissions;
    return jsonResponse(200, s);
  }
  if (path.endsWith('/reports/dashboard')) {
    return jsonResponse(200, {
      'currency': 'HTG',
      'date': '2026-12-18',
      'branchId': null,
      'salesCount': 3,
      'salesTotal': '130.0000',
      'returnsTotal': '10.0000',
      'expensesTotal': '120.0000',
      'receivables': '30.0000',
      'payables': '30.0000',
      'lowStockCount': 1,
      'openCashSessions': 1,
      'last7Days': [
        for (var d = 12; d <= 18; d++)
          {
            'day': '2026-12-$d',
            'count': d == 18 ? 3 : 0,
            'total': d == 18 ? '130.0000' : '0.0000',
          },
      ],
      'topProducts': [
        {'label': 'Eau', 'quantity': '8.000', 'netExTax': '80.0000'},
      ],
    });
  }
  if (path.endsWith('/notifications')) {
    return jsonResponse(200, {
      'items': [
        {
          'code': 'low_stock',
          'severity': 'warning',
          'message': '1 article(s) sous leur seuil de stock.',
          'count': 1,
        },
      ],
    });
  }
  if (path.contains('/reports/sales')) {
    final by = r.url.queryParameters['groupBy'];
    return jsonResponse(
      200,
      tableJson(by == 'product' ? 'Ventes par article' : 'Ventes par jour'),
    );
  }
  if (path.endsWith('/audit-logs')) {
    return jsonResponse(200, {
      'items': [
        {
          'id': 'a1',
          'action': 'sale.create',
          'entityType': 'sale',
          'entityId': 's1',
          'actorUserId': 'u1',
          'createdAt': '2026-12-18T10:15:00.000Z',
        },
      ],
      'page': 1,
      'pageSize': 50,
      'total': 1,
    });
  }
  if (path.endsWith('/business') && r.method == 'GET') {
    return jsonResponse(200, {
      'id': 'b1',
      'name': 'Boutique Acme',
      'tradeName': null,
      'baseCurrency': 'HTG',
      'timezone': 'UTC',
      'locale': 'fr',
      'version': 3,
    });
  }
  if (path.endsWith('/business') && r.method == 'PATCH') {
    return jsonResponse(200, {
      'id': 'b1',
      'name': 'Boutique Acme 2',
      'tradeName': null,
      'baseCurrency': 'HTG',
      'timezone': 'America/Port-au-Prince',
      'locale': 'fr',
      'version': 4,
    });
  }
  return jsonResponse(404, errorJson(404, 'not_found'));
});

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
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  test('modèles : rapport générique et tableau de bord', () {
    final t = ReportTable.fromJson(tableJson('Ventes par jour'));
    expect(t.columns.map((c) => c.key), ['label', 'count', 'total']);
    expect(t.columns[2].numeric, isTrue);
    expect(t.columns[0].numeric, isFalse);
    expect(t.totals['total'], '130.0000');
    expect(t.truncated, isFalse);
  });

  test('chemins des rapports : période UTC, regroupement, aucun tenantId', () {
    final sel = ReportSelection(reportDefs.first, 'product', 7);
    final p = sel.path;
    expect(p, startsWith('/reports/sales?from='));
    expect(p, contains('groupBy=product'));
    expect(p, isNot(contains('tenant')));
    final stock = ReportSelection(reportDefs[2], 'low', 30).path;
    expect(stock, '/reports/stock?lowOnly=true');
    final debts = ReportSelection(reportDefs[5], 'suppliers', 30).path;
    expect(debts, '/reports/debts?kind=suppliers');
    // Changer de rapport réinitialise le regroupement sur celui du nouveau rapport.
    final next = sel.copyWith(def: reportDefs[3]);
    expect(next.group, 'day');
  });

  testWidgets(
    'rapports : alertes, tableau de bord, tableau et changement de regroupement',
    (tester) async {
      tall(tester);
      final fake = api(permissions: ['reports.view']);
      await tester.pumpWidget(app(fake));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rapports').first);
      await tester.pumpAndSettle();
      expect(
        find.text('1 article(s) sous leur seuil de stock.'),
        findsOneWidget,
      );
      expect(
        find.text('130.00 HTG'),
        findsOneWidget,
      ); // chiffre d'affaires du jour
      expect(find.text('Ventes par jour (HTG)'), findsOneWidget);
      expect(find.text('Total'), findsOneWidget);
      expect(find.text('• Ventes terminées uniquement.'), findsOneWidget);

      await tester.tap(find.text('Par article'));
      await tester.pumpAndSettle();
      expect(find.text('Ventes par article (HTG)'), findsOneWidget);
      final last = fake.requests.lastWhere(
        (r) => r.url.path.endsWith('/reports/sales'),
      );
      expect(last.url.queryParameters['groupBy'], 'product');
      expect(last.method, 'GET');
    },
  );

  testWidgets('sans reports.view : aucune entrée de menu ni appel de rapport', (
    tester,
  ) async {
    tall(tester);
    final fake = api(permissions: ['sales.view']);
    await tester.pumpWidget(app(fake));
    await tester.pumpAndSettle();
    expect(find.text('Rapports'), findsNothing);
    expect(find.text('Audit'), findsNothing);
    expect(find.text('Paramètres'), findsNothing);
    expect(
      fake.requests.where((r) => r.url.path.contains('/reports/')),
      isEmpty,
    );
  });

  testWidgets("journal d'audit en lecture seule", (tester) async {
    tall(tester);
    final fake = api(permissions: ['audit.view']);
    await tester.pumpWidget(app(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Audit').first);
    await tester.pumpAndSettle();
    expect(find.text('sale.create'), findsOneWidget);
    expect(find.textContaining('sale · s1'), findsOneWidget);
  });

  testWidgets('paramètres : PATCH avec version, sans devise ni tenantId', (
    tester,
  ) async {
    tall(tester);
    final fake = api(permissions: ['settings.manage']);
    await tester.pumpWidget(app(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paramètres').first);
    await tester.pumpAndSettle();
    expect(find.text('HTG'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Nom du commerce'),
      'Boutique Acme 2',
    );
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    final patch = fake.requests.firstWhere((r) => r.method == 'PATCH');
    final body = jsonDecode(patch.body) as Map<String, dynamic>;
    expect(body['version'], 3);
    expect(body['name'], 'Boutique Acme 2');
    expect(body.containsKey('baseCurrency'), isFalse);
    expect(body.containsKey('tenantId'), isFalse);
    expect(find.text('Paramètres enregistrés.'), findsOneWidget);
  });
}
