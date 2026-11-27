import 'package:sqflite_common_ffi/sqflite_ffi.dart' show DatabaseFactory;
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

/// Needs sqlite3.wasm next to index.html:
///   dart run sqflite_common_ffi_web:setup
DatabaseFactory openSqliteFactory() => databaseFactoryFfiWebNoWebWorker;
