import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kidspool/common/core/error/exceptions.dart';
import 'package:kidspool/ride_tracking/data/data_sources/local/ride_location_data_source.dart';
import 'package:kidspool/ride_tracking/data/data_sources/remote/ride_tracking_remote_data_source.dart';
import 'package:kidspool/ride_tracking/data/models/ride_fix.dart';
import 'package:kidspool/ride_tracking/data/services/ride_location_reporter.dart';

class _Gps implements RideLocationDataSource {
  final controller = StreamController<RideFix>.broadcast();

  @override
  Future<RideFix?> currentFix() async => null;

  @override
  Stream<RideFix> fixes() => controller.stream;
}

class _Remote implements RideTrackingRemoteDataSource {
  _Remote({this.hasDriverRpc = true});

  /// False: an older server without `update_driver_location`.
  final bool hasDriverRpc;

  /// Every position sent (either call).
  final sent = <RideFix>[];

  /// Per-ride calls (`update_ride_location`), by ride.
  final perRide = <String>[];

  /// `update_driver_location` calls.
  int driverCalls = 0;

  @override
  Future<double?> updateLocation(String requestId, RideFix at) async {
    sent.add(at);
    perRide.add(requestId);
    return null;
  }

  @override
  Future<void> updateDriverLocation(RideFix at) async {
    if (!hasDriverRpc) {
      throw ServerException('not found', 404, null, const {'code': 'PGRST202'});
    }
    driverCalls++;
    sent.add(at);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'sends every interval, re-sending the last fix when standing still',
    (tester) async {
      final gps = _Gps();
      final remote = _Remote();
      final reporter = RideLocationReporter(location: gps, tracking: remote)
        ..start('r1');

      gps.controller.add(const RideFix(latitude: 11.0, longitude: 76.9));
      await tester.pump();
      expect(remote.sent, hasLength(1)); // first fix goes out at once

      // Car stands still: one update every interval anyway.
      const tick = RideLocationReporter.interval;
      await tester.pump(tick);
      await tester.pump(tick);
      await tester.pump(tick);
      expect(remote.sent, hasLength(4));
      expect(remote.sent.every((f) => f.latitude == 11.0), isTrue);

      reporter.stop();
      await tester.pump(const Duration(seconds: 30));
      expect(remote.sent, hasLength(4));
      await gps.controller.close();
    },
  );

  testWidgets('skips a poor GPS fix right after a good one', (tester) async {
    final gps = _Gps();
    final remote = _Remote();
    final reporter = RideLocationReporter(location: gps, tracking: remote)
      ..start('r1');

    gps.controller.add(
      const RideFix(latitude: 11.0, longitude: 76.9, accuracy: 8),
    );
    await tester.pump();
    // 300 m off, 200 m accuracy: ignored, the good fix is re-sent instead.
    gps.controller.add(
      const RideFix(latitude: 11.003, longitude: 76.9, accuracy: 200),
    );
    await tester.pump(RideLocationReporter.interval);
    expect(remote.sent.map((f) => f.latitude), everyElement(11.0));

    reporter.stop();
    await gps.controller.close();
  });

  testWidgets('several riders on the road: ONE update per tick for all', (
    tester,
  ) async {
    final gps = _Gps();
    final remote = _Remote();
    final reporter = RideLocationReporter(location: gps, tracking: remote)
      ..start('r1')
      ..start('r2')
      ..start('r3');
    expect(reporter.requestIds, {'r1', 'r2', 'r3'});

    gps.controller.add(const RideFix(latitude: 11.0, longitude: 76.9));
    await tester.pump();
    await tester.pump(RideLocationReporter.interval);
    await tester.pump(RideLocationReporter.interval);
    expect(remote.driverCalls, 3); // not 9
    expect(remote.perRide, isEmpty);

    // One rider dropped off: the others keep being shared.
    reporter.stopFor('r1');
    expect(reporter.requestIds, {'r2', 'r3'});
    await tester.pump(RideLocationReporter.interval);
    expect(remote.driverCalls, 4);

    // Last rider dropped off: sharing stops.
    reporter
      ..stopFor('r2')
      ..stopFor('r3');
    expect(reporter.requestIds, isEmpty);
    await tester.pump(const Duration(seconds: 30));
    expect(remote.driverCalls, 4);
    await gps.controller.close();
  });

  testWidgets('older server: falls back to one call per ride', (tester) async {
    final gps = _Gps();
    final remote = _Remote(hasDriverRpc: false);
    final reporter = RideLocationReporter(location: gps, tracking: remote)
      ..start('r1')
      ..start('r2');

    gps.controller.add(const RideFix(latitude: 11.0, longitude: 76.9));
    await tester.pump(); // driver call fails: switches to per ride
    await tester.pump(RideLocationReporter.interval);
    expect(remote.perRide, ['r1', 'r2']);

    reporter.stop();
    await gps.controller.close();
  });
}
