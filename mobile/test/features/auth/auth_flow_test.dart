import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:toppos/app/app.dart';
import 'package:toppos/app/router.dart';
import 'package:toppos/core/auth/token_store.dart';
import 'package:toppos/core/config/app_config.dart';
import 'package:toppos/features/auth/domain/auth_models.dart';
import 'package:toppos/features/auth/presentation/auth_controller.dart';
import 'package:toppos/features/system_status/presentation/system_status_providers.dart';

import '../../support/fake_api.dart';

ProviderContainer container(FakeApi api, MemoryTokenStore store) {
  final c = ProviderContainer(
    overrides: [
      appConfigProvider.overrideWithValue(
        const AppConfig(apiBaseUrl: 'http://x/api/v1'),
      ),
      httpClientProvider.overrideWithValue(api.client),
      tokenStoreProvider.overrideWithValue(store),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

FakeApi routedApi({bool mustChange = false}) => FakeApi((r, i) {
  final path = r.url.path;
  if (path.endsWith('/auth/login')) {
    return r.body.contains('bon-mdp')
        ? jsonResponse(200, sessionJson(mustChange: mustChange))
        : jsonResponse(401, errorJson(401, 'invalid_credentials'));
  }
  if (path.endsWith('/auth/refresh')) {
    return r.body.contains('refresh-1')
        ? jsonResponse(
            200,
            sessionJson(access: 'access-2', refresh: 'refresh-2'),
          )
        : jsonResponse(401, errorJson(401, 'invalid_refresh_token'));
  }
  if (path.endsWith('/auth/logout')) return jsonResponse(204, {});
  if (path.endsWith('/auth/change-password')) return jsonResponse(204, {});
  return jsonResponse(404, errorJson(404, 'not_found'));
});

void main() {
  group('AuthController', () {
    test('connexion : jeton mémoire, refresh + appareil stockés', () async {
      final api = routedApi();
      final store = MemoryTokenStore();
      final c = container(api, store);
      await c
          .read(authControllerProvider.notifier)
          .login(
            tenant: ' ACME ',
            email: 'Jean@Acme.Test',
            password: 'bon-mdp',
          );
      final state = c.read(authControllerProvider);
      expect(state, isA<Authenticated>());
      expect(store.refreshToken, 'refresh-1');
      expect(store.deviceId, 'device-1');
      expect(c.read(apiClientProvider).accessToken, 'access-1');
      final body = api.requests.single.body;
      expect(body, contains('"tenant":"acme"'));
      expect(body, contains('"email":"jean@acme.test"'));
    });

    test('mauvais identifiants : erreur, rien de stocké', () async {
      final store = MemoryTokenStore();
      final c = container(routedApi(), store);
      await expectLater(
        c
            .read(authControllerProvider.notifier)
            .login(tenant: 'acme', email: 'a@b.c', password: 'faux'),
        throwsA(isA<Exception>()),
      );
      expect(c.read(authControllerProvider), isA<AuthUnknown>());
      expect(store.refreshToken, isNull);
    });

    test(
      'reprise de session : refresh stocké → authentifié, jeton tourné',
      () async {
        final store = MemoryTokenStore()..refreshToken = 'refresh-1';
        final c = container(routedApi(), store);
        await c.read(authControllerProvider.notifier).restore();
        expect(c.read(authControllerProvider), isA<Authenticated>());
        expect(store.refreshToken, 'refresh-2');
      },
    );

    test('reprise : jeton refusé → déconnecté et stockage vidé', () async {
      final store = MemoryTokenStore()..refreshToken = 'perime';
      final c = container(routedApi(), store);
      await c.read(authControllerProvider.notifier).restore();
      expect(c.read(authControllerProvider), isA<Unauthenticated>());
      expect(store.refreshToken, isNull);
    });

    test('reprise sans jeton → déconnecté', () async {
      final c = container(routedApi(), MemoryTokenStore());
      await c.read(authControllerProvider.notifier).restore();
      expect(c.read(authControllerProvider), isA<Unauthenticated>());
    });

    test(
      'hors ligne au démarrage : la session et le jeton sont conservés',
      () async {
        final api = FakeApi((r, i) => throw http.ClientException('hors ligne'));
        final store = MemoryTokenStore()..refreshToken = 'refresh-1';
        final c = container(api, store);
        await c.read(authControllerProvider.notifier).restore();
        expect(store.refreshToken, 'refresh-1');
        expect(c.read(authControllerProvider), isNot(isA<Authenticated>()));
      },
    );

    test(
      'déconnexion : serveur appelé, jeton effacé même si le serveur échoue',
      () async {
        final api = routedApi();
        final store = MemoryTokenStore();
        final c = container(api, store);
        final notifier = c.read(authControllerProvider.notifier);
        await notifier.login(
          tenant: 'acme',
          email: 'a@b.c',
          password: 'bon-mdp',
        );
        await notifier.logout();
        expect(c.read(authControllerProvider), isA<Unauthenticated>());
        expect(store.refreshToken, isNull);
        expect(c.read(apiClientProvider).accessToken, isNull);
        expect(api.count('POST', '/auth/logout'), 1);
      },
    );
  });

  group('redirectFor', () {
    const profile = UserProfile(
      userId: 'u',
      email: 'e',
      fullName: 'n',
      tenantId: 't',
      roleCode: 'cashier',
      branchId: null,
      permissions: {'sales.view'},
      mustChangePassword: false,
    );

    test('non connecté → login ; sur login → reste', () {
      expect(redirectFor(const Unauthenticated(), '/'), AppRoutes.login);
      expect(
        redirectFor(const Unauthenticated(), '/change-password'),
        AppRoutes.login,
      );
      expect(redirectFor(const Unauthenticated(), AppRoutes.login), isNull);
    });

    test(
      'connecté → quitte login ; mot de passe temporaire → changement forcé',
      () {
        expect(
          redirectFor(const Authenticated(profile), AppRoutes.login),
          AppRoutes.home,
        );
        expect(redirectFor(const Authenticated(profile), '/'), isNull);
        final temp = profile.copyWith(mustChangePassword: true);
        expect(redirectFor(Authenticated(temp), '/'), AppRoutes.changePassword);
        expect(
          redirectFor(Authenticated(temp), AppRoutes.changePassword),
          isNull,
        );
      },
    );

    test('démarrage : aucune redirection (écran de chargement)', () {
      expect(redirectFor(const AuthUnknown(), '/'), isNull);
    });
  });

  group('écrans', () {
    Widget app(FakeApi api, MemoryTokenStore store) => ProviderScope(
      overrides: [
        appConfigProvider.overrideWithValue(
          const AppConfig(apiBaseUrl: 'http://x/api/v1'),
        ),
        httpClientProvider.overrideWithValue(api.client),
        tokenStoreProvider.overrideWithValue(store),
      ],
      child: const TopPosApp(),
    );

    testWidgets(
      'sans session : formulaire de connexion, validation, puis accueil',
      (tester) async {
        final api = routedApi();
        await tester.pumpWidget(app(api, MemoryTokenStore()));
        await tester.pumpAndSettle();
        expect(find.text('Connexion'), findsOneWidget);

        await tester.tap(find.text('Se connecter'));
        await tester.pump();
        expect(find.text('Requis'), findsWidgets);

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Code entreprise'),
          'acme',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'E-mail'),
          'jean@acme.test',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Mot de passe'),
          'faux',
        );
        await tester.tap(find.text('Se connecter'));
        await tester.pumpAndSettle();
        expect(
          find.text('Entreprise, e-mail ou mot de passe incorrect.'),
          findsOneWidget,
        );
        expect(find.text('secret interne'), findsNothing);

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Mot de passe'),
          'bon-mdp',
        );
        await tester.tap(find.text('Se connecter'));
        await tester.pumpAndSettle();
        expect(find.text('Jean Caissier'), findsOneWidget);
        expect(find.text('Rôle : Caissier'), findsOneWidget);
      },
    );

    testWidgets(
      'session valide au démarrage : arrive directement sur l’accueil',
      (tester) async {
        final store = MemoryTokenStore()..refreshToken = 'refresh-1';
        await tester.pumpWidget(app(routedApi(), store));
        await tester.pumpAndSettle();
        expect(find.text('Jean Caissier'), findsOneWidget);
        expect(find.text('Connexion'), findsNothing);
      },
    );

    testWidgets('mot de passe temporaire : écran de changement imposé', (
      tester,
    ) async {
      final api = routedApi(mustChange: true);
      await tester.pumpWidget(app(api, MemoryTokenStore()));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Code entreprise'),
        'acme',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'E-mail'),
        'jean@acme.test',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Mot de passe'),
        'bon-mdp',
      );
      await tester.tap(find.text('Se connecter'));
      await tester.pumpAndSettle();
      expect(find.text('Nouveau mot de passe'), findsWidgets);

      // Confirmation différente → erreur de validation locale, aucun appel réseau.
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Mot de passe actuel'),
        'bon-mdp',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Nouveau mot de passe'),
        'Nouveau-mdp-123',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Confirmer le nouveau mot de passe'),
        'autre',
      );
      await tester.tap(find.text('Enregistrer'));
      await tester.pump();
      expect(
        find.text('Les mots de passe ne correspondent pas'),
        findsOneWidget,
      );
      expect(api.count('POST', '/auth/change-password'), 0);
    });
  });
}
