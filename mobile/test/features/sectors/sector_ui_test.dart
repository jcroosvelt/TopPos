import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:toppos/app/app.dart';
import 'package:toppos/core/auth/token_store.dart';
import 'package:toppos/core/config/app_config.dart';
import 'package:toppos/core/format/amount.dart';
import 'package:toppos/features/auth/presentation/auth_controller.dart';
import 'package:toppos/features/sectors/presentation/kitchen_page.dart';
import 'package:toppos/features/system_status/presentation/system_status_providers.dart';

import '../../support/fake_api.dart';
import '../../support/fake_sync_server.dart';

typedef Route = http.Response? Function(http.Request r, String path);

FakeApi api(List<String> modules, List<String> permissions, Route route) {
  final sync = FakeSyncServer();
  return FakeApi((r, i) {
    final path = r.url.path.replaceFirst('/api/v1', '');
    if (path == '/auth/refresh') {
      final s = sessionJson();
      final p = s['profile'] as Map<String, dynamic>;
      p['permissions'] = permissions;
      p['branchId'] = 'br1';
      p['license'] = {
        'state': 'active',
        'valid': true,
        'expiresAt': '2099-01-01T00:00:00.000Z',
        'offlineGraceHours': 72,
        'validatedAt': DateTime.now().toUtc().toIso8601String(),
        'modules': modules,
        'limits': <String, dynamic>{},
      };
      return jsonResponse(200, s);
    }
    final hit = route(r, path);
    if (hit != null) return hit;
    if (path.contains('/sync/')) return sync.handle(r);
    return jsonResponse(404, errorJson(404, 'not_found'));
  });
}

Future<void> open(WidgetTester tester, FakeApi fake, String route) async {
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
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
    ),
  );
  await tester.pumpAndSettle();
  GoRouterHelper(tester.element(find.byType(Scaffold).first)).go(route);
  await tester.pumpAndSettle();
}

Map<String, dynamic> body(FakeApi f, String method, String end) => jsonDecode(
  f.requests
      .lastWhere((r) => r.method == method && r.url.path.endsWith(end))
      .body,
) as Map<String, dynamic>;

