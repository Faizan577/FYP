import 'dart:convert';
import 'dart:io';

import 'package:baghbani/models/nursery.dart';
import 'package:baghbani/models/plant.dart';
import 'package:baghbani/services/database_helper.dart';
import 'package:baghbani/services/database_service.dart';
import 'package:baghbani/services/nursery_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  late Directory directory;
  late String databasePath;
  late NurseryService service;

  NurseryService createService() => NurseryService(
        databaseService: DatabaseService(
          helper: DatabaseHelper(
            factory: databaseFactoryFfi,
            path: databasePath,
          ),
        ),
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    directory = await Directory.systemTemp.createTemp('baghbani-nursery-test');
    databasePath = p.join(directory.path, 'nursery.sqlite');
    service = createService();
  });

  tearDown(() async {
    await service.close();
    await directory.delete(recursive: true);
  });

  test('migrates nursery data and persists cart and orders across restart',
      () async {
    final preferences = await SharedPreferences.getInstance();
    final nursery = Nursery(
      id: 'nursery_legacy',
      ownerUserId: 'owner@example.com',
      nurseryName: 'Legacy Nursery',
      ownerName: 'Owner',
      phone: '03001234567',
      address: 'Garden Road',
      city: 'Lahore',
      latitude: 31.52,
      longitude: 74.35,
      description: 'Imported nursery',
      openingHours: '8 AM - 5 PM',
      image: '',
      createdAt: DateTime(2026),
    );
    final legacyPlant = Plant(
      id: 'plant_legacy',
      nurseryId: nursery.id,
      nurseryName: nursery.nurseryName,
      name: 'Legacy Plant',
      scientificName: 'Planta legacy',
      category: 'Indoor',
      price: 250,
      quantity: 5,
      height: '1 foot',
      description: 'Imported plant',
      images: const ['legacy_image'],
      createdAt: DateTime(2026),
    );
    await preferences.setStringList(
      'baghbani.nurseries',
      [jsonEncode(nursery.toJson())],
    );
    await preferences.setStringList(
      'baghbani.plants',
      [jsonEncode(legacyPlant.toJson())],
    );
    await preferences.setStringList(
      'baghbani.wishlist_owner@example.com',
      ['plant_2'],
    );

    expect(
      (await service.getUserNursery('owner@example.com'))?.nurseryName,
      nursery.nurseryName,
    );
    expect((await service.getPlantById('plant_legacy'))?.name, 'Legacy Plant');
    expect(
      await service.getWishlist('owner@example.com'),
      ['plant_2'],
    );
    expect(
        await service.toggleWishlist('owner@example.com', 'plant_2'), isFalse);
    expect(preferences.getStringList('baghbani.nurseries'), isNull);
    expect(preferences.getStringList('baghbani.plants'), isNull);
    expect(preferences.getStringList('baghbani.wishlist_owner@example.com'),
        isNull);

    final plant = (await service.getPlantById('plant_1'))!;
    await service.addToCart(
        userId: 'owner@example.com', plant: plant, quantity: 2);
    final otherPlant = (await service.getPlantById('plant_4'))!;
    await service.addToCart(userId: 'owner@example.com', plant: otherPlant);
    await service.removeFromCart(
      userId: 'owner@example.com',
      plantId: otherPlant.id,
    );
    expect(await service.getCartTotal('owner@example.com'), 2900);
    await service.updateCartQuantity(
      userId: 'owner@example.com',
      plantId: plant.id,
      quantity: 3,
    );
    expect(await service.getCartTotal('owner@example.com'), 4350);

    await service.close();
    service = createService();
    expect(await service.getWishlist('owner@example.com'), isEmpty);
    expect(
        (await service.getCartItems('owner@example.com')).single.quantity, 3);

    await service.addToCart(
      userId: 'owner@example.com',
      plant: Plant(
        id: 'plant_other_nursery',
        nurseryId: 'nursery_other',
        nurseryName: 'Other Nursery',
        name: 'Other Plant',
        scientificName: 'Planta altera',
        category: 'Outdoor',
        price: 500,
        quantity: 4,
        height: '1 foot',
        description: '',
        images: [],
        createdAt: DateTime(2026),
      ),
      quantity: 1,
    );
    final orders = await service.checkoutCart(
      userId: 'owner@example.com',
      buyerName: 'Owner',
      buyerPhone: '03001234567',
      pickupAddress: 'Garden Road, Lahore',
    );
    expect(orders, hasLength(2));
    expect(orders.map((order) => order.nurseryId).toSet(), hasLength(2));
    expect(orders.map((order) => order.nurseryId), contains('nursery_other'));
    expect(orders.map((order) => order.id).toSet(), hasLength(2));
    expect(
      orders
          .singleWhere((order) => order.nurseryId != 'nursery_other')
          .totalPrice,
      4350,
    );
    expect(await service.getCartItems('owner@example.com'), isEmpty);

    await service.close();
    service = createService();
    final history = await service.getOrdersForUser('owner@example.com');
    expect(
      history.map((order) => order.id).toSet(),
      containsAll(orders.map((order) => order.id)),
    );
    expect(
      history
          .singleWhere(
            (order) =>
                order.id ==
                orders
                    .firstWhere(
                      (order) => order.nurseryId != 'nursery_other',
                    )
                    .id,
          )
          .totalPrice,
      4350,
    );
  });

  test('rejects empty cart checkout and persists nursery updates', () async {
    await expectLater(
      service.checkoutCart(
        userId: 'empty@example.com',
        buyerName: 'Buyer',
        buyerPhone: '03000000000',
        pickupAddress: 'Lahore',
      ),
      throwsStateError,
    );

    final nursery = Nursery(
      id: 'nursery_persisted',
      ownerUserId: 'farmer@example.com',
      nurseryName: 'Persistent Nursery',
      ownerName: 'Farmer',
      phone: '03001234567',
      address: 'Garden Road',
      city: 'Lahore',
      latitude: 31.52,
      longitude: 74.35,
      description: '',
      openingHours: '8 AM - 5 PM',
      image: '',
      createdAt: DateTime(2026),
    );
    await service.registerNursery(nursery);
    await service.close();
    service = createService();

    expect(
      (await service.getUserNursery('farmer@example.com'))?.id,
      nursery.id,
    );
  });
}
