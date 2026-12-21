class CurrentWeather {
  const CurrentWeather({
    required this.locationName,
    required this.temperatureC,
    required this.humidityPercent,
    required this.condition,
    required this.observedAt,
    required this.season,
    required this.daylightHours,
    required this.cloudCoverPercent,
  });

  final String locationName;
  final double temperatureC;
  final int humidityPercent;
  final String condition;
  final DateTime observedAt;
  final String season;
  final double daylightHours;
  final int cloudCoverPercent;
}
