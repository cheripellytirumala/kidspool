import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../common/core/di/injection_container.dart';
import '../../../common/core/router/app_routes.dart';
import '../../../common/core/services/external_maps_launcher.dart';
import '../../../common/presentation/state/view_state.dart';
import '../../../common/presentation/theme/app_colors.dart';
import '../../../common/presentation/theme/app_dimens.dart';
import '../../../common/presentation/widgets/app_button.dart';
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

  /// A rider's details bottom sheet is showing (several riders).
  bool _detailsOpen = false;

  /// Tapping a rider card: shows that rider and, once their ride has
  /// started, slides up their details. Before the start, the screen itself
  /// becomes that rider's start screen.
  /// One ride (no [rider]): slides up its details.
  Future<void> _openDetails([RideTracking? rider]) async {
    final provider = _provider;
    if (rider != null) {
      provider.select(rider.requestId);
      if (rider.tripState == TripRiderState.waiting) return;
    }
    if (_detailsOpen) return;
    _detailsOpen = true;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.ink.withValues(alpha: 0.35),
      builder: (_) => ChangeNotifierProvider<LiveTrackingProvider>.value(
        value: provider,
        child: Consumer<LiveTrackingProvider>(
          builder: (_, p, _) {
            final t = p.tracking;
            if (t == null || t.closed) return const SizedBox.shrink();
            return SingleChildScrollView(
              child: _sheetFor(
                p,
                t,
                header: switch (p.riderNumber(t.requestId)) {
                  final number? => _RiderHeader(
                    rider: t,
                    number: number,
                    onClose: _closeDetails,
                  ),
                  null => _DetailsTitle(tracking: t, onClose: _closeDetails),
                },
              ),
            );
          },
        ),
      ),
    );
    _detailsOpen = false;
  }

  /// Closes the rider details sheet, if open.
  void _closeDetails() {
    if (!_detailsOpen || !mounted) return;
    _detailsOpen = false;
    Navigator.of(context).pop();
  }

  /// The live details of [t]: ETA, route, stats, contact and actions.
  Widget _sheetFor(LiveTrackingProvider p, RideTracking t, {Widget? header}) {
    final other = _otherPerson(t);
    final otherName =
        other?.firstName ?? (t.isDriver ? 'the member' : 'your Ride Partner');
    return LiveTrackingSheet(
      tracking: t,
      header: header,
      driverAction: p.driverAction,
      busyAction: p.busyAction,
      canDropOff: p.canDropOff,
      metersToDropoff: p.metersToDropoff,
      onDriverAction: _onDriverAction,
      onMessage: () => RideContact.message(context, t),
      onCall: () =>
          RideContact.call(context, name: otherName, phone: other?.phone),
      cancelling: p.cancelling,
      onCancel: p.canCancel ? () => _onCancel(t) : null,
    );
  }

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
      // Off the details sheet first, so the replacement hits this screen.
      _closeDetails();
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
    // Nothing left to detail (closed ride, or back on a start screen).
    if (_detailsOpen &&
        (tracking == null ||
            (tracking.closed && provider.nextRider == null) ||
            provider.driverAction == DriverRideAction.start)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _closeDetails());
    }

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

    // F20 · The Ride Partner before the ride starts.
    if (provider.driverAction == DriverRideAction.start) {
      return RideStartView(
        trip: trip.isEmpty
            ? null
            : TripRidersStrip(
                riders: trip,
                selectedId: tracking.requestId,
                onSelect: provider.select,
                onDark: false,
                // The start screen already pads its content.
                inset: 0,
              ),
        tracking: tracking,
        busy: provider.busyAction != null,
        onStart: _onDriverAction,
        onMessage: onMessage,
        onCall: onCall,
        // Goes to the dashboard (see BackToHomeScope on this route).
        onBack: () => Navigator.of(context).maybePop(),
      );
    }

    final header = SafeArea(
      bottom: false,
      child: _Header(
        tracking: tracking,
        riderNumber: provider.riderNumber(tracking.requestId),
        sendingSos: provider.sendingSos,
        onBack: () => Navigator.of(context).maybePop(),
        onSos: () => _onSos(tracking),
      ),
    );

    // Several riders: the map gets the screen; the riders and the next
    // step sit in a dock, and a card slides up that rider's details.
    if (trip.isNotEmpty) {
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
                    top: MediaQuery.viewPaddingOf(context).top + 110,
                    bottom: 280,
                  ),
                ),
              ),
              Column(
                children: [
                  header,
                  // Empty: touches go through to the map.
                  const Spacer(),
                  _TripDock(
                    strip: TripRidersStrip(
                      riders: trip,
                      selectedId: tracking.requestId,
                      onSelect: (id) {
                        final rider = trip
                            .where((r) => r.requestId == id)
                            .firstOrNull;
                        if (rider != null) _openDetails(rider);
                      },
                      onDark: false,
                      opensDetails: true,
                    ),
                    tracking: tracking,
                    action: provider.driverAction,
                    busy: provider.busyAction != null,
                    canDropOff: provider.canDropOff,
                    metersToDropoff: provider.metersToDropoff,
                    onAction: _onDriverAction,
                  ),
                ],
              ),
            ],
          ),
        ),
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
                  top: MediaQuery.viewPaddingOf(context).top + 110,
                  bottom: 300,
                ),
              ),
            ),
            Column(
              children: [
                header,
                // Empty: touches go through to the map.
                const Spacer(),
                Flexible(
                  flex: 0,
                  child: _PeekDock(
                    tracking: tracking,
                    onOpen: _openDetails,
                    onMessage: onMessage,
                    onCall: onCall,
                    action: _ActionRow(
                      tracking: tracking,
                      action: provider.driverAction,
                      busy: provider.busyAction != null,
                      canDropOff: provider.canDropOff,
                      metersToDropoff: provider.metersToDropoff,
                      onAction: _onDriverAction,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// "Picked up at Home · 8:10 AM", "Ride started · 8:02 AM" or
/// "Pickup at Home · 8:00 AM".
String _rideStatusText(RideTracking t) {
  if (t.pickedUpAt case final at?) {
    return 'Picked up at ${t.pickup.label} · ${RideFormat.clock(at)}';
  }
  if (t.startedAt case final at?) {
    return 'Ride started · ${RideFormat.clock(at)}';
  }
  return 'Pickup at ${t.pickup.label} · ${RideFormat.clock(t.pickupAt)}';
}

/// Back + SOS, the headline and the status pill.
class _Header extends StatelessWidget {
  const _Header({
    required this.tracking,
    required this.sendingSos,
    required this.onBack,
    required this.onSos,
    this.riderNumber,
  });

  final RideTracking tracking;

  /// The shown rider's number on the trip, for the status pill.
  final int? riderNumber;
  final bool sendingSos;
  final VoidCallback onBack;
  final VoidCallback onSos;

  String get _pill {
    final number = riderNumber;
    final pill = _rideStatusText(tracking);
    return number == null ? pill : 'Rider $number · $pill';
  }

  @override
  Widget build(BuildContext context) {
    // No headline over the map ("… is on the way", "Heading to …",
    // "Driving … to …"): just back, SOS and the status pill.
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

/// Several riders: the bottom dock with a card per rider (tap for their
/// details) and the shown rider's next step.
class _TripDock extends StatelessWidget {
  const _TripDock({
    required this.strip,
    required this.tracking,
    required this.action,
    required this.busy,
    required this.canDropOff,
    required this.metersToDropoff,
    required this.onAction,
  });

  final Widget strip;
  final RideTracking tracking;
  final DriverRideAction? action;
  final bool busy;
  final bool canDropOff;
  final double? metersToDropoff;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: AppColors.screen,
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
        boxShadow: RideShadows.sheet,
      ),
      padding: EdgeInsets.only(top: 16, bottom: bottom > 16 ? bottom : 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          strip,
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _ActionRow(
              tracking: tracking,
              action: action,
              busy: busy,
              canDropOff: canDropOff,
              metersToDropoff: metersToDropoff,
              onAction: onAction,
              withName: true,
            ),
          ),
        ],
      ),
    );
  }
}

/// Top of a rider's details sheet: their number, name, status and close.
class _RiderHeader extends StatelessWidget {
  const _RiderHeader({
    required this.rider,
    required this.number,
    required this.onClose,
  });

  final RideTracking rider;
  final int number;
  final VoidCallback onClose;

  String get _status => switch (rider.tripState) {
    TripRiderState.waiting => 'Pickup at ${RideFormat.clock(rider.pickupAt)}',
    TripRiderState.headingThere => 'Heading to ${rider.pickup.label}',
    TripRiderState.onBoard => 'On board · to ${rider.destination.label}',
    TripRiderState.droppedOff => 'Dropped off',
    TripRiderState.closed => 'Cancelled',
  };

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: TripColors.of(number),
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.ink, width: 2),
            ),
            alignment: Alignment.center,
            child: Text(
              '$number',
              style: RideTextStyles.labelL.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Rider $number · ${rider.tripRiderName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RideTextStyles.labelL,
                ),
                const SizedBox(height: 2),
                Text(
                  _status,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RideTextStyles.bodyS,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Close',
            onPressed: onClose,
            style: IconButton.styleFrom(backgroundColor: AppColors.surface),
            icon: const Icon(
              Icons.keyboard_arrow_down_rounded,
              color: AppColors.ink,
            ),
          ),
        ],
      ),
    );
  }
}

