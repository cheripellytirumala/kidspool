import 'package:flutter_test/flutter_test.dart';
import 'package:kidspool/ride_tracking/data/data_sources/remote/ride_tracking_error_messages.dart';
import 'package:kidspool/ride_tracking/data/models/ride_tracking_model.dart';
import 'package:kidspool/ride_tracking/domain/entities/ride_alert.dart';
import 'package:kidspool/ride_tracking/domain/entities/ride_tracking.dart';
import 'package:kidspool/ride_tracking/presentation/widgets/ride_map.dart';

Map<String, dynamic> _ride({
  String status = 'in_progress',
  Map<String, dynamic> extra = const {},
}) => {
  'myRole': 'parent',
  'requestId': 'r1',
  'status': status,
  'pickupAt': '2026-11-20T08:00:00Z',
  'startedAt': '2026-11-20T07:45:00Z',
  'school': {'name': 'Lincoln', 'latitude': 11.0, 'longitude': 76.9},
  'pickupAddress': {'label': 'Home', 'latitude': 11.01, 'longitude': 76.95},
  'driver': {
    'firstName': 'Jen',
    'lastName': 'Park',
    'gender': 'female',
    'vehicle': {
      'model': 'Toyota Innova',
      'plateNumber': 'TN 37 AB 1234',
      'color': 'Silver',
      'year': 2021,
      'carSeats': 7,
      'kidsOnRide': 2,
    },
  },
  ...extra,
};

void main() {
  test('parses PIN, car colour, seats taken and gender (QA #6 #7 #9 #14)', () {
    final t = RideTrackingModel.fromJson(
      _ride(extra: {'pickupPin': '0427', 'pinRequired': false}),
    );
    expect(t.pickupPin, '0427');
    final d = t.driver!;
    expect(d.carDescription, 'Silver 2021 Toyota Innova');
    expect(
      d.vehicleLine,
      'Silver 2021 Toyota Innova · TN 37 AB 1234 · 7-seater',
    );
    expect(d.seatsLine, '2 of 6 member seats taken');
    expect(d.genderLabel, 'Female');
  });

  test('cancel before pick-up, "End ride" after; not before start', () {
    final before = RideTrackingModel.fromJson(_ride());
    expect(before.canCancelBeforePickup, isTrue);
    expect(before.endsEarly, isFalse);
    // While riding: either side can still stop it (End ride early).
    final riding = RideTrackingModel.fromJson(
      _ride(extra: {'pickedUpAt': '2026-11-20T08:02:00Z'}),
    );
    expect(riding.canCancelBeforePickup, isTrue);
    expect(riding.endsEarly, isTrue);
    expect(
      RideTrackingModel.fromJson(
        _ride(status: 'confirmed'),
      ).canCancelBeforePickup,
      isFalse,
    );
  });

  test('overdue and auto-ended (QA #12)', () {
    final t = RideTrackingModel.fromJson(
      _ride(extra: {'overdueAt': '2026-11-20T09:30:00Z'}),
    );
    expect(t.overdue(now: DateTime.utc(2026, 11, 20, 9)), isFalse);
    expect(t.overdue(now: DateTime.utc(2026, 11, 20, 10)), isTrue);
    final done = RideTrackingModel.fromJson(
      _ride(
        status: 'completed',
        extra: {'autoEndedAt': '2026-11-20T10:45:00Z'},
      ),
    );
    expect(done.autoEnded, isTrue);
    expect(done.overdue(), isFalse);
  });

  test('wrong-PIN copy counts down', () {
    expect(RideTrackingErrorMessages.wrongPin(3), contains('3 tries left'));
    expect(RideTrackingErrorMessages.wrongPin(1), contains('1 try left'));
    expect(RideTrackingErrorMessages.forCode('pin_required'), contains('PIN'));
  });

  test('new notification kinds become ride banners', () {
    expect(RideAlertKind.fromValue('ride_overdue'), RideAlertKind.started);
    expect(RideAlertKind.fromValue('ride_auto_ended'), RideAlertKind.arrived);
    expect(RideAlertKind.fromValue('offer_received'), RideAlertKind.accepted);
  });

  test('snaps a GPS point onto the road', () {
    const road = [GeoPoint(11.0, 76.9), GeoPoint(11.0, 76.91)]; // east-west
    // ~20 m north of the road, halfway along.
    final (p, d) = RideMap.snapToRoute(const GeoPoint(11.00018, 76.905), road);
    expect(d, closeTo(20, 2));
    expect(p.latitude, closeTo(11.0, 1e-6));
    expect(p.longitude, closeTo(76.905, 1e-6));
  });

  test('"Arriving in" only changes when the car moves, not with the clock', () {
    final t0 = DateTime.utc(2026, 11, 20, 8, 5);
    final t1 = DateTime.utc(2026, 11, 20, 8, 25);
    // With a live position: from the distance, same at any time.
    final live = RideTrackingModel.fromJson(
      _ride(
        extra: {
          'pickedUpAt': '2026-11-20T08:02:00Z',
          'currentLocation': {'latitude': 11.01, 'longitude': 76.95},
        },
      ),
    );
    expect(live.minutesToGo(now: t0), live.minutesToGo(now: t1));
    // No position yet, before pick-up: unknown, not a countdown.
    final noFix = RideTrackingModel.fromJson(_ride());
    expect(noFix.minutesToGo(now: t0), isNull);
    // No position after pick-up: the planned trip, a fixed figure.
    final planned = RideTrackingModel.fromJson(
      _ride(
        extra: {'pickedUpAt': '2026-11-20T08:02:00Z', 'plannedTripMiles': 3},
      ),
    );
    expect(planned.minutesToGo(now: t0), isNotNull);
    expect(planned.minutesToGo(now: t0), planned.minutesToGo(now: t1));
  });
}
