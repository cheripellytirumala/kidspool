import 'dart:async';

import '../../../common/core/error/exceptions.dart';
import '../../../common/core/utils/logger.dart';
import '../../core/constants/ride_tracking_api_constants.dart';
import '../../domain/repositories/ride_location_sharing.dart';
import '../data_sources/local/ride_location_data_source.dart';
import '../data_sources/remote/ride_tracking_error_messages.dart';
import '../data_sources/remote/ride_tracking_remote_data_source.dart';
import '../models/ride_fix.dart';

/// Sends the Ride Partner's position from `start_ride` until the last
/// `complete_ride`, every
/// [RideTrackingApiConstants.locationInterval] (5 s) — the last known fix
/// again when the car hasn't moved. A move that came in sooner goes out on the next tick, so the
/// parent's map never lags more than that. Foreground only: the app has no
/// background-location setup.
///
/// One track per driver: with several riders on the road, each tick sends
/// ONE `update_driver_location` for all of them (not one per ride). A server
/// without it gets `update_ride_location` for each ride instead.
class RideLocationReporter implements RideLocationSharing {
  RideLocationReporter({
    required RideLocationDataSource location,
    required RideTrackingRemoteDataSource tracking,
  }) : _location = location,
       _tracking = tracking;

  final RideLocationDataSource _location;
  final RideTrackingRemoteDataSource _tracking;

  static const Duration interval = RideTrackingApiConstants.locationInterval;

  /// Rides in progress being shared, in the order they started.
  final Set<String> _requestIds = <String>{};

  /// The server has no `update_driver_location` yet: send per ride.
  bool _perRide = false;
  StreamSubscription<RideFix>? _fixes;
  Timer? _flush;
  RideFix? _pending;
  RideFix? _latest;

  @override
  ({double latitude, double longitude})? get lastPosition {
    final fix = _latest;
    return fix == null
        ? null
        : (latitude: fix.latitude, longitude: fix.longitude);
  }

  DateTime? _lastSent;
  DateTime? _lastGoodAt;

  bool _sending = false;

  @override
  String? get requestId => _requestIds.firstOrNull;

  @override
  Set<String> get requestIds => Set.unmodifiable(_requestIds);

  @override
  void start(String requestId) {
    if (!_requestIds.add(requestId)) return;
    AppLogger.debug('sharing location for $requestId', tag: 'Tracking');
    // Already on the road with another rider: same GPS, same track.
    if (_fixes != null) return;
    _fixes = _location.fixes().listen(
      (fix) {
        // A poor fix (tunnel, urban canyon) would make the car jump; skip it
        // unless nothing better has come in for a while.
        final acc = fix.accuracy;
        final goodAt = _lastGoodAt;
        if (acc != null &&
            acc > RideTrackingApiConstants.maxFixAccuracyMeters &&
            goodAt != null &&
            DateTime.now().difference(goodAt) <
                RideTrackingApiConstants.staleFixAfter) {
          return;
        }
        if (acc == null ||
            acc <= RideTrackingApiConstants.maxFixAccuracyMeters) {
          _lastGoodAt = DateTime.now();
        }
        _pending = fix;
        _latest = fix;
        final last = _lastSent;
        if (last == null || DateTime.now().difference(last) >= interval) {
          _send();
        }
      },
      onError: (Object e) => AppLogger.debug('GPS error: $e', tag: 'Tracking'),
    );
    // Every tick sends the newest fix (or the last one again when the car
    // hasn't moved), so the parent's map updates every [interval].
    _flush = Timer.periodic(interval, (_) => _send());
  }

  @override
  void stopFor(String requestId) {
    if (!_requestIds.remove(requestId)) return;
    AppLogger.debug('done with $requestId', tag: 'Tracking');
    if (_requestIds.isEmpty) stop();
  }

  @override
  void stop() {
    if (_requestIds.isNotEmpty) {
      AppLogger.debug('stopped ${_requestIds.join(', ')}', tag: 'Tracking');
    }
    _fixes?.cancel();
    _flush?.cancel();
    _fixes = null;
    _flush = null;
    _pending = null;
    _latest = null;
    _lastSent = null;
    _lastGoodAt = null;
    _requestIds.clear();
  }

  Future<void> _send() async {
    // Nothing new (car standing still): re-send the last fix so the parent
    // still gets an update every [interval].
    final fix = _pending ?? _latest;
    if (_requestIds.isEmpty || fix == null || _sending) return;
    _sending = true;
    _pending = null;
    try {
      if (_perRide) {
        await _sendPerRide(fix);
      } else {
        await _tracking.updateDriverLocation(fix);
      }
      _lastSent = DateTime.now();
    } on ServerException catch (e) {
      if (!_perRide && _isMissingFunction(e)) {
        // Older server: one call per ride until it's updated.
        _perRide = true;
        _pending ??= fix;
      } else if (RideTrackingErrorMessages.notActiveCodes.contains(e.code)) {
        // No ride in progress any more (finished, cancelled, taken over).
        stop();
      } else {
        _pending ??= fix;
      }
    } catch (e) {
      // Offline for a moment: retry this fix unless a newer one came in.
      AppLogger.debug('update failed: $e', tag: 'Tracking');
      _pending ??= fix;
    } finally {
      _sending = false;
    }
  }

  Future<void> _sendPerRide(RideFix fix) async {
    for (final id in _requestIds.toList()) {
      try {
        await _tracking.updateLocation(id, fix);
      } on ServerException catch (e) {
        if (!RideTrackingErrorMessages.notActiveCodes.contains(e.code)) {
          rethrow;
        }
        stopFor(id);
      }
    }
  }

  /// PostgREST answers 404 / `PGRST202` for an RPC that isn't deployed.
  static bool _isMissingFunction(ServerException e) =>
      e.data['code'] == 'PGRST202' || (e.statusCode == 404 && e.code == null);
}
