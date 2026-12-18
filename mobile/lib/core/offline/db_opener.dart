export 'db_opener_stub.dart'
    if (dart.library.io) 'db_opener_io.dart'
    if (dart.library.js_interop) 'db_opener_web.dart';
