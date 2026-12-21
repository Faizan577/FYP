import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/localization/app_localizations.dart';
import '../../../core/theme/app_theme.dart';
import '../../../widgets/primary_button.dart';
import '../models/current_weather.dart';
import '../models/plant_recommendation.dart';
import '../models/weather_location.dart';
import '../repositories/plant_repository.dart';
import '../services/location_service.dart';
import '../services/plant_recommendation_engine.dart';
import '../services/plant_recommendation_service.dart';
import '../services/weather_service.dart';
import '../widgets/plant_health_action_button.dart';
import '../widgets/plant_widgets.dart';
import 'plant_detail_screen.dart';

class WeatherPlantRecommendationScreen extends StatefulWidget {
  WeatherPlantRecommendationScreen({
    super.key,
    LocationService? locationService,
    WeatherService? weatherService,
    PlantRepository? plantRepository,
    PlantRecommendationEngine? recommendationEngine,
  })  : locationService = locationService ?? LocationService(),
        weatherService = weatherService ?? WeatherService(),
        plantRepository = plantRepository ?? PlantRepository(),
        recommendationEngine =
            recommendationEngine ?? PlantRecommendationEngine();

  final LocationService locationService;
  final WeatherService weatherService;
  final PlantRepository plantRepository;
  final PlantRecommendationEngine recommendationEngine;

  @override
  State<WeatherPlantRecommendationScreen> createState() =>
      _WeatherPlantRecommendationScreenState();
}

class _WeatherPlantRecommendationScreenState
    extends State<WeatherPlantRecommendationScreen> {
  final _cityController = TextEditingController();
  List<WeatherLocation> _cityResults = const [];
  List<PlantRecommendation> _recommendations = const [];
  CurrentWeather? _weather;
  String? _error;
  bool _loading = false;
  bool _searchingCities = false;

  @override
  void initState() {
    super.initState();
    unawaited(_useCurrentLocation());
  }

  @override
  void dispose() {
    _cityController.dispose();
    widget.locationService.close();
    widget.weatherService.close();
    super.dispose();
  }

  Future<void> _useCurrentLocation() async {
    setState(() {
      _loading = true;
      _error = null;
      _cityResults = const [];
    });
    try {
      final location = await widget.locationService.currentLocation();
      if (!mounted) return;
      await _loadRecommendations(location);
    } on LocationAccessException catch (error) {
      if (mounted) {
        setState(() {
          _error = switch (error.issue) {
            LocationAccessIssue.servicesDisabled =>
              'Location services are off. Turn on GPS or search for a city.',
            LocationAccessIssue.permissionDenied =>
              'Location permission was denied. Search for a city instead.',
            LocationAccessIssue.permissionDeniedForever =>
              'Location permission is disabled for this app. Enable it in settings or search for a city.',
          };
          _loading = false;
        });
      }
    } on TimeoutException {
      _setError('Could not get your location in time. Search for a city.');
    } catch (_) {
      _setError(
        'Could not detect your location. Check GPS or search for a city.',
      );
    }
  }

  Future<void> _searchCities() async {
    if (_loading || _searchingCities) return;
    final query = _cityController.text.trim();
    if (query.isEmpty) {
      setState(() => _error = 'Enter a city or town to search.');
      return;
    }
    setState(() {
      _searchingCities = true;
      _error = null;
      _cityResults = const [];
    });
    try {
      final results = await widget.locationService.searchCities(query);
      if (!mounted) return;
      setState(() {
        _cityResults = results;
        if (results.isEmpty) {
          _error = 'No matching places found. Try a nearby city.';
        }
      });
    } on TimeoutException {
      _setError('City search timed out. Check your internet connection.');
    } catch (_) {
      _setError('Could not search cities. Check your internet connection.');
    } finally {
      if (mounted) setState(() => _searchingCities = false);
    }
  }

  Future<void> _loadRecommendations(WeatherLocation location) async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
        _cityResults = const [];
        _weather = null;
        _recommendations = const [];
      });
    }
    try {
      final weather = await widget.weatherService.fetchCurrentWeather(location);
      final plants = await widget.plantRepository.getPlants();
      final recommendations = widget.recommendationEngine.recommend(
        plants: plants,
        weather: weather,
      );
      if (!mounted) return;
      setState(() {
        _weather = weather;
        _recommendations = recommendations;
        _loading = false;
      });
    } on WeatherApiException catch (error) {
      _setError(error.message);
    } on TimeoutException {
      _setError('Weather request timed out. Check your internet connection.');
    } catch (_) {
      _setError(
        'Could not load weather and plant recommendations. Check your connection and try again.',
      );
    }
  }

  void _setError(String message) {
    if (!mounted) return;
    setState(() {
      _error = message;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) => PlantScreenScaffold(
        title: context.tr('Weather Plant Recommendations'),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
          children: [
            Text(
              context.tr('Recommend plants for your current weather'),
              style: const TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.w700,
                color: AppColors.dark,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              context.tr(
                'Use your location or choose a city. We match current conditions with sunlight and care needs in our plant guide.',
              ),
              style: const TextStyle(
                fontSize: 13.5,
                color: AppColors.muted,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 16),
            PrimaryButton(
              label: context.tr('Use Current Location'),
              icon: Icons.my_location_rounded,
              onPressed: _loading ? null : _useCurrentLocation,
            ),
            const SizedBox(height: 14),
            PlantInfoCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.tr('Choose a city instead'),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppColors.dark,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _cityController,
                          textInputAction: TextInputAction.search,
                          onSubmitted: (_) => _searchCities(),
                          decoration: InputDecoration(
                            hintText: context.tr('Search a city or town'),
                            prefixIcon: const Icon(Icons.location_city),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        tooltip: context.tr('Search'),
                        onPressed:
                            _searchingCities || _loading ? null : _searchCities,
                        icon: _searchingCities
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.search_rounded),
                        style: IconButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: AppColors.white,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (_cityResults.isNotEmpty) ...[
              const SizedBox(height: 10),
              for (final location in _cityResults)
                Card(
                  color: AppColors.white,
                  child: ListTile(
                    leading: const Icon(
                      Icons.place_outlined,
                      color: AppColors.primary,
                    ),
                    title: Text(location.name),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap:
                        _loading ? null : () => _loadRecommendations(location),
                  ),
                ),
            ],
            if (_loading) ...[
              const SizedBox(height: 22),
              const Center(
                child: CircularProgressIndicator(color: AppColors.primary),
              ),
              const SizedBox(height: 8),
              Text(
                context.tr('Getting current weather and plant matches...'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.muted),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 14),
              _ErrorCard(message: context.tr(_error!)),
              if (_error!.contains('settings'))
                TextButton.icon(
                  onPressed: () async {
                    await widget.locationService.openAppSettings();
                  },
                  icon: const Icon(Icons.settings_outlined),
                  label: Text(context.tr('Open app settings')),
                ),
              if (_error!.contains('GPS') ||
                  _error!.contains('services are off'))
                TextButton.icon(
                  onPressed: () async {
                    await widget.locationService.openLocationSettings();
                  },
                  icon: const Icon(Icons.location_searching_rounded),
                  label: Text(context.tr('Open location settings')),
                ),
            ],
            if (_weather case final weather?) ...[
              const SizedBox(height: 18),
              _WeatherSummary(weather: weather),
              const SizedBox(height: 18),
              Text(
                context.tr('Recommended Plants'),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: AppColors.dark,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                context.tr(
                  'Ranked using current weather, daylight, sunlight needs, and plant care requirements.',
                ),
                style: const TextStyle(
                  fontSize: 13,
                  color: AppColors.muted,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                context.tr(
                  'Plant matches use the guide’s sunlight and care data; temperature hardiness is not listed for every plant.',
                ),
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppColors.muted,
                ),
              ),
              const SizedBox(height: 12),
              for (final recommendation in _recommendations)
                _RecommendedPlantCard(recommendation: recommendation),
            ],
          ],
        ),
      );
}

class _WeatherSummary extends StatelessWidget {
  const _WeatherSummary({required this.weather});

  final CurrentWeather weather;

  @override
  Widget build(BuildContext context) => PlantInfoCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.location_on_outlined,
                    color: AppColors.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    weather.locationName,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: AppColors.dark,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _WeatherFact(
                  icon: Icons.thermostat_rounded,
                  label: '${weather.temperatureC.round()}°C',
                ),
                _WeatherFact(
                  icon: Icons.water_drop_outlined,
                  label: '${weather.humidityPercent}% humidity',
                ),
                _WeatherFact(
                  icon: Icons.cloud_outlined,
                  label: weather.condition,
                ),
                _WeatherFact(
                  icon: Icons.wb_twilight_rounded,
                  label:
                      '${weather.season} • ${weather.daylightHours.toStringAsFixed(1)} h daylight',
                ),
              ],
            ),
          ],
        ),
      );
}

