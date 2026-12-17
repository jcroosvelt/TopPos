import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/token_store.dart';
import '../../../core/network/api_client.dart';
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
      state = const Unauthenticated();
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
    state = Authenticated(tokens.profile);
  }

  Future<void> _drop() async {
    _api.accessToken = null;
    await _store.clearRefreshToken();
    state = const Unauthenticated();
  }
}
