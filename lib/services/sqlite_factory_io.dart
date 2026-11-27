import 'package:sqflite_common_ffi/sqflite_ffi.dart';

DatabaseFactory openSqliteFactory() {
  sqfliteFfiInit();
  return databaseFactoryFfi;
}
