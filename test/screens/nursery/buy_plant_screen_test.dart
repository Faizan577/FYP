import 'package:baghbani/models/plant.dart';
import 'package:baghbani/models/nursery.dart';
import 'package:baghbani/providers/auth_scope.dart';
import 'package:baghbani/screens/nursery/browse_plants_screen.dart';
import 'package:baghbani/screens/nursery/buy_plant_screen.dart';
import 'package:baghbani/screens/nursery/order_confirmation_screen.dart';
import 'package:baghbani/services/auth_service.dart';
import 'package:baghbani/services/nursery_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/sqlite_test_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeSqliteForTests('buy-plant-screen'));

  testWidgets('Add more items saves the selected plant and opens browse',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await prepareDatabaseForWidgetTest(tester);
    final service = NurseryService();
    for (final item in await service.getCartItems('user_anonymous')) {
      await service.removeFromCart(
        userId: 'user_anonymous',
        plantId: item.plantId,
      );
    }
    final controller = AuthController(AuthService());
    final plant = Plant(
      id: 'plant_1',
      nurseryId: 'nursery_1',
      nurseryName: 'Test Nursery',
      name: 'Test Plant',
      scientificName: 'Planta test',
      category: 'Indoor',
      price: 100,
      quantity: 5,
      height: '1 foot',
      description: '',
      images: [],
      createdAt: DateTime(2026),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AuthScope(
          controller: controller,
          child: BuyPlantScreen(plant: plant),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Add more items'),
      500,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Add more items'));
    await tester.pumpAndSettle();

    expect(find.byType(BrowsePlantsScreen), findsOneWidget);
    expect(find.text('Browse Plants'), findsOneWidget);
    final cartItems = await service.getCartItems('user_anonymous');
    expect(cartItems, hasLength(1));
    expect(cartItems.single.plantName, 'Test Plant');
    expect(cartItems.single.quantity, 1);
  });

  testWidgets('checkout includes all plants and shows separate nursery bills',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await prepareDatabaseForWidgetTest(tester);
    final service = NurseryService();
    for (final item in await service.getCartItems('user_anonymous')) {
      await service.removeFromCart(
        userId: 'user_anonymous',
        plantId: item.plantId,
      );
    }

    final rose = Plant(
      id: 'rose_plant',
      nurseryId: 'rose_nursery',
      nurseryName: 'Rose Nursery',
      name: 'Rose',
      scientificName: 'Rosa',
      category: 'Flowering',
      price: 50,
      quantity: 10,
      height: '1 foot',
      description: '',
      images: const [],
      createdAt: DateTime(2026),
    );
    final jasmine = Plant(
      id: 'jasmine_plant',
      nurseryId: 'jasmine_nursery',
      nurseryName: 'Jasmine Nursery',
      name: 'Jasmine',
      scientificName: 'Jasminum',
      category: 'Flowering',
      price: 50,
      quantity: 10,
      height: '1 foot',
      description: '',
      images: const [],
      createdAt: DateTime(2026),
    );
    await service.registerNursery(
      Nursery(
        id: 'rose_nursery',
        ownerUserId: 'rose_owner@example.com',
        nurseryName: 'Rose Nursery',
        ownerName: 'Rose Owner',
        phone: '03001234567',
        address: 'Rose Street',
        city: 'Lahore',
        latitude: 31.52,
        longitude: 74.35,
        description: '',
        openingHours: '8 AM - 5 PM',
        image: '',
        createdAt: DateTime(2026),
      ),
    );
    await service.registerNursery(
      Nursery(
        id: 'jasmine_nursery',
        ownerUserId: 'jasmine_owner@example.com',
        nurseryName: 'Jasmine Nursery',
        ownerName: 'Jasmine Owner',
        phone: '03001234567',
        address: 'Jasmine Street',
        city: 'Lahore',
        latitude: 31.52,
        longitude: 74.35,
        description: '',
        openingHours: '8 AM - 5 PM',
        image: '',
        createdAt: DateTime(2026),
      ),
    );
    await service.addToCart(
      userId: 'user_anonymous',
      plant: rose,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AuthScope(
          controller: AuthController(AuthService()),
          child: BuyPlantScreen(plant: jasmine),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Rose'), findsOneWidget);
    expect(find.text('Jasmine'), findsNWidgets(2));

    await tester.scrollUntilVisible(
      find.text('Place Pickup Order'),
      500,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Rs. 100'), findsOneWidget);
    await tester.tap(find.text('Place Pickup Order'));
    await tester.pumpAndSettle();

    final confirmation = tester.widget<OrderConfirmationScreen>(
      find.byType(OrderConfirmationScreen),
    );
    expect(confirmation.orders, hasLength(2));
    expect(
      confirmation.orders.map((order) => order.nurseryId).toSet(),
      {'rose_nursery', 'jasmine_nursery'},
    );
    expect(
        confirmation.orders.map((order) => order.totalPrice), everyElement(50));
    expect(
      confirmation.orders.map((order) => order.id).toSet(),
      hasLength(2),
    );
    expect(
      confirmation.orders.map((order) => order.pickupAddress).toSet(),
      {'Rose Street, Lahore', 'Jasmine Street, Lahore'},
    );
    expect(confirmation.totalPrice, 100);
    expect(find.text('Separate receipts for each nursery'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Rs. 100'),
      500,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Rs. 100'), findsOneWidget);
  });
}
