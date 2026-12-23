import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../auth/presentation/auth_controller.dart';

typedef Json = Map<String, dynamic>;

/// Équipe d'une entreprise : employés, rôles, succursales et appareils.
/// Le serveur vérifie chaque droit ; l'écran ne fait que masquer ce qui est interdit.
class TeamRepository {
  TeamRepository(this._api);

  final ApiClient _api;

  Future<List<Json>> _pages(String path) async {
    final out = <Json>[];
    for (var page = 1; ; page++) {
      final j = (await _api.send('GET', '$path?pageSize=100&page=$page'))!;
      final items = (j['items'] as List<dynamic>).cast<Json>();
      out.addAll(items);
      if (items.isEmpty || out.length >= (j['total'] as num)) return out;
    }
  }

  Future<List<Json>> _list(String path) async =>
      ((await _api.send('GET', path))!['items'] as List<dynamic>).cast<Json>();

  Future<List<Json>> users() => _pages('/users');
  Future<List<Json>> devices() => _pages('/devices');
  Future<List<Json>> roles() => _list('/roles');
  Future<List<Json>> branches() => _list('/branches');
  Future<List<Json>> permissions() => _list('/permissions');

  /// Renvoie le mot de passe provisoire, affiché une seule fois.
  Future<String> createUser({
    required String fullName,
    required String email,
    required String roleId,
    String? branchId,
  }) async {
    final j = await _api.send(
      'POST',
      '/users',
      body: {
        'fullName': fullName.trim(),
        'email': email.trim(),
        'roleId': roleId,
        'branchId': ?branchId,
      },
    );
    return j!['temporaryPassword'] as String;
  }

  Future<void> updateUser(String id, Json changes) =>
      _api.send('PATCH', '/users/$id', body: changes);

  Future<String> resetPassword(String id) async =>
      (await _api.send(
            'POST',
            '/users/$id/reset-password',
          ))!['temporaryPassword']
          as String;

  Future<void> revokeSessions(String id) =>
      _api.send('POST', '/users/$id/revoke-sessions');

  Future<void> createRole(String name, List<String> permissions) => _api.send(
    'POST',
    '/roles',
    body: {'name': name.trim(), 'permissions': permissions},
  );

  Future<void> setPermissions(String roleId, List<String> permissions) =>
      _api.send(
        'PUT',
        '/roles/$roleId/permissions',
        body: {'permissions': permissions},
      );

  Future<void> deleteRole(String id) => _api.send('DELETE', '/roles/$id');

  Future<void> createBranch(String code, String name) => _api.send(
    'POST',
    '/branches',
    body: {'code': code.trim(), 'name': name.trim()},
  );

  Future<void> updateBranch(Json branch, Json changes) => _api.send(
    'PATCH',
    '/branches/${branch['id']}',
    body: {...changes, 'version': branch['version']},
  );

  Future<void> revokeDevice(String id) =>
      _api.send('POST', '/devices/$id/revoke');

  Future<void> reactivateDevice(String id) =>
      _api.send('POST', '/devices/$id/reactivate');
}

final teamRepositoryProvider = Provider<TeamRepository>(
  (ref) => TeamRepository(ref.watch(apiClientProvider)),
);

final teamUsersProvider = FutureProvider.autoDispose<List<Json>>(
  (ref) => ref.watch(teamRepositoryProvider).users(),
);
final teamRolesProvider = FutureProvider.autoDispose<List<Json>>(
  (ref) => ref.watch(teamRepositoryProvider).roles(),
);
final teamPermissionsProvider = FutureProvider.autoDispose<List<Json>>(
  (ref) => ref.watch(teamRepositoryProvider).permissions(),
);
final teamBranchesProvider = FutureProvider.autoDispose<List<Json>>(
  (ref) => ref.watch(teamRepositoryProvider).branches(),
);
final teamDevicesProvider = FutureProvider.autoDispose<List<Json>>(
  (ref) => ref.watch(teamRepositoryProvider).devices(),
);
