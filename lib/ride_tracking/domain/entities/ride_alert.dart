import 'package:equatable/equatable.dart';

/// Which lime card a ride notification shows as (S19 / S20).
enum RideAlertKind {
  /// A Ride Partner accepted (the ride is booked) → See ride.
  accepted,

  /// S19 · "Ride started 🚗" → Track live.
  started,

  /// S20 · "Emma reached Lincoln Elementary ✅" → See ride summary.
  arrived,

  /// Ride Partner: a member needs a ride → See request.
  request,

  /// Ride Partner: the member accepted the offer → See ride (Start ride).
  driveBooked,

  /// Ride Partner: the member cancelled, or chose someone else → See
  /// details.
  driveCancelled;

  /// `get_my_notifications().kind` → ride alert kind; null for notifications
  /// that aren't about a ride in progress (reviews, requests, offers…).
  /// Kinds follow the previous app's `NotificationKind` plus the backend's
  /// ride event types (`started`, `picked_up`, `dropped_off`, `completed`).
  static RideAlertKind? fromValue(String? kind) => switch (kind) {
    'ride_confirmed' ||
    'confirmed' ||
    'offer_accepted' ||
    // Parent: a Ride Partner offered → See ride (accept / decline).
    'offer_received' => accepted,
    'ride_started' ||
    'started' ||
    'picked_up' ||
    'driver_at_pickup' ||
    'driver_near' ||
    'almost_there' ||
    'ride_reminder' ||
    'drive_reminder' ||
    'ride_overdue' => started,
    'school' ||
    'safe_zone' ||
    'checked_in' ||
    'dropped_off' ||
    'arrived' ||
    'ride_arrived' ||
    'completed' ||
    'ride_completed' ||
    'ride_auto_ended' => arrived,
    'ride_request' => request,
    'drive_booked' => driveBooked,
    'drive_cancelled' || 'offer_declined' => driveCancelled,
    _ => null,
  };
}

/// One ride notification from `get_my_notifications`.
class RideAlert extends Equatable {
  const RideAlert({
    required this.id,
    required this.kind,
    required this.title,
    this.body,
    this.requestId,
    required this.createdAt,
  });

  final String id;
  final RideAlertKind kind;
  final String title;
  final String? body;

  /// The ride to open, from the notification's `data`.
  final String? requestId;
  final DateTime createdAt;

  @override
  List<Object?> get props => [id, kind, title, body, requestId, createdAt];
}
