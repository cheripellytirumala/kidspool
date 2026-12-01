import '../repositories/ride_location_sharing.dart';

/// Ride Partner: [requestId] is over. Sharing goes on for the driver's other
/// rides in progress, and stops after the last one.
class StopSharingRideLocation {
  const StopSharingRideLocation(this._sharing);

  final RideLocationSharing _sharing;

  void call(String requestId) => _sharing.stopFor(requestId);
}
