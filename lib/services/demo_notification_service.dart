import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'community_dao.dart';
import 'database_service.dart';

class DemoNotification {
  const DemoNotification({
    required this.userId,
    required this.title,
    required this.body,
    required this.createdAt,
  });

  final String userId;
  final String title;
  final String body;
  final DateTime createdAt;

  Map<String, Object> toJson() => {
        'userId': userId,
        'title': title,
        'body': body,
        'createdAt': createdAt.toIso8601String(),
      };

  factory DemoNotification.fromJson(Map<String, dynamic> json) =>
      DemoNotification(
        userId: json['userId'] as String? ?? '',
        title: json['title'] as String? ?? '',
        body: json['body'] as String? ?? '',
        createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
            DateTime.now(),
      );
}

class DemoNotificationService {
  DemoNotificationService({DatabaseService? databaseService})
      : _dao = CommunityDao(databaseService ?? DatabaseService());

  static const _notificationsKey = 'baghbani.demo_notifications';
  final CommunityDao _dao;
  Future<void>? _initializing;

  Future<void> add({
    required String userId,
    required String title,
    required String body,
    required DateTime createdAt,
  }) async {
    await _ensureInitialized();
    await _dao.addNotification(
      DemoNotificationRecord(
        userId: userId,
        title: title,
        body: body,
        createdAt: createdAt,
      ),
    );
  }

  Future<List<DemoNotification>> getForUser(String userId) async {
    await _ensureInitialized();
    final records = await _dao.getNotificationsForUser(userId);
    return records
        .map(
          (record) => DemoNotification(
            userId: record.userId,
            title: record.title,
            body: record.body,
            createdAt: record.createdAt,
          ),
        )
        .toList();
  }

  Future<void> close() => _dao.close();

  Future<void> _ensureInitialized() async {
    final pending = _initializing;
    if (pending != null) {
      await pending;
      return;
    }

    final initialization = _initializeDatabase();
    _initializing = initialization;
    try {
      await initialization;
    } catch (_) {
      _initializing = null;
      rethrow;
    }
  }

  Future<void> _initializeDatabase() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_notificationsKey) ?? [];
    final notifications = raw
        .map(
          (item) => DemoNotification.fromJson(
            jsonDecode(item) as Map<String, dynamic>,
          ),
        )
        .map(
          (item) => DemoNotificationRecord(
            userId: item.userId,
            title: item.title,
            body: item.body,
            createdAt: item.createdAt,
          ),
        )
        .toList();
    await _dao.initializeNotifications(notifications);
    await prefs.remove(_notificationsKey);
  }
}
