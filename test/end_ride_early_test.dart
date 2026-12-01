import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kidspool/ride_tracking/presentation/widgets/ride_safety_widgets.dart';

/// Stopping a ride: "Cancel ride" before pick-up, "End ride" while riding.
void main() {
  testWidgets('link says Cancel ride before pick-up, End ride after', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              CancelRideLink(onPressed: () {}),
              CancelRideLink(onPressed: () {}, endsEarly: true),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Cancel ride'), findsOneWidget);
    expect(find.text('End ride'), findsOneWidget);
  });

  for (final isDriver in [true, false]) {
    testWidgets('End ride dialog (${isDriver ? 'driver' : 'member'})', (
      tester,
    ) async {
      String? reason;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  reason = await RideSafetyDialogs.confirmCancel(
                    context,
                    isDriver: isDriver,
                    otherName: 'Emma',
                    endsEarly: true,
                  ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('End this ride now?'), findsOneWidget);
      expect(find.text('Keep riding'), findsOneWidget);
      await tester.tap(find.text('Emergency'));
      await tester.pump();
      await tester.tap(find.text('End ride'));
      await tester.pumpAndSettle();
      expect(reason, 'Emergency');
    });
  }
}
