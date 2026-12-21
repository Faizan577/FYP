import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

import '../models/crop_recommendation_result.dart';

/// On-device crop recommendation fallback powered by NASA POWER daily weather
/// and regional ground-truth crop profiles compiled from the training dataset.
class LocalCropRecommendationService {
  LocalCropRecommendationService({
    http.Client? client,
    Future<String> Function()? loadAsset,
  })  : _client = client ?? http.Client(),
        _loadAsset = loadAsset ??
            (() => rootBundle.loadString(
                  'assets/crop_recommendation_profiles.json',
                ));

  final http.Client _client;
  final Future<String> Function() _loadAsset;

  Map<String, dynamic>? _cachedProfiles;

  Future<CropRecommendationResult> recommend({
    required double latitude,
    required double longitude,
    DateTime? now,
  }) async {
    final profiles = await _loadProfiles();
    final regions = (profiles['regions'] as List)
        .cast<Map<String, dynamic>>();
    final crops = Map<String, dynamic>.from(profiles['crops'] as Map);

    final currentDate = now ?? DateTime.now();
    final month = currentDate.month;

    // Sort regions by Haversine distance to farm center.
    final rankedRegions = regions
        .map(
          (region) => (
            region: region,
            distanceKm: _haversineKm(
              latitude,
              longitude,
              (region['latitude'] as num).toDouble(),
              (region['longitude'] as num).toDouble(),
            ),
          ),
        )
        .toList()
      ..sort((a, b) => a.distanceKm.compareTo(b.distanceKm));

    final nearest = rankedRegions.first.region;
    final province = nearest['province'] as String;
    final district = nearest['district'] as String;
    final monthSeasons =
        Map<String, dynamic>.from(nearest['month_season'] as Map);
    final season = (monthSeasons['$month'] as String?) ??
        (month >= 5 && month <= 10 ? 'Kharif' : 'Rabi');

    final weather = await _fetchWeatherWithFallback(
      latitude: latitude,
      longitude: longitude,
      month: month,
      today: currentDate,
    );

    // Aggregate regional seasonal crop priors from the nearest 3 districts
    // using inverse-distance weighting so nearby areas transition smoothly.
    final regionalCounts = <String, double>{};
    for (final entry in rankedRegions.take(3)) {
      final weight = 1.0 / (1.0 + entry.distanceKm / 35.0);
      final seasonCrops =
          Map<String, dynamic>.from(entry.region['season_crops'] as Map);
      final counts = seasonCrops[season] is Map
          ? Map<String, dynamic>.from(seasonCrops[season] as Map)
          : const <String, dynamic>{};
      for (final cropEntry in counts.entries) {
        regionalCounts[cropEntry.key] = (regionalCounts[cropEntry.key] ?? 0) +
            (cropEntry.value as num).toDouble() * weight;
      }
    }

    // Fallback to all-season counts in the nearest region if a season had no data.
    if (regionalCounts.isEmpty) {
      final seasonCrops =
          Map<String, dynamic>.from(nearest['season_crops'] as Map);
      for (final s in seasonCrops.values) {
        final counts = Map<String, dynamic>.from(s as Map);
        for (final cropEntry in counts.entries) {
          regionalCounts[cropEntry.key] =
              (regionalCounts[cropEntry.key] ?? 0) +
                  (cropEntry.value as num).toDouble();
        }
      }
    }

    final totalRegionCount =
        regionalCounts.values.fold<double>(0, (sum, v) => sum + v);

    final scores = <String, double>{};
    for (final cropEntry in crops.entries) {
      final cropName = cropEntry.key;
      final stats = Map<String, dynamic>.from(cropEntry.value as Map);

      final regionalPrior = totalRegionCount > 0
          ? ((regionalCounts[cropName] ?? 0) + 0.05) / (totalRegionCount + 0.65)
          : 1.0 / crops.length;

      final tempScore = _gaussianCompatibility(
        weather.temperature,
        (stats['temp_mean'] as num).toDouble(),
        math.max((stats['temp_std'] as num).toDouble(), 3.0),
      );
      final rainScore = _gaussianCompatibility(
        weather.rainfall,
        (stats['rain_mean'] as num).toDouble(),
        math.max((stats['rain_std'] as num).toDouble(), 4.0),
      );
      final humScore = weather.humidity == null
          ? 1.0
          : _gaussianCompatibility(
              weather.humidity!,
              (stats['hum_mean'] as num).toDouble(),
              math.max((stats['hum_std'] as num).toDouble(), 10.0),
            );

      final climateFactor = math.pow(tempScore * rainScore * humScore, 0.35);
      scores[cropName] = regionalPrior * climateFactor;
    }

    final scoreSum = scores.values.fold<double>(0, (sum, v) => sum + v);
    final sorted = scores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final recommendations = sorted.take(3).map((entry) {
      final pct = scoreSum > 0 ? (entry.value / scoreSum) * 100.0 : 33.3;
      return CropRecommendation(
        cropName: entry.key,
        confidencePercentage:
            double.parse(pct.clamp(0.0, 99.9).toStringAsFixed(1)),
      );
    }).toList(growable: false);

    return CropRecommendationResult(
      location: '$district, $province',
      weather: weather,
      recommendations: recommendations,
    );
  }

