// SQLite database factory per platform: FFI on Windows/Android, WebAssembly in
// the browser (persisted in IndexedDB). Both speak the same sqflite API.
export 'package:millitop_tv/services/sqlite_factory_io.dart'
    if (dart.library.js_interop) 'package:millitop_tv/services/sqlite_factory_web.dart';
