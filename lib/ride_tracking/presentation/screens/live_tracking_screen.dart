import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../common/core/di/injection_container.dart';
import '../../../common/core/router/app_routes.dart';
import '../../../common/presentation/state/view_state.dart';
import '../../../common/presentation/theme/app_colors.dart';
import '../../../common/presentation/theme/app_dimens.dart';
import '../../../common/presentation/widgets/app_icon.dart';
import '../../../common/presentation/widgets/app_loader.dart';
import '../../../common/presentation/widgets/app_snack.dart';
import '../../core/constants/ride_tracking_assets.dart';
import '../../core/utils/ride_format.dart';
import '../../domain/entities/ride_tracking.dart';
import '../providers/live_tracking_provider.dart';
import '../widgets/live_tracking_sheet.dart';
import '../widgets/ride_buttons.dart';
import '../widgets/ride_contact.dart';
import '../widgets/ride_map.dart';
import '../widgets/ride_safety_widgets.dart';
import '../widgets/ride_start_view.dart';
import '../widgets/ride_state_view.dart';
import '../widgets/ride_styles.dart';
import '../widgets/trip_riders_strip.dart';
import '../../../common/presentation/theme/app_system_ui.dart';

/// F22 · Live tracking. Reads [RideArgs] from the route; the requesting
/// parent watches the car, the Ride Partner also gets Start ride /
/// Picked up / Dropped off. Moves on to F23 once the ride is completed.
class LiveTrackingScreen extends StatelessWidget {
  const LiveTrackingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final args = ModalRoute.settingsOf(context)?.arguments;
    final requestId = args is RideArgs ? args.requestId : null;
    return ChangeNotifierProvider<LiveTrackingProvider>(
      create: (_) => sl<LiveTrackingProvider>()..open(requestId),
      child: const _LiveTrackingView(),
    );
  }
}

class _LiveTrackingView extends StatefulWidget {
  const _LiveTrackingView();

  @override
  State<_LiveTrackingView> createState() => _LiveTrackingViewState();
}

