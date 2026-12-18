import 'package:sembast_web/sembast_web.dart';

/// Web : IndexedDB du navigateur (persistant d'une session à l'autre).
Future<Database> openAppDatabase(String name) =>
    databaseFactoryWeb.openDatabase(name);
