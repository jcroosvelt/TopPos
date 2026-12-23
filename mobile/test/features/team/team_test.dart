import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:toppos/app/app.dart';
import 'package:toppos/core/auth/token_store.dart';
import 'package:toppos/core/config/app_config.dart';
import 'package:toppos/features/auth/presentation/auth_controller.dart';
import 'package:toppos/features/system_status/presentation/system_status_providers.dart';

import '../../support/fake_api.dart';
import '../../support/fake_sync_server.dart';

const all = [
  'sales.create',
  'users.manage',
  'roles.manage',
  'branches.manage',
  'devices.manage',
];

/// Serveur d'équipe en mémoire : mêmes chemins et mêmes formes que l'API.
class Team {
  final users = <Map<String, dynamic>>[
    _user('u1', 'Marie Propriétaire', 'owner', 'Propriétaire'),
    _user('u2', 'Jean Caissier', 'cashier', 'Caissier'),
  ];
  final roles = <Map<String, dynamic>>[
    _role('r-owner', 'owner', 'Propriétaire', all, system: true),
    _role('r-cashier', 'cashier', 'Caissier', ['sales.create'], system: true),
  ];
  final devices = <Map<String, dynamic>>[
    {
      'id': 'd1',
      'name': 'Tablette caisse',
      'platform': 'android',
      'status': 'active',
      'lastSeenAt': '2026-12-22T10:00:00.000Z',
    },
  ];
  final branches = <Map<String, dynamic>>[
    {
      'id': 'br1',
      'code': 'PRI',
      'name': 'Principale',
      'isActive': true,
      'version': 1,
    },
  ];
  String? refuse;

  static Map<String, dynamic> _user(
    String id,
    String name,
    String code,
    String role,
  ) => {
    'id': id,
    'fullName': name,
    'email': '$id@acme.test',
    'status': 'active',
    'role': {'id': 'r-$code', 'code': code, 'name': role},
    'branchId': null,
  };

  static Map<String, dynamic> _role(
    String id,
    String code,
    String name,
    List<String> permissions, {
    bool system = false,
  }) => {
    'id': id,
    'code': code,
    'name': name,
    'isSystem': system,
    'memberCount': system ? 1 : 0,
    'permissions': permissions,
  };

  http.Response? handle(http.Request r, String path) {
    if (r.method != 'GET' && refuse != null) {
      return jsonResponse(409, errorJson(409, refuse!));
    }
    Map<String, dynamic> body() => jsonDecode(r.body) as Map<String, dynamic>;
    Object page(List<Object> items) => {
      'items': items,
      'page': 1,
      'pageSize': 100,
      'total': items.length,
    };
    switch ((r.method, path)) {
      case ('GET', '/users'):
        return jsonResponse(200, page(users));
      case ('POST', '/users'):
        final b = body();
        users.add(_user('u3', b['fullName'] as String, 'cashier', 'Caissier'));
        return jsonResponse(201, {
          'user': users.last,
          'temporaryPassword': 'Provisoire-123',
        });
      case ('PATCH', '/users/u2'):
        users[1].addAll(body()..remove('roleId'));
        return jsonResponse(200, users[1]);
      case ('GET', '/roles'):
        return jsonResponse(200, roles);
      case ('POST', '/roles'):
        final b = body();
        roles.add(
          _role(
            'r3',
            'custom_x',
            b['name'] as String,
            (b['permissions'] as List).cast<String>(),
          ),
        );
        return jsonResponse(201, roles.last);
      case ('GET', '/permissions'):
        return jsonResponse(200, [
          for (final p in all) {'code': p, 'description': 'Droit $p'},
        ]);
      case ('GET', '/branches'):
        return jsonResponse(200, branches);
      case ('POST', '/branches'):
        branches.add({'id': 'br2', 'isActive': true, 'version': 1, ...body()});
        return jsonResponse(201, branches.last);
      case ('PATCH', '/branches/br1'):
        branches[0].addAll(body());
        return jsonResponse(200, branches[0]);
      case ('GET', '/devices'):
        return jsonResponse(200, page(devices));
      case ('POST', '/devices/d1/revoke'):
        devices[0]['status'] = 'revoked';
        return http.Response('', 204);
      case ('POST', '/devices/d1/reactivate'):
        devices[0]['status'] = 'active';
        return http.Response('', 204);
    }
    return null;
  }
}

