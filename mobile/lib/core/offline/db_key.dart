import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const _keyName = 'toppos.localdb_key';

/// Clé AES-256 de la base locale : générée au premier lancement, gardée dans le
/// Keystore Android (jamais dans le fichier ni dans le dépôt).
Future<List<int>> loadOrCreateDbKey([FlutterSecureStorage? storage]) async {
  final s = storage ?? const FlutterSecureStorage();
  final existing = await s.read(key: _keyName);
  if (existing != null && existing.isNotEmpty) {
    return existing.split(',').map(int.parse).toList();
  }
  final rnd = Random.secure();
  final key = List<int>.generate(32, (_) => rnd.nextInt(256));
  await s.write(key: _keyName, value: key.join(','));
  return key;
}
