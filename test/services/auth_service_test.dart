import 'dart:convert';
import 'dart:io';

import 'package:baghbani/models/user_profile.dart';
import 'package:baghbani/services/auth_database.dart';
import 'package:baghbani/services/auth_service.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  late Directory directory;
  late String databasePath;
  late AuthService service;

  AuthService createService() => AuthService(
        database: AuthDatabase(
          factory: databaseFactoryFfi,
          path: databasePath,
        ),
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    directory = await Directory.systemTemp.createTemp('baghbani-auth-test');
    databasePath = p.join(directory.path, 'users.sqlite');
    service = createService();
  });

  tearDown(() async {
    await service.close();
    await directory.delete(recursive: true);
  });

  const profile = UserProfile(
    name: 'Rahmeen',
    email: 'rahmeen12@gmail.com',
    phone: '5550100',
    location: 'Lahore',
    whatsappNumber: '03001234567',
    address: 'Garden Town, Lahore',
  );

  test('persists accounts in SQLite and restores the session after restart',
      () async {
    expect(await service.register(profile, 'password123'), isTrue);

    final database = await databaseFactoryFfi.openDatabase(databasePath);
    final columns = await database.rawQuery('PRAGMA table_info(users)');
    expect(
      columns.map((column) => column['name']),
      containsAll([
        'id',
        'name',
        'email',
        'password_hash',
        'phone',
        'location',
        'role',
        'whatsapp_number',
        'address',
        'created_at',
      ]),
    );
    final row = (await database.query('users')).single;
    expect(row['password_hash'], isNot('password123'));
    expect(row['whatsapp_number'], profile.whatsappNumber);
    expect(row['address'], profile.address);
    expect(row['created_at'], isNotEmpty);
    final session = (await database.query('current_session')).single;
    final userId = session['user_id'];
    expect(userId, row['id']);
    expect(session['remember_me'], 1);
    await database.close();

    await service.close();
    service = createService();
    final controller = AuthController(service);
    await controller.restore();
    expect(controller.isAuthenticated, isTrue);
    expect(controller.profile?.email, profile.email);
    expect(controller.profile?.whatsappNumber, profile.whatsappNumber);
    expect(controller.profile?.address, profile.address);
    controller.dispose();

    await service.signOut();
    await service.close();
    service = createService();

    expect(await service.restoreProfile(), isNull);
    expect(await service.signIn('RAHMEEN12@GMAIL.COM', 'password123'), isTrue);
    expect((await service.restoreProfile())?.email, profile.email);
    final persisted = await databaseFactoryFfi.openDatabase(databasePath);
    expect(
        (await persisted.query('current_session')).single['user_id'], userId);
    await persisted.close();
  });

  test('rejects duplicate email addresses without replacing the account',
      () async {
    expect(await service.register(profile, 'password123'), isTrue);
    expect(
      await service.register(
        profile.copyWith(name: 'Different User'),
        'another-password',
      ),
      isFalse,
    );
    expect(await service.signIn(profile.email, 'password123'), isTrue);
    expect(await service.signIn(profile.email, 'another-password'), isFalse);
  });

  test('migrates existing SharedPreferences accounts into SQLite', () async {
    final legacyPrefs = await SharedPreferences.getInstance();
    await legacyPrefs.setString(
      'baghbani.profile',
      jsonEncode(profile.toJson()),
    );
    await legacyPrefs.setString(
      'baghbani.password_hash',
      sha256.convert(utf8.encode('password123')).toString(),
    );
    await legacyPrefs.setBool('baghbani.signed_in', true);

    final restored = await service.restoreProfile();

    expect(restored?.email, profile.email);
    expect(legacyPrefs.getInt('baghbani.user_id'), isNull);
    expect(legacyPrefs.getString('baghbani.profile'), isNull);
    expect(legacyPrefs.getBool('baghbani.signed_in'), isNull);
    await service.close();
    final database = await databaseFactoryFfi.openDatabase(databasePath);
    expect(await database.query('current_session'), hasLength(1));
    await database.close();
    service = createService();
    expect(await service.signIn(profile.email, 'password123'), isTrue);
  });

  test('sign out clears the persistent session but keeps the account',
      () async {
    await service.register(profile, 'password123');

    await service.signOut();

    await service.close();
    final database = await databaseFactoryFfi.openDatabase(databasePath);
    expect(await database.query('current_session'), isEmpty);
    await database.close();
    service = createService();
    expect(await service.signIn(profile.email, 'password123'), isTrue);
  });

  test('upgrades a v2 auth database to the full schema without data loss',
      () async {
    final legacyDatabase = await databaseFactoryFfi.openDatabase(
      databasePath,
      options: OpenDatabaseOptions(
        version: 2,
        onCreate: (database, version) async {
          await database.execute('''
            CREATE TABLE users (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              name TEXT NOT NULL,
              email TEXT NOT NULL,
              password_hash TEXT NOT NULL,
              phone TEXT NOT NULL,
              location TEXT NOT NULL,
              whatsapp_number TEXT NOT NULL DEFAULT '',
              address TEXT NOT NULL DEFAULT '',
              created_at TEXT NOT NULL
            )
          ''');
          await database.insert('users', {
            'name': profile.name,
            'email': profile.email,
            'password_hash':
                sha256.convert(utf8.encode('password123')).toString(),
            'phone': profile.phone,
            'location': profile.location,
            'whatsapp_number': profile.whatsappNumber,
            'address': profile.address,
            'created_at': DateTime.now().toIso8601String(),
          });
          await database.execute('''
            CREATE TABLE farmers (
              id TEXT PRIMARY KEY,
              user_id TEXT NOT NULL,
              name TEXT NOT NULL,
              location TEXT NOT NULL,
              experience_years INTEGER NOT NULL,
              availability INTEGER NOT NULL,
              rating REAL NOT NULL,
              description TEXT NOT NULL,
              profile_image TEXT,
              reviews_count INTEGER NOT NULL,
              daily_rate TEXT NOT NULL,
              phone TEXT NOT NULL,
              is_seed INTEGER NOT NULL DEFAULT 0
            )
          ''');
          await database.insert('farmers', {
            'id': 'existing_farmer',
            'user_id': 'owner@example.com',
            'name': 'Existing Farmer',
            'location': 'Lahore',
            'experience_years': 5,
            'availability': 1,
            'rating': 4.5,
            'description': 'Keep this row during migration.',
            'reviews_count': 3,
            'daily_rate': 'Rs. 2,000 / day',
            'phone': '03001234567',
          });
        },
      ),
    );
    await legacyDatabase.close();

    expect(await service.restoreProfile(), isNull);
    await service.close();

    final repairedDatabase =
        await databaseFactoryFfi.openDatabase(databasePath);
    expect(await repairedDatabase.query('current_session'), isEmpty);
    expect(await repairedDatabase.query('migration_state'), hasLength(1));
    expect(await repairedDatabase.query('users'), hasLength(1));
    expect(await repairedDatabase.query('nurseries'), isEmpty);
    expect(await repairedDatabase.query('land_applications'), isEmpty);
    final existingFarmer = (await repairedDatabase.query('farmers')).single;
    expect(existingFarmer['id'], 'existing_farmer');
    expect(existingFarmer['whatsapp'], '');
    expect(existingFarmer['address'], '');
    expect(
      (await repairedDatabase.rawQuery('PRAGMA table_info(farmers)'))
          .map((column) => column['name']),
      containsAll(['whatsapp', 'address']),
    );
    final migratedUser = (await repairedDatabase.query('users')).single;
    expect(migratedUser['whatsapp_number'], profile.whatsappNumber);
    expect(migratedUser['address'], profile.address);
    expect(
      (await repairedDatabase.rawQuery('PRAGMA table_info(users)'))
          .map((column) => column['name']),
      containsAll(['role', 'whatsapp_number', 'address']),
    );
    await repairedDatabase.close();
    service = createService();
    expect(await service.signIn(profile.email, 'password123'), isTrue);
    final restored = await service.restoreProfile();
    expect(restored?.whatsappNumber, profile.whatsappNumber);
    expect(restored?.address, profile.address);
  });
}
