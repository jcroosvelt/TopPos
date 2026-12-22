import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:toppos/app/app.dart';
import 'package:toppos/app/router.dart';
import 'package:toppos/core/auth/token_store.dart';
import 'package:toppos/core/config/app_config.dart';
import 'package:toppos/features/auth/domain/auth_models.dart';
import 'package:toppos/features/auth/presentation/auth_controller.dart';
import 'package:toppos/features/license/license_info.dart';
import 'package:toppos/features/system_status/presentation/system_status_providers.dart';

import '../../support/fake_api.dart';

LicenseInfo lic({
  bool valid = true,
  DateTime? expiresAt,
  required DateTime validatedAt,
  int grace = 48,
}) => LicenseInfo(
  state: valid ? 'active' : 'suspended',
  valid: valid,
  expiresAt: expiresAt,
  offlineGraceHours: grace,
  validatedAt: validatedAt,
);

void main() {
  final now = DateTime.utc(2027, 3, 1, 12);

  group('tolérance hors ligne', () {
    test('licence valide et récemment validée : tout est normal', () {
      final l = lic(
        validatedAt: now.subtract(const Duration(hours: 1)),
        expiresAt: now.add(const Duration(days: 200)),
      );
      expect(l.gate(now), LicenseGate.ok);
    });

    test('échéance dans moins de 14 jours : avertissement sans blocage', () {
      final l = lic(
        validatedAt: now,
        expiresAt: now.add(const Duration(days: 5)),
      );
      expect(l.gate(now), LicenseGate.expiringSoon);
    });

    test('échéance dépassée mais dans la tolérance : avertissement fort', () {
      final l = lic(
        validatedAt: now.subtract(const Duration(hours: 2)),
        expiresAt: now.subtract(const Duration(hours: 1)),
      );
      expect(l.gate(now), LicenseGate.grace);
    });

    test('aucune validation serveur depuis plus que la tolérance : bloqué', () {
      final l = lic(
        validatedAt: now.subtract(const Duration(hours: 49)),
        expiresAt: now.add(const Duration(days: 200)),
      );
      expect(l.gate(now), LicenseGate.locked);
      expect(licenseGateMessage(l, LicenseGate.locked), contains('48 h'));
    });

    test('la tolérance est plafonnée à l’échéance de la licence', () {
      final l = lic(
        validatedAt: now.subtract(const Duration(hours: 1)),
        expiresAt: now.subtract(const Duration(hours: 60)),
      );
      expect(l.gate(now), LicenseGate.locked);
    });

    test('licence non valide selon le serveur : bloqué immédiatement', () {
      expect(lic(valid: false, validatedAt: now).gate(now), LicenseGate.locked);
    });

    test(
      'horloge de l’appareil reculée : bloqué jusqu’à une nouvelle validation',
      () {
        final l = LicenseInfo(
          state: 'active',
          valid: true,
          expiresAt: now.add(const Duration(days: 200)),
          offlineGraceHours: 48,
          validatedAt: now,
          receivedAt: now,
        );
        expect(l.gate(now.add(const Duration(hours: 1))), LicenseGate.ok);
        expect(
          l.gate(now.subtract(const Duration(days: 3))),
          LicenseGate.locked,
        );
        expect(
          l.gate(now.subtract(const Duration(minutes: 2))),
          LicenseGate.ok,
        );
      },
    );

    test('sérialisation aller-retour (cache hors ligne)', () {
      final l = LicenseInfo.fromJson({
        'state': 'active',
        'valid': true,
        'expiresAt': '2027-06-01T00:00:00.000Z',
        'offlineGraceHours': 24,
        'validatedAt': '2027-03-01T10:00:00.000Z',
        'modules': ['loyalty'],
        'limits': {'maxBranches': 2, 'maxDevices': null, 'maxUsers': 5},
      });
      final back = LicenseInfo.fromJson(l.toJson());
      expect(back.offlineGraceHours, 24);
      expect(back.maxUsers, 5);
      expect(back.maxDevices, isNull);
      expect(back.hasModule('loyalty'), isTrue);
      expect(back.validatedAt, DateTime.utc(2027, 3, 1, 10));
    });

    test('un ancien cache sans licence reste lisible', () {
      final p = UserProfile.fromJson(profileJson());
      expect(p.license, isNull);
    });
  });

  test(
    'l’espace éditeur n’est jamais redirigé vers la connexion des commerces',
    () {
      expect(redirectFor(const Unauthenticated(), '/admin'), isNull);
      expect(redirectFor(const Unauthenticated(), '/'), AppRoutes.login);
    },
  );

  testWidgets('bandeau de blocage quand la licence n’est plus valide', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fake = FakeApi((r, i) {
      if (r.url.path.endsWith('/auth/refresh')) {
        final s = sessionJson();
        (s['profile'] as Map<String, dynamic>)['license'] = {
          'state': 'expired',
          'valid': false,
          'expiresAt': '2027-01-01T00:00:00.000Z',
          'offlineGraceHours': 72,
          'validatedAt': DateTime.now().toUtc().toIso8601String(),
          'modules': <String>[],
          'limits': {},
        };
        return jsonResponse(200, s);
      }
      return jsonResponse(404, errorJson(404, 'not_found'));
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
    expect(find.byKey(const Key('license-banner')), findsOneWidget);
    expect(find.textContaining('Licence non valide'), findsOneWidget);
  });
}
