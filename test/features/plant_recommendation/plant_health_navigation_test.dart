import 'package:baghbani/features/plant_recommendation/screens/supported_plants_screen.dart';
import 'package:baghbani/features/plant_recommendation/screens/plant_health_intro_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('supported plant cards open the shared upload screen',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: PlantHealthIntroScreen()),
    );

    await tester.tap(find.text('View Supported Plants'));
    await tester.pumpAndSettle();

    expect(find.text('Choose a plant to check'), findsOneWidget);
    for (final name in [
      'Tomato',
      'Apple Tree',
      'Corn',
      'Grape Vine',
      'Strawberry',
      'Bell Pepper',
      'Squash',
      'Raspberry',
    ]) {
      await tester.scrollUntilVisible(
        find.text(name),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(name), findsOneWidget);
    }

    await tester.tap(find.text('Bell Pepper'));
    await tester.pumpAndSettle();

    expect(find.text('Upload Plant Image'), findsOneWidget);
    expect(find.text('Bell Pepper'), findsOneWidget);
    expect(find.text('Camera'), findsOneWidget);
    expect(find.text('Gallery'), findsOneWidget);
  });
}
