import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sembast/sembast_memory.dart';

import 'db_opener.dart';
import 'local_db.dart';

const _dbName = 'toppos_offline.db';

/// Ouvre la base persistante ; en cas d'échec (navigation privée, quota…) bascule
/// sur une base en mémoire et le signale (`persistent == false`) plutôt que de planter.
Future<LocalDb> openLocalDb() async {
  try {
    return LocalDb(await openAppDatabase(_dbName));
  } catch (e) {
    debugPrint('Stockage local indisponible, repli mémoire : $e');
    return openMemoryDb(persistent: false);
  }
}

var _memorySeq = 0;

Future<LocalDb> openMemoryDb({bool persistent = true}) async {
  final db = await newDatabaseFactoryMemory().openDatabase(
    'mem-${_memorySeq++}',
  );
  return LocalDb(db, persistent: persistent);
}

/// Par défaut : base en mémoire (tests). L'application la remplace par [openLocalDb].
final localDbProvider = FutureProvider<LocalDb>((ref) async {
  final db = await openMemoryDb();
  ref.onDispose(db.close);
  return db;
});
