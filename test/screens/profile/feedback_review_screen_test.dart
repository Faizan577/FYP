import 'package:baghbani/screens/profile/feedback_review_screen.dart';
import 'package:baghbani/services/admin_sync_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAdminSyncService extends AdminSyncService {
  int? rating;
  String? title;
  String? message;
  String? imageData;

  @override
  Future<void> submitFeedback({
    required int rating,
    required String title,
    required String message,
    String? imageData,
  }) async {
    this.rating = rating;
    this.title = title;
    this.message = message;
    this.imageData = imageData;
  }
}

void main() {
  testWidgets('submits the selected rating and feedback text', (tester) async {
    final service = _FakeAdminSyncService();
    await tester.pumpWidget(
      MaterialApp(home: FeedbackReviewScreen(adminSync: service)),
    );

    await tester.enterText(find.byType(TextFormField).at(0), 'Plant Health');
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'The feature works well.',
    );
    await tester.tap(find.byType(IconButton).at(2));
    await tester.tap(find.text('Submit feedback'));
    await tester.pumpAndSettle();

    expect(service.rating, 3);
    expect(service.title, 'Plant Health');
    expect(service.message, 'The feature works well.');
    expect(service.imageData, isNull);
    expect(find.text('Thank you for your feedback.'), findsOneWidget);
  });
}
