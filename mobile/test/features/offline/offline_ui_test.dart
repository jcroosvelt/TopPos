import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:toppos/app/app.dart';
import 'package:toppos/core/auth/token_store.dart';
import 'package:toppos/core/config/app_config.dart';
import 'package:toppos/core/offline/local_db.dart';
import 'package:toppos/core/offline/local_db_provider.dart';
import 'package:toppos/core/offline/outbox.dart';
import 'package:toppos/features/auth/domain/auth_models.dart';
import 'package:toppos/features/auth/presentation/auth_controller.dart';
import 'package:toppos/features/system_status/presentation/system_status_providers.dart';

import '../../support/fake_api.dart';
import '../../support/fake_sync_server.dart';

Widget app(
  FakeSyncServer server, {
  LocalDb? db,
  bool authReachable = true,
  List<String>? permissions,
}) {
  final fake = FakeApi((r, i) {
    if (r.url.path.contains('/sync/')) return server.handle(r);
    if (!authReachable || !server.online) {
      throw http.ClientException('hors ligne');
    }
    if (r.url.path.endsWith('/auth/refresh')) {
      final session = sessionJson();
      if (permissions != null) {
        (session['profile'] as Map<String, dynamic>)['permissions'] =
            permissions;
      }
      return jsonResponse(200, session);
    }
    return jsonResponse(404, errorJson(404, 'not_found'));
  });
  return ProviderScope(
    overrides: [
      appConfigProvider.overrideWithValue(
        const AppConfig(apiBaseUrl: 'http://x/api/v1'),
      ),
      httpClientProvider.overrideWithValue(fake.client),
      tokenStoreProvider.overrideWithValue(
        MemoryTokenStore()..refreshToken = 'refresh-1',
      ),
      if (db != null) localDbProvider.overrideWith((ref) => db),
    ],
    child: const TopPosApp(),
  );
}

void main() {
  testWidgets(
    'redémarrage hors ligne : la session reprend avec le dernier profil connu',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final db = (await tester.runAsync(openMemoryDb))!;
      final profile = UserProfile.fromJson(profileJson());
      await tester.runAsync(() async {
        await db.setMeta('profile', profile.toJson());
        await db.setMeta('tenantId', profile.tenantId);
      });
      final server = FakeSyncServer()..online = false;
      await tester.pumpWidget(app(server, db: db));
      await tester.pumpAndSettle();

      // Pas de retour à l'écran de connexion : l'utilisateur est dans l'application.
      expect(find.text('Connexion'), findsNothing);
      expect(find.text('Vente (caisse)'), findsOneWidget);
    },
  );

  testWidgets(
    'sans profil en cache, hors ligne : retour à la connexion (aucun accès sans identité)',
    (tester) async {
      final server = FakeSyncServer()..online = false;
      await tester.pumpWidget(app(server));
      await tester.pumpAndSettle();
      expect(find.text('Vente (caisse)'), findsNothing);
    },
  );

  testWidgets(
    'écran de synchronisation : opération à vérifier visible, relançable, jamais supprimée',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final db = (await tester.runAsync(openMemoryDb))!;
      final outbox = OutboxRepository(db);
      await tester.runAsync(
        () => outbox.save(
          OutboxOp(
            id: 'op-review-000001',
            type: 'sale.create',
            createdAt: DateTime.utc(2026, 12, 18, 9),
            tenantId: 't1',
            userId: 'u1',
            payload: {'lines': <Object>[], 'payments': <Object>[]},
            status: OpStatus.needsReview,
            attempts: 1,
            lastCode: 'insufficient_stock',
            lastError: 'Stock insuffisant.',
            total: '11.55',
          ),
        ),
      );
      final server = FakeSyncServer();
      await tester.pumpWidget(app(server, db: db));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sync-chip')).first);
      await tester.pumpAndSettle();

      expect(find.text('Synchronisation'), findsWidgets);
      expect(find.text('À vérifier'), findsWidgets);
      expect(find.textContaining('insufficient_stock'), findsOneWidget);

      // Réessayer remet l'opération en file (explicite) ; elle n'a jamais été supprimée.
      await tester.tap(find.byKey(const Key('retry-op-review-000001')));
      await tester.pumpAndSettle();
      final op = (await tester.runAsync(() => outbox.get('op-review-000001')))!;
      expect(op.status, isNot(OpStatus.needsReview));
      expect(op.attempts, greaterThanOrEqualTo(1));
    },
  );

  testWidgets(
    'vente d’un autre employé : seul un responsable peut la reprendre',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final (permissions, allowed) in [
        (['sales.create'], false),
        (['sales.create', 'sales.cancel'], true),
      ]) {
        final db = (await tester.runAsync(openMemoryDb))!;
        final outbox = OutboxRepository(db);
        await tester.runAsync(
          () => outbox.save(
            OutboxOp(
              id: 'op-autre-0000001',
              type: 'sale.create',
              createdAt: DateTime.utc(2026, 12, 18, 9),
              tenantId: 't1',
              userId: 'u9',
              payload: {'lines': <Object>[], 'payments': <Object>[]},
              total: '11.55',
            ),
          ),
        );
        final server = FakeSyncServer();
        await tester.pumpWidget(app(server, db: db, permissions: permissions));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('sync-chip')).first);
        await tester.pumpAndSettle();
        expect(find.textContaining('un autre employé'), findsOneWidget);
        expect(server.pushCount, 0);
        final button = find.byKey(const Key('take-over-op-autre-0000001'));
        expect(button, allowed ? findsOneWidget : findsNothing);
        if (allowed) {
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(server.accepted.keys, ['op-autre-0000001']);
          expect(find.text('Aucune opération en attente.'), findsOneWidget);
        }
        await tester.pumpWidget(const SizedBox());
      }
    },
  );
}
