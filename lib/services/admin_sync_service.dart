import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/config/app_config.dart';
import '../models/farmer.dart';
import '../models/nursery.dart';
import '../models/plant.dart';
import '../models/plant_order.dart';
import '../models/user_profile.dart';

class AdminSyncService {
  static const _baseUrl = String.fromEnvironment(
    'ADMIN_API_BASE_URL',
    defaultValue: AppConfig.satelliteAnalysisApiBaseUrl,
  );
  static const sessionKey = 'baghbani.central_session';
  static const _sessionEmailKey = 'baghbani.central_session_email';
  static const _timeout = Duration(seconds: 5);

  String get _normalizedBaseUrl =>
      _baseUrl.trim().replaceFirst(RegExp(r'/+$'), '');

  bool get isEnabled => _normalizedBaseUrl.isNotEmpty;

  Future<String?> syncAccount(
    UserProfile profile,
    String password, {
    required String registeredAt,
  }) async {
    if (!isEnabled || profile.isGuest) return null;
    try {
      final response = await http
          .post(
            _uri('/api/mobile/auth/sync'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'email': profile.email,
              'password': password,
              'name': profile.name,
              'phone': profile.phone,
              'whatsapp_number': profile.whatsappNumber,
              'address': profile.address,
              'location': profile.location,
              'registered_at': registeredAt,
            }),
          )
          .timeout(_timeout);
      if (response.statusCode == 403) {
        throw StateError(
            'This account has been suspended by an administrator.');
      }

      if (response.statusCode != 200) {
        final preferences = await SharedPreferences.getInstance();
        await preferences.remove(sessionKey);
        await preferences.remove(_sessionEmailKey);
        debugPrint(
          '[AdminSync] Account sync unavailable; HTTP ${response.statusCode}',
        );
        return null;
      }
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final token = body['access_token'] as String?;
      if (token == null || token.isEmpty) {
        throw const FormatException('Admin service returned no user token.');
      }
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(sessionKey, token);
      await preferences.setString(
          _sessionEmailKey, profile.email.toLowerCase());
      return token;
    } on StateError {
      rethrow;
    } on SocketException catch (error) {
      debugPrint('[AdminSync] Account sync offline: $error');
    } on TimeoutException catch (error) {
      debugPrint('[AdminSync] Account sync timed out: $error');
    } on http.ClientException catch (error) {
      debugPrint('[AdminSync] Account sync unavailable: $error');
    }
    return null;
  }

  Future<void> syncProfile(UserProfile profile) async {
    if (!isEnabled || profile.isGuest) return;
    final token = await _storedToken();
    if (token == null) return;
    try {
      final response = await http
          .put(
            _uri('/api/mobile/profile'),
            headers: _headers(token),
            body: jsonEncode({
              'email': profile.email,
              'name': profile.name,
              'phone': profile.phone,
              'whatsapp_number': profile.whatsappNumber,
              'address': profile.address,
              'location': profile.location,
            }),
          )
          .timeout(_timeout);
      if (response.statusCode >= 400) {
        debugPrint(
            '[AdminSync] Profile sync failed: HTTP ${response.statusCode}');
      } else {
        await (await SharedPreferences.getInstance())
            .setString(_sessionEmailKey, profile.email.toLowerCase());
      }
    } on SocketException catch (error) {
      debugPrint('[AdminSync] Profile sync offline: $error');
    } on TimeoutException catch (error) {
      debugPrint('[AdminSync] Profile sync timed out: $error');
    } on http.ClientException catch (error) {
      debugPrint('[AdminSync] Profile sync unavailable: $error');
    }
  }

  Future<void> updatePassword(String email, String newPassword) async {
    if (!isEnabled) return;
    final preferences = await SharedPreferences.getInstance();
    if (preferences.getString(_sessionEmailKey)?.toLowerCase() !=
        email.trim().toLowerCase()) {
      return;
    }
    final token = preferences.getString(sessionKey);
    if (token == null) return;
    try {
      final response = await http
          .post(
            _uri('/api/mobile/password'),
            headers: _headers(token),
            body: jsonEncode({'new_password': newPassword}),
          )
          .timeout(_timeout);
      if (response.statusCode == 200) {
        await signOut();
      } else {
        debugPrint(
            '[AdminSync] Password sync failed: HTTP ${response.statusCode}');
      }
    } on SocketException catch (error) {
      debugPrint('[AdminSync] Password sync offline: $error');
    } on TimeoutException catch (error) {
      debugPrint('[AdminSync] Password sync timed out: $error');
    } on http.ClientException catch (error) {
      debugPrint('[AdminSync] Password sync unavailable: $error');
    }
  }

  Future<void> submitFeedback({
    required int rating,
    required String title,
    required String message,
    String? imageData,
  }) async {
    if (!isEnabled) {
      throw StateError('The feedback service is not configured.');
    }
    final token = await _storedToken();
    if (token == null) {
      throw StateError('Sign in again before submitting feedback.');
    }
    try {
      final response = await http
          .post(
            _uri('/api/mobile/feedback'),
            headers: _headers(token),
            body: jsonEncode({
              'rating': rating,
              'title': title,
              'message': message,
              'image_data': imageData,
            }),
          )
          .timeout(const Duration(seconds: 30));
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw StateError('Sign in again before submitting feedback.');
      }
      if (response.statusCode >= 400) {
        var detail = 'Feedback could not be submitted.';
        try {
          final body = jsonDecode(response.body) as Map<String, dynamic>;
          if (body['detail'] is String) detail = body['detail'] as String;
        } on FormatException {
          // Keep the user-facing message when the server response is not JSON.
        } on TypeError {
          // Keep the user-facing message when the server response is not an object.
        }
        throw StateError(detail);
      }
    } on StateError {
      rethrow;
    } on SocketException catch (error) {
      throw StateError('Feedback service is unreachable: $error');
    } on TimeoutException {
      throw StateError('Feedback submission timed out. Please try again.');
    } on http.ClientException catch (error) {
      throw StateError('Feedback service request failed: $error');
    }
  }

  Future<void> syncListings(List<Map<String, Object?>> listings) async {
    if (!isEnabled || listings.isEmpty) return;
    final token = await _storedToken();
    if (token == null) return;
    try {
      final response = await http
          .post(
            _uri('/api/mobile/listings/sync'),
            headers: _headers(token),
            body: jsonEncode(listings),
          )
          .timeout(_timeout);
      if (response.statusCode >= 400) {
        debugPrint(
            '[AdminSync] Listing sync failed: HTTP ${response.statusCode}');
      }
    } on SocketException catch (error) {
      debugPrint('[AdminSync] Listing sync offline: $error');
    } on TimeoutException catch (error) {
      debugPrint('[AdminSync] Listing sync timed out: $error');
    } on http.ClientException catch (error) {
      debugPrint('[AdminSync] Listing sync unavailable: $error');
    }
  }

  Future<void> syncFarmers(List<Farmer> farmers) async {
    if (!isEnabled || farmers.isEmpty) return;
    final email = (await currentUserEmail())?.toLowerCase();
    final token = await _storedToken();
    if (email == null || token == null) return;
    final ids = farmers
        .where(
          (farmer) =>
              farmer.userId.trim().toLowerCase() == email &&
              farmer.id.trim().isNotEmpty,
        )
        .map((farmer) => farmer.id)
        .toSet()
        .toList();
    if (ids.isEmpty) return;
    try {
      final response = await http
          .post(
            _uri('/api/mobile/farmers/sync'),
            headers: _headers(token),
            body: jsonEncode(
              farmers
                  .where(
                    (farmer) =>
                        farmer.userId.trim().toLowerCase() == email &&
                        farmer.id.trim().isNotEmpty,
                  )
                  .map(
                    (farmer) => {
                      'id': farmer.id,
                      'name': farmer.name,
                      'skills': farmer.skills,
                      'services': farmer.services,
                      'experienceYears': farmer.experienceYears,
                      'location': farmer.location,
                      'availability': farmer.availability,
                      'description': farmer.description,
                      'profileImage': farmer.profileImage ?? '',
                      'phone': farmer.phone,
                      'whatsapp': farmer.whatsapp,
                      'address': farmer.address,
                    },
                  )
                  .toList(),
            ),
          )
          .timeout(_timeout);
      if (response.statusCode >= 400) {
        debugPrint(
            '[AdminSync] Farmer profile sync failed: HTTP ${response.statusCode}');
      }
    } on SocketException catch (error) {
      debugPrint('[AdminSync] Farmer profile sync offline: $error');
    } on TimeoutException catch (error) {
      debugPrint('[AdminSync] Farmer profile sync timed out: $error');
    } on http.ClientException catch (error) {
      debugPrint('[AdminSync] Farmer profile sync unavailable: $error');
    }
  }

  Future<void> syncNurseries(List<Nursery> nurseries) async {
    if (!isEnabled || nurseries.isEmpty) return;
    final token = await _storedToken();
    if (token == null) return;
    try {
      final response = await http
          .post(
            _uri('/api/mobile/nurseries/sync'),
            headers: _headers(token),
            body: jsonEncode(nurseries.map((item) {
              final payload = item.toJson();
              payload.remove('ownerUserId');
              return payload;
            }).toList()),
          )
          .timeout(_timeout);
      if (response.statusCode >= 400) {
        debugPrint(
            '[AdminSync] Nursery sync failed: HTTP ${response.statusCode}');
      }
    } on SocketException catch (error) {
      debugPrint('[AdminSync] Nursery sync offline: $error');
    } on TimeoutException catch (error) {
      debugPrint('[AdminSync] Nursery sync timed out: $error');
    } on http.ClientException catch (error) {
      debugPrint('[AdminSync] Nursery sync unavailable: $error');
    }
  }

  Future<void> syncPlants(List<Plant> plants) async {
    if (!isEnabled || plants.isEmpty) return;
    final token = await _storedToken();
    if (token == null) return;
    try {
      final response = await http
          .post(
            _uri('/api/mobile/plants/sync'),
            headers: _headers(token),
            body: jsonEncode(plants.map((item) => item.toJson()).toList()),
          )
          .timeout(_timeout);
      if (response.statusCode >= 400) {
        debugPrint(
            '[AdminSync] Nursery plant sync failed: HTTP ${response.statusCode}');
      }
    } on SocketException catch (error) {
      debugPrint('[AdminSync] Nursery plant sync offline: $error');
    } on TimeoutException catch (error) {
      debugPrint('[AdminSync] Nursery plant sync timed out: $error');
    } on http.ClientException catch (error) {
      debugPrint('[AdminSync] Nursery plant sync unavailable: $error');
    }
  }

  Future<void> syncOrders(List<PlantOrder> orders) async {
    if (!isEnabled || orders.isEmpty) return;
    final token = await _storedToken();
    if (token == null) return;
    try {
      final pickupOnly =
          orders.every((order) => order.paymentMethod == 'Cash on Pickup');
      if (!pickupOnly) return;
      final response = await http
          .post(
            _uri('/api/mobile/orders/sync'),
            headers: _headers(token),
            body: jsonEncode(orders.map((item) {
              final payload = item.toJson();
              payload.remove('buyerUserId');
              return payload;
            }).toList()),
          )
          .timeout(_timeout);
      if (response.statusCode >= 400) {
        debugPrint(
            '[AdminSync] Pickup order sync failed: HTTP ${response.statusCode}');
      }
    } on SocketException catch (error) {
      debugPrint('[AdminSync] Pickup order sync offline: $error');
    } on TimeoutException catch (error) {
      debugPrint('[AdminSync] Pickup order sync timed out: $error');
    } on http.ClientException catch (error) {
      debugPrint('[AdminSync] Pickup order sync unavailable: $error');
    }
  }

  Future<List<PlantOrder>?> getNurseryOrders() async {
    if (!isEnabled) return null;
    final token = await _storedToken();
    if (token == null) return null;
    try {
      final response = await http
          .get(
            _uri('/api/mobile/orders/nursery'),
            headers: _headers(token),
          )
          .timeout(_timeout);
      if (response.statusCode != 200) {
        debugPrint(
          '[AdminSync] Nursery orders unavailable: HTTP ${response.statusCode}',
        );
        return null;
      }
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final items = body['items'] as List<dynamic>;
      return items.map(_orderFromCentralRow).toList();
    } on SocketException catch (error) {
      debugPrint('[AdminSync] Nursery orders offline: $error');
    } on TimeoutException catch (error) {
      debugPrint('[AdminSync] Nursery orders timed out: $error');
    } on http.ClientException catch (error) {
      debugPrint('[AdminSync] Nursery orders unavailable: $error');
    } on FormatException catch (error) {
      debugPrint('[AdminSync] Invalid nursery orders response: $error');
    }
    return null;
  }

  Future<List<PlantOrder>?> getMyOrders() async {
    if (!isEnabled) return null;
    final token = await _storedToken();
    if (token == null) return null;
    try {
      final response = await http
          .get(
            _uri('/api/mobile/orders/mine'),
            headers: _headers(token),
          )
          .timeout(_timeout);
      if (response.statusCode != 200) {
        debugPrint(
          '[AdminSync] Customer orders unavailable: HTTP ${response.statusCode}',
        );
        return null;
      }
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final email = await currentUserEmail();
      return (body['items'] as List<dynamic>)
          .map((item) => _orderFromCentralRow(item, buyerUserId: email))
          .toList();
    } on SocketException catch (error) {
      debugPrint('[AdminSync] Customer orders offline: $error');
    } on TimeoutException catch (error) {
      debugPrint('[AdminSync] Customer orders timed out: $error');
    } on http.ClientException catch (error) {
      debugPrint('[AdminSync] Customer orders unavailable: $error');
    } on FormatException catch (error) {
      debugPrint('[AdminSync] Invalid customer orders response: $error');
    }
    return null;
  }

  PlantOrder _orderFromCentralRow(
    dynamic value, {
    String? buyerUserId,
  }) {
    final row = value as Map<String, dynamic>;
    return PlantOrder.fromJson({
      'id': row['id'],
      'buyerUserId': buyerUserId ?? row['buyer_id'],
      'buyerName': row['buyer_name'],
      'buyerPhone': row['buyer_phone'],
      'nurseryId': row['nursery_id'],
      'nurseryName': row['nursery_name'],
      'plantId': row['plant_id'],
      'plantName': row['plant_name'],
      'plantImage': row['plant_image'],
      'quantity': row['quantity'],
      'totalPrice': row['total_price'],
      'paymentMethod': row['payment_method'],
      'status': row['status'],
      'pickupAddress': row['pickup_address'],
      'pickupNotes': row['pickup_notes'],
      'createdAt': row['created_at'],
    });
  }

  Future<String?> nurseryApprovalStatus(String nurseryId) async {
    if (!isEnabled) return null;
    final token = await _storedToken();
    if (token == null) return null;
    try {
      final response = await http
          .get(
            _uri('/api/mobile/nursery/status'),
            headers: _headers(token),
          )
          .timeout(_timeout);
      if (response.statusCode != 200) {
        debugPrint(
          '[AdminSync] Nursery approval status unavailable: HTTP ${response.statusCode}',
        );
        return null;
      }
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      if (body['registered'] != true || body['id'] != nurseryId) return null;
      return body['approval_status'] as String?;
    } on SocketException catch (error) {
      debugPrint('[AdminSync] Nursery status offline: $error');
    } on TimeoutException catch (error) {
      debugPrint('[AdminSync] Nursery status timed out: $error');
    } on http.ClientException catch (error) {
      debugPrint('[AdminSync] Nursery status unavailable: $error');
    } on FormatException catch (error) {
      debugPrint('[AdminSync] Invalid nursery status response: $error');
    }
    return null;
  }

  Future<void> updateOrderStatus(String orderId, String status) async {
    if (!isEnabled) return;
    final token = await _storedToken();
    if (token == null) return;
    try {
      final response = await http
          .post(
            _uri('/api/mobile/orders/${Uri.encodeComponent(orderId)}/status'),
            headers: _headers(token),
            body: jsonEncode({'status': status}),
          )
          .timeout(_timeout);
      if (response.statusCode >= 400) {
        debugPrint(
          '[AdminSync] Pickup order status sync failed: HTTP ${response.statusCode}',
        );
      }
    } on SocketException catch (error) {
      debugPrint('[AdminSync] Pickup order status sync offline: $error');
    } on TimeoutException catch (error) {
      debugPrint('[AdminSync] Pickup order status sync timed out: $error');
    } on http.ClientException catch (error) {
      debugPrint('[AdminSync] Pickup order status sync unavailable: $error');
    }
  }

  Future<void> deletePlant(String plantId) async {
    if (!isEnabled) return;
    final token = await _storedToken();
    if (token == null) return;
    try {
      final response = await http
          .delete(
            _uri('/api/mobile/plants/${Uri.encodeComponent(plantId)}'),
            headers: _headers(token),
          )
          .timeout(_timeout);
      if (response.statusCode >= 400) {
        debugPrint(
          '[AdminSync] Plant deletion sync failed: HTTP ${response.statusCode}',
        );
      }
    } on SocketException catch (error) {
      debugPrint('[AdminSync] Plant deletion sync offline: $error');
    } on TimeoutException catch (error) {
      debugPrint('[AdminSync] Plant deletion sync timed out: $error');
    } on http.ClientException catch (error) {
      debugPrint('[AdminSync] Plant deletion sync unavailable: $error');
    }
  }

  Future<Map<String, int>?> dashboardCounts() async {
    if (!isEnabled) return null;
    final token = await _storedToken();
    if (token == null) return null;
    try {
      final response = await http
          .get(
            _uri('/api/mobile/dashboard/counts'),
            headers: _headers(token),
          )
          .timeout(_timeout);
      if (response.statusCode != 200) {
        debugPrint(
          '[AdminSync] Dashboard counts unavailable: HTTP ${response.statusCode}',
        );
        return null;
      }
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return body.map((key, value) => MapEntry(key, (value as num).toInt()));
    } on SocketException catch (error) {
      debugPrint('[AdminSync] Dashboard counts offline: $error');
    } on TimeoutException catch (error) {
      debugPrint('[AdminSync] Dashboard counts timed out: $error');
    } on http.ClientException catch (error) {
      debugPrint('[AdminSync] Dashboard counts unavailable: $error');
    } on FormatException catch (error) {
      debugPrint('[AdminSync] Invalid dashboard response: $error');
    }
    return null;
  }

  Future<void> deleteListing(String listingId) async {
    if (!isEnabled) return;
    final token = await _storedToken();
    if (token == null) return;
    try {
      final response = await http
          .delete(
            _uri('/api/mobile/listings/${Uri.encodeComponent(listingId)}'),
            headers: _headers(token),
          )
          .timeout(_timeout);
      if (response.statusCode >= 400) {
        debugPrint(
            '[AdminSync] Listing deletion sync failed: HTTP ${response.statusCode}');
      }
    } on SocketException catch (error) {
      debugPrint('[AdminSync] Listing deletion sync offline: $error');
    } on TimeoutException catch (error) {
      debugPrint('[AdminSync] Listing deletion sync timed out: $error');
    } on http.ClientException catch (error) {
      debugPrint('[AdminSync] Listing deletion sync unavailable: $error');
    }
  }

  Future<String?> currentUserEmail() async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getString(_sessionEmailKey);
  }

  Future<Set<String>> hiddenListingIds() async {
    if (!isEnabled) return <String>{};
    final token = await _storedToken();
    if (token == null) return <String>{};
    try {
      final response = await http
          .get(
            _uri('/api/mobile/listings/hidden'),
            headers: _headers(token),
          )
          .timeout(_timeout);
      if (response.statusCode != 200) {
        debugPrint(
          '[AdminSync] Moderation status unavailable: HTTP ${response.statusCode}',
        );
        return <String>{};
      }
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return (body['ids'] as List<dynamic>).whereType<String>().toSet();
    } on SocketException catch (error) {
      debugPrint('[AdminSync] Moderation status offline: $error');
    } on TimeoutException catch (error) {
      debugPrint('[AdminSync] Moderation status timed out: $error');
    } on http.ClientException catch (error) {
      debugPrint('[AdminSync] Moderation status unavailable: $error');
    }
    return <String>{};
  }

  Future<bool> validateSession() async {
    if (!isEnabled) return true;
    final token = await _storedToken();
    if (token == null) return true;
    try {
      final response = await http
          .get(_uri('/api/mobile/session'), headers: _headers(token))
          .timeout(_timeout);
      if (response.statusCode == 200) return true;
      if (response.statusCode == 401 || response.statusCode == 403) {
        final preferences = await SharedPreferences.getInstance();
        await preferences.remove(sessionKey);
        await preferences.remove(_sessionEmailKey);
        return false;
      }
      debugPrint(
          '[AdminSync] Session validation failed: HTTP ${response.statusCode}');
    } on SocketException catch (error) {
      debugPrint('[AdminSync] Session validation offline: $error');
    } on TimeoutException catch (error) {
      debugPrint('[AdminSync] Session validation timed out: $error');
    } on http.ClientException catch (error) {
      debugPrint('[AdminSync] Session validation unavailable: $error');
    }
    return true;
  }

  Future<void> signOut() async {
    final preferences = await SharedPreferences.getInstance();
    final token = preferences.getString(sessionKey);
    await preferences.remove(sessionKey);
    await preferences.remove(_sessionEmailKey);
    if (!isEnabled || token == null) return;
    try {
      await http
          .post(_uri('/api/mobile/logout'), headers: _headers(token))
          .timeout(_timeout);
    } on SocketException catch (error) {
      debugPrint('[AdminSync] Central logout offline: $error');
    } on TimeoutException catch (error) {
      debugPrint('[AdminSync] Central logout timed out: $error');
    } on http.ClientException catch (error) {
      debugPrint('[AdminSync] Central logout unavailable: $error');
    }
  }

  Future<String?> _storedToken() async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getString(sessionKey);
  }

  Uri _uri(String path) => Uri.parse('$_normalizedBaseUrl$path');

  Map<String, String> _headers(String token) => {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      };
}
