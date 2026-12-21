import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/user_profile.dart';
import 'admin_sync_service.dart';
import 'auth_database.dart';

class AuthService {
  AuthService({AuthDatabase? database, AdminSyncService? adminSync})
      : _database = database ?? AuthDatabase(),
        _adminSync = adminSync ?? AdminSyncService();

  static const _legacyProfileKey = 'baghbani.profile';
  static const _legacyPasswordKey = 'baghbani.password_hash';
  static const _loggedInKey = 'baghbani.signed_in';
  static const _guestKey = 'baghbani.is_guest';
  static const _userIdKey = 'baghbani.user_id';

  final AuthDatabase _database;
  final AdminSyncService _adminSync;

  Future<UserProfile?> restoreProfile() async {
    await _migrateLegacyCredentials();
    final session = await _database.getSession();
    if (session == null) {
      debugPrint('[Auth] Session restore: no stored session');
      return null;
    }
    if (session.isGuest) {
      debugPrint('[Auth] Session restore: guest session restored');
      return UserProfile.guest;
    }

    final userId = session.userId;
    if (userId == null) {
      debugPrint('[Auth] Session restore failed: session has no user ID');
      await _database.clearSession();
      return null;
    }
    final user = await _database.findById(userId);
    if (user == null) {
      debugPrint(
          '[Auth] Session restore failed: user row missing; userId=$userId');
      await _database.clearSession();
      return null;
    }
    if (!await _adminSync.validateSession()) {
      await _database.clearSession();
      return null;
    }
    debugPrint('[Auth] Session restored from SQLite; userId=$userId');
    return user.profile;
  }

  Future<bool> register(UserProfile profile, String password) async {
    await _migrateLegacyCredentials();
    final userId = await _database.insertUser(profile, _hash(password));
    if (userId == 0) {
      debugPrint('[Auth] Signup rejected: duplicate account');
      return false;
    }
    final user = await _database.findById(userId);
    if (user == null) {
      throw StateError('The newly registered account could not be loaded.');
    }
    await _database.saveSession(userId: userId);
    try {
      await _adminSync.syncAccount(
        user.profile,
        password,
        registeredAt: user.createdAt,
      );
    } on StateError {
      await _database.clearSession();
      rethrow;
    }
    debugPrint('[Auth] Signup complete; userId=$userId');
    return true;
  }

  Future<bool> signIn(String email, String password) async {
    await _migrateLegacyCredentials();
    final user = await _database.findByEmail(email);
    if (user == null || user.passwordHash != _hash(password)) {
      debugPrint('[Auth] Login failed: user not found or password mismatch');
      return false;
    }
    try {
      await _adminSync.syncAccount(
        user.profile,
        password,
        registeredAt: user.createdAt,
      );
    } on StateError {
      await _database.clearSession();
      rethrow;
    }
    await _database.saveSession(userId: user.id);
    debugPrint('[Auth] Login successful; userId=${user.id}');
    return true;
  }

  Future<void> setGuestMode() async {
    await _migrateLegacyCredentials();
    await _database.saveSession(isGuest: true);
  }

  Future<void> updateProfile(UserProfile profile) async {
    final session = await _database.getSession();
    final userId = session?.userId;
    if (session == null || session.isGuest || userId == null) {
      throw StateError('A signed-in user is required to update the profile.');
    }
    await _database.updateUser(userId, profile);
    await _adminSync.syncProfile(profile);
  }

  Future<bool> isSignedIn() async {
    return await _database.getSession() != null;
  }

  Future<bool> isGuest() async {
    return (await _database.getSession())?.isGuest ?? false;
  }

  Future<void> signOut() async {
    await _adminSync.signOut();
    await _database.clearSession();
    debugPrint('[Auth] Logout complete; SQLite session cleared');
  }

  Future<bool> sendPasswordReset(String email) async {
    await _migrateLegacyCredentials();
    return await _database.findByEmail(email) != null;
  }