Future<FakeApi> open(
  WidgetTester tester,
  Team team, {
  List<String> permissions = all,
  Size size = const Size(1200, 1000),
  String route = '/team',
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final sync = FakeSyncServer();
  final fake = FakeApi((r, i) {
    final path = r.url.path.replaceFirst('/api/v1', '');
    if (path == '/auth/refresh') {
      final s = sessionJson();
      (s['profile'] as Map<String, dynamic>)['permissions'] = permissions;
      return jsonResponse(200, s);
    }
    if (path.contains('/sync/')) return sync.handle(r);
    return team.handle(r, path) ??
        jsonResponse(404, errorJson(404, 'not_found'));
  });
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
  return fake;
}

Future<void> tap(WidgetTester tester, Finder f) async {
  await tester.tap(f);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('créer un employé : mot de passe provisoire affiché une fois', (
    tester,
  ) async {
    final team = Team();
    final fake = await open(tester, team);
    expect(find.text('Marie Propriétaire (vous)'), findsOneWidget);
    await tap(tester, find.text('Nouvel employé'));

    // Rien n'est envoyé tant que le formulaire est incomplet.
    await tap(tester, find.text('Créer'));
    expect(find.text('Nom obligatoire.'), findsOneWidget);
    expect(find.text('E-mail invalide.'), findsOneWidget);
    expect(find.text('Choisissez un rôle.'), findsOneWidget);
    expect(fake.count('POST', '/users'), 0);

    await tester.enterText(find.byKey(const Key('user-name')), 'Paul Neuf');
    await tester.enterText(find.byKey(const Key('user-email')), 'paul@acme.ht');
    await tap(tester, find.byKey(const Key('user-role-2')));
    await tap(tester, find.text('Caissier').last);
    team.refuse = 'email_taken';
    await tap(tester, find.text('Créer'));
    expect(find.text('Cet e-mail est déjà utilisé.'), findsOneWidget);
    expect(find.text('Paul Neuf'), findsOneWidget); // la saisie est gardée

    team.refuse = null;
    await tap(tester, find.text('Créer'));
    expect(find.text('Provisoire-123'), findsOneWidget);
    final sent = jsonDecode(
      fake.requests.lastWhere((r) => r.method == 'POST').body,
    ) as Map<String, dynamic>;
    expect(sent, {
      'fullName': 'Paul Neuf',
      'email': 'paul@acme.ht',
      'roleId': 'r-cashier',
    });
    await tap(tester, find.text("C'est noté"));
    expect(find.text('Provisoire-123'), findsNothing);
    expect(find.text('Paul Neuf'), findsOneWidget);
  });

  testWidgets(
    'suspendre demande confirmation ; soi-même n’est pas modifiable',
    (tester) async {
      final team = Team();
      await open(tester, team);
      expect(find.byTooltip('Actions'), findsOneWidget); // Jean seulement
      await tap(tester, find.byTooltip('Actions'));
      await tap(tester, find.text('Suspendre'));
      await tap(tester, find.text('Annuler'));
      expect(team.users[1]['status'], 'active');
      await tap(tester, find.byTooltip('Actions'));
      await tap(tester, find.text('Suspendre'));
      await tap(tester, find.widgetWithText(FilledButton, 'Suspendre'));
      expect(find.text('Jean Caissier — suspendu'), findsOneWidget);
    },
  );

  testWidgets('rôle personnalisé, succursale et appareil', (tester) async {
    final team = Team();
    final fake = await open(tester, team);
    await tap(tester, find.text('Rôles'));
    await tap(tester, find.text('Nouveau rôle'));
    await tester.enterText(find.byType(TextField), 'Superviseur');
    await tap(tester, find.text('Suivant'));
    await tap(tester, find.byKey(const Key('perm-devices.manage')));
    await tap(tester, find.text('Enregistrer'));
    expect(team.roles.last['permissions'], ['devices.manage']);
    expect(find.text('Superviseur'), findsOneWidget);
    // Le rôle Propriétaire ne s'ouvre pas.
    await tap(tester, find.byKey(const Key('role-r-owner')));
    expect(find.byKey(const Key('perm-devices.manage')), findsNothing);

    await tap(tester, find.text('Succursales'));
    await tap(tester, find.text('Désactiver'));
    expect(find.text('Principale — désactivée'), findsOneWidget);
    final patch = fake.requests.lastWhere((r) => r.method == 'PATCH');
    expect(jsonDecode(patch.body), {'isActive': false, 'version': 1});

    await tap(tester, find.text('Appareils'));
    await tap(tester, find.text('Révoquer'));
    await tap(tester, find.widgetWithText(FilledButton, 'Révoquer'));
    expect(find.text('Tablette caisse — révoqué'), findsOneWidget);
    await tap(tester, find.text('Réactiver'));
    expect(find.text('Tablette caisse'), findsOneWidget);
  });

  testWidgets('chaque onglet suit son droit ; téléphone sans débordement', (
    tester,
  ) async {
    await open(
      tester,
      Team(),
      permissions: ['devices.manage'],
      size: const Size(360, 740),
    );
    expect(find.text('Appareils'), findsOneWidget);
    expect(find.text('Employés'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await open(tester, Team(), size: const Size(360, 740));
    for (final t in ['Rôles', 'Succursales', 'Appareils']) {
      await tap(tester, find.text(t));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('menu : « Équipe » absent sans aucun droit de gestion', (
    tester,
  ) async {
    await open(tester, Team(), permissions: ['sales.create'], route: '/');
    expect(find.text('Équipe'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await open(tester, Team(), permissions: ['devices.manage'], route: '/');
    expect(find.text('Équipe'), findsWidgets);
  });
}
