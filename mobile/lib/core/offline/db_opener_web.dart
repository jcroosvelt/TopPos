import 'package:sembast_web/sembast_web.dart';
import 'package:sembast/utils/sembast_import_export.dart';

import 'db_cipher.dart';
import 'db_key.dart';

/// Web : IndexedDB chiffrée (AES-256-GCM). La clé est gardée par `flutter_secure_storage`
/// (WebCrypto) : protection contre la lecture brute de la base, pas contre un script
/// exécuté dans la page (XSS) — voir ADR-015.
Future<Database> openAppDatabase(String name) async {
  final codec = encryptedCodec(await loadOrCreateDbKey());
  try {
    return await databaseFactoryWeb.openDatabase(name, codec: codec);
  } catch (_) {
    // Base créée avant le chiffrement : export, recréation chiffrée, sans perte.
    final plain = await databaseFactoryWeb.openDatabase(name);
    final Map<String, Object?> dump;
    try {
      dump = await exportDatabase(plain);
    } finally {
      await plain.close();
    }
    await databaseFactoryWeb.deleteDatabase(name);
    final enc = await importDatabase(
      dump,
      databaseFactoryWeb,
      name,
      codec: codec,
    );
    return enc;
  }
}
