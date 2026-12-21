import 'dart:async';

import '../../../core/config/app_config.dart';
import '../models/crop_recommendation_result.dart';
import '../services/crop_recommendation_api_service.dart';
import '../services/local_crop_recommendation_service.dart';

class CropRecommendationRepository {
  CropRecommendationRepository(
    this._apiService, {
    LocalCropRecommendationService? localService,
    bool enableLocalFallback = true,
  })  : _localService = localService ?? LocalCropRecommendationService(),
        _enableLocalFallback = enableLocalFallback;

  final CropRecommendationApiService _apiService;
  final LocalCropRecommendationService _localService;
  final bool _enableLocalFallback;

  Future<CropRecommendationResult> recommend({
    required double latitude,
    required double longitude,
  }) async {
    try {
      // Avoid hanging 90s on a physical device when the URL is still the
      // emulator-only default (10.0.2.2) and no local server is reachable.
      final isEmulatorDefault =
          AppConfig.cropRecommendationApiBaseUrl == 'http://10.0.2.2:8000';
      if (isEmulatorDefault && _enableLocalFallback) {
        return await _apiService
            .recommend(latitude: latitude, longitude: longitude)
            .timeout(const Duration(seconds: 4));
      }
      return await _apiService.recommend(
        latitude: latitude,
        longitude: longitude,
      );
    } on TimeoutException {
      if (!_enableLocalFallback) rethrow;
      return _localService.recommend(latitude: latitude, longitude: longitude);
    } on CropRecommendationApiException catch (error) {
      final isConnectivityError = error.message.contains('Could not connect') ||
          error.message.contains('timed out');
      if (_enableLocalFallback && isConnectivityError) {
        return _localService.recommend(
          latitude: latitude,
          longitude: longitude,
        );
      }
      rethrow;
    }
  }

  void close() {
    _apiService.close();
    _localService.close();
  }
}
