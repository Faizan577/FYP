import 'dart:convert';

import 'package:baghbani/features/plant_recommendation/models/current_weather.dart';
import 'package:baghbani/features/plant_recommendation/models/plant.dart';
import 'package:baghbani/features/plant_recommendation/models/weather_location.dart';
import 'package:baghbani/features/plant_recommendation/services/plant_recommendation_engine.dart';
import 'package:baghbani/features/plant_recommendation/services/weather_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('PlantRecommendationEngine', () {
    const plants = [
      Plant(
        name: 'Bougainvillea',
        growth: 'fast',
        soil: 'well-drained',
        sunlight: 'full sunlight',
        watering: 'Water when soil is dry',
        fertilizationType: 'Low-nitrogen',
        careLevel: 'Low',
      ),
      Plant(
        name: 'Hibiscus',
        growth: 'moderate',
        soil: 'well-drained',
        sunlight: 'full sunlight',
        watering: 'Water when topsoil is dry',
        fertilizationType: 'Balanced',
        careLevel: 'Low',
      ),
      Plant(
        name: 'Snake Plant',
        growth: 'slow',
        soil: 'well-drained',
        sunlight: 'indirect sunlight',
        watering: 'Water when soil is dry',
        fertilizationType: 'No',
        careLevel: 'Low',
      ),
    ];

    test('hot sunny weather ranks dataset full-sun, low-care plants first', () {
      final results = PlantRecommendationEngine().recommend(
        plants: plants,
        weather: _weather(
          temperatureC: 39,
          humidityPercent: 35,
          condition: 'Clear',
          daylightHours: 13,
          season: 'Summer',
          cloudCoverPercent: 0,
        ),
      );

      expect(
        results.take(2).map((recommendation) => recommendation.plant.name),
        ['Bougainvillea', 'Hibiscus'],
      );
    });

    test('short cloudy winter daylight favors plants with indirect sunlight',
        () {
      final results = PlantRecommendationEngine().recommend(
        plants: plants,
        weather: _weather(
          temperatureC: 4,
          humidityPercent: 80,
          condition: 'Overcast clouds',
          daylightHours: 8,
          season: 'Winter',
          cloudCoverPercent: 95,
        ),
      );

      expect(results.first.plant.name, 'Snake Plant');
    });

    test('limits result count and excludes plants with unknown light needs',
        () {
      final results = PlantRecommendationEngine().recommend(
        plants: [
          ...plants,
          const Plant(
            name: 'Unknown plant',
            growth: 'moderate',
            soil: 'loamy',
            sunlight: 'unknown',
            watering: 'Water weekly',
            fertilizationType: 'Balanced',
          ),
        ],
        weather: _weather(),
      );

      expect(results, hasLength(3));
      expect(
        results.any(
          (recommendation) => recommendation.plant.name == 'Unknown plant',
        ),
        isFalse,
      );
    });
  });

  group('WeatherService', () {
    test('parses current weather, local season, and daylight', () async {
      late Uri requestedUri;
      final client = MockClient((request) async {
        requestedUri = request.url;
        return http.Response(
          jsonEncode({
            'name': 'Lahore',
            'dt': 1720010000,
            'timezone': 18000,
            'main': {'temp': 34.2, 'humidity': 61},
            'weather': [
              {'description': 'few clouds'},
            ],
            'clouds': {'all': 20},
            'sys': {'sunrise': 1720000000, 'sunset': 1720040000},
          }),
          200,
        );
      });
      final service = WeatherService(client: client, apiKey: 'test-key');
      addTearDown(service.close);

      final weather = await service.fetchCurrentWeather(
        const WeatherLocation(
          name: 'Chosen city',
          latitude: 31.5,
          longitude: 74.3,
        ),
      );

      expect(requestedUri.queryParameters['appid'], 'test-key');
      expect(requestedUri.queryParameters['units'], 'metric');
      expect(weather.locationName, 'Lahore');
      expect(weather.temperatureC, 34.2);
      expect(weather.humidityPercent, 61);
      expect(weather.condition, 'Few Clouds');
      expect(weather.season, 'Summer');
      expect(weather.daylightHours, closeTo(11.11, 0.02));
    });

    test('fails explicitly when the API key is not configured', () async {
      final service = WeatherService(
        client: MockClient((_) async => http.Response('{}', 200)),
        apiKey: ' ',
      );
      addTearDown(service.close);

      await expectLater(
        service.fetchCurrentWeather(
          const WeatherLocation(
            name: 'Lahore',
            latitude: 31.5,
            longitude: 74.3,
          ),
        ),
        throwsA(isA<WeatherApiException>()),
      );
    });

    test('assigns opposite seasons in the southern hemisphere', () {
      expect(
        WeatherService.seasonFor(DateTime(2026, 1, 15), -33.9),
        'Summer',
      );
      expect(
        WeatherService.seasonFor(DateTime(2026, 7, 15), -33.9),
        'Winter',
      );
    });

    test('rejects an incomplete weather response', () async {
      final service = WeatherService(
        client:
            MockClient((_) async => http.Response('{"name":"Lahore"}', 200)),
        apiKey: 'test-key',
      );
      addTearDown(service.close);

      await expectLater(
        service.fetchCurrentWeather(
          const WeatherLocation(
            name: 'Lahore',
            latitude: 31.5,
            longitude: 74.3,
          ),
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });
}

CurrentWeather _weather({
  double temperatureC = 24,
  int humidityPercent = 50,
  String condition = 'Clear',
  double daylightHours = 12,
  String season = 'Spring',
  int cloudCoverPercent = 0,
}) =>
    CurrentWeather(
      locationName: 'Test city',
      temperatureC: temperatureC,
      humidityPercent: humidityPercent,
      condition: condition,
      observedAt: DateTime(2026, 4, 15),
      season: season,
      daylightHours: daylightHours,
      cloudCoverPercent: cloudCoverPercent,
    );
