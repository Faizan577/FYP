import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:baghbani/services/database_helper.dart';
import 'package:baghbani/services/auth_service.dart';
import 'package:baghbani/services/farmer_service.dart';
import 'package:baghbani/services/land_service.dart';
import 'package:baghbani/services/nursery_service.dart';

var _sqliteConfigured = false;

Future<void> initializeSqliteForTests(String testFile) async {
  if (!_sqliteConfigured) {
    sqfliteFfiInit();
    sqflite.databaseFactory = databaseFactoryFfiNoIsolate;
    _sqliteConfigured = true;
  }
  final directory =
      await Directory.systemTemp.createTemp('baghbani-$testFile-test');
  DatabaseHelper.pathOverride = p.join(directory.path, 'app.sqlite');
}

Future<void> prepareDatabaseForWidgetTest(WidgetTester tester) async {
  await tester.runAsync(() async {
    await AuthService().restoreProfile();
    await NurseryService().getPlants();
    await FarmerService().getFarmers();
    await LandService().getLands();
  });
}
