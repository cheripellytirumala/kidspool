import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:kidspool/common/core/di/injection_container.dart';
import 'package:kidspool/common/core/error/failures.dart';
import 'package:kidspool/common/core/router/app_routes.dart';
import 'package:kidspool/common/presentation/theme/app_theme.dart';
import 'package:kidspool/ride_tracking/presentation/screens/live_tracking_screen.dart';
import 'package:kidspool/ride_tracking/domain/entities/ride_tracking.dart';
import 'package:kidspool/ride_tracking/domain/repositories/ride_location_sharing.dart';
import 'package:kidspool/ride_tracking/domain/repositories/ride_tracking_repository.dart';
import 'package:kidspool/ride_tracking/domain/usecases/complete_ride.dart';
import 'package:kidspool/ride_tracking/domain/usecases/get_ride_tracking.dart';
import 'package:kidspool/ride_tracking/domain/usecases/get_ride_trip.dart';
import 'package:kidspool/ride_tracking/domain/usecases/mark_picked_up.dart';
import 'package:kidspool/ride_tracking/domain/usecases/start_ride.dart';
import 'package:kidspool/ride_tracking/domain/usecases/start_sharing_ride_location.dart';
import 'package:kidspool/ride_tracking/domain/usecases/stop_sharing_ride_location.dart';
import 'package:kidspool/ride_tracking/domain/usecases/trigger_ride_sos.dart';
import 'package:kidspool/ride_tracking/presentation/providers/live_tracking_provider.dart';
import 'package:kidspool/ride_tracking/presentation/widgets/trip_riders_strip.dart';

RideTracking _ride(
  String id,
  String kid, {
  RideTrackingStatus status = RideTrackingStatus.inProgress,
  bool aboard = false,
  int minutes = 0,
  bool isDriver = true,
}) => RideTracking(
  requestId: id,
  status: status,
  isDriver: isDriver,
  pickupAt: DateTime(2026, 12, 2, 8, minutes),
  startedAt: status == RideTrackingStatus.confirmed ? null : DateTime(2026),
  pickedUpAt: aboard ? DateTime(2026) : null,
  pickup: const RideStop(label: 'Home', point: GeoPoint(17.44, 78.35)),
  school: const RideStop(label: 'School', point: GeoPoint(17.45, 78.38)),
  kids: [RideKid(id: 'k-$id', firstName: kid)],
  parent: RidePerson(name: '$kid’s mum', initials: kid[0]),
);

/// Three riders: Noah on board, Emma being picked up, Mia waiting.
class _Repo implements RideTrackingRepository {
  final rides = <String, RideTracking>{
    'r1': _ride('r1', 'Noah', aboard: true),
    'r2': _ride('r2', 'Emma', minutes: 10),
    'r3': _ride('r3', 'Mia', status: RideTrackingStatus.confirmed, minutes: 30),
  };
  int tripCalls = 0;

  @override
  Future<Either<Failure, RideTracking>> getTracking(
    String requestId, {
    bool includePath = false,
  }) async => Right(rides[requestId]!);

