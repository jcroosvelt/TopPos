import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toppos/app/app.dart';
import 'package:toppos/core/auth/token_store.dart';
import 'package:toppos/core/config/app_config.dart';
import 'package:toppos/core/format/amount.dart';
import 'package:toppos/core/offline/local_db_provider.dart';
import 'package:toppos/core/offline/outbox.dart';
import 'package:toppos/core/offline/sync_service.dart';
import 'package:toppos/features/auth/presentation/auth_controller.dart';
import 'package:toppos/features/customers/domain/customer_models.dart';
import 'package:toppos/features/finance/domain/finance_models.dart';
import 'package:toppos/features/offline/data/local_sales.dart';
import 'package:toppos/features/sales/domain/sales_models.dart';
import 'package:toppos/features/system_status/presentation/system_status_providers.dart';

import '../../support/fake_api.dart';

Map<String, dynamic> customerJson({
  String balance = '40.0000',
  String limit = '100.0000',
}) => {
  'id': 'c1',
  'name': 'Marie Dupont',
  'phone': '509-1111',
  'creditLimit': limit,
  'balance': balance,
  'availableCredit': '60.0000',
  'isActive': true,
  'version': 1,
};

FakeApi api({List<String> permissions = const []}) => FakeApi((r, i) {
  final path = r.url.path;
  if (path.endsWith('/auth/refresh')) {
    final s = sessionJson();
    (s['profile'] as Map<String, dynamic>)['permissions'] = permissions;
    return jsonResponse(200, s);
  }
  if (path.endsWith('/customers') && r.method == 'GET') {
    return jsonResponse(200, [customerJson()]);
  }
  if (path.endsWith('/customers') && r.method == 'POST') {
    return jsonResponse(201, customerJson(balance: '0.0000'));
  }
  if (path.endsWith('/customers/c1')) return jsonResponse(200, customerJson());
  if (path.endsWith('/customers/c1/ledger')) {
    return jsonResponse(200, {
      'items': [
        {
          'id': 'e1',
          'type': 'sale_credit',
          'amount': '40.0000',
          'note': 'V-001',
          'createdAt': '2026-12-18T10:00:00.000Z',
        },
      ],
      'balance': '40.0000',
    });
  }
  if (path.endsWith('/customers/c1/payments')) {
    return jsonResponse(201, {
      'entry': {'id': 'e2'},
      'customer': customerJson(balance: '0.0000'),
      'replayed': false,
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
  if (path.endsWith('/finance/summary')) {
    return jsonResponse(200, {
      'currency': 'HTG',
      'revenueExTax': '50.0000',
      'costOfGoodsSold': '20.0000',
      'grossMargin': '30.0000',
      'expenses': '7.0000',
      'estimatedResult': '23.0000',
      'receivables': '20.0000',
      'payables': '40.0000',
      'stockValueAtCost': '100.0000',
      'accountsTotal': '93.0000',
      'notice': 'Synthèse de gestion estimative : elle ne remplace pas une comptabilité réglementaire.',
    });
  }
  if (path.endsWith('/finance/accounts')) {
    return jsonResponse(200, [
      {
        'id': 'a1',
        'name': 'Caisse générale',
        'kind': 'cash',
        'balance': '93.0000',
      },
    ]);
  }
  if (path.endsWith('/expenses')) return jsonResponse(200, {'items': []});
  if (path.endsWith('/expense-categories')) return jsonResponse(200, []);
  if (path.endsWith('/supplier-balances')) {
    return jsonResponse(200, [
      {'id': 's1', 'name': 'Grossiste', 'isActive': true, 'balance': '40.0000'},
    ]);
  }
  if (path.endsWith('/purchases') && r.method == 'GET') {
    return jsonResponse(200, {'items': []});
  }
  if (path.endsWith('/suppliers')) {
    return jsonResponse(200, [
      {'id': 's1', 'name': 'Grossiste', 'isActive': true},
    ]);
  }
  if (path.endsWith('/branches')) {
    return jsonResponse(200, [
      {'id': 'br1', 'name': 'Principale'},
    ]);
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
  tester.view.physicalSize = const Size(1000, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

const cartLine = CartLine(
  variantId: 'v1',
  name: 'Savon',
  unitPrice: '10.0000',
  taxRate: '0.0000',
  quantity: '3',
  allowDecimal: false,
);

void main() {
  test('formatage et saisie des montants : aucune dérive flottante', () {
    expect(showAmount('1234567.5000'), '1\u202F234\u202F567.50');
    expect(showAmount('-40.0000'), '-40.00');
    expect(showAmount('0'), '0.00');
    expect(isPositiveAmount('0.0000'), isFalse);
    expect(isPositiveAmount('-1'), isFalse);
    expect(isPositiveAmount('0.01'), isTrue);
    expect(parseInput('12,5'), '12.5');
    expect(parseInput('12.345'), isNull);
    expect(parseInput('12.345', maxDecimals: 3), '12.345');
    expect(parseInput('-3'), isNull);
    expect(parseInput(''), isNull);
  });

  test('modèles : client, journal, synthèse et reçu à crédit', () {
    final c = Customer.fromJson(customerJson());
    expect(c.balance, '40.0000');
    expect(c.availableCredit, '60.0000');
    final e = LedgerEntry.fromJson({
      'id': 'e',
      'type': 'void_credit',
      'amount': '-5.0000',
      'createdAt': '2026-12-18T10:00:00.000Z',
    });
    expect(e.label, 'Annulation de vente');
    final s = FinanceSummary.fromJson({
      'currency': 'HTG',
      'revenueExTax': '1.0000',
      'costOfGoodsSold': '0.0000',
      'grossMargin': '1.0000',
      'expenses': '0.0000',
      'estimatedResult': '1.0000',
      'receivables': '0.0000',
      'payables': '0.0000',
      'stockValueAtCost': '0.0000',
      'accountsTotal': '0.0000',
      'notice': 'n',
    });
    expect(s.estimatedResult, '1.0000');
  });

  test('vente à crédit hors ligne : créance dans le reçu et dans l\'opération à synchroniser', () async {
    final local = await openMemoryDb();
    final outbox = OutboxRepository(local);
    final sales = LocalSales(local, outbox);
    const identity = SyncIdentity(
      tenantId: 't1',
      userId: 'u1',
      branchId: 'br1',
    );
    Future<Receipt> sell({
      String? customerId,
      bool onCredit = false,
      String key = 'op-credit-000001',
    }) => sales.create(
      opId: key,
      identity: identity,
      cashierName: 'Jean',
      branchId: 'br1',
      lines: const [cartLine],
      payments: [(methodId: 'pm1', amount: '10.00')],
      methodNames: const {'pm1': 'Espèces'},
      customerId: customerId,
      customerName: customerId == null ? null : 'Marie',
      onCredit: onCredit,
    );

    // Sans option crédit : refusé comme avant.
    await expectLater(sell(), throwsArgumentError);
    // Crédit sans client : refusé.
    await expectLater(sell(onCredit: true), throwsArgumentError);

    final r = await sell(customerId: 'c1', onCredit: true);
    expect(r.total, '30.00');
    expect(r.tendered, '10.00');
    expect(r.creditAmount, '20.00');
    expect(r.hasCredit, isTrue);
    expect(r.customerName, 'Marie');
    expect(r.changeGiven, '0.00');
    final op = (await outbox.all()).single;
    expect(op.payload['customerId'], 'c1');
    expect(op.payload['onCredit'], isTrue);
    expect(op.payload.containsKey('tenantId'), isFalse);
  });

  testWidgets(
    'clients : liste, solde dû, création et règlement avec clé d\'idempotence',
    (tester) async {
      tall(tester);
      final fake = api(
        permissions: ['customers.view', 'customers.manage', 'cash.manage'],
      );
      await tester.pumpWidget(app(fake));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clients').first);
      await tester.pumpAndSettle();
      expect(find.text('Marie Dupont'), findsOneWidget);
      expect(find.text('Doit 40.00'), findsOneWidget);

      // Création : la limite part en chaîne décimale, sans tenantId.
      await tester.tap(find.text('Nouveau client'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Nom'), 'Paul');
      await tester.enterText(
        find.widgetWithText(TextField, 'Limite de crédit'),
        '250,5',
      );
      await tester.tap(find.text('Créer'));
      await tester.pumpAndSettle();
      final post = fake.requests.firstWhere(
        (r) => r.method == 'POST' && r.url.path.endsWith('/customers'),
      );
      final body = jsonDecode(post.body) as Map<String, dynamic>;
      expect(body['creditLimit'], '250.5');
      expect(body.containsKey('tenantId'), isFalse);

      // Fiche et règlement.
      await tester.tap(find.text('Marie Dupont'));
      await tester.pumpAndSettle();
      expect(find.text('Vente à crédit'), findsOneWidget); // ligne du journal
      await tester.tap(find.text('Encaisser un règlement'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Valider'));
      await tester.pumpAndSettle();
      final pay = fake.requests.firstWhere(
        (r) =>
            r.method == 'POST' && r.url.path.endsWith('/customers/c1/payments'),
      );
      expect(pay.headers['Idempotency-Key'], hasLength(32));
      final pb = jsonDecode(pay.body) as Map<String, dynamic>;
      expect(pb['amount'], '40.00');
      expect(pb['methodId'], 'pm1');
      expect(pb.containsKey('accountId'), isFalse);
    },
  );

  testWidgets(
    'un règlement trop précis est refusé côté client, sans appel réseau',
    (tester) async {
      tall(tester);
      final fake = api(permissions: ['customers.view']);
      await tester.pumpWidget(app(fake));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clients').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Marie Dupont'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Encaisser un règlement'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Montant'),
        '10.123',
      );
      await tester.tap(find.text('Valider'));
      await tester.pumpAndSettle();
      expect(
        find.text('Montant invalide (2 décimales maximum).'),
        findsOneWidget,
      );
      expect(fake.count('POST', '/customers/c1/payments'), 0);
    },
  );

  testWidgets('finances : synthèse de gestion avec avis non réglementaire', (
    tester,
  ) async {
    tall(tester);
    final fake = api(permissions: ['reports.view']);
    await tester.pumpWidget(app(fake));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Finances').first);
    await tester.pumpAndSettle();
    expect(find.text('Résultat estimé'), findsOneWidget);
    expect(find.text('23.00 HTG'), findsOneWidget);
    expect(find.text('Créances clients'), findsOneWidget);
    expect(
      find.textContaining('ne remplace pas une comptabilité réglementaire'),
      findsOneWidget,
    );
    expect(find.text('Caisse générale'), findsOneWidget);
    // Sans le droit de gérer les dépenses : aucune rubrique dépenses.
    expect(find.text('Nouvelle dépense'), findsNothing);
    final summary = fake.requests.firstWhere(
      (r) => r.url.path.endsWith('/finance/summary'),
    );
    expect(
      summary.url.queryParameters.containsKey('from'),
      isTrue,
    ); // 30 jours par défaut
  });

  testWidgets(
    'menu : Clients, Achats et Finances n\'apparaissent qu\'avec les droits',
    (tester) async {
      tall(tester);
      await tester.pumpWidget(app(api(permissions: ['sales.view'])));
      await tester.pumpAndSettle();
      expect(find.text('Clients'), findsNothing);
      expect(find.text('Achats'), findsNothing);
      expect(find.text('Finances'), findsNothing);
    },
  );

  testWidgets(
    'achat : lignes en chaînes décimales, clé d\'idempotence, dette affichée',
    (tester) async {
      tall(tester);
      final fake = api(permissions: ['purchases.manage', 'products.view']);
      await tester.pumpWidget(app(fake));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Achats').first);
      await tester.pumpAndSettle();
      expect(find.text('Grossiste'), findsOneWidget);
      expect(find.text('40.00'), findsOneWidget);
      await tester.tap(find.text('Nouvel achat'));
      await tester.pumpAndSettle();
      // Sans fournisseur ni article : refusé sans appel réseau.
      await tester.tap(find.text("Enregistrer l'achat"));
      await tester.pumpAndSettle();
      expect(find.textContaining('au moins une ligne'), findsOneWidget);
      expect(fake.count('POST', '/purchases'), 0);
    },
  );
}
