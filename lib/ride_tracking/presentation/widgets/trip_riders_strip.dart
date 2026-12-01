import 'package:flutter/material.dart';

import '../../../common/presentation/theme/app_colors.dart';
import '../../core/utils/ride_format.dart';
import '../../domain/entities/ride_tracking.dart';
import 'ride_styles.dart';

/// One colour per rider on a Ride Partner's trip: the card badge and the
/// rider's pins on the map share it.
abstract final class TripColors {
  static const List<Color> _palette = [
    AppColors.lime,
    Color(0xFF5AC8FA), // sky
    Color(0xFFFF8A65), // coral
    Color(0xFFB39DFF), // violet
    Color(0xFFFFD54F), // amber
    Color(0xFF4DD0B5), // teal
  ];

  /// Colour of rider number [number] (1-based).
  static Color of(int number) => _palette[(number - 1) % _palette.length];
}

/// Where a rider is on the trip, for the cards and the map.
enum TripRiderState { waiting, headingThere, onBoard, droppedOff, closed }

extension TripRiderStateX on RideTracking {
  TripRiderState get tripState {
    if (completed) return TripRiderState.droppedOff;
    if (closed) return TripRiderState.closed;
    if (pickedUp) return TripRiderState.onBoard;
    if (started) return TripRiderState.headingThere;
    return TripRiderState.waiting;
  }

  /// "Emma & Noah", or the member who asked when no rider names came.
  String get tripRiderName =>
      RideFormat.names(kidNames, fallback: parent?.firstName ?? 'Rider');
}

/// "YOUR TRIP · 3 riders" and one card per rider (number, name, status).
/// Tapping a card shows that rider: their actions, route and contact. The
/// shown rider's card is scrolled into view (small phones fit about two).
class TripRidersStrip extends StatefulWidget {
  const TripRidersStrip({
    super.key,
    required this.riders,
    required this.selectedId,
    required this.onSelect,
    this.onDark = true,
    this.inset = 16,
  });

  /// Side padding of the cards (the caption gets 8 more).
  final double inset;

  /// Every rider on the trip, in pick-up order (number = index + 1).
  final List<RideTracking> riders;
  final String? selectedId;
  final ValueChanged<String> onSelect;

  /// Over the dark live header (white text) or on a white screen.
  final bool onDark;

  static const double cardWidth = 172;
  static const double gap = 8;

  @override
  State<TripRidersStrip> createState() => _TripRidersStripState();
}

class _TripRidersStripState extends State<TripRidersStrip> {
  final ScrollController _scroll = ScrollController();

  List<RideTracking> get riders => widget.riders;
  double get inset => widget.inset;
  bool get onDark => widget.onDark;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _reveal(animate: false),
    );
  }

  @override
  void didUpdateWidget(TripRidersStrip old) {
    super.didUpdateWidget(old);
    if (old.selectedId != widget.selectedId) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Centres the shown rider's card.
  void _reveal({bool animate = true}) {
    if (!mounted || !_scroll.hasClients) return;
    final i = riders.indexWhere((r) => r.requestId == widget.selectedId);
    if (i < 0) return;
    final position = _scroll.position;
    const step = TripRidersStrip.cardWidth + TripRidersStrip.gap;
    final target =
        (inset +
                i * step -
                (position.viewportDimension - TripRidersStrip.cardWidth) / 2)
            .clamp(position.minScrollExtent, position.maxScrollExtent);
    if (animate) {
      _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    } else {
      _scroll.jumpTo(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    final onBoard = riders
        .where((r) => r.tripState == TripRiderState.onBoard)
        .length;
    final left = riders
        .where(
          (r) =>
              r.tripState != TripRiderState.droppedOff &&
              r.tripState != TripRiderState.closed,
        )
        .length;
    final summary = [
      if (onBoard > 0) '$onBoard on board',
      if (left > 0) '$left to go' else 'all dropped off',
    ].join(' · ');
    final caption = RideTextStyles.labelS.copyWith(
      color: onDark ? AppColors.textOnDarkMuted : AppColors.textSecondary,
      letterSpacing: 0.6,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          // Over the live map (light or dark): on a dark pill so it reads.
          child: DecoratedBox(
            decoration: onDark
                ? BoxDecoration(
                    color: AppColors.ink.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(999),
                  )
                : const BoxDecoration(),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: onDark ? 12 : 8,
                vertical: onDark ? 6 : 0,
              ),
              child: Row(
                children: [
                  Text('YOUR TRIP · ${riders.length} RIDERS', style: caption),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      summary.toUpperCase(),
                      style: caption,
                      textAlign: TextAlign.right,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          // 74 card + room for its shadow.
          height: 90,
          child: ListView.separated(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.fromLTRB(inset, 2, inset, 14),
            itemCount: riders.length,
            separatorBuilder: (_, _) =>
                const SizedBox(width: TripRidersStrip.gap),
            itemBuilder: (context, i) {
              final r = riders[i];
              return _RiderCard(
                number: i + 1,
                rider: r,
                selected: r.requestId == widget.selectedId,
                onTap: () => widget.onSelect(r.requestId),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _RiderCard extends StatelessWidget {
  const _RiderCard({
    required this.number,
    required this.rider,
    required this.selected,
    required this.onTap,
  });

  final int number;
  final RideTracking rider;
  final bool selected;
  final VoidCallback onTap;

  (String, Color) get _status => switch (rider.tripState) {
    TripRiderState.waiting => (
      RideFormat.clock(rider.pickupAt),
      AppColors.textSecondary,
    ),
    TripRiderState.headingThere => ('Heading there', const Color(0xFFE59400)),
    TripRiderState.onBoard => ('On board', AppColors.available),
    TripRiderState.droppedOff => ('Dropped off', AppColors.textSecondary),
    TripRiderState.closed => ('Cancelled', AppColors.danger),
  };

  @override
  Widget build(BuildContext context) {
    final color = TripColors.of(number);
    final done =
        rider.tripState == TripRiderState.droppedOff ||
        rider.tripState == TripRiderState.closed;
    final (status, statusColor) = _status;
    final radius = BorderRadius.circular(20);
    return Semantics(
      button: true,
      selected: selected,
      label: 'Rider $number, ${rider.tripRiderName}, $status',
      excludeSemantics: true,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        opacity: done && !selected ? 0.6 : 1,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: TripRidersStrip.cardWidth,
          decoration: BoxDecoration(
            color: selected ? AppColors.limeTint : AppColors.screen,
            borderRadius: radius,
            border: Border.all(
              color: selected ? AppColors.ink : Colors.transparent,
              width: 2,
            ),
            boxShadow: RideShadows.float,
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              borderRadius: radius,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
                child: Row(
                  children: [
                    _Badge(number: number, color: color, done: done),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            rider.tripRiderName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: RideTextStyles.labelL,
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: statusColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  status,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: RideTextStyles.labelS.copyWith(
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The rider's number on their colour (a tick once dropped off).
class _Badge extends StatelessWidget {
  const _Badge({required this.number, required this.color, required this.done});

  final int number;
  final Color color;
  final bool done;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: done ? AppColors.surface : color,
        shape: BoxShape.circle,
        border: Border.all(color: AppColors.ink, width: 2),
      ),
      alignment: Alignment.center,
      child: done
          ? const Icon(Icons.check_rounded, size: 20, color: AppColors.ink)
          : Text(
              '$number',
              style: RideTextStyles.labelL.copyWith(
                color: AppColors.ink,
                fontWeight: FontWeight.w700,
              ),
            ),
    );
  }
}
