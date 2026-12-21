abstract final class AppConfig {
  static const openWeatherApiKey = String.fromEnvironment(
    'OPENWEATHER_API_KEY',
  );

  static const backendBaseUrl = String.fromEnvironment(
    'BACKEND_BASE_URL',
    defaultValue: 'http://localhost:8000',
  );

  static const cropRecommendationApiBaseUrl = String.fromEnvironment(
    'CROP_RECOMMENDATION_API_BASE_URL',
    defaultValue: backendBaseUrl,
  );

  static const satelliteAnalysisApiBaseUrl = String.fromEnvironment(
    'SATELLITE_ANALYSIS_API_BASE_URL',
    defaultValue: backendBaseUrl,
  );
}
