import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_io.dart';
import 'package:toppos/core/offline/db_opener_io.dart';

void main() {
  late Directory dir;
  final key = List<int>.generate(32, (i) => i);
  final store = StoreRef<String, Map<String, Object?>>('t');

  setUp(() => dir = Directory.systemTemp.createTempSync('toppos_db'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('le fichier est chiffré et relisible avec la bonne clé', () async {
    final path = '${dir.path}/a.db';
    var db = await openEncryptedDatabase(path, key);
    await store.record('x').put(db, {'secret': 'CARTE-4242'});
    await db.close();
    expect(File(path).readAsStringSync(), isNot(contains('CARTE-4242')));
    db = await openEncryptedDatabase(path, key);
    expect((await store.record('x').get(db))!['secret'], 'CARTE-4242');
    await db.close();
  });

  test('une mauvaise clé est refusée', () async {
    final path = '${dir.path}/b.db';
    final db = await openEncryptedDatabase(path, key);
    await store.record('x').put(db, {'v': 1});
    await db.close();
    await expectLater(
      openEncryptedDatabase(path, List<int>.filled(32, 7)),
      throwsA(anything),
    );
  });

  test('une base en clair existante est migrée sans perte', () async {
    final path = '${dir.path}/c.db';
    final plain = await databaseFactoryIo.openDatabase(path);
    await store.record('o1').put(plain, {'op': 'sale', 'n': 1});
    await store.record('o2').put(plain, {'op': 'sale', 'n': 2});
    await plain.close();
    expect(File(path).readAsStringSync(), contains('"op"'));

    final db = await openEncryptedDatabase(path, key);
    expect((await store.find(db)).length, 2);
    expect((await store.record('o2').get(db))!['n'], 2);
    await db.close();
    expect(File(path).readAsStringSync(), isNot(contains('"op"')));
    expect(utf8.decode(File(path).readAsBytesSync()).isNotEmpty, true);
  });
}
