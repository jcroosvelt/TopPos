import 'dart:io';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sembast/sembast_io.dart';
import 'package:sembast/utils/sembast_import_export.dart';

import 'db_cipher.dart';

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

/// Android / bureau : fichier chiffré (AES-256-GCM) dans le dossier privé de l'application.
/// Une base créée avant le chiffrement est migrée une seule fois, sans perte (outbox comprise).
Future<Database> openAppDatabase(String name) async {
  final dir = await getApplicationSupportDirectory();
  await dir.create(recursive: true);
  final path = '${dir.path}${Platform.pathSeparator}$name';
  return openEncryptedDatabase(path, await loadOrCreateDbKey());
}

Future<Database> openEncryptedDatabase(String path, List<int> key) async {
  final codec = encryptedCodec(key);
  try {
    return await databaseFactoryIo.openDatabase(path, codec: codec);
  } catch (_) {
    if (!File(path).existsSync()) rethrow;
    // Ancienne base en clair ? On l'exporte, puis on la recrée chiffrée.
    final Map<String, Object?> dump;
    final plain = await databaseFactoryIo.openDatabase(path);
    try {
      dump = await exportDatabase(plain);
    } finally {
      await plain.close();
    }
    final tmp = '$path.migrating';
    if (File(tmp).existsSync()) await File(tmp).delete();
    final enc = await importDatabase(
      dump,
      databaseFactoryIo,
      tmp,
      codec: codec,
    );
    await enc.close();
    await File(path).delete();
    await File(tmp).rename(path);
    return databaseFactoryIo.openDatabase(path, codec: codec);
  }
}
