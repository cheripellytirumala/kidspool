import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../common/core/error/failures.dart';
import '../../../common/presentation/state/view_state.dart';
import '../../core/constants/ride_features.dart';
import '../../core/constants/ride_tracking_api_constants.dart';
import '../../domain/entities/ride_tracking.dart';
import '../../domain/usecases/cancel_active_ride.dart';
import '../../domain/usecases/complete_ride.dart';
import '../../domain/usecases/get_ride_tracking.dart';
import '../../domain/usecases/get_ride_trip.dart';
import '../../domain/usecases/mark_picked_up.dart';
import '../../domain/usecases/start_ride.dart';
import '../../domain/usecases/start_sharing_ride_location.dart';
import '../../domain/usecases/stop_sharing_ride_location.dart';
import '../../domain/usecases/trigger_ride_sos.dart';

/// What the Ride Partner can do next on the live screen.
enum DriverRideAction { start, pickedUp, complete }

/// F22 · Live tracking. Polls `get_ride_tracking` every
/// [RideTrackingApiConstants.trackingPollInterval] while the screen is
/// visible ([pause] / [resume] follow the app lifecycle), and keeps the
/// Ride Partner's GPS sharing running while their ride is in progress.
class LiveTrackingProvider extends ChangeNotifier {
  LiveTrackingProvider({
    required GetRideTracking getRideTracking,
    required StartRide startRide,
    required MarkPickedUp markPickedUp,
    required CompleteRide completeRide,
    required TriggerRideSos triggerSos,
    required StartSharingRideLocation startSharing,
    required StopSharingRideLocation stopSharing,
    ({double latitude, double longitude})? Function()? driverPosition,
    CancelActiveRide? cancelActiveRide,
    GetRideTrip? getRideTrip,
    this.pollInterval = RideTrackingApiConstants.trackingPollInterval,
    this.askDriverForPin = RideFeatures.driverPickupPin,
  }) : _cancelActiveRide = cancelActiveRide,
       _getRideTrip = getRideTrip,
       _getRideTracking = getRideTracking,
       _startRide = startRide,
       _markPickedUp = markPickedUp,
       _completeRide = completeRide,
       _triggerSos = triggerSos,
       _startSharing = startSharing,
       _stopSharing = stopSharing,
       _driverPosition = driverPosition;

  /// The Ride Partner's phone GPS (fresher than the server's position).
  final ({double latitude, double longitude})? Function()? _driverPosition;

  /// Auto drop-off was already tried for this ride (once only).
  bool _autoDropTried = false;

  final CancelActiveRide? _cancelActiveRide;

  /// Ride Partner: every rider on the trip (`get_my_trip`), refreshed with
  /// each poll.
  final GetRideTrip? _getRideTrip;
  List<RideTracking> _trip = const [];
  final GetRideTracking _getRideTracking;
  final StartRide _startRide;
  final MarkPickedUp _markPickedUp;
  final CompleteRide _completeRide;
  final TriggerRideSos _triggerSos;
  final StartSharingRideLocation _startSharing;
  final StopSharingRideLocation _stopSharing;
  final Duration pollInterval;

  /// [RideFeatures.driverPickupPin]: show the PIN dialog on "Picked up".
  final bool askDriverForPin;

  String? _requestId;
  RideTracking? _tracking;
  ViewStatus _status = ViewStatus.initial;
  String? _errorMessage;
  DriverRideAction? _busyAction;
  bool _sendingSos = false;
  bool _cancelling = false;

  Timer? _poll;
  bool _paused = false;
  bool _inFlight = false;
  bool _needsPath = true;
  bool _disposed = false;

  String? get requestId => _requestId;

  /// Ride Partner with several riders: all of them, in pick-up order (the
  /// shown ride included). Empty with one rider, and for the member who
  /// asked.
  List<RideTracking> get trip {
    if (_trip.length < 2 || !(_tracking?.isDriver ?? false)) return const [];
    // The shown ride is the freshest copy (phone GPS, path).
    final shown = _tracking;
    return [
      for (final r in _trip)
        if (shown != null && r.requestId == shown.requestId) shown else r,
    ];
  }

  /// 1-based number of [requestId] on the trip, or null.
  int? riderNumber(String requestId) {
    final i = trip.indexWhere((r) => r.requestId == requestId);
    return i < 0 ? null : i + 1;
  }

  /// After the shown rider is dropped off: the next one still to drive
  /// (riders on board first), or null when the trip is over.
  RideTracking? get nextRider {
    final open = [
      for (final r in trip)
        if (r.requestId != _requestId && !r.completed && !r.closed) r,
    ];
    return open.where((r) => r.pickedUp).firstOrNull ??
        open.where((r) => r.started).firstOrNull ??
        open.firstOrNull;
  }

