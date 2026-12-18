import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/token_store.dart';
import '../../../core/network/api_client.dart';
import '../../../core/offline/local_db_provider.dart';
import '../../system_status/presentation/system_status_providers.dart';
import '../data/auth_repository.dart';
import '../domain/auth_models.dart';

sealed class AuthState {
  const AuthState();
}

/// Démarrage : reprise de session en cours.
class AuthUnknown extends AuthState {
  const AuthUnknown();
}

class Unauthenticated extends AuthState {
  const Unauthenticated();
}

class Authenticated extends AuthState {
  const Authenticated(this.profile);
  final UserProfile profile;
}

final tokenStoreProvider = Provider<TokenStore>((ref) => SecureTokenStore());

final deviceInfoProvider = Provider<DeviceInfo>(
  (ref) => DeviceInfo(
    name: kIsWeb ? 'Navigateur Web' : 'Appareil Android',
    platform: kIsWeb ? 'web' : 'android',
  ),
);

final apiClientProvider = Provider<ApiClient>((ref) {
  final client = ApiClient(
    client: ref.watch(httpClientProvider),
    baseUrl: ref.watch(appConfigProvider).apiBaseUrl,
  );
  client.onUnauthorized = () =>
      ref.read(authControllerProvider.notifier).renewAccess();
  return client;
});

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => AuthRepository(ref.watch(apiClientProvider)),
);

final authControllerProvider = NotifierProvider<AuthController, AuthState>(
  AuthController.new,
);

class AuthController extends Notifier<AuthState> {
  Future<String?>? _renewing;
  Future<void> _caching = Future.value();

  /// Terminé quand le profil est en cache et les caches d'une autre entreprise purgés.
  Future<void> get cacheSettled => _caching;

  TokenStore get _store => ref.read(tokenStoreProvider);
  AuthRepository get _repo => ref.read(authRepositoryProvider);
  ApiClient get _api => ref.read(apiClientProvider);

  @override
  AuthState build() => const AuthUnknown();

  /// Au démarrage : tente de reprendre la session à partir du jeton de rafraîchissement.
  Future<void> restore() async {
    final refreshToken = await _store.readRefreshToken();
    if (refreshToken == null) {
      state = const Unauthenticated();
      return;
    }
    final access = await renewAccess();
    if (access == null && state is AuthUnknown) {
      // Réseau coupé (le jeton n'a pas été refusé) : on reprend la session avec le
      // dernier profil connu pour que la caisse reste utilisable hors ligne.
      final cached = await _cachedProfile();
      if (cached != null && await _store.readRefreshToken() != null) {
        state = Authenticated(cached);
      } else {
        state = const Unauthenticated();
      }
    }
  }

  Future<UserProfile?> _cachedProfile() async {
    try {
      final db = await ref.read(localDbProvider.future);
      final j = await db.getMeta<Map<String, Object?>>('profile');
      if (j == null) return null;
      final p = UserProfile.fromJson(Map<String, dynamic>.from(j));
      return p.mustChangePassword ? null : p;
    } catch (_) {
      return null;
    }
  }

  Future<void> login({
    required String tenant,
    required String email,
    required String password,
  }) async {
    final tokens = await _repo.login(
      tenant: tenant,
      email: email,
      password: password,
      device: ref.read(deviceInfoProvider),
      deviceId: await _store.readDeviceId(),
    );
    await _adopt(tokens);
  }

  /// Renouvellement unique même si plusieurs requêtes échouent en 401 simultanément
  /// (le jeton de rafraîchissement est à usage unique : un second appel serait un rejeu).
  Future<String?> renewAccess() {
    return _renewing ??= _doRenew().whenComplete(() => _renewing = null);
  }

  Future<String?> _doRenew() async {
    final refreshToken = await _store.readRefreshToken();
    if (refreshToken == null) {
      await _drop();
      return null;
    }
    try {
      final tokens = await _repo.refresh(refreshToken);
      await _adopt(tokens);
      return tokens.accessToken;
    } on ApiException catch (e) {
      // Erreur réseau : on garde la session (hors ligne) ; refus serveur : session perdue.
      if (!e.isNetwork) await _drop();
      return null;
    }
  }

  Future<void> logout() async {
    try {
      await _repo.logout();
    } on ApiException {
      // Déconnexion locale quoi qu'il arrive.
    }
    await _drop();
  }

  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    await _repo.changePassword(
      currentPassword: currentPassword,
      newPassword: newPassword,
    );
    // Les autres sessions sont révoquées par le serveur ; on se reconnecte silencieusement.
    final renewed = await renewAccess();
    if (renewed == null && state is Authenticated) {
      await _drop();
    }
  }

  Future<void> _adopt(SessionTokens tokens) async {
    _api.accessToken = tokens.accessToken;
    await _store.writeRefreshToken(tokens.refreshToken);
    if (tokens.deviceId != null) await _store.writeDeviceId(tokens.deviceId!);
    // Le cache local ne retarde jamais l'ouverture de session ; la synchronisation
    // attend [cacheSettled] avant de toucher au catalogue (changement d'entreprise).
    _caching = _cacheProfile(tokens.profile);
    state = Authenticated(tokens.profile);
  }

  Future<void> _cacheProfile(UserProfile profile) async {
    try {
      final db = await ref.read(localDbProvider.future);
      final previous = await db.getMeta<String>('tenantId');
      if (previous != null && previous != profile.tenantId) {
        await db
            .clearCatalog(); // autre entreprise : jamais de mélange de caches
      }
      await db.setMeta('tenantId', profile.tenantId);
      await db.setMeta('profile', profile.toJson());
    } catch (_) {
      // Le cache est un confort : sa panne ne doit pas empêcher de se connecter.
    }
  }

  Future<void> _drop() async {
    _api.accessToken = null;
    await _store.clearRefreshToken();
    try {
      // Le profil est effacé ; la file d'envoi, elle, est conservée (ventes non confirmées).
      await (await ref.read(localDbProvider.future)).removeMeta('profile');
    } catch (_) {}
    state = const Unauthenticated();
  }
}
