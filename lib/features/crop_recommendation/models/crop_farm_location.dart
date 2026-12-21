class CropFarmLocation {
  const CropFarmLocation({
    required this.latitude,
    required this.longitude,
    required this.address,
    this.areaAcres,
    this.pointCount = 0,
  });

  final double latitude;
  final double longitude;
  final String address;
  final double? areaAcres;
  final int pointCount;
}