  Future<Map<String, dynamic>> _loadProfiles() async {
    if (_cachedProfiles != null) return _cachedProfiles!;
    final raw = await _loadAsset();
    _cachedProfiles = Map<String, dynamic>.from(jsonDecode(raw) as Map);
    return _cachedProfiles!;
  }

  Future<CropWeather> _fetchWeatherWithFallback({
    required double latitude,
    required double longitude,
    required int month,
    required DateTime today,
  }) async {
    try {
      for (var daysBack = 1; daysBack <= 91; daysBack += 30) {
        final end = today.subtract(Duration(days: daysBack));
        final start = end.subtract(const Duration(days: 29));
        final uri = Uri.https(
          'power.larc.nasa.gov',
          '/api/temporal/daily/point',
          {
            'parameters': 'T2M,PRECTOTCORR,RH2M',
            'community': 'AG',
            'longitude': longitude.toStringAsFixed(4),
            'latitude': latitude.toStringAsFixed(4),
            'start': _yyyymmdd(start),
            'end': _yyyymmdd(end),
            'format': 'JSON',
          },
        );
        final response = await _client.get(uri).timeout(
              const Duration(seconds: 12),
            );
        if (response.statusCode != 200) continue;
        final decoded = jsonDecode(response.body);
        if (decoded is! Map) continue;
        final props = decoded['properties'];
        final params = props is Map ? props['parameter'] : null;
        if (params is! Map) continue;

        final temps = params['T2M'];
        final rains = params['PRECTOTCORR'];
        final hums = params['RH2M'];
        if (temps is! Map || rains is! Map) continue;

        final dates = temps.keys.map((e) => e.toString()).toList()..sort();
        for (final day in dates.reversed) {
          final t = _validMetric(temps[day]);
          final r = _validMetric(rains[day]);
          if (t != null && r != null) {
            final h = hums is Map ? _validMetric(hums[day]) : null;
            return CropWeather(temperature: t, rainfall: r, humidity: h);
          }
        }
      }
    } catch (_) {
      // Fall back to seasonal regional baseline when NASA POWER is unreachable.
    }

    return _seasonalBaselineWeather(latitude: latitude, month: month);
  }

  CropWeather _seasonalBaselineWeather({
    required double latitude,
    required int month,
  }) {
    // Typical monthly baseline adjusted slightly by latitude across Pakistan.
    const monthlyTemp = <int, double>{
      1: 12.5,
      2: 15.5,
      3: 21.0,
      4: 27.5,
      5: 33.0,
      6: 35.5,
      7: 33.0,
      8: 31.5,
      9: 29.5,
      10: 25.0,
      11: 19.0,
      12: 14.0,
    };
    const monthlyRain = <int, double>{
      1: 0.6,
      2: 0.9,
      3: 1.1,
      4: 0.7,
      5: 0.5,
      6: 1.4,
      7: 3.8,
      8: 3.5,
      9: 1.4,
      10: 0.3,
      11: 0.2,
      12: 0.4,
    };
    final latOffset = (30.0 - latitude) * 0.45;
    final temp = (monthlyTemp[month] ?? 24.0) + latOffset;
    final rain = monthlyRain[month] ?? 1.0;
    final hum = (month >= 7 && month <= 9) ? 62.0 : 48.0;
    return CropWeather(
      temperature: double.parse(temp.toStringAsFixed(1)),
      rainfall: rain,
      humidity: hum,
    );
  }

  double? _validMetric(Object? raw) {
    if (raw is! num || !raw.isFinite) return null;
    final v = raw.toDouble();
    return v <= -900 ? null : v;
  }

  String _yyyymmdd(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}'
      '${date.month.toString().padLeft(2, '0')}'
      '${date.day.toString().padLeft(2, '0')}';

  double _gaussianCompatibility(double value, double mean, double std) {
    final z = (value - mean) / std;
    return math.exp(-0.5 * z * z).clamp(0.05, 1.0);
  }

  double _haversineKm(double lat1, double lon1, double lat2, double lon2) {
    const earthRadiusKm = 6371.0;
    final dLat = _degToRad(lat2 - lat1);
    final dLon = _degToRad(lon2 - lon1);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_degToRad(lat1)) *
            math.cos(_degToRad(lat2)) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(math.max(0.0, 1.0 - a)));
    return earthRadiusKm * c;
  }

  double _degToRad(double deg) => deg * math.pi / 180.0;

  void close() => _client.close();
}
