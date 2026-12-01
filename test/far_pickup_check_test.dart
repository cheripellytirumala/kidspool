import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:kidspool/common/core/di/injection_container.dart';
import 'package:kidspool/common/core/error/failures.dart';
import 'package:kidspool/common/core/services/location_service.dart';
import 'package:kidspool/messages/domain/repositories/messages_repository.dart';
import 'package:kidspool/messages/presentation/widgets/far_pickup_check.dart';

class _Here extends LocationService {
  @override
  Future<({double latitude, double longitude})?> currentPoint() async =>
      (latitude: 17.45, longitude: 78.36);
}

class _Repo implements MessagesRepository {
  _Repo(this.miles);

  final double? miles;

  @override
  Future<Either<Failure, double?>> pickupDistanceFromMe({
    String? requestId,
    String? askId,
    required double latitude,
    required double longitude,
  }) async => Right(miles);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// "Still want to accept?" before a driver takes a rider.
void main() {
  Future<bool?> run(WidgetTester tester, double? miles, {String? tap}) async {
    await sl.reset();
    sl
      ..registerSingleton<LocationService>(_Here())
      ..registerSingleton<MessagesRepository>(_Repo(miles));
    bool? answer;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => answer = await confirmFarPickup(
              context,
              requestId: 'r1',
              riderName: 'Emma',
            ),
            child: const Text('accept'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('accept'));
    await tester.pumpAndSettle();
    if (tap != null) {
      expect(find.text('Emma is 6.2 mi away'), findsOneWidget);
      await tester.tap(find.text(tap));
      await tester.pumpAndSettle();
    }
    return answer;
  }

  tearDown(sl.reset);

  testWidgets('on the way: accepts without asking', (tester) async {
    expect(await run(tester, 1.4), isTrue);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('far away: asks with the distance; Accept goes ahead', (
    tester,
  ) async {
    expect(await run(tester, 6.2, tap: 'Accept'), isTrue);
  });

  testWidgets('far away: Cancel stops the offer', (tester) async {
    expect(await run(tester, 6.2, tap: 'Cancel'), isFalse);
  });

  testWidgets('distance unknown: never blocks the offer', (tester) async {
    expect(await run(tester, null), isTrue);
  });
}