void main() {
  testWidgets('menu : une extension n’apparaît que si elle est au contrat', (
    tester,
  ) async {
    const rights = ['sales.create', 'kitchen.manage', 'inventory.view'];
    await open(tester, api(const [], rights, (_, _) => null), '/');
    expect(find.text('Restaurant'), findsNothing);
    expect(find.text('Lots'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await open(tester, api(const ['restaurant'], rights, (_, _) => null), '/');
    expect(find.text('Restaurant'), findsWidgets);
    expect(find.text('Cuisine'), findsWidgets);
    expect(find.text('Lots'), findsNothing);
  });

  testWidgets(
    'restaurant : table libre, commande, renvoi sans doublon, cuisine, addition',
    (tester) async {
      var opened = false;
      var sent = false;
      var paid = false;
      var failNext = true;
      final items = <Map<String, dynamic>>[];
      Map<String, dynamic> order() => {
        'id': 'o1',
        'number': 'C-1',
        'branchId': 'br1',
        'kind': 'dine_in',
        'status': paid ? 'closed' : 'open',
        'table': {'id': 't1', 'name': 'T1'},
        'guests': 2,
        'note': null,
        'version': 1,
        'totalDue': paid ? '0.00' : '23.10',
        'items': [
          for (final i in items)
            {
              ...i,
              'name': 'Savon',
              'paidQuantity': paid ? i['quantity'] : '0.000',
              'status': sent ? 'sent' : 'pending',
              'cancelReason': null,
            },
        ],
        'tickets': <Object>[],
        'bills': <Object>[],
      };
      final fake = api(
        const ['restaurant'],
        const ['sales.create', 'sales.view', 'products.view'],
        (r, path) {
          if (path == '/restaurant/tables') {
            return jsonResponse(200, [
              {
                'id': 't1',
                'branchId': 'br1',
                'name': 'T1',
                'area': 'Terrasse',
                'seats': 4,
                'isActive': true,
                'version': 1,
                'openOrder': opened
                    ? {'id': 'o1', 'number': 'C-1', 'guests': 2, 'ready': false}
                    : null,
              },
            ]);
          }
          if (path == '/restaurant/orders' && r.method == 'GET') {
            return jsonResponse(200, {'items': <Object>[], 'total': 0});
          }
          if (path == '/restaurant/orders') {
            opened = true;
            return jsonResponse(201, order());
          }
          if (path == '/restaurant/orders/o1') {
            return jsonResponse(200, order());
          }
          if (path == '/restaurant/orders/o1/items') {
            if (failNext) {
              failNext = false;
              throw http.ClientException('réponse perdue');
            }
            final list =
                (jsonDecode(r.body) as Map<String, dynamic>)['items'] as List;
            for (final i in list.cast<Map<String, dynamic>>()) {
              items.add({...i, 'quantity': '${i['quantity']}.000'});
            }
            return jsonResponse(201, order());
          }
          if (path == '/restaurant/orders/o1/send') {
            sent = true;
            return jsonResponse(201, order());
          }
          if (path == '/restaurant/orders/o1/bills') {
            paid = true;
            return jsonResponse(201, {
              'order': order(),
              'sale': {'id': 's1'},
              'saleId': 's1',
            });
          }
          if (path == '/payment-methods') {
            return jsonResponse(200, [
              {'id': 'pm1', 'code': 'cash', 'name': 'Espèces', 'kind': 'cash'},
            ]);
          }
          return null;
        },
      );
      await open(tester, fake, '/restaurant');
      expect(find.text('Libre · 4 places'), findsOneWidget);
      await tester.tap(find.text('T1'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '2');
      await tester.tap(find.text('Ouvrir la commande'));
      await tester.pumpAndSettle();
      expect(body(fake, 'POST', '/restaurant/orders')['guests'], 2);

      await tester.tap(find.text('Ajouter'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Savon'));
      await tester.pump();
      await tester.tap(find.byTooltip('Plus'));
      await tester.pump();
      await tester.tap(find.text('Ajouter (1)'));
      await tester.pumpAndSettle();
      // Réponse perdue : la ligne reste à l'écran et l'encaissement est bloqué.
      final first = body(fake, 'POST', '/items');
      expect(find.textContaining('pas encore enregistrée'), findsOneWidget);
      await tester.tap(find.text('Renvoyer'));
      await tester.pumpAndSettle();
      expect(body(fake, 'POST', '/items'), first); // mêmes identifiants
      expect(find.text('2 × Savon'), findsOneWidget);
      expect(find.textContaining('pas encore enregistrée'), findsNothing);

      await tester.tap(find.text('Envoyer en cuisine'));
      await tester.pumpAndSettle();
      expect(fake.count('POST', '/restaurant/orders/o1/send'), 1);

      // Partage : une seule pièce, 10,50 + 10 % de taxe.
      await tester.tap(find.text('Partager l’addition'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Plus'));
      await tester.pumpAndSettle();
      expect(find.text('Cette addition : 11.55'), findsOneWidget);
      await tester.tap(find.text('Annuler').last);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('bill-all')));
      await tester.pumpAndSettle();
      expect(find.text('Encaisser 23.10'), findsOneWidget);
      await tester.tap(find.text('Valider la vente'));
      await tester.pumpAndSettle();
      final bill = fake.requests.lastWhere(
        (r) => r.url.path.endsWith('/restaurant/orders/o1/bills'),
      );
      expect(bill.headers['idempotency-key'], isNotEmpty);
      final b = jsonDecode(bill.body) as Map<String, dynamic>;
      expect(b['payments'], [
        {'methodId': 'pm1', 'amount': '23.10'},
      ]);
      expect(fake.count('GET', '/sales/s1'), greaterThan(0)); // le reçu s'ouvre
    },
  );

  testWidgets('cuisine : avancement d’un bon, relecture périodique', (
    tester,
  ) async {
    var status = 'queued';
    final fake = api(const ['restaurant'], const ['kitchen.manage'], (r, path) {
      if (path == '/restaurant/kitchen') {
        return jsonResponse(200, [
          {
            'id': 'k1',
            'number': 'B-1',
            'status': status,
            'version': 1,
            'createdAt': DateTime.now().toUtc().toIso8601String(),
            'orderNumber': 'C-1',
            'orderNote': null,
            'tableName': 'T1',
            'items': [
              {
                'id': 'i1',
                'name': 'Griot',
                'quantity': '2.000',
                'note': 'sans piment',
                'cancelled': false,
              },
            ],
          },
        ]);
      }
      if (path == '/restaurant/kitchen/k1') {
        status =
            (jsonDecode(r.body) as Map<String, dynamic>)['status'] as String;
        return jsonResponse(200, {'id': 'k1', 'status': status, 'version': 2});
      }
      return null;
    });
    await open(tester, fake, '/kitchen');
    expect(find.text('2 × Griot'), findsOneWidget);
    expect(find.textContaining('sans piment'), findsOneWidget);
    await tester.tap(find.text('Commencer'));
    await tester.pumpAndSettle();
    expect(find.text('Prêt'), findsOneWidget);
    final before = fake.count('GET', '/restaurant/kitchen');
    await tester.pump(kitchenRefresh);
    await tester.pumpAndSettle();
    expect(fake.count('GET', '/restaurant/kitchen'), before + 1);
    // La relecture s'arrête en quittant l'écran.
    GoRouterHelper(tester.element(find.byType(Scaffold).first)).go('/');
    await tester.pumpAndSettle();
    await tester.pump(kitchenRefresh * 2);
    expect(fake.count('GET', '/restaurant/kitchen'), before + 1);
  });

  testWidgets('pharmacie : blocage motivé et traçabilité d’un lot', (
    tester,
  ) async {
    final fake = api(
      const ['pharmacy'],
      const ['inventory.view', 'inventory.adjust'],
      (r, path) {
        if (path == '/pharmacy/lots') {
          return jsonResponse(200, {
            'items': [
              {
                'id': 'l1',
                'lotNumber': 'LOT-7',
                'expiryDate': '2027-01-10',
                'daysLeft': 18,
                'state': 'expiring',
                'blockReason': null,
                'variantId': 'v1',
                'productName': 'Paracétamol',
                'variantName': null,
                'sku': 'PAR',
                'quantity': '12.000',
                'version': 4,
              },
            ],
            'page': 1,
            'pageSize': 50,
            'total': 1,
          });
        }
        if (path == '/pharmacy/lots/l1/trace') {
          return jsonResponse(200, {
            'lotNumber': 'LOT-7',
            'expiryDate': '2027-01-10',
            'isBlocked': false,
            'productName': 'Paracétamol',
            'balances': [
              {'branch': 'Principale', 'quantity': '12.000'},
            ],
            'movements': [
              {
                'at': '2026-12-20T10:00:00.000Z',
                'branch': 'Principale',
                'type': 'issue',
                'reference': null,
                'quantityDelta': '-2.000',
                'sale': {
                  'id': 's1',
                  'number': 'V-9',
                  'customer': {'name': 'Marie', 'phone': '3700'},
                },
              },
            ],
          });
        }
        if (path == '/pharmacy/lots/l1') {
          return jsonResponse(200, {'id': 'l1', 'version': 5});
        }
        return null;
      },
    );
    await open(tester, fake, '/lots');
    expect(find.textContaining('LOT-7'), findsOneWidget);
    expect(find.textContaining('18 j'), findsOneWidget);
    await tester.tap(find.byTooltip('Traçabilité'));
    await tester.pumpAndSettle();
    expect(find.textContaining('V-9 · Marie 3700'), findsOneWidget);
    await tester.tap(find.text('Fermer'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Bloquer ou corriger'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.textContaining('motif est obligatoire'), findsOneWidget);
    expect(fake.count('PATCH', '/pharmacy/lots/l1'), 0);
    await tester.enterText(
      find.widgetWithText(TextField, 'Motif *'),
      'Rappel fabricant',
    );
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(body(fake, 'PATCH', '/pharmacy/lots/l1'), {
      'version': 4,
      'reason': 'Rappel fabricant',
      'isBlocked': true,
    });
  });

  testWidgets('stock : une entrée d’article suivi exige lot et date', (
    tester,
  ) async {
    final fake = api(
      const ['pharmacy'],
      const ['inventory.view', 'inventory.adjust'],
      (r, path) {
        if (path == '/stock/balances') {
          return jsonResponse(200, {
            'items': [
              {
                'variantId': 'v1',
                'productId': 'p1',
                'productName': 'Paracétamol',
                'variantName': null,
                'sku': 'PAR',
                'quantity': '0.000',
                'minStock': '0.000',
                'isLow': false,
                'trackLots': true,
              },
            ],
            'page': 1,
            'pageSize': 50,
            'total': 1,
          });
        }
        if (path == '/branches') {
          return jsonResponse(200, [
            {
              'id': 'br1',
              'code': 'PRI',
              'name': 'Principale',
              'isActive': true,
            },
          ]);
        }
        if (path == '/stock/movements') return jsonResponse(201, {'id': 'm1'});
        return null;
      },
    );
    await open(tester, fake, '/stock');
    await tester.tap(find.textContaining('Paracétamol').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Quantité'), '10');
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Numéro de lot manquant'), findsOneWidget);
    expect(fake.count('POST', '/stock/movements'), 0);
    await tester.enterText(find.widgetWithText(TextField, 'N° de lot'), 'L-1');
    await tester.enterText(
      find.widgetWithText(TextField, 'Péremption'),
      '2028-05-31',
    );
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(body(fake, 'POST', '/stock/movements')['lots'], [
      {'lotNumber': 'L-1', 'expiryDate': '2028-05-31', 'quantity': '10'},
    ]);
  });

  testWidgets('supermarché : rayon créé, préfixe de balance ajouté', (
    tester,
  ) async {
    final aisles = <Map<String, dynamic>>[];
    final fake = api(
      const ['supermarket'],
      const ['products.view', 'products.edit', 'settings.manage'],
      (r, path) {
        if (path == '/supermarket/aisles') {
          if (r.method == 'POST') {
            final b = jsonDecode(r.body) as Map<String, dynamic>;
            aisles.add({
              ...b,
              'id': 'a1',
              'isActive': true,
              'version': 1,
              'products': <Object>[],
            });
            return jsonResponse(201, aisles.last);
          }
          return jsonResponse(200, aisles);
        }
        if (path == '/supermarket/scale') {
          return jsonResponse(200, {
            'formats': [
              {'prefix': '21', 'decimals': 3},
            ],
            'plus': [
              {'code': '00042', 'variantId': 'v1', 'name': 'Tomates'},
            ],
          });
        }
        if (path == '/supermarket/scale/formats') {
          return jsonResponse(200, {'formats': <Object>[]});
        }
        return null;
      },
    );
    await open(tester, fake, '/aisles');
    await tester.tap(find.text('Nouveau rayon'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'A1');
    await tester.tap(find.text('Suivant'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Boissons');
    await tester.tap(find.text('Créer'));
    await tester.pumpAndSettle();
    expect(find.text('A1 · Boissons'), findsOneWidget);
    expect(body(fake, 'POST', '/aisles')['branchId'], 'br1');

    await tester.tap(find.text('Balance'));
    await tester.pumpAndSettle();
    expect(find.text('Tomates'), findsOneWidget);
    await tester.tap(find.text('Ajouter un préfixe'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ajouter'));
    await tester.pumpAndSettle();
    expect(body(fake, 'PUT', '/scale/formats')['formats'], [
      {'prefix': '21', 'decimals': 3},
      {'prefix': '20', 'decimals': 3},
    ]);
  });

  testWidgets('produit : grille de variantes, conditionnement, palier', (
    tester,
  ) async {
    final units = <Map<String, dynamic>>[];
    final fake = api(
      const ['boutique', 'wholesale'],
      const [
        'products.view',
        'products.create',
        'products.edit',
        'products.edit_price',
      ],
      (r, path) {
        if (path == '/products/p1') {
          return jsonResponse(200, {...FakeSyncServer.savon(), 'version': 1});
        }
        if (path == '/boutique/products/p1/matrix') {
          return r.method == 'POST'
              ? jsonResponse(201, {'created': 6, 'skipped': 0, 'variants': []})
              : jsonResponse(200, {'variants': <Object>[]});
        }
        if (path == '/sale-units') {
          if (r.method == 'POST') {
            units.add({
              ...jsonDecode(r.body) as Map<String, dynamic>,
              'id': 'su1',
              'isActive': true,
              'version': 1,
            });
            return jsonResponse(201, units.last);
          }
          return jsonResponse(200, units);
        }
        if (path == '/wholesale/variants/v1/tiers') {
          return jsonResponse(200, [
            {'minQuantity': '12.000', 'unitPrice': '9.0000'},
          ]);
        }
        return null;
      },
    );
    await open(tester, fake, '/products/p1/edit');
    await tester.tap(find.text('Tailles, couleurs et variantes'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('matrix-values-0')), 'S, M, L');
    await tester.enterText(
      find.byKey(const Key('matrix-values-1')),
      'Rouge, Noir',
    );
    await tester.pump();
    expect(find.text('6 combinaison(s).'), findsOneWidget);
    await tester.tap(find.text('Créer les variantes'));
    await tester.pumpAndSettle();
    expect(body(fake, 'POST', '/matrix')['axes'], [
      {
        'name': 'Taille',
        'values': ['S', 'M', 'L'],
      },
      {
        'name': 'Couleur',
        'values': ['Rouge', 'Noir'],
      },
    ]);

    await tester.tap(find.text('Conditionnements'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Nom (ex. Carton)'),
      'Carton',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Contenu (pce)'),
      '12',
    );
    await tester.tap(find.text('Ajouter'));
    await tester.pumpAndSettle();
    expect(find.text('Carton = 12 pce'), findsOneWidget);
    await tester.tap(find.text('Fermer'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Prix par quantité'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Dès 12'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'À partir de'), '50');
    await tester.enterText(
      find.widgetWithText(TextField, 'Prix unitaire'),
      '8',
    );
    await tester.tap(find.text('Ajouter'));
    await tester.pumpAndSettle();
    expect(body(fake, 'PUT', '/tiers')['tiers'], hasLength(2));
  });

  testWidgets('nouveau produit : créer une unité et la choisir aussitôt', (
    tester,
  ) async {
    final units = <Map<String, dynamic>>[
      {'id': 'u1', 'code': 'pce', 'name': 'Pièce', 'allowDecimal': false},
    ];
    final fake = api(
      const ['hardware'],
      const ['products.view', 'products.create', 'products.edit'],
      (r, path) {
        if (path != '/units') return null;
        if (r.method == 'GET') return jsonResponse(200, units);
        units.add({...jsonDecode(r.body) as Map<String, dynamic>, 'id': 'u2'});
        return jsonResponse(201, units.last);
      },
    );
    await open(tester, fake, '/products/new');
    await tester.tap(find.byTooltip('Nouvelle unité'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Code (ex. m2)'),
      'm2',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Nom (ex. Mètre carré)'),
      'Mètre carré',
    );
    await tester.tap(find.byType(Switch).last);
    await tester.tap(find.text('Créer'));
    await tester.pumpAndSettle();
    expect(body(fake, 'POST', '/units'), {
      'code': 'm2',
      'name': 'Mètre carré',
      'allowDecimal': true,
    });
    expect(find.text('m2'), findsOneWidget);
  });

  test('prix affiché : décimales utiles seulement', () {
    expect(showPrice('270.0000'), '270.00');
    expect(showPrice('8.3333'), '8.3333');
    expect(showPrice('0.0150'), '0.015');
    expect(showPrice('12'), '12.00');
  });

  testWidgets('bon de commande : les lots sont demandés à la réception', (
    tester,
  ) async {
    final fake = api(const ['pharmacy'], const ['purchases.manage'], (r, path) {
      if (path == '/purchase-orders') {
        return jsonResponse(200, {
          'items': [
            {
              'id': 'o1',
              'number': 'BC-1',
              'status': 'ordered',
              'supplier': {'id': 's1', 'name': 'Labo'},
              'total': '50.0000',
              'items': [
                {
                  'variantId': 'v1',
                  'productName': 'Paracétamol',
                  'quantity': '10.000',
                  'trackLots': true,
                },
              ],
            },
          ],
        });
      }
      if (path == '/purchase-orders/o1/receive') {
        return jsonResponse(201, {'id': 'o1'});
      }
      return null;
    });
    await open(tester, fake, '/purchase-orders');
    await tester.tap(find.text('Réceptionner'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Autre lot'));
    await tester.pumpAndSettle();
    for (final (i, n, d, q) in const [
      (0, 'A', '2028-01-31', '4'),
      (1, 'B', '2028-06-30', '5'),
    ]) {
      await tester.enterText(
        find.widgetWithText(TextField, 'N° de lot').at(i),
        n,
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Péremption').at(i),
        d,
      );
      await tester.enterText(find.widgetWithText(TextField, 'Qté').at(i), q);
    }
    await tester.tap(find.text('Réceptionner').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('somme des lots (9) diffère'), findsOneWidget);
    expect(fake.count('POST', '/receive'), 0);
    await tester.enterText(find.widgetWithText(TextField, 'Qté').at(1), '6');
    await tester.tap(find.text('Réceptionner').last);
    await tester.pumpAndSettle();
    final lots = body(fake, 'POST', '/receive')['lots'] as List;
    expect(lots, hasLength(2));
    expect(lots.last, {
      'variantId': 'v1',
      'lotNumber': 'B',
      'expiryDate': '2028-06-30',
      'quantity': '6',
    });
  });

  testWidgets('client : passage au tarif de gros', (tester) async {
    var group = 'retail';
    final fake = api(
      const ['wholesale'],
      const ['customers.view', 'customers.manage', 'products.edit_price'],
      (r, path) {
        if (path == '/customers/c1') {
          return jsonResponse(200, {
            'id': 'c1',
            'code': 'C1',
            'name': 'Marie',
            'phone': null,
            'isActive': true,
            'creditLimit': '0.0000',
            'balance': '0.0000',
            'availableCredit': '0.0000',
            'priceGroup': group,
          });
        }
        if (path == '/customers/c1/statement') {
          return jsonResponse(200, {'items': <Object>[], 'total': 0});
        }
        if (path == '/wholesale/customers/c1/price-group') {
          group =
              (jsonDecode(r.body) as Map<String, dynamic>)['priceGroup']
                  as String;
          return jsonResponse(200, {'id': 'c1', 'priceGroup': group});
        }
        return null;
      },
    );
    await open(tester, fake, '/customers/c1');
    final toggle = find.widgetWithText(SwitchListTile, 'Tarif de gros');
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(group, 'wholesale');
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
  });

  testWidgets('caisse : étiquette de balance scannée, filtre par rayon', (
    tester,
  ) async {
    final savon = FakeSyncServer.savon();
    final tomate = {
      ...FakeSyncServer.savon(id: 'p2', v: 'v2'),
      'name': 'Tomates',
      'unit': {'id': 'u2', 'code': 'kg', 'allowDecimal': true},
    };
    ((tomate['variants'] as List).first as Map<String, dynamic>)
      ..['sku'] = 'TOM'
      ..['barcodes'] = <Object>[];
    final server = FakeSyncServer(products: [savon, tomate]);
    final fake = api(
      const ['supermarket'],
      const ['sales.create', 'products.view'],
      (r, path) {
        if (path == '/sync/pull') {
          final j = jsonDecode(server.handle(r).body) as Map<String, dynamic>;
          j['sectors'] = {
            'modules': ['supermarket'],
            'saleUnits': <Object>[],
            'priceTiers': <Object>[],
            'scaleFormats': [
              {'prefix': '21', 'decimals': 3},
            ],
            'plus': [
              {'code': '00042', 'variantId': 'v2'},
            ],
            'aisles': [
              {
                'id': 'a1',
                'code': 'B2',
                'name': 'Frais',
                'productIds': ['p2'],
              },
            ],
          };
          return jsonResponse(200, j);
        }
        if (path == '/cash-sessions/current') {
          return jsonResponse(200, {
            'session': {
              'id': 'cs1',
              'branchId': 'br1',
              'status': 'open',
              'openingFloat': '0.00',
            },
          });
        }
        return null;
      },
    );
    await open(tester, fake, '/pos');
    await tester.enterText(find.byType(TextField).first, '2100042012349');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('1.234'), findsOneWidget);
    expect(find.text('Savon'), findsOneWidget);
    await tester.tap(find.text('B2 · Frais'));
    await tester.pumpAndSettle();
    expect(find.text('Savon'), findsNothing);
    expect(find.text('Tomates'), findsWidgets);
  });
}
