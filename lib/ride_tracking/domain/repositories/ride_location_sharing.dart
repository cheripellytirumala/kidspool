/// Sends the Ride Partner's GPS position while their rides are in progress.
///
/// One track per driver: a driver with several riders on the road shares
/// one position for all of them. Keeps going when the live screen closes,
/// and stops once no ride is in progress.
abstract interface class RideLocationSharing {
  /// A ride being shared (the first one started), or null.
  String? get requestId;

  /// Every ride being shared.
  Set<String> get requestIds;

  /// Adds [requestId] to the rides being shared; starts the GPS if needed.
  void start(String requestId);

  /// [requestId] is over: shares on for the driver's other rides, and
  /// stops when none is left.
  void stopFor(String requestId);

  /// Stops sharing for every ride (e.g. sign-out).
  void stop();

  /// The phone's latest GPS position while sharing (fresher than the
  /// server's copy), or null.
  ({double latitude, double longitude})? get lastPosition;
}
