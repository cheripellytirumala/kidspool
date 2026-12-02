import 'package:equatable/equatable.dart';

/// What a notification is about (`get_my_notifications().kind`).
enum NotificationKind {
  // The user's own ride requests
  rideConfirmed('ride_confirmed'),
  rideStarted('ride_started'),
  pickedUp('picked_up'),
  rideArrived('ride_arrived'),
  driverCancelled('driver_cancelled'),
  rideMissed('ride_missed'),
  rideExpired('ride_expired'),

  /// A Ride Partner offered to drive the parent's own request (waiting for
  /// the parent to accept).
  offerReceived('offer_received'),

  // Either side
  /// A started ride was cancelled before pickup (by either parent, or
  /// automatically).
  rideCancelled('ride_cancelled'),

  /// The ride is running more than an hour late.
  rideOverdue('ride_overdue'),

  /// The ride was ended automatically.
  rideAutoEnded('ride_auto_ended'),

  /// Server-timed: the Ride Partner is a few minutes from the pick-up.
  driverNear('driver_near'),

  /// Server-timed: the riders are a few minutes from the drop-off.
  almostThere('almost_there'),

  /// Server-timed: a booked pick-up is coming up (the member's side).
  rideReminder('ride_reminder'),

  // As a Ride Partner
  rideRequest('ride_request'),
  offerDeclined('offer_declined'),

  /// The member accepted the Ride Partner's offer: the ride is booked.
  driveBooked('drive_booked'),

  /// The member cancelled a ride the Ride Partner had booked or offered on.
  driveCancelled('drive_cancelled'),

  /// Server-timed: the Ride Partner's booked pick-up is coming up.
  driveReminder('drive_reminder'),

  /// A kind this app version doesn't know yet: shown, not tappable.
  other('other');

  const NotificationKind(this.value);

  final String value;

  static NotificationKind fromValue(String? value) => values.firstWhere(
    (k) => k.value == value,
    orElse: () => NotificationKind.other,
  );
}

/// One row of F25b · Notifications.
class AppNotification extends Equatable {
  const AppNotification({
    required this.id,
    required this.kind,
    required this.title,
    required this.createdAt,
    this.body,
    this.requestId,
    this.iAmDriver = false,
    this.otherName,
    this.otherInitials,
  });

  final String id;
  final NotificationKind kind;
  final String title;
  final String? body;
  final DateTime createdAt;

  /// `ride_requests.id` the notification is about.
  final String? requestId;

  /// The user got this as the Ride Partner (else as the asking parent).
  final bool iAmDriver;

  /// The other parent (driver or asking parent), when there is one.
  final String? otherName;
  final String? otherInitials;

  @override
  List<Object?> get props => [
    id,
    kind,
    title,
    body,
    createdAt,
    requestId,
    iAmDriver,
    otherName,
    otherInitials,
  ];
}