class _WeatherFact extends StatelessWidget {
  const _WeatherFact({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.soft,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: AppColors.primary),
            const SizedBox(width: 6),
            Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.dark,
              ),
            ),
          ],
        ),
      );
}

class _RecommendedPlantCard extends StatelessWidget {
  const _RecommendedPlantCard({required this.recommendation});

  final PlantRecommendation recommendation;

  @override
  Widget build(BuildContext context) {
    final plant = recommendation.plant;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: AppColors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: AppColors.borderLight),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                PlantVisualAvatar(plant: plant, size: 58),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        plant.name,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: AppColors.dark,
                        ),
                      ),
                      Text(
                        '${recommendation.easyName} • ${recommendation.urduName}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.secondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              '${context.tr('Sunlight')}: ${PlantRecommendationService.formatSunlightLabel(plant.sunlight)}'
              '  •  ${context.tr('Care')}: ${plant.careLevel}',
              style: const TextStyle(
                fontSize: 12.5,
                color: AppColors.muted,
              ),
            ),
            const SizedBox(height: 10),
            PrimaryButton(
              label: context.tr('View Details'),
              outlined: true,
              height: 42,
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) =>
                      PlantDetailScreen(recommendation: recommendation),
                ),
              ),
            ),
            if (plant.healthSupported) ...[
              const SizedBox(height: 8),
              PlantHealthActionButton(recommendation: recommendation),
            ],
          ],
        ),
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.gardenTint,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(
              Icons.info_outline_rounded,
              color: AppColors.gardenAccent,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(
                  color: AppColors.dark,
                  height: 1.4,
                ),
              ),
            ),
          ],
        ),
      );
}
