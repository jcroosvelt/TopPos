import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toppos/app/app.dart';
import 'package:toppos/core/auth/token_store.dart';
import 'package:toppos/core/config/app_config.dart';
import 'package:toppos/features/auth/presentation/auth_controller.dart';
import 'package:toppos/features/system_status/data/health_repository.dart';
import 'package:toppos/features/system_status/domain/api_health.dart';
import 'package:toppos/features/system_status/presentation/system_status_providers.dart';

import '../../support/fake_api.dart';

class _FakeRepo implements HealthRepository {
  _FakeRepo(this.responses);
  final List<FutureOr<ApiHealth> Function()> responses;
  int calls = 0;

  @override
  Future<ApiHealth> check() async => responses[calls++ % responses.length]();
}

/// Application avec une session déjà ouverte : l'accueil est atteint sans passer par la connexion.
Widget app(HealthRepository repository) => ProviderScope(
  overrides: [
    healthRepositoryProvider.overrideWithValue(repository),
    appConfigProvider.overrideWithValue(
      const AppConfig(apiBaseUrl: 'http://x/api/v1'),
    ),
    httpClientProvider.overrideWithValue(
      FakeApi((r, i) => jsonResponse(200, sessionJson(refresh: 'refresh-2')))
          .client,
    ),
    tokenStoreProvider.overrideWithValue(
      MemoryTokenStore()..refreshToken = 'refresh-1',
    ),
  ],
  child: const TopPosApp(),
);

const ok = ApiHealth(
  service: 'toppos-api',
  version: '0.1.0',
  latency: Duration(milliseconds: 42),
);

void main() {
  testWidgets('affiche le chargement puis les informations de l\'API', (
    tester,
  ) async {
    final completer = Completer<ApiHealth>();
    await tester.pumpWidget(app(_FakeRepo([() => completer.future])));
    await tester.pump();

    expect(find.text('TopPos'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    completer.complete(ok);
    await tester.pumpAndSettle();

    expect(find.text('API joignable'), findsOneWidget);
    expect(find.text('Version : 0.1.0'), findsOneWidget);
    expect(find.text('Latence : 42 ms'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('affiche l\'état d\'erreur puis récupère après « Réessayer »', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = _FakeRepo([
      () => throw const HealthCheckException("L'API est injoignable."),
      () => ok,
    ]);
    await tester.pumpWidget(app(repo));
    await tester.pumpAndSettle();

    expect(find.text('API injoignable'), findsOneWidget);
    expect(find.text("L'API est injoignable."), findsOneWidget);

    await tester.tap(find.text('Réessayer'));
    await tester.pumpAndSettle();

    expect(find.text('API joignable'), findsOneWidget);
    expect(repo.calls, 2);
  });

  testWidgets('une erreur inattendue ne fuit aucun détail technique', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(_FakeRepo([() => throw StateError('secret interne 10.0.0.5')])),
    );
    await tester.pumpAndSettle();

    expect(find.text('Une erreur est survenue.'), findsOneWidget);
    expect(find.textContaining('10.0.0.5'), findsNothing);
  });

  testWidgets('les actions respectent la taille tactile minimale de 48 dp', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(_FakeRepo([() => throw const HealthCheckException('x')])),
    );
    await tester.pumpAndSettle();

    final size = tester.getSize(find.widgetWithText(FilledButton, 'Réessayer'));
    expect(size.height, greaterThanOrEqualTo(48));
  });
}