  Future<bool> resetPassword(String email, String password) async {
    await _migrateLegacyCredentials();
    final user = await _database.findByEmail(email);
    if (user == null) return false;
    await _database.updatePassword(user.id, _hash(password));
    await _adminSync.updatePassword(email, password);
    await _database.clearSession();
    return true;
  }

  Future<void> close() => _database.close();

  Future<void> _migrateLegacyCredentials() async {
    final prefs = await SharedPreferences.getInstance();
    if (await _database.isLegacyMigrationComplete()) {
      await _removeLegacyAuthData(prefs);
      return;
    }

    final rawProfile = prefs.getString(_legacyProfileKey);
    final passwordHash = prefs.getString(_legacyPasswordKey);
    final wasSignedIn = prefs.getBool(_loggedInKey) ?? false;
    final wasGuest = prefs.getBool(_guestKey) ?? false;
    AuthUserRecord? migratedUser;
    if (rawProfile != null && passwordHash != null) {
      final profile =
          UserProfile.fromJson(jsonDecode(rawProfile) as Map<String, dynamic>);
      final insertedId = await _database.insertUser(profile, passwordHash);
      migratedUser = insertedId == 0
          ? await _database.findByEmail(profile.email)
          : await _database.findById(insertedId);
    }

    if (wasSignedIn && wasGuest) {
      await _database.saveSession(isGuest: true);
    } else if (wasSignedIn) {
      migratedUser ??= await _database.findById(prefs.getInt(_userIdKey) ?? -1);
      if (migratedUser != null) {
        await _database.saveSession(userId: migratedUser.id);
      }
    }
    await _database.markLegacyMigrationComplete();
    await _removeLegacyAuthData(prefs);
  }

  Future<void> _removeLegacyAuthData(SharedPreferences prefs) async {
    await prefs.remove(_legacyProfileKey);
    await prefs.remove(_legacyPasswordKey);
    await prefs.remove(_loggedInKey);
    await prefs.remove(_guestKey);
    await prefs.remove(_userIdKey);
  }

  String _hash(String value) => sha256.convert(utf8.encode(value)).toString();
}

class AuthController extends ChangeNotifier {
  AuthController(this._service);
  final AuthService _service;
  UserProfile? profile;
  bool isAuthenticated = false;
  bool isGuest = false;
  bool isLoading = false;

  Future<void> restore() async {
    isLoading = true;
    notifyListeners();
    try {
      profile = await _service.restoreProfile();
      isAuthenticated = profile != null;
      isGuest = profile?.isGuest ?? false;
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> register(UserProfile user, String password) async {
    isLoading = true;
    notifyListeners();
    try {
      final success = await _service.register(user, password);
      if (!success) return false;
      profile = user.copyWith(isGuest: false);
      isAuthenticated = true;
      isGuest = false;
      return true;
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> signIn(String email, String password) async {
    isLoading = true;
    notifyListeners();
    try {
      final success = await _service.signIn(email, password);
      if (success) {
        profile = await _service.restoreProfile();
        isAuthenticated = profile != null;
        isGuest = false;
      }
      return success;
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }

  Future<void> continueAsGuest() async {
    isLoading = true;
    notifyListeners();
    try {
      await _service.setGuestMode();
      profile = UserProfile.guest;
      isAuthenticated = true;
      isGuest = true;
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }

  Future<void> updateProfile(UserProfile user) async {
    await _service.updateProfile(user);
    profile = user.copyWith(isGuest: false);
    isGuest = false;
    notifyListeners();
  }

  Future<bool> sendPasswordReset(String email) =>
      _service.sendPasswordReset(email);
  Future<bool> resetPassword(String email, String password) =>
      _service.resetPassword(email, password);

  Future<void> signOut() async {
    await _service.signOut();
    profile = null;
    isAuthenticated = false;
    isGuest = false;
    notifyListeners();
  }
}
