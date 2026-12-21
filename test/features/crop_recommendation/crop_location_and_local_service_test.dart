import 'dart:convert';

import 'package:baghbani/features/crop_recommendation/models/crop_farm_location.dart';
import 'package:baghbani/features/crop_recommendation/repository/crop_recommendation_repository.dart';
import 'package:baghbani/features/crop_recommendation/screens/crop_location_screen.dart';
import 'package:baghbani/features/crop_recommendation/services/crop_location_service.dart';
import 'package:baghbani/features/crop_recommendation/services/crop_recommendation_api_service.dart';
import 'package:baghbani/features/crop_recommendation/services/local_crop_recommendation_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('LocalCropRecommendationService produces top 3 crops with NASA weather', () async {
    final service = LocalCropRecommendationService(
      client: MockClient((request) async {
        expect(request.url.host, 'power.larc.nasa.gov');
        return http.Response(
          jsonEncode({
            'properties': {
              'parameter': {
                'T2M': {'20261125': 21.5},
                'PRECTOTCORR': {'20261125': 0.5},
                'RH2M': {'20261125': 52.0},
              },
            },
          }),
          200,
        );
      }),
    );

    final result = await service.recommend(
      latitude: 31.5204,
      longitude: 74.3587,
      now: DateTime(2026, 11, 28),
    );

    expect(result.location, isNotEmpty);
    expect(result.weather.temperature, 21.5);
    expect(result.weather.rainfall, 0.5);
    expect(result.weather.humidity, 52.0);
    expect(result.recommendations, hasLength(3));
    expect(
      result.recommendations.first.confidencePercentage,
      greaterThanOrEqualTo(result.recommendations[1].confidencePercentage),
    );
    service.close();
  });

  test('CropRecommendationRepository falls back locally when backend is unreachable', () async {
    final apiService = CropRecommendationApiService(
      baseUri: Uri.parse('http://10.0.2.2:8000'),
      client: MockClient((_) async => throw http.ClientException('Connection refused')),
    );
    final localService = LocalCropRecommendationService(
      client: MockClient((_) async => http.Response('{}', 500)),
    );
    final repository = CropRecommendationRepository(
      apiService,
      localService: localService,
    );

    final result = await repository.recommend(
      latitude: 31.5204,
      longitude: 74.3587,
    );

    expect(result.recommendations, hasLength(3));
    expect(result.location, contains(','));
    repository.close();
  });

  testWidgets('CropLocationScreen allows drawing 4 boundary points, shows area, and toggles manual mode', (tester) async {
    const samplePoints = <LatLng>[
      LatLng(31.5200, 74.3580),
      LatLng(31.5210, 74.3580),
      LatLng(31.5210, 74.3590),
      LatLng(31.5200, 74.3590),
    ];
    var tapIndex = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: CropLocationScreen(
          locationService: _FakeCropLocationService(),
          mapBuilder: (context, config) => GestureDetector(
            key: const Key('fake-crop-map'),
            onTap: () {
              final point = samplePoints[tapIndex % samplePoints.length];
              tapIndex++;
              config.onTap?.call(point);
            },
            child: Container(color: Colors.green),
          ),
        ),
      ),
    );

    expect(find.text('Select Farm Land'), findsOneWidget);
    expect(find.textContaining('Tap 3 more corners'), findsOneWidget);

    for (var i = 0; i < 4; i++) {
      await tester.tap(find.byKey(const Key('fake-crop-map')));
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expect(find.textContaining('4 points'), findsOneWidget);
    expect(find.textContaining('Lahore, Punjab'), findsOneWidget);
    expect(find.text('Analyze & Recommend Crops'), findsOneWidget);

    // Switch to manual entry tab.
    await tester.tap(find.text('Enter Manually'));
    await tester.pumpAndSettle();

    expect(find.text('Enter your farm location'), findsOneWidget);
    expect(find.text('Lahore'), findsOneWidget);
  });
}

class _FakeCropLocationService extends CropLocationService {
  @override
  Future<CropFarmLocation> fromCoordinates({
    required double latitude,
    required double longitude,
  }) async =>
      CropFarmLocation(
        latitude: latitude,
        longitude: longitude,
        address: 'Lahore, Punjab',
      );
}