/// The Ride Partner's next step: Navigate + "Picked up" / "Dropped off"
/// (with how far the drop-off still is). Nothing for the member who asked.
class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.tracking,
    required this.action,
    required this.busy,
    required this.canDropOff,
    required this.metersToDropoff,
    required this.onAction,
    this.withName = false,
  });

  final RideTracking tracking;
  final DriverRideAction? action;
  final bool busy;
  final bool canDropOff;
  final double? metersToDropoff;
  final VoidCallback onAction;

  /// "Picked up · Om" (several riders on the trip).
  final bool withName;

  @override
  Widget build(BuildContext context) {
    final next = action;
    if (next == null) return const SizedBox.shrink();
    final label = LiveTrackingSheet.actionLabel(next, tracking);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (next == DriverRideAction.complete && !canDropOff) ...[
          Text(
            LiveTrackingSheet.dropoffHint(metersToDropoff),
            textAlign: TextAlign.center,
            style: RideTextStyles.labelS,
          ),
          const SizedBox(height: 8),
        ],
        Row(
          children: [
            RideIconButton(
              icon: RideTrackingAssets.locationPin,
              semanticLabel: 'Navigate',
              background: AppColors.surface,
              onPressed: () =>
                  ExternalMapsLauncher.launchNavigation(tracking.nextStop),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: AppButton(
                label: withName ? '$label · ${tracking.tripRiderName}' : label,
                isLoading: busy,
                onPressed: onAction,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// One ride: the compact card at the bottom — ETA, route, the other
/// grown-up, the pick-up PIN and the next step. Tap it or drag it up for
/// the full details.
class _PeekDock extends StatelessWidget {
  const _PeekDock({
    required this.tracking,
    required this.onOpen,
    required this.onMessage,
    required this.onCall,
    required this.action,
  });

  final RideTracking tracking;
  final VoidCallback onOpen;
  final VoidCallback onMessage;
  final VoidCallback onCall;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final t = tracking;
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    final showPin = !t.isDriver && t.pickupPin != null && !t.pickedUp;
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: AppColors.screen,
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
        boxShadow: RideShadows.sheet,
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 10, 16, bottom > 16 ? bottom : 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Handle + summary: tap or drag up for the details.
            Semantics(
              button: true,
              label: 'Ride details',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onOpen,
                onVerticalDragEnd: (d) {
                  if ((d.primaryVelocity ?? 0) < -150) onOpen();
                },
                child: Column(
                  children: [
                    Container(
                      width: 40,
                      height: 5,
                      decoration: BoxDecoration(
                        color: AppColors.surfaceStrong,
                        borderRadius: BorderRadius.circular(
                          AppDimens.radiusPill,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: RideEta(tracking: t)),
                          const SizedBox(width: 16),
                          Expanded(child: RideRoute(tracking: t)),
                          const Icon(
                            Icons.keyboard_arrow_up_rounded,
                            color: AppColors.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            if (t.overdue()) ...[
              RideOverdueBanner(tracking: t),
              const SizedBox(height: 12),
            ],
            RidePersonRow(tracking: t, onMessage: onMessage, onCall: onCall),
            if (showPin) ...[
              const SizedBox(height: 12),
              PickupPinCard(pin: t.pickupPin!, driverName: t.driver?.firstName),
            ],
            const SizedBox(height: 14),
            action,
            Center(
              child: TextButton.icon(
                onPressed: onOpen,
                icon: const Icon(Icons.expand_less_rounded, size: 18),
                label: const Text('Ride details'),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Top of the one-ride details sheet: what's happening, and close.
class _DetailsTitle extends StatelessWidget {
  const _DetailsTitle({required this.tracking, required this.onClose});

  final RideTracking tracking;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Ride details', style: RideTextStyles.labelL),
                const SizedBox(height: 2),
                Text(
                  _rideStatusText(tracking),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RideTextStyles.bodyS,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Close',
            onPressed: onClose,
            style: IconButton.styleFrom(backgroundColor: AppColors.surface),
            icon: const Icon(
              Icons.keyboard_arrow_down_rounded,
              color: AppColors.ink,
            ),
          ),
        ],
      ),
    );
  }
}
