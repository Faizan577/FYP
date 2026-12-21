import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../../core/config/app_config.dart';
import '../models/current_weather.dart';
import '../models/weather_location.dart';

class WeatherService {
  WeatherService({
    http.Client? client,
    String? apiKey,
  })  : _client = client ?? http.Client(),
        _apiKey = apiKey ?? AppConfig.openWeatherApiKey;

  final http.Client _client;
  final String _apiKey;

  Future<CurrentWeather> fetchCurrentWeather(WeatherLocation location) async {
    if (_apiKey.trim().isEmpty) {
      throw const WeatherApiException(
        'Weather is not configured. Build with '
        '--dart-define=OPENWEATHER_API_KEY=your_key.',
      );
    }

    final uri = Uri.https('api.openweathermap.org', '/data/2.5/weather', {
      'lat': location.latitude.toString(),
      'lon': location.longitude.toString(),
      'appid': _apiKey.trim(),
      'units': 'metric',
    });

    final response =
        await _client.get(uri).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      final detail = switch (response.statusCode) {
        401 => 'Weather API key is invalid or not active.',
        404 => 'Weather is unavailable for this location.',
        429 => 'Weather service rate limit reached. Try again later.',
        _ => 'Weather service returned status ${response.statusCode}.',
      };
      throw WeatherApiException(detail);
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Weather response was invalid.');
    }
    final main = decoded['main'];
    final sys = decoded['sys'];
    final weatherItems = decoded['weather'];
    final clouds = decoded['clouds'];
    final observedTimestamp = decoded['dt'];
    final timezoneOffset = decoded['timezone'];
    final temperature = main is Map ? _number(main['temp']) : null;
    final humidity = main is Map ? _integer(main['humidity']) : null;
    final sunrise = sys is Map ? _integer(sys['sunrise']) : null;
    final sunset = sys is Map ? _integer(sys['sunset']) : null;
    final cloudCover = clouds is Map ? _integer(clouds['all']) : null;
    final observed = _integer(observedTimestamp);
    final offset = _integer(timezoneOffset);
    final conditionItem = weatherItems is List && weatherItems.isNotEmpty
        ? weatherItems.first
        : null;
    final condition =
        conditionItem is Map ? conditionItem['description'] : null;
    if (temperature == null ||
        humidity == null ||
        sunrise == null ||
        sunset == null ||
        cloudCover == null ||
        observed == null ||
        offset == null ||
        condition is! String ||
        condition.trim().isEmpty ||
        sunrise < 0 ||
        sunset < sunrise ||
        humidity < 0 ||
        humidity > 100 ||
        cloudCover < 0 ||
        cloudCover > 100) {
      throw const FormatException('Weather response is missing valid data.');
    }

    final localObservation = DateTime.fromMillisecondsSinceEpoch(
      (observed + offset) * 1000,
      isUtc: true,
    );
    final daylightHours = (sunset - sunrise) / 3600;
    final responseName = decoded['name'];
    final locationName =
        responseName is String && responseName.trim().isNotEmpty
            ? responseName.trim()
            : location.name;

    return CurrentWeather(
      locationName: locationName,
      temperatureC: temperature,
      humidityPercent: humidity,
      condition: _titleCase(condition),
      observedAt: localObservation,
      season: seasonFor(localObservation, location.latitude),
      daylightHours: daylightHours,
      cloudCoverPercent: cloudCover,
    );
  }

  static String seasonFor(DateTime date, double latitude) {
    final month = date.month;
    final northernSeason = switch (month) {
      3 || 4 || 5 => 'Spring',
      6 || 7 || 8 => 'Summer',
      9 || 10 || 11 => 'Autumn',
      _ => 'Winter',
    };
    if (latitude >= 0) return northernSeason;
    return switch (northernSeason) {
      'Spring' => 'Autumn',
      'Summer' => 'Winter',
      'Autumn' => 'Spring',
      _ => 'Summer',
    };
  }

  static double? _number(Object? value) {
    final number = switch (value) {
      num numeric => numeric.toDouble(),
      String text => double.tryParse(text),
      _ => null,
    };
    if (number == null || !number.isFinite) return null;
    return number;
  }

  static int? _integer(Object? value) {
    if (value is int) return value;
    if (value is num && value.isFinite) return value.toInt();
    return value is String ? int.tryParse(value) : null;
  }

  static String _titleCase(String value) => value
      .trim()
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .map((word) => '${word[0].toUpperCase()}${word.substring(1)}')
      .join(' ');

  void close() => _client.close();
}

class WeatherApiException implements Exception {
  const WeatherApiException(this.message);

  final String message;

  @override
  String toString() => message;
}
