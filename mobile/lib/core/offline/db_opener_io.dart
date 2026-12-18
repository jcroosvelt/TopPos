import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:sembast/sembast_io.dart';

/// Android / bureau : fichier dans le dossier privé de l'application.
Future<Database> openAppDatabase(String name) async {
  final dir = await getApplicationSupportDirectory();
  await dir.create(recursive: true);
  return databaseFactoryIo.openDatabase(
    '${dir.path}${Platform.pathSeparator}$name',
  );
}
