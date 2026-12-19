import 'dart:convert';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart';
import 'package:sembast/sembast.dart';

/// Signature inscrite dans l'en-tête du fichier : refuse une clé ou un format différents.
const _signature = 'toppos-aes256gcm-v1';

/// Codec sembast : chaque enregistrement est sérialisé en JSON puis chiffré en AES-256-GCM
/// avec un IV aléatoire de 12 octets (`base64(iv ‖ chiffré+tag)`). Le tag GCM authentifie
/// aussi les données : une modification du fichier est détectée au déchiffrement.
SembastCodec encryptedCodec(List<int> key) {
  if (key.length != 32) {
    throw ArgumentError('Clé AES-256 attendue (32 octets).');
  }
  final encrypter = Encrypter(
    AES(Key(Uint8List.fromList(key)), mode: AESMode.gcm),
  );
  return SembastCodec(signature: _signature, codec: _AesJsonCodec(encrypter));
}

class _AesJsonCodec extends Codec<Object?, String> {
  _AesJsonCodec(Encrypter e) : encoder = _Enc(e), decoder = _Dec(e);
  @override
  final Converter<Object?, String> encoder;
  @override
  final Converter<String, Object?> decoder;
}

class _Enc extends Converter<Object?, String> {
  _Enc(this._e);
  final Encrypter _e;
  @override
  String convert(Object? input) {
    final iv = IV.fromSecureRandom(12);
    final enc = _e.encrypt(jsonEncode(input), iv: iv);
    return base64.encode([...iv.bytes, ...enc.bytes]);
  }
}

class _Dec extends Converter<String, Object?> {
  _Dec(this._e);
  final Encrypter _e;
  @override
  Object? convert(String input) {
    final raw = base64.decode(input);
    final iv = IV(Uint8List.fromList(raw.sublist(0, 12)));
    final plain = _e.decrypt(
      Encrypted(Uint8List.fromList(raw.sublist(12))),
      iv: iv,
    );
    return jsonDecode(plain);
  }
}
