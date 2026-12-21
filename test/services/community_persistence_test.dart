import 'dart:convert';

import 'package:baghbani/models/farmer.dart';
import 'package:baghbani/models/hiring_request.dart';
import 'package:baghbani/services/demo_notification_service.dart';
import 'package:baghbani/services/farmer_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/sqlite_test_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FarmerService farmerService;
  var testRun = 0;

  setUp(() async {
    await initializeSqliteForTests('community-persistence-${testRun++}');
    SharedPreferences.setMockInitialValues({});
    farmerService = FarmerService();
  });

  tearDown(() => farmerService.close());

  test('migrates farmer records and persists requests and notifications',
      () async {
    final preferences = await SharedPreferences.getInstance();
    const legacyFarmer = Farmer(
      id: 'legacy_farmer',
      userId: 'owner@example.com',
      name: 'Legacy Farmer',
      location: 'Lahore',
      experienceYears: 6,
      skills: ['Irrigation', 'Wheat'],
      services: ['Field preparation'],
      availability: true,
      rating: 4.7,
      description: 'Imported profile',
      reviewsCount: 12,
      dailyRate: 'Rs. 2,000 / day',
      phone: '03001234567',
      whatsapp: '03007654321',
      address: 'Garden Town, Lahore',
    );
    final legacyRequest = HiringRequest(
      id: 'legacy_request',
      senderUserId: 'farmer@example.com',
      farmerId: legacyFarmer.id,
      farmerName: legacyFarmer.name,
      landLocation: 'Lahore',
      workType: 'Irrigation',
      duration: 'One week',
      message: 'Please contact me.',
      createdAt: DateTime(2026, 1, 1),
    );
    final legacyNotification = DemoNotification(
      userId: 'owner@example.com',
      title: 'Legacy notice',
      body: 'Imported notification',
      createdAt: DateTime(2026, 1, 2),
    );
    await preferences.setStringList(
      'baghbani.custom_farmers',
      [jsonEncode(legacyFarmer.toJson())],
    );
    await preferences.setStringList(
      'baghbani.hiring_requests',
      [jsonEncode(legacyRequest.toJson())],
    );
    await preferences.setStringList(
      'baghbani.demo_notifications',
      [jsonEncode(legacyNotification.toJson())],
    );

    expect(
      (await farmerService.getFarmers())
          .singleWhere((farmer) => farmer.id == legacyFarmer.id)
          .skills,
      legacyFarmer.skills,
    );
    final migratedFarmer = (await farmerService.getFarmers())
        .singleWhere((farmer) => farmer.id == legacyFarmer.id);
    expect(migratedFarmer.whatsapp, legacyFarmer.whatsapp);
    expect(migratedFarmer.address, legacyFarmer.address);
    expect(
        (await farmerService.getHiringRequests()).single.id, legacyRequest.id);
    final notifications = DemoNotificationService();
    expect(
      (await notifications.getForUser('owner@example.com')).single.body,
      legacyNotification.body,
    );
    expect(preferences.getStringList('baghbani.custom_farmers'), isNull);
    expect(preferences.getStringList('baghbani.hiring_requests'), isNull);
    expect(preferences.getStringList('baghbani.demo_notifications'), isNull);

    final request = HiringRequest(
      id: 'new_request',
      senderUserId: 'farmer@example.com',
      farmerId: legacyFarmer.id,
      farmerName: legacyFarmer.name,
      landLocation: 'Multan',
      workType: 'Harvesting',
      duration: 'Two weeks',
      message: 'Available next week.',
      createdAt: DateTime(2026, 2, 1),
    );
    await farmerService.submitHiringRequest(request);
    await notifications.add(
      userId: 'owner@example.com',
      title: 'New request',
      body: 'A new hiring request arrived.',
      createdAt: DateTime(2026, 2, 2),
    );

    await farmerService.close();
    farmerService = FarmerService();
    expect(
      (await farmerService.getHiringRequests()).map((item) => item.id),
      containsAll([legacyRequest.id, request.id]),
    );
    expect(
      (await DemoNotificationService().getForUser('owner@example.com'))
          .map((item) => item.body),
      containsAll([
        legacyNotification.body,
        'A new hiring request arrived.',
      ]),
    );
  });
}
