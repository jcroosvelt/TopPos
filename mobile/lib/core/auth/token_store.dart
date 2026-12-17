import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Stockage durable des seules données nécessaires à la reprise de session.
///
/// Le jeton d'accès n'est JAMAIS persisté (mémoire uniquement). Seul le jeton de
/// rafraîchissement (opaque, révocable côté serveur, rotatif) et l'identifiant d'appareil
/// attribué par le serveur sont conservés.
abstract interface class TokenStore {
  Future<String?> readRefreshToken();
  Future<void> writeRefreshToken(String token);
  Future<void> clearRefreshToken();
  Future<String?> readDeviceId();
  Future<void> writeDeviceId(String id);
}

/// Implémentation sécurisée : Keystore/EncryptedSharedPreferences sur Android.
/// Sur le Web, `flutter_secure_storage` chiffre les valeurs (WebCrypto) mais la clé reste
/// accessible au navigateur : protection plus faible, voir docs/SECURITY.md.
class SecureTokenStore implements TokenStore {
  SecureTokenStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  static const _refreshKey = 'toppos.refresh_token';
  static const _deviceKey = 'toppos.device_id';
  final FlutterSecureStorage _storage;

  @override
  Future<String?> readRefreshToken() => _storage.read(key: _refreshKey);

  @override
  Future<void> writeRefreshToken(String token) =>
      _storage.write(key: _refreshKey, value: token);

  @override
  Future<void> clearRefreshToken() => _storage.delete(key: _refreshKey);

  @override
  Future<String?> readDeviceId() => _storage.read(key: _deviceKey);

  @override
  Future<void> writeDeviceId(String id) =>
      _storage.write(key: _deviceKey, value: id);
}

/// Implémentation mémoire (tests).
class MemoryTokenStore implements TokenStore {
  String? refreshToken;
  String? deviceId;

  @override
  Future<String?> readRefreshToken() async => refreshToken;

  @override
  Future<void> writeRefreshToken(String token) async => refreshToken = token;

  @override
  Future<void> clearRefreshToken() async => refreshToken = null;

  @override
  Future<String?> readDeviceId() async => deviceId;

  @override
  Future<void> writeDeviceId(String id) async => deviceId = id;
}
