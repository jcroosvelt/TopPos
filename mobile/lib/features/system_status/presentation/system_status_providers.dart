import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../../core/config/app_config.dart';
import '../data/health_repository.dart';
import '../domain/api_health.dart';

final appConfigProvider = Provider<AppConfig>(
  (ref) => throw UnimplementedError(
    'appConfigProvider doit être surchargé au démarrage.',
  ),
);

final httpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

final healthRepositoryProvider = Provider<HealthRepository>(
  (ref) => HttpHealthRepository(
    client: ref.watch(httpClientProvider),
    baseUrl: ref.watch(appConfigProvider).apiBaseUrl,
  ),
);

/// Résultat de la dernière vérification de l'API (rejouable via `ref.invalidate`).
///
/// Riverpod 3 relance par défaut les providers en échec avec un backoff exponentiel,
/// ce qui masquerait l'erreur à l'utilisateur. Ici la relance est explicite
/// (bouton « Réessayer »), donc la relance automatique est désactivée.
final apiHealthProvider = FutureProvider.autoDispose<ApiHealth>(
  (ref) => ref.watch(healthRepositoryProvider).check(),
  retry: (retryCount, error) => null,
);
