import 'dart:convert';

import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

import '../models/weather_location.dart';

class LocationService {
  LocationService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Future<WeatherLocation> currentLocation() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const LocationAccessException(LocationAccessIssue.servicesDisabled);
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied) {
      throw const LocationAccessException(LocationAccessIssue.permissionDenied);
    }
    if (permission == LocationPermission.deniedForever) {
      throw const LocationAccessException(
        LocationAccessIssue.permissionDeniedForever,
      );
    }

    final position = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.medium,
        timeLimit: Duration(seconds: 20),
      ),
    );
    return WeatherLocation(
      name: 'Current location',
      latitude: position.latitude,
      longitude: position.longitude,
    );
  }

  Future<List<WeatherLocation>> searchCities(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
      'q': trimmed,
      'format': 'jsonv2',
      'addressdetails': '1',
      'limit': '5',
    });
    final response = await _client.get(uri, headers: const {
      'User-Agent': 'BaghbaniPlantRecommendation/1.0',
    }).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw LocationSearchException(
        'Location search returned status ${response.statusCode}.',
      );
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! List) {
      throw const FormatException('Location search response was invalid.');
    }

    return decoded.whereType<Map>().map((item) {
      final latitude = double.tryParse('${item['lat']}');
      final longitude = double.tryParse('${item['lon']}');
      if (latitude == null ||
          longitude == null ||
          !latitude.isFinite ||
          !longitude.isFinite) {
        throw const FormatException('Location coordinates were invalid.');
      }
      final displayName = item['display_name'];
      final name = displayName is String && displayName.trim().isNotEmpty
          ? displayName.split(',').take(3).join(',').trim()
          : trimmed;
      return WeatherLocation(
        name: name,
        latitude: latitude,
        longitude: longitude,
      );
    }).toList(growable: false);
  }

  Future<bool> openAppSettings() => Geolocator.openAppSettings();

  Future<bool> openLocationSettings() => Geolocator.openLocationSettings();

  void close() => _client.close();
}

enum LocationAccessIssue {
  servicesDisabled,
  permissionDenied,
  permissionDeniedForever,
}

class LocationAccessException implements Exception {
  const LocationAccessException(this.issue);

  final LocationAccessIssue issue;
}

class LocationSearchException implements Exception {
  const LocationSearchException(this.message);

  final String message;
}
