import 'package:flutter_test/flutter_test.dart';
import 'package:kidspool/common/core/router/app_routes.dart';
import 'package:kidspool/notifications/domain/entities/app_notification.dart';
import 'package:kidspool/ride_tracking/core/utils/ride_alert_payload.dart';
import 'package:kidspool/ride_tracking/domain/entities/ride_alert.dart';

/// Ride Partner events now raise a banner / phone notification too.
void main() {
  test('driver kinds become alerts', () {
    expect(RideAlertKind.fromValue('ride_request'), RideAlertKind.request);
    expect(RideAlertKind.fromValue('drive_booked'), RideAlertKind.driveBooked);
    expect(
      RideAlertKind.fromValue('drive_cancelled'),
      RideAlertKind.driveCancelled,
    );
    expect(
      RideAlertKind.fromValue('offer_declined'),
      RideAlertKind.driveCancelled,
    );
  });

  test('tapping opens the right screen', () {
    RideAlertPayload p(RideAlertKind k) =>
        RideAlertPayload(kind: k, requestId: 'r1');
    expect(p(RideAlertKind.request).route, AppRoutes.rideRequestDetail);
    expect(p(RideAlertKind.driveBooked).route, AppRoutes.liveTracking);
    expect(p(RideAlertKind.driveCancelled).route, AppRoutes.rideRequestDetail);
    // The payload survives the local notification round trip.
    for (final k in [
      RideAlertKind.request,
      RideAlertKind.driveBooked,
      RideAlertKind.driveCancelled,
    ]) {
      expect(RideAlertPayload.decode(p(k).encode())?.kind, k);
    }
  });

  test('Notifications list knows the new kinds', () {
    expect(
      NotificationKind.fromValue('drive_booked'),
      NotificationKind.driveBooked,
    );
    expect(
      NotificationKind.fromValue('drive_cancelled'),
      NotificationKind.driveCancelled,
    );
  });
}