  @override
  Future<Either<Failure, List<RideTracking>>> getTrip(String requestId) async {
    tripCalls++;
    return Right(rides.values.toList());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Sharing implements RideLocationSharing {
  final Set<String> ids = {};
  @override
  String? get requestId => ids.firstOrNull;
  @override
  Set<String> get requestIds => ids;
  @override
  ({double latitude, double longitude})? lastPosition;
  @override
  void start(String id) => ids.add(id);
  @override
  void stopFor(String id) => ids.remove(id);
  @override
  void stop() => ids.clear();
}

LiveTrackingProvider _provider(_Repo repo, _Sharing gps) =>
    LiveTrackingProvider(
      getRideTracking: GetRideTracking(repo),
      startRide: StartRide(repo),
      markPickedUp: MarkPickedUp(repo),
      completeRide: CompleteRide(repo),
      triggerSos: TriggerRideSos(repo),
      startSharing: StartSharingRideLocation(gps),
      stopSharing: StopSharingRideLocation(gps),
      getRideTrip: GetRideTrip(repo),
      pollInterval: const Duration(hours: 1),
    );

void main() {
  test(
    'driver sees every rider of the trip, numbered in pick-up order',
    () async {
      final repo = _Repo();
      final p = _provider(repo, _Sharing());
      await p.open('r2');
      expect(p.trip.map((r) => r.requestId), ['r1', 'r2', 'r3']);
      expect(p.riderNumber('r2'), 2);
      expect(p.tracking!.requestId, 'r2');
      expect(repo.tripCalls, 1); // one call for the whole trip
      p.dispose();
    },
  );

  test('one track: sharing covers every rider on the road', () async {
    final gps = _Sharing();
    final p = _provider(_Repo(), gps);
    await p.open('r3'); // opened on the rider still waiting
    expect(gps.ids, {'r1', 'r2'});
    p.dispose();
  });

  test('tapping another rider shows their ride and actions', () async {
    final p = _provider(_Repo(), _Sharing());
    await p.open('r2');
    expect(p.driverAction, DriverRideAction.pickedUp);
    p.select('r1');
    expect(p.tracking!.requestId, 'r1'); // at once, before the reload
    await Future<void>.delayed(Duration.zero);
    expect(p.driverAction, DriverRideAction.complete);
    p.select('r3');
    await Future<void>.delayed(Duration.zero);
    expect(p.driverAction, DriverRideAction.start);
    p.dispose();
  });

  test('after a drop-off the next rider is the one on board', () async {
    final repo = _Repo();
    final p = _provider(repo, _Sharing());
    await p.open('r2');
    repo.rides['r2'] = _ride(
      'r2',
      'Emma',
      status: RideTrackingStatus.completed,
      aboard: true,
    );
    await p.retry();
    expect(p.tracking!.completed, isTrue);
    expect(p.nextRider?.requestId, 'r1');
    p.dispose();
  });

  test(
    'a rider cancels mid-trip: the driver carries on with the next',
    () async {
      final repo = _Repo();
      final p = _provider(repo, _Sharing());
      await p.open('r2');
      repo.rides['r2'] = _ride(
        'r2',
        'Emma',
        status: RideTrackingStatus.cancelled,
      );
      await p.retry();
      expect(p.tracking!.closed, isTrue);
      expect(p.nextRider?.requestId, 'r1'); // Noah, still on board
      p.select('r1');
      expect(p.tracking!.requestId, 'r1');
      p.dispose();
    },
  );

  test('one rider, or the member who asked: no trip strip', () async {
    final repo = _Repo()
      ..rides.removeWhere((k, _) => k != 'r2')
      ..rides['r2'] = _ride('r2', 'Emma', minutes: 10);
    final p = _provider(repo, _Sharing());
    await p.open('r2');
    expect(p.trip, isEmpty);

    final parentRepo = _Repo()
      ..rides['r2'] = _ride('r2', 'Emma', isDriver: false);
    final parent = _provider(parentRepo, _Sharing());
    await parent.open('r2');
    expect(parent.trip, isEmpty);
    expect(parentRepo.tripCalls, 0);
    p.dispose();
    parent.dispose();
  });

  testWidgets('strip: a card per rider with status; tap selects', (
    tester,
  ) async {
    final repo = _Repo();
    String? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: TripRidersStrip(
            riders: repo.rides.values.toList(),
            selectedId: 'r2',
            onSelect: (id) => picked = id,
          ),
        ),
      ),
    );
    expect(find.text('YOUR TRIP · 3 RIDERS'), findsOneWidget);
    expect(find.text('1 ON BOARD · 3 TO GO'), findsOneWidget);
    expect(find.text('Noah'), findsOneWidget);
    expect(find.text('On board'), findsOneWidget);
    expect(find.text('Heading there'), findsOneWidget);
    expect(find.text('8:30 AM'), findsOneWidget);
    await tester.tap(find.text('Mia'));
    expect(picked, 'r3');
    expect(tester.takeException(), isNull);
  });

  group('live screen with a 3-rider trip', () {
    setUpAll(() async {
      final loader = FontLoader('HankenGrotesk');
      for (final w in [400, 500, 600, 700]) {
        final bytes = File(
          'assets/fonts/HankenGrotesk-$w.ttf',
        ).readAsBytesSync();
        loader.addFont(Future.value(ByteData.view(bytes.buffer)));
      }
      await loader.load();
    });

    for (final size in const [Size(390, 844), Size(320, 568)]) {
      for (final (id, what) in const [
        ('r2', 'on the road'),
        ('r3', 'before starting'),
      ]) {
        testWidgets('$what at ${size.width.toInt()}x${size.height.toInt()}', (
          tester,
        ) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await sl.reset();
          sl.registerFactory<LiveTrackingProvider>(
            () => _provider(_Repo(), _Sharing()),
          );
          addTearDown(sl.reset);
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.light,
              onGenerateRoute: (s) => MaterialPageRoute<void>(
                settings: s,
                builder: (_) => const Scaffold(),
              ),
              onGenerateInitialRoutes: (_) => [
                MaterialPageRoute<void>(
                  settings: RouteSettings(arguments: RideArgs(id)),
                  builder: (_) => const LiveTrackingScreen(),
                ),
              ],
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(find.text('YOUR TRIP · 3 RIDERS'), findsOneWidget);
          // The shown rider's card is always in view.
          expect(
            find.text(id == 'r2' ? 'Emma' : 'Mia').hitTestable(),
            findsWidgets,
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        });
      }
    }

    testWidgets('a rider card slides up their details; drag down closes', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await sl.reset();
      sl.registerFactory<LiveTrackingProvider>(
        () => _provider(_Repo(), _Sharing()),
      );
      addTearDown(sl.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          onGenerateRoute: (s) => MaterialPageRoute<void>(
            settings: s,
            builder: (_) => const Scaffold(),
          ),
          onGenerateInitialRoutes: (_) => [
            MaterialPageRoute<void>(
              settings: const RouteSettings(arguments: RideArgs('r2')),
              builder: (_) => const LiveTrackingScreen(),
            ),
          ],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Dock: the shown rider's next step, and no details yet.
      expect(find.textContaining('· Emma'), findsOneWidget);
      expect(find.text('Rider 2 · Emma'), findsNothing);

      await tester.tap(find.text('Emma'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Rider 2 · Emma'), findsOneWidget);

      await tester.fling(
        find.text('Rider 2 · Emma'),
        const Offset(0, 600),
        2000,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Rider 2 · Emma'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    for (final size in const [Size(390, 844), Size(320, 568)]) {
      testWidgets(
        'one ride (parent): peek card, details slide up and drag down at '
        '${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await sl.reset();
          sl.registerFactory<LiveTrackingProvider>(
            () => _provider(
              _Repo()..rides['r2'] = _ride('r2', 'Emma', isDriver: false),
              _Sharing(),
            ),
          );
          addTearDown(sl.reset);
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.light,
              onGenerateRoute: (s) => MaterialPageRoute<void>(
                settings: s,
                builder: (_) => const Scaffold(),
              ),
              onGenerateInitialRoutes: (_) => [
                MaterialPageRoute<void>(
                  settings: const RouteSettings(arguments: RideArgs('r2')),
                  builder: (_) => const LiveTrackingScreen(),
                ),
              ],
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.takeException(), isNull);
          // Peek: no rider strip, the "Ride details" link only.
          expect(find.textContaining('YOUR TRIP'), findsNothing);
          expect(find.text('Ride details'), findsOneWidget);

          await tester.tap(find.text('Ride details'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          // Link + the sheet's title.
          expect(find.text('Ride details'), findsNWidgets(2));
          expect(find.byType(BottomSheet), findsOneWidget);

          await tester.fling(
            find.byType(BottomSheet),
            const Offset(0, 700),
            2000,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.byType(BottomSheet), findsNothing);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  });
}
