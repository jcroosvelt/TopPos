import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toppos/core/config/app_config.dart';
import 'package:toppos/features/admin/admin_pages.dart';
import 'package:toppos/features/system_status/presentation/system_status_providers.dart';

import '../../support/fake_api.dart';

void main() {
  FakeApi server({bool badLogin = false, bool mfa = false}) => FakeApi((r, i) {
    final p = r.url.path;
    if (p.endsWith('/admin/auth/login')) {
      if (mfa && !r.body.contains('"code"')) {
        return jsonResponse(401, errorJson(401, 'mfa_required'));
      }
      return badLogin
          ? jsonResponse(401, errorJson(401, 'invalid_credentials'))
          : jsonResponse(200, {
              'accessToken': 'platform-token',
              'tokenType': 'Bearer',
              'expiresIn': 1800,
              'admin': {
                'id': 'a1',
                'email': 'editeur@toppos.test',
                'fullName': 'Éditeur',
                'mustChangePassword': false,
              },
            });
    }
    if (p.endsWith('/admin/installations') && r.method == 'GET') {
      return jsonResponse(200, [
        {
          'id': 'i1',
          'status': 'active',
          'appVersion': '1.7.0',
          'lastLicenseCheckAt': '2027-03-01T10:00:00.000Z',
          'clientCompany': {'id': 'c1', 'legalName': 'Acme SARL'},
          'tenant': {'slug': 'acme', 'status': 'active'},
          'latestLicense': {
            'status': 'active',
            'expiresAt': '2028-03-01T00:00:00.000Z',
          },
          'modules': ['loyalty'],
        },
      ]);
    }
    if (p.endsWith('/admin/installations') && r.method == 'POST') {
      return jsonResponse(201, {
        'installationId': 'i2',
        'temporaryPassword': 'Tmp-Secret-12345',
      });
    }
    if (p.endsWith('/admin/installations/i1')) {
      return jsonResponse(200, {
        'id': 'i1',
        'status': 'active',
        'appVersion': null,
        'lastLicenseCheckAt': null,
        'clientCompany': {'id': 'c1', 'legalName': 'Acme SARL'},
        'tenant': {'slug': 'acme', 'status': 'active'},
        'modules': ['loyalty'],
        'supportRecords': [],
        'licenses': [
          {
            'id': 'l1',
            'status': 'active',
            'keyHint': 'abc123',
            'startsAt': '2027-01-01T00:00:00.000Z',
            'expiresAt': '2028-01-01T00:00:00.000Z',
            'offlineGraceHours': 72,
            'maxBranches': 1,
            'maxDevices': null,
            'maxUsers': null,
          },
        ],
      });
    }
    if (p.endsWith('/admin/licenses/l1') && r.method == 'PATCH') {
      return jsonResponse(200, {'id': 'l1'});
    }
    if (p.endsWith('/admin/clients')) return jsonResponse(200, []);
    if (p.endsWith('/admin/audit')) return jsonResponse(200, []);
    return jsonResponse(404, errorJson(404, 'not_found'));
  });

  Widget host(FakeApi fake) => ProviderScope(
    overrides: [
      appConfigProvider.overrideWithValue(
        const AppConfig(apiBaseUrl: 'http://x/api/v1'),
      ),
      httpClientProvider.overrideWithValue(fake.client),
    ],
    child: const MaterialApp(home: AdminGatePage()),
  );

  testWidgets('connexion refusée : message d’erreur, aucune donnée', (
    tester,
  ) async {
    final fake = server(badLogin: true);
    await tester.pumpWidget(host(fake));
    await tester.enterText(find.byKey(const Key('admin-email')), 'x@y.test');
    await tester.enterText(find.byKey(const Key('admin-password')), 'mauvais');
    await tester.tap(find.byKey(const Key('admin-login')));
    await tester.pumpAndSettle();
    expect(find.textContaining('incorrect'), findsOneWidget);
    expect(fake.count('GET', '/admin/installations'), 0);
  });

  testWidgets(
    'connexion puis liste des installations ; préparation avec mot de passe affiché une fois',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fake = server();
      await tester.pumpWidget(host(fake));
      await tester.enterText(
        find.byKey(const Key('admin-email')),
        'editeur@toppos.test',
      );
      await tester.enterText(
        find.byKey(const Key('admin-password')),
        'Un-mot-de-passe-solide-1',
      );
      await tester.tap(find.byKey(const Key('admin-login')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Acme SARL'), findsOneWidget);
      expect(find.textContaining('1.7.0'), findsOneWidget);
      // Le jeton éditeur est envoyé sur les appels /admin, jamais un jeton de commerce.
      final call = fake.requests.firstWhere(
        (r) => r.url.path.endsWith('/admin/installations'),
      );
      expect(call.headers['Authorization'], 'Bearer platform-token');

      await tester.tap(find.byKey(const Key('admin-new-installation')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Créer'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('admin-temp-password')), findsOneWidget);
      expect(find.text('Tmp-Secret-12345'), findsOneWidget);
    },
  );

  testWidgets('double authentification : le code est demandé puis envoyé', (
    tester,
  ) async {
    final fake = server(mfa: true);
    await tester.pumpWidget(host(fake));
    await tester.enterText(find.byKey(const Key('admin-email')), 'e@t.test');
    await tester.enterText(
      find.byKey(const Key('admin-password')),
      'Mot-de-passe-1',
    );
    await tester.tap(find.byKey(const Key('admin-login')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('admin-code')), findsOneWidget);
    expect(find.text('Tableau'), findsNothing);
    await tester.enterText(find.byKey(const Key('admin-code')), '123456');
    await tester.tap(find.byKey(const Key('admin-login')));
    await tester.pumpAndSettle();
    expect(
      fake.requests.last.url.path.endsWith('/admin/installations') ||
          fake.requests.any((r) => r.url.path.endsWith('/admin/installations')),
      isTrue,
    );
    expect(
      fake.requests
          .where((r) => r.url.path.endsWith('/admin/auth/login'))
          .last
          .body,
      contains('"code":"123456"'),
    );
  });

  testWidgets('édition des limites et de la tolérance d’une licence', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fake = server();
    await tester.pumpWidget(host(fake));
    await tester.enterText(find.byKey(const Key('admin-email')), 'e@t.test');
    await tester.enterText(
      find.byKey(const Key('admin-password')),
      'Mot-de-passe-1',
    );
    await tester.tap(find.byKey(const Key('admin-login')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Acme SARL'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('edit-l1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('edit-grace')), '24');
    await tester.enterText(find.byKey(const Key('edit-branches')), '3');
    await tester.tap(find.byKey(const Key('edit-save')));
    await tester.pumpAndSettle();
    final patch = fake.requests.firstWhere((r) => r.method == 'PATCH');
    expect(patch.body, contains('"offlineGraceHours":24'));
    expect(patch.body, contains('"maxBranches":3'));
    expect(patch.body, contains('"maxUsers":null'));
  });
}
