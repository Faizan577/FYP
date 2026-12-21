import 'package:sqflite/sqflite.dart';

import 'database_helper.dart';

class DatabaseService {
  DatabaseService({DatabaseHelper? helper})
      : _helper = helper ?? DatabaseHelper();

  final DatabaseHelper _helper;

  Future<Database> get database => _helper.database;

  Future<void> close() => _helper.close();
}