  /// Shows rider [requestId] of the trip: their actions, route and contact.
  void select(String requestId) {
    if (requestId == _requestId) return;
    final known = _trip.where((r) => r.requestId == requestId).firstOrNull;
    if (known == null) return;
    _requestId = requestId;
    _tracking = known;
    _needsPath = true;
    _autoDropTried = false;
    _autoDroppedOff = false;
    _notify();
    unawaited(_load());
  }

  RideTracking? get tracking => _tracking;
  ViewStatus get status => _status;

  /// Why the ride couldn't be shown (no route arguments, network, …).
  String? get errorMessage => _errorMessage;

  /// True when the screen was opened without a ride to show.
  bool get hasRide => _requestId != null;

  DriverRideAction? get busyAction => _busyAction;
  bool get sendingSos => _sendingSos;
  bool get cancelling => _cancelling;

  /// Started, kids not in the car yet: parent or Ride Partner may cancel.
  bool get canCancel =>
      _cancelActiveRide != null && (_tracking?.canCancelBeforePickup ?? false);

  /// "Picked up" asks for the parent's 4-digit PIN: when the switch is on,
  /// or when the server requires it (so the pick-up is never refused).
  bool get needsPickupPin =>
      driverAction == DriverRideAction.pickedUp &&
      (askDriverForPin || (_tracking?.pinRequired ?? false));

  /// The Ride Partner's next step, or null for the requesting parent.
  DriverRideAction? get driverAction {
    final t = _tracking;
    if (t == null || !t.isDriver) return null;
    return switch (t.status) {
      RideTrackingStatus.confirmed => DriverRideAction.start,
      RideTrackingStatus.inProgress =>
        t.pickedUp ? DriverRideAction.complete : DriverRideAction.pickedUp,
      _ => null,
    };
  }

  /// Metres from the car to the drop-off: the phone's own GPS for the Ride
  /// Partner, else the last position on the server. Null when unknown.
  double? get metersToDropoff {
    final t = _tracking;
    final to = t?.destination.point;
    if (t == null || to == null) return null;
    final p = t.isDriver ? _driverPosition?.call() : null;
    final from = p != null
        ? GeoPoint(p.latitude, p.longitude)
        : t.location?.point;
    return from?.metersTo(to);
  }

  /// The car is within [RideTrackingApiConstants.dropoffRadiusMeters] of
  /// the drop-off (or the distance can't be told). The "Dropped off" button
  /// works anywhere; outside this radius the sheet shows the distance left
  /// until it drops off by itself.
  bool get canDropOff {
    if (driverAction != DriverRideAction.complete) return false;
    final m = metersToDropoff;
    return m == null || m <= RideTrackingApiConstants.dropoffRadiusMeters;
  }

  /// Within 100 m of the drop-off with the kids in the car: drop off by
  /// itself (once; the button stays for a retry).
  Future<void> _autoDropOff() async {
    if (_autoDropTried || _busyAction != null) return;
    if (driverAction != DriverRideAction.complete) return;
    final m = metersToDropoff;
    if (m == null || m > RideTrackingApiConstants.dropoffRadiusMeters) return;
    _autoDropTried = true;
    _autoDroppedOff = await runDriverAction() == null;
  }

  bool _autoDroppedOff = false;

  /// The ride was dropped off automatically (the screen says so).
  bool get autoDroppedOff => _autoDroppedOff;

  /// Loads [requestId] and starts polling; null shows the empty state.
  Future<void> open(String? requestId) async {
    _requestId = requestId;
    if (requestId == null) {
      _status = ViewStatus.failure;
      _errorMessage = 'We couldn’t find this ride. Open it again from Home.';
      _notify();
      return;
    }
    _status = ViewStatus.loading;
    _notify();
    await _load();
  }

  Future<void> retry() => open(_requestId);

  /// App went to the background (or the screen is covered).
  void pause() {
    _paused = true;
    _poll?.cancel();
    _poll = null;
    // Driver with the kids aboard: GPS keeps running in the background, so
    // keep checking the 100 m drop-off on the phone (no polling).
    if (driverAction == DriverRideAction.complete) {
      _backgroundCheck ??= Timer.periodic(
        RideTrackingApiConstants.locationInterval,
        (_) => _autoDropOff(),
      );
    }
  }

  Timer? _backgroundCheck;

  /// Back in the foreground: refresh now, then keep polling.
  void resume() {
    _backgroundCheck?.cancel();
    _backgroundCheck = null;
    if (!_paused) return;
    _paused = false;
    if (_tracking != null) unawaited(_load());
    _schedule();
  }