class _LiveTrackingViewState extends State<_LiveTrackingView>
    with WidgetsBindingObserver {
  /// Below this height the header + sheet may not fit without scrolling.
  static const double _scrollBelow = 700;

  bool _leaving = false;

  LiveTrackingProvider get _provider => context.read<LiveTrackingProvider>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _provider.resume();
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _provider.pause();
      case AppLifecycleState.inactive:
        break;
    }
  }

  /// Riders already moved on from after their drop-off.
  final Set<String> _movedOn = {};

  void _maybeShowCompleted(RideTracking? tracking) {
    if (tracking != null && tracking.closed) _maybeMoveOnFromClosed(tracking);
    if (_leaving || tracking == null || !tracking.completed) return;
    // Several riders on the trip: carry on with the next one.
    final next = _provider.nextRider;
    if (next != null) {
      if (!_movedOn.add(tracking.requestId)) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _provider.select(next.requestId);
        showAppSnack(
          context,
          '${tracking.tripRiderName} dropped off. '
          'Next: ${next.tripRiderName}.',
        );
      });
      return;
    }
    _leaving = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Navigator.of(context).pushReplacementNamed(
        AppRoutes.rideCompleted,
        arguments: RideArgs(tracking.requestId),
      );
    });
  }

  /// Driver with several riders: one of them cancelled (or ended) — carry
  /// on with the next rider instead of stopping on "This ride was
  /// cancelled".
  void _maybeMoveOnFromClosed(RideTracking tracking) {
    final next = _provider.nextRider;
    if (next == null || !_movedOn.add(tracking.requestId)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _provider.select(next.requestId);
      showAppSnack(
        context,
        '${tracking.tripRiderName}’s ride '
        '${tracking.pickedUpAt != null ? 'was ended' : 'was cancelled'}. '
        'Next: ${next.tripRiderName}.',
      );
    });
  }

  Future<void> _onDriverAction() async {
    String? pin;
    final t = _provider.tracking;
    if (_provider.needsPickupPin && t != null) {
      pin = await RideSafetyDialogs.askPickupPin(
        context,
        parentName: t.parent?.firstName ?? 'the member',
        // Until the server requires it, a parent on an older app (no PIN
        // shown) doesn't block the pick-up.
        allowSkip: !t.pinRequired,
      );
      if (pin == null || !mounted) return;
    }
    final error = await _provider.runDriverAction(
      pin: pin == null || pin.isEmpty ? null : pin,
    );
    if (error != null && mounted) showAppSnack(context, error);
  }

  Future<void> _onCancel(RideTracking t) async {
    final other = _otherPerson(t);
    final reason = await RideSafetyDialogs.confirmCancel(
      context,
      isDriver: t.isDriver,
      endsEarly: t.endsEarly,
      otherName:
          other?.firstName ?? (t.isDriver ? 'The member' : 'Your Ride Partner'),
    );
    if (reason == null || !mounted) return;
    final error = await _provider.cancelRide(
      reason: reason.isEmpty ? null : reason,
    );
    if (!mounted) return;
    showAppSnack(
      context,
      error ?? (t.endsEarly ? 'Ride ended.' : 'Ride cancelled.'),
    );
  }

  Future<void> _onSos(RideTracking tracking) async {
    final other = tracking.isDriver ? tracking.parent : tracking.driver;
    final send = await RideContact.confirmSos(
      context,
      otherName:
          other?.firstName ??
          (tracking.isDriver ? 'the member' : 'your Ride Partner'),
    );
    if (!send || !mounted) return;
    final error = await _provider.sendSos();
    if (!mounted) return;
    showAppSnack(
      context,
      error ?? 'SOS sent. ${other?.firstName ?? 'They'} can see it now.',
    );
  }

  RidePerson? _otherPerson(RideTracking t) => t.isDriver ? t.parent : t.driver;

  static String _closedMessage(RideTracking t) {
    if (t.status != RideTrackingStatus.cancelled || t.startedAt == null) {
      return 'There’s nothing to track for this ride any more.';
    }
    final early = t.pickedUpAt != null;
    final what = early ? 'ended the ride early' : 'cancelled it before pick-up';
    final who = switch (t.cancelledBy) {
      'system' =>
        'It wasn’t finished within 3 hours of starting, so it '
            'was closed automatically',
      'driver' when t.isDriver => 'You $what',
      'driver' => '${t.driver?.firstName ?? 'Your Ride Partner'} $what',
      'parent' when !t.isDriver => 'You $what',
      'parent' => '${t.parent?.firstName ?? 'The member'} $what',
      _ =>
        early ? 'The ride was ended early' : 'It was cancelled before pick-up',
    };
    final reason = t.cancelReason;
    return reason == null || reason.isEmpty ? '$who.' : '$who · $reason.';
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<LiveTrackingProvider>();
    final tracking = provider.tracking;
    _maybeShowCompleted(tracking);

    if (tracking == null) {
      if (provider.status.isFailure) {
        return RideStateView(
          dark: true,
          title: provider.hasRide
              ? 'We couldn’t load this ride'
              : 'No ride to show',
          message: provider.errorMessage ?? 'Please try again.',
          onRetry: provider.hasRide ? provider.retry : null,
        );
      }
      return const Scaffold(
        backgroundColor: AppColors.inverse,
        body: Center(child: AppLoader()),
      );
    }
    if (tracking.closed) {
      return RideStateView(
        dark: true,
        title: switch (tracking.status) {
          RideTrackingStatus.cancelled when tracking.pickedUpAt != null =>
            'This ride was ended',
          RideTrackingStatus.cancelled => 'This ride was cancelled',
          RideTrackingStatus.missed => 'This ride was missed',
          _ => 'This ride has expired',
        },
        message: _closedMessage(tracking),
      );
    }

    final other = _otherPerson(tracking);
    final otherName =
        other?.firstName ??
        (tracking.isDriver ? 'the member' : 'your Ride Partner');
    void onMessage() => RideContact.message(context, tracking);
    void onCall() =>
        RideContact.call(context, name: otherName, phone: other?.phone);

    final trip = provider.trip;
    final tripStrip = trip.isEmpty
        ? null
        : TripRidersStrip(
            riders: trip,
            selectedId: tracking.requestId,
            onSelect: provider.select,
            onDark: provider.driverAction != DriverRideAction.start,
            // The start screen already pads its content.
            inset: provider.driverAction == DriverRideAction.start ? 0 : 16,
          );

    // F20 · The Ride Partner before the ride starts.
    if (provider.driverAction == DriverRideAction.start) {
      return RideStartView(
        trip: tripStrip,
        tracking: tracking,
        busy: provider.busyAction != null,
        onStart: _onDriverAction,
        onMessage: onMessage,
        onCall: onCall,
        // Goes to the dashboard (see BackToHomeScope on this route).
        onBack: () => Navigator.of(context).maybePop(),
      );
    }

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: AppSystemUi.light,
      child: Scaffold(
        backgroundColor: AppColors.inverse,
        body: Stack(
          children: [
            Positioned.fill(
              child: RideMap(
                tracking: tracking,
                trip: trip,
                padding: EdgeInsets.only(
                  top:
                      MediaQuery.viewPaddingOf(context).top +
                      (tripStrip == null ? 110 : 210),
                  bottom: 300,
                ),
              ),
            ),
            LayoutBuilder(
              builder: (context, box) {
                final header = SafeArea(
                  bottom: false,
                  child: _Header(
                    tracking: tracking,
                    trip: tripStrip,
                    riderNumber: provider.riderNumber(tracking.requestId),
                    sendingSos: provider.sendingSos,
                    onBack: () => Navigator.of(context).maybePop(),
                    onSos: () => _onSos(tracking),
                  ),
                );
                final sheet = LiveTrackingSheet(
                  tracking: tracking,
                  driverAction: provider.driverAction,
                  busyAction: provider.busyAction,
                  canDropOff: provider.canDropOff,
                  metersToDropoff: provider.metersToDropoff,
                  onDriverAction: _onDriverAction,
                  onMessage: onMessage,
                  onCall: onCall,
                  cancelling: provider.cancelling,
                  onCancel: provider.canCancel
                      ? () => _onCancel(tracking)
                      : null,
                );
                // Tall phones: a plain column, so the map stays draggable.
                // Short ones: scroll rather than overflow.
                if (box.maxHeight >= _scrollBelow) {
                  return Column(
                    children: [
                      header,
                      const SizedBox(height: 24),
                      // The sheet sits at the bottom; when its cards don't
                      // fit (car, PIN, Cancel ride) it scrolls instead of
                      // overflowing. Empty space above lets touches through
                      // to the map.
                      Expanded(
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: SingleChildScrollView(child: sheet),
                        ),
                      ),
                    ],
                  );
                }
                return CustomScrollView(
                  slivers: [
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Column(
                        children: [
                          header,
                          const Spacer(),
                          const SizedBox(height: 24),
                          sheet,
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Back + SOS, the headline and the status pill.
class _Header extends StatelessWidget {
  const _Header({
    required this.tracking,
    required this.sendingSos,
    required this.onBack,
    required this.onSos,
    this.trip,
    this.riderNumber,
  });

  final RideTracking tracking;

  /// Every rider on the trip (Ride Partner with several riders).
  final Widget? trip;

  /// The shown rider's number on the trip, for the status pill.
  final int? riderNumber;
  final bool sendingSos;
  final VoidCallback onBack;
  final VoidCallback onSos;

  String get _pill {
    final number = riderNumber;
    final pill = _pillText;
    return number == null ? pill : 'Rider $number · $pill';
  }

  String get _pillText {
    final t = tracking;
    if (t.pickedUpAt case final at?) {
      return 'Picked up at ${t.pickup.label} · ${RideFormat.clock(at)}';
    }
    if (t.startedAt case final at?) {
      return 'Ride started · ${RideFormat.clock(at)}';
    }
    return 'Pickup at ${t.pickup.label} · ${RideFormat.clock(t.pickupAt)}';
  }

  @override
  Widget build(BuildContext context) {
    // No headline over the map ("… is on the way", "Heading to …",
    // "Driving … to …"): just back, SOS, the status pill and the trip.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              RideIconButton.back(onPressed: onBack),
              RideSosButton(onPressed: onSos, busy: sendingSos),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: _StatusPill(text: _pill),
          ),
        ),
        if (trip case final strip?) ...[const SizedBox(height: 12), strip],
      ],
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 14, 8),
      decoration: BoxDecoration(
        color: AppColors.screen,
        borderRadius: BorderRadius.circular(AppDimens.radiusPill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: const BoxDecoration(
              color: AppColors.lime,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: const AppIcon(
              RideTrackingAssets.shield,
              size: 14,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: RideTextStyles.labelM,
            ),
          ),
        ],
      ),
    );
  }
}
