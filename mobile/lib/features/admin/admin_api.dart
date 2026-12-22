import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../system_status/presentation/system_status_providers.dart';

/// État de la session de l'éditeur : jeton gardé UNIQUEMENT en mémoire (jamais persisté),
/// durée de vie courte fixée par le serveur, pas de rafraîchissement : reconnexion à l'expiration.
class AdminSession {
  const AdminSession({
    required this.email,
    required this.fullName,
    this.mfaEnabled = false,
  });
  final bool mfaEnabled;
  final String email;
  final String fullName;
}

final adminApiProvider = Provider<ApiClient>((ref) {
  // Client distinct de celui des commerces : jamais de jeton de commerce ici, et inversement.
  return ApiClient(
    client: ref.watch(httpClientProvider),
    baseUrl: ref.watch(appConfigProvider).apiBaseUrl,
  );
});

final adminSessionProvider =
    NotifierProvider<AdminSessionController, AdminSession?>(
      AdminSessionController.new,
    );

class AdminSessionController extends Notifier<AdminSession?> {
  @override
  AdminSession? build() => null;

  ApiClient get _api => ref.read(adminApiProvider);

  Future<bool> login(String email, String password, {String? code}) async {
    final json = await _api.send(
      'POST',
      '/admin/auth/login',
      authenticated: false,
      body: {
        'email': email.trim().toLowerCase(),
        'password': password,
        'code': ?code,
      },
    );
    _api.accessToken = json!['accessToken'] as String;
    final admin = json['admin'] as Map<String, dynamic>;
    state = AdminSession(
      email: admin['email'] as String,
      fullName: admin['fullName'] as String,
      mfaEnabled: json['mfaEnabled'] as bool? ?? false,
    );
    return admin['mustChangePassword'] as bool;
  }

  Future<void> changePassword(String current, String next) => _api.send(
    'POST',
    '/admin/auth/change-password',
    body: {'currentPassword': current, 'newPassword': next},
  );

  Future<Map<String, dynamic>> mfaSetup() async =>
      (await _api.send('POST', '/admin/auth/mfa/setup'))!;

  Future<void> mfaEnable(String code) =>
      _api.send('POST', '/admin/auth/mfa/enable', body: {'code': code});

  Future<void> mfaDisable(String code, String password) => _api.send(
    'POST',
    '/admin/auth/mfa/disable',
    body: {'code': code, 'password': password},
  );

  void setMfa(bool enabled) {
    final s = state;
    if (s != null) {
      state = AdminSession(
        email: s.email,
        fullName: s.fullName,
        mfaEnabled: enabled,
      );
    }
  }

  void logout() {
    _api.accessToken = null;
    state = null;
  }
}

Future<List<Map<String, dynamic>>> _list(ApiClient api, String path) async {
  final json = await api.send('GET', path);
  return [
    for (final e in (json?['items'] as List? ?? const []))
      e as Map<String, dynamic>,
  ];
}

final adminInstallationsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>(
      (ref) => _list(ref.watch(adminApiProvider), '/admin/installations'),
    );

final adminClientsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>(
      (ref) => _list(ref.watch(adminApiProvider), '/admin/clients'),
    );

final adminAuditProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>(
      (ref) => _list(ref.watch(adminApiProvider), '/admin/audit?limit=100'),
    );

final adminInstallationProvider = FutureProvider.autoDispose
    .family<Map<String, dynamic>, String>((ref, id) async {
      final json = await ref
          .watch(adminApiProvider)
          .send('GET', '/admin/installations/$id');
      return json!;
    });

/// Actions de l'éditeur (chacune est tracée côté serveur dans le journal d'audit de l'éditeur).
class AdminActions {
  AdminActions(this._api);
  final ApiClient _api;

  Future<Map<String, dynamic>> createInstallation(
    Map<String, dynamic> body,
  ) async => (await _api.send('POST', '/admin/installations', body: body))!;

  Future<void> installationAction(String id, String action, {String? reason}) =>
      _api.send(
        'POST',
        '/admin/installations/$id/$action',
        body: {'reason': ?reason},
      );

  Future<Map<String, dynamic>> createLicense(Map<String, dynamic> body) async =>
      (await _api.send('POST', '/admin/licenses', body: body))!;

  Future<void> licenseAction(
    String id,
    String action, {
    Map<String, dynamic>? body,
  }) => _api.send('POST', '/admin/licenses/$id/$action', body: body ?? {});

  Future<void> updateLicense(String id, Map<String, dynamic> body) =>
      _api.send('PATCH', '/admin/licenses/$id', body: body);

  Future<Map<String, dynamic>> rotateKey(String id) async =>
      (await _api.send('POST', '/admin/licenses/$id/rotate-key'))!;

  Future<void> setModules(String installationId, List<String> modules) =>
      _api.send(
        'PUT',
        '/admin/installations/$installationId/modules',
        body: {'modules': modules},
      );

  Future<void> addSupport(String installationId, String kind, String summary) =>
      _api.send(
        'POST',
        '/admin/installations/$installationId/support',
        body: {'kind': kind, 'summary': summary},
      );

  Future<void> createClient(Map<String, dynamic> body) =>
      _api.send('POST', '/admin/clients', body: body);
}

final adminActionsProvider = Provider<AdminActions>(
  (ref) => AdminActions(ref.watch(adminApiProvider)),
);