  Future<void> _load() async {
    final id = _requestId;
    if (id == null || _inFlight || _disposed) return;
    _inFlight = true;
    final includePath = _needsPath;
    final result = await _getRideTracking(
      GetRideTrackingParams(id, includePath: includePath),
    );
    // The Ride Partner's other riders, in the same refresh.
    final getTrip = _getRideTrip;
    final isDriver = result.getRight().toNullable()?.isDriver ?? false;
    final trip = getTrip != null && isDriver
        ? (await getTrip(id)).getRight().toNullable()
        : null;
    _inFlight = false;
    if (_disposed) return;
    if (_requestId != id) {
      // Another rider was picked meanwhile: show theirs instead.
      unawaited(_load());
      return;
    }
    if (trip != null) _applyTrip(trip);
    result.match(
      (failure) {
        // A failed refresh keeps the last known state on screen.
        if (_tracking == null) {
          _status = ViewStatus.failure;
          _errorMessage = failure.message;
        }
      },
      (fresh) {
        _apply(fresh, includedPath: includePath);
        _status = ViewStatus.success;
        _errorMessage = null;
      },
    );
    _notify();
    _schedule();
    unawaited(_autoDropOff());
  }

  void _apply(RideTracking fresh, {required bool includedPath}) {
    final previous = _tracking;
    var next = fresh;
    if (!includedPath && previous != null) {
      // Polls skip the path: extend the last one with the new position.
      final path = [...previous.path];
      final point = fresh.location?.point;
      if (point != null && (path.isEmpty || path.last != point)) {
        path.add(point);
      }
      next = fresh.copyWith(path: path);
    }
    // Pickup / status changes bring new figures: re-read the path next time.
    _needsPath =
        previous != null &&
        (previous.status != fresh.status ||
            previous.pickedUp != fresh.pickedUp);
    // The Ride Partner's own map follows their phone's GPS, not the
    // last position that reached the server.
    final mine = next.isDriver && next.started ? _driverPosition?.call() : null;
    if (mine != null) {
      next = next.copyWith(
        location: RideLocation(
          point: GeoPoint(mine.latitude, mine.longitude),
          heading: next.location?.heading,
          speed: next.location?.speed,
          at: DateTime.now(),
        ),
      );
    }
    _tracking = next;

    if (next.isDriver) {
      if (next.started) {
        _startSharing(next.requestId);
      } else if (next.completed || next.closed) {
        _stopSharing(next.requestId);
      }
    }
  }

  void _applyTrip(List<RideTracking> trip) {
    _trip = trip;
    // One track per driver: keep sharing for every rider on the road, not
    // only the one on screen; stop for the ones that are over.
    for (final r in trip) {
      if (r.started) {
        _startSharing(r.requestId);
      } else if (r.completed || r.closed) {
        _stopSharing(r.requestId);
      }
    }
  }

  void _schedule() {
    final t = _tracking;
    final over = t != null && (t.completed || t.closed) && nextRider == null;
    if (_paused || _disposed || over || _requestId == null) {
      _poll?.cancel();
      _poll = null;
      return;
    }
    _poll ??= Timer.periodic(pollInterval, (_) => _load());
  }

  /// Runs the Ride Partner's [driverAction] ([pin]: the parent's pick-up
  /// code for "Picked up"). Returns an error message, or null on success.
  Future<String?> runDriverAction({String? pin}) async {
    final action = driverAction;
    final id = _requestId;
    if (action == null || id == null || _busyAction != null) return null;

    _busyAction = action;
    _notify();
    final Failure? failure = switch (action) {
      DriverRideAction.start => (await _startRide(id)).getLeft().toNullable(),
      DriverRideAction.pickedUp => (await _markPickedUp(
        id,
        pin: pin,
      )).getLeft().toNullable(),
      DriverRideAction.complete => (await _completeRide(
        id,
      )).getLeft().toNullable(),
    };
    if (_disposed) return failure?.message;
    if (failure == null && action == DriverRideAction.complete) {
      _stopSharing(id);
    }
    _needsPath = true;
    // Show the new state (or the server's truth after an error).
    while (_inFlight) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (_disposed) return failure?.message;
    }
    await _load();
    _busyAction = null;
    _notify();
    return failure?.message;
  }

  /// Cancels a started ride before pick-up (either side). Returns an error
  /// message, or null.
  Future<String?> cancelRide({String? reason}) async {
    final id = _requestId;
    final cancel = _cancelActiveRide;
    if (id == null || cancel == null || _cancelling) return null;
    _cancelling = true;
    _notify();
    final result = await cancel(id, reason: reason);
    _cancelling = false;
    final failure = result.getLeft().toNullable();
    if (_disposed) return failure?.message;
    if (failure == null && (_tracking?.isDriver ?? false)) _stopSharing(id);
    _needsPath = true;
    while (_inFlight) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (_disposed) return failure?.message;
    }
    await _load();
    return failure?.message;
  }

  /// Raises an SOS on the ride. Returns an error message, or null.
  Future<String?> sendSos() async {
    final id = _requestId;
    if (id == null || _sendingSos) return null;
    _sendingSos = true;
    _notify();
    final result = await _triggerSos(id);
    _sendingSos = false;
    if (!_disposed) {
      _needsPath = true;
      await _load();
    }
    return result.getLeft().toNullable()?.message;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    _poll = null;
    _backgroundCheck?.cancel();
    super.dispose();
  }
}
