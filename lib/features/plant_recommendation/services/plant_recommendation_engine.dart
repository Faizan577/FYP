import '../data/plant_local_names.dart';
import '../models/current_weather.dart';
import '../models/plant.dart';
import '../models/plant_preferences.dart';
import '../models/plant_recommendation.dart';
import 'plant_recommendation_service.dart';

/// Ranks dataset plants using their sunlight and watering attributes.
class PlantRecommendationEngine {
  static const _maxRecommendations = 5;

  List<PlantRecommendation> recommend({
    required List<Plant> plants,
    required CurrentWeather weather,
  }) {
    final ranked = plants
        .map((plant) => (plant: plant, score: _score(plant, weather)))
        .where((entry) => entry.score != null)
        .toList()
      ..sort((a, b) {
        final scoreComparison = b.score!.compareTo(a.score!);
        return scoreComparison != 0
            ? scoreComparison
            : a.plant.name.compareTo(b.plant.name);
      });

    return ranked.take(_maxRecommendations).map((entry) {
      final plant = entry.plant;
      final localName = PlantLocalNames.resolve(plant.name);
      return PlantRecommendation(
        plant: plant,
        easyName: localName.easyName,
        urduName: localName.urduName,
        careTips: PlantRecommendationService.buildCareTips(plant),
      );
    }).toList(growable: false);
  }

  int? _score(Plant plant, CurrentWeather weather) {
    final sunlight = PlantRecommendationService.normalizeSunlight(
      plant.sunlight,
    );
    if (sunlight == null) return null;

    var score = 0;
    final daylight = weather.daylightHours;
    if (daylight >= 11) {
      score += switch (sunlight) {
        SunlightPreference.fullSun => 3,
        SunlightPreference.partialSun => 2,
        SunlightPreference.lowLight => 0,
      };
    } else if (daylight >= 9) {
      score += switch (sunlight) {
        SunlightPreference.fullSun => 2,
        SunlightPreference.partialSun => 3,
        SunlightPreference.lowLight => 1,
      };
    } else {
      score += switch (sunlight) {
        SunlightPreference.fullSun => 1,
        SunlightPreference.partialSun => 2,
        SunlightPreference.lowLight => 3,
      };
    }

    score += switch (weather.season.toLowerCase()) {
      'summer' => sunlight == SunlightPreference.fullSun ? 1 : 0,
      'spring' || 'autumn' => sunlight == SunlightPreference.partialSun ? 1 : 0,
      'winter' => sunlight == SunlightPreference.lowLight ||
              sunlight == SunlightPreference.partialSun
          ? 1
          : 0,
      _ => 0,
    };

    final condition = weather.condition.toLowerCase();
    final lowLightWeather = weather.cloudCoverPercent >= 70 ||
        condition.contains('rain') ||
        condition.contains('snow') ||
        condition.contains('overcast');
    if (lowLightWeather) {
      score += switch (sunlight) {
        SunlightPreference.fullSun => 0,
        SunlightPreference.partialSun => 1,
        SunlightPreference.lowLight => 2,
      };
    } else if (condition.contains('clear') || condition.contains('sun')) {
      score += switch (sunlight) {
        SunlightPreference.fullSun => 2,
        SunlightPreference.partialSun => 1,
        SunlightPreference.lowLight => 0,
      };
    }

    final care = plant.careLevel.trim().toLowerCase();
    if (weather.temperatureC >= 32) {
      score += switch (care) {
        'low' => 3,
        'regular' => 1,
        'high' => -2,
        _ => 0,
      };
    } else if (weather.temperatureC >= 25) {
      score += switch (care) {
        'low' => 2,
        'regular' => 1,
        _ => 0,
      };
    } else if (weather.temperatureC < 10 ||
        weather.season.toLowerCase() == 'winter') {
      score += switch (care) {
        'high' => 2,
        'regular' => 1,
        _ => 0,
      };
    }

    if (weather.humidityPercent >= 75) {
      score +=
          switch (PlantRecommendationService.classifyWatering(plant.watering)) {
        WateringPreference.lowCare => 1,
        WateringPreference.regularCare => 0,
        WateringPreference.highCare => -1,
      };
    }
    return score;
  }
}
