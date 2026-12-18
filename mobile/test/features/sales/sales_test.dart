import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toppos/app/app.dart';
import 'package:toppos/core/auth/token_store.dart';
import 'package:toppos/core/config/app_config.dart';
import 'package:toppos/features/auth/presentation/auth_controller.dart';
import 'package:toppos/features/catalog/domain/catalog_models.dart';
import 'package:toppos/core/offline/outbox.dart';
import 'package:toppos/features/offline/presentation/sync_controller.dart';
import 'package:toppos/features/sales/domain/money.dart';
import 'package:toppos/features/sales/presentation/sales_providers.dart';
import 'package:toppos/features/system_status/presentation/system_status_providers.dart';

import '../../support/fake_api.dart';
import '../../support/fake_sync_server.dart';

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
      'id': 'l1',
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

FakeApi api({
  FakeSyncServer? server,
  List<String> extraPermissions = const [],
}) {
  final sync = server ?? FakeSyncServer();
  return FakeApi((r, i) {
    final path = r.url.path;
    if (path.contains('/sync/')) return sync.handle(r);
    if (path.endsWith('/auth/refresh')) {
      final s = sessionJson();
      (s['profile'] as Map<String, dynamic>)['permissions'] = [
        'products.view',
        'sales.view',
        'sales.create',
        'cash.manage',
        ...extraPermissions,
      ];
      return jsonResponse(200, s);
    }
    if (!sync.online) throw http.ClientException('hors ligne');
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
    if (path.endsWith('/customers')) {
      return jsonResponse(200, [
        {
          'id': 'c1',
          'name': 'Marie Dupont',
          'creditLimit': '100.0000',
          'balance': '0.0000',
          'availableCredit': '100.0000',
          'isActive': true,
          'version': 1,
        },
      ]);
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
    if (path.endsWith('/sales/s1')) return jsonResponse(200, receiptJson());
    if (path.endsWith('/sales/s1/returns')) {
      return jsonResponse(201, {'id': 'r1'});
    }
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

Future<void> openPos(WidgetTester tester) async {
  await tester.tap(find.text('Vente (caisse)'));
  await tester.pumpAndSettle();
}

Future<void> addSavonAndPay(
  WidgetTester tester, {
  bool alreadyInPos = false,
}) async {
  if (!alreadyInPos) await openPos(tester);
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

  testWidgets(
    'vente complète : enregistrée localement puis confirmée par le serveur',
    (tester) async {
      tall(tester);
      final server = FakeSyncServer();
      final fake = api(server: server);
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

      // Une seule opération envoyée, avec identifiant stable et sans total ni tenant.
      expect(server.pushCount, 1);
      final op =
          (server.pushedBodies.single['operations'] as List).single
              as Map<String, dynamic>;
      expect(op['id'], matches(RegExp(r'^[A-Za-z0-9._:-]{8,64}$')));
      expect(op['type'], 'sale.create');
      expect(op['schemaVersion'], 1);
      final payload = op['payload'] as Map<String, dynamic>;
      expect(payload.containsKey('tenantId'), isFalse);
      expect(payload.containsKey('total'), isFalse); // le serveur seul calcule
      final line = (payload['lines'] as List).single as Map<String, dynamic>;
      expect(line['quantity'], '1'); // chaîne
      expect((payload['payments'] as List).single, {
        'methodId': 'pm1',
        'amount': '11.55',
      });
      // Reçu officiel du serveur (la vente est confirmée), pas de bandeau « en attente ».
      expect(find.text('Reçu'), findsOneWidget);
      expect(find.text('Acme'), findsOneWidget);
      expect(find.textContaining('V-PRI-000001'), findsOneWidget);
      expect(
        find.textContaining('En attente de synchronisation'),
        findsNothing,
      );
    },
  );

  testWidgets(
    'retour : quantités par ligne, motif, clé d\'idempotence, appel unique',
    (tester) async {
      tall(tester);
      final fake = api(extraPermissions: ['sales.refund']);
      await tester.pumpWidget(app(fake));
      await tester.pumpAndSettle();
      await addSavonAndPay(tester);
      await tester.tap(find.text('Valider la vente'));
      await tester.pumpAndSettle();
      expect(find.text('Imprimer le reçu'), findsOneWidget);
      await tester.tap(find.text('Retour / remboursement'));
      await tester.pumpAndSettle();
      // Sans quantité ni motif : aucun appel réseau.
      await tester.tap(find.text('Rembourser'));
      await tester.pumpAndSettle();
      expect(fake.count('POST', '/sales/s1/returns'), 0);
      await tester.tap(find.text('Retour / remboursement'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '1');
      await tester.enterText(
        find.widgetWithText(TextField, 'Motif (obligatoire)'),
        'défaut',
      );
      await tester.tap(find.text('Rembourser'));
      await tester.pumpAndSettle();
      expect(fake.count('POST', '/sales/s1/returns'), 1);
      final req = fake.requests.firstWhere(
        (r) => r.url.path.endsWith('/sales/s1/returns'),
      );
      expect(
        req.headers['Idempotency-Key'],
        matches(RegExp(r'^[A-Za-z0-9._:-]{8,128}$')),
      );
      expect(req.body, contains('"saleLineId":"l1"'));
      expect(req.body, contains('"quantity":"1"'));
      expect(req.body, isNot(contains('tenant')));
      expect(req.url.path, isNot(contains('local-'))); // identifiant serveur
    },
  );

  testWidgets(
    'hors ligne : la vente est enregistrée, le reçu est provisoire, puis confirmé au retour du réseau',
    (tester) async {
      tall(tester);
      final server = FakeSyncServer();
      final fake = api(server: server);
      await tester.pumpWidget(app(fake));
      await tester
          .pumpAndSettle(); // première synchronisation : catalogue en cache
      expect(find.byKey(const Key('sync-chip')), findsWidgets);

      await openPos(tester); // caisse ouverte en ligne : elle est mise en cache
      server.online = false; // le réseau tombe
      await addSavonAndPay(tester, alreadyInPos: true);
      await tester.tap(find.text('Valider la vente'));
      await tester.pumpAndSettle();

      expect(find.text('Reçu'), findsOneWidget);
      expect(
        find.textContaining('En attente de synchronisation'),
        findsWidgets,
      );
      expect(find.textContaining('LOCAL-'), findsOneWidget);
      expect(find.text('Annuler la vente'), findsNothing);
      expect(
        find.textContaining('Hors ligne'),
        findsWidgets,
      ); // indicateur d'état

      // Rien n'a atteint le serveur ; l'opération attend dans la file avec son identifiant.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(MaterialApp)),
      );
      final outbox = container.read(outboxRepositoryProvider).requireValue;
      final queued = (await tester.runAsync(outbox.all))!;
      expect(queued.single.status, OpStatus.pending);
      expect(server.pushedBodies, isEmpty);
      final firstId = queued.single.id;

      // Le réseau revient : la même opération (même identifiant) est confirmée.
      server.online = true;
      unawaited(container.read(syncControllerProvider.notifier).syncNow());
      await tester.pumpAndSettle();
      expect(server.pushedBodies, hasLength(1));
      expect(server.accepted.keys.single, firstId);
      expect(find.textContaining('V-PRI-000001'), findsOneWidget);
      expect(
        find.textContaining('En attente de synchronisation'),
        findsNothing,
      );
    },
  );

  testWidgets('montant insuffisant refusé côté client, sans appel réseau', (
    tester,
  ) async {
    tall(tester);
    final server = FakeSyncServer();
    final fake = api(server: server);
    await tester.pumpWidget(app(fake));
    await tester.pumpAndSettle();
    await addSavonAndPay(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Montant'), '5');
    await tester.pump();
    expect(find.text('Reste à payer : 6.55'), findsOneWidget);
    await tester.tap(find.text('Valider la vente'));
    await tester.pumpAndSettle();
    expect(find.text('Le montant encaissé est insuffisant.'), findsOneWidget);
    expect(server.pushCount, 0);
  });

  testWidgets(
    'vente à crédit : réservée à sales.credit, créance envoyée avec le client',
    (tester) async {
      tall(tester);
      // Sans le droit : aucune option de crédit.
      final plain = api();
      await tester.pumpWidget(app(plain));
      await tester.pumpAndSettle();
      await addSavonAndPay(tester);
      expect(find.text('Vente à crédit'), findsNothing);
      await tester.tap(find.text('Annuler'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'vente à crédit : client obligatoire, puis opération avec customerId et onCredit',
    (tester) async {
      tall(tester);
      final server = FakeSyncServer();
      final fake = api(server: server, extraPermissions: ['sales.credit']);
      await tester.pumpWidget(app(fake));
      await tester.pumpAndSettle();
      await addSavonAndPay(tester);
      await tester.tap(find.text('Vente à crédit'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Montant'), '5');
      await tester.pump();
      expect(find.text('À crédit : 6.55'), findsOneWidget);
      // Sans client : refusé, rien n'est envoyé.
      await tester.tap(find.text('Valider la vente'));
      await tester.pumpAndSettle();
      expect(find.text('Choisissez le client à créditer.'), findsOneWidget);
      expect(server.pushCount, 0);

      await tester.tap(
        find.widgetWithText(DropdownButtonFormField<String>, 'Client'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Marie Dupont').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Valider la vente'));
      await tester.pumpAndSettle();
      expect(server.pushCount, 1);
      final op =
          (server.pushedBodies.single['operations'] as List).single
              as Map<String, dynamic>;
      final payload = op['payload'] as Map<String, dynamic>;
      expect(payload['customerId'], 'c1');
      expect(payload['onCredit'], isTrue);
      expect((payload['payments'] as List).single, {
        'methodId': 'pm1',
        'amount': '5.00',
      });
      expect(payload.containsKey('total'), isFalse);
    },
  );
}
