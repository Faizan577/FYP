import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:flutter/foundation.dart';

import '../models/user_profile.dart';
import 'database_helper.dart';

class AuthDatabase extends DatabaseHelper {
  AuthDatabase({super.factory, super.path});

  Future<int> insertUser(UserProfile profile, String passwordHash) async {
    final database = await this.database;
    final values = _userValues(profile)
      ..['password_hash'] = passwordHash
      ..['created_at'] = DateTime.now().toUtc().toIso8601String();
    debugPrint('[SQLite][auth] Starting users insert transaction');
    final userId = await database.transaction((transaction) async {
      final existing = await transaction.query(
        'users',
        columns: ['id'],
        where: 'email = ?',
        whereArgs: [values['email']],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        debugPrint('[SQLite][auth] Duplicate user rejected; rows found=1');
        return 0;
      }
      debugPrint('[SQLite][auth] Executing INSERT INTO users');
      final insertedId = await transaction.insert('users', values);
      debugPrint(
        '[SQLite][auth] users insert rows affected=${insertedId > 0 ? 1 : 0}; rowId=$insertedId',
      );
      return insertedId;
    });
    debugPrint(
      '[SQLite][auth] users transaction committed; inserted=${userId > 0}; rowId=$userId',
    );
    return userId;
  }

  Future<AuthUserRecord?> findByEmail(String email) async {
    final database = await this.database;
    final rows = await database.query(
      'users',
      where: 'email = ?',
      whereArgs: [email.trim().toLowerCase()],
      limit: 1,
    );
    debugPrint('[SQLite][auth] Login lookup users rows=${rows.length}');
    return rows.isEmpty ? null : AuthUserRecord.fromMap(rows.first);
  }

  Future<AuthUserRecord?> findById(int id) async {
    final database = await this.database;
    final rows = await database.query(
      'users',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    debugPrint(
      '[SQLite][auth] User restore lookup rows=${rows.length}; userId=$id',
    );
    return rows.isEmpty ? null : AuthUserRecord.fromMap(rows.first);
  }

  Future<void> updateUser(int id, UserProfile profile) async {
    final database = await this.database;
    await database.update(
      'users',
      _userValues(profile),
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> updatePassword(int id, String passwordHash) async {
    final database = await this.database;
    await database.update(
      'users',
      {'password_hash': passwordHash},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> saveSession({
    int? userId,
    bool isGuest = false,
    bool rememberMe = true,
  }) async {
    if (!isGuest && userId == null) {
      throw ArgumentError('A user ID is required for a non-guest session.');
    }
    final database = await this.database;
    await database.insert(
      'current_session',
      {
        'singleton_id': 1,
        'user_id': userId,
        'login_time': DateTime.now().toUtc().toIso8601String(),
        'remember_me': rememberMe ? 1 : 0,
        'is_guest': isGuest ? 1 : 0,
      },
      conflictAlgorithm: sqflite.ConflictAlgorithm.replace,
    );
    final rows = await database.query(
      'current_session',
      columns: ['user_id', 'is_guest'],
      where: 'singleton_id = 1',
      limit: 1,
    );
    debugPrint(
      '[SQLite][auth] current_session upsert complete; rows=${rows.length}; userId=${rows.isEmpty ? null : rows.first['user_id']}; guest=$isGuest',
    );
  }

  Future<AuthSessionRecord?> getSession() async {
    final database = await this.database;
    final rows = await database.query(
      'current_session',
      where: 'singleton_id = 1',
      limit: 1,
    );
    debugPrint(
      '[SQLite][auth] Session query result rows=${rows.length}; restored=${rows.isNotEmpty}',
    );
    return rows.isEmpty ? null : AuthSessionRecord.fromMap(rows.first);
  }

  Future<void> clearSession() async {
    final database = await this.database;
    final affected = await database.delete(
      'current_session',
      where: 'singleton_id = 1',
    );
    debugPrint('[SQLite][auth] current_session rows deleted=$affected');
  }

  Future<bool> isLegacyMigrationComplete() async {
    final database = await this.database;
    final rows = await database.query(
      'migration_state',
      columns: ['migration_key'],
      where: 'migration_key = ?',
      whereArgs: ['legacy_auth_v1'],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<void> markLegacyMigrationComplete() async {
    final database = await this.database;
    await database.insert(
      'migration_state',
      {
        'migration_key': 'legacy_auth_v1',
        'completed_at': DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: sqflite.ConflictAlgorithm.ignore,
    );
  }

  Map<String, Object?> _userValues(UserProfile profile) => {
        'name': profile.name.trim(),
        'email': profile.email.trim().toLowerCase(),
        'phone': profile.phone.trim(),
        'location': profile.location.trim(),
        'whatsapp_number': profile.whatsappNumber.trim(),
        'address': profile.address.trim(),
      };
}

class AuthUserRecord {
  const AuthUserRecord({
    required this.id,
    required this.profile,
    required this.passwordHash,
    required this.createdAt,
  });

  final int id;
  final UserProfile profile;
  final String passwordHash;
  final String createdAt;

  factory AuthUserRecord.fromMap(Map<String, Object?> row) {
    final id = row['id']! as int;
    return AuthUserRecord(
      id: id,
      profile: UserProfile(
        id: id.toString(),
        name: row['name']! as String,
        email: row['email']! as String,
        phone: row['phone']! as String,
        location: row['location']! as String,
        whatsappNumber: (row['whatsapp_number'] as String?) ?? '',
        address: (row['address'] as String?) ?? '',
      ),
      passwordHash: row['password_hash']! as String,
      createdAt: row['created_at']! as String,
    );
  }
}

class AuthSessionRecord {
  const AuthSessionRecord({
    required this.userId,
    required this.isGuest,
    required this.rememberMe,
  });

  final int? userId;
  final bool isGuest;
  final bool rememberMe;

  factory AuthSessionRecord.fromMap(Map<String, Object?> row) =>
      AuthSessionRecord(
        userId: row['user_id'] as int?,
        isGuest: row['is_guest'] == 1,
        rememberMe: row['remember_me'] == 1,
      );
}
