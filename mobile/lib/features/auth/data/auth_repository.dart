import '../../../core/network/api_client.dart';
import '../domain/auth_models.dart';

class AuthRepository {
  AuthRepository(this._api);

  final ApiClient _api;

  Future<SessionTokens> login({
    required String tenant,
    required String email,
    required String password,
    required DeviceInfo device,
    String? deviceId,
  }) async {
    final json = await _api.send(
      'POST',
      '/auth/login',
      authenticated: false,
      body: {
        'tenant': tenant.trim().toLowerCase(),
        'email': email.trim().toLowerCase(),
        'password': password,
        'device': {
          'id': ?deviceId,
          'name': device.name,
          'platform': device.platform,
        },
      },
    );
    return SessionTokens.fromJson(json!);
  }

  Future<SessionTokens> refresh(String refreshToken) async {
    final json = await _api.send(
      'POST',
      '/auth/refresh',
      authenticated: false,
      body: {'refreshToken': refreshToken},
    );
    return SessionTokens.fromJson(json!);
  }

  Future<void> logout() => _api.send('POST', '/auth/logout');

  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) => _api.send(
    'POST',
    '/auth/change-password',
    body: {'currentPassword': currentPassword, 'newPassword': newPassword},
  );

  Future<UserProfile> me() async {
    final json = await _api.send('GET', '/auth/me');
    return UserProfile.fromJson(json!);
  }
}
