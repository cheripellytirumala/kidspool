import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../../common/core/di/injection_container.dart';
import '../../../common/core/services/external_maps_launcher.dart';
import '../../../common/core/services/maps_availability.dart';
import '../../../common/presentation/theme/app_colors.dart';
import '../../../common/presentation/theme/app_text_styles.dart';
import '../../../ride_tracking/data/route_service.dart';
import '../../../ride_tracking/domain/entities/ride_tracking.dart'
    show GeoPoint;
import '../../domain/entities/ride_request.dart';

/// A ride's trip at a glance — for a Ride Partner deciding if it's on their
/// way, and in the chat's ride details: a zoomable map of the pick-up →
/// drop-off drive (and the Ride Partner's home), both addresses, and the
/// distances.
class RequestRouteCard extends StatelessWidget {
  const RequestRouteCard({
    super.key,
    required this.route,
    required this.pickupLabel,
    required this.dropoffLabel,
    this.toPickupMiles,
  });

  final RequestRoute route;
  final String pickupLabel;
  final String dropoffLabel;

  /// From the Ride Partner's home to the pick-up.
  final double? toPickupMiles;

  static String _miles(double m) => '${m.toStringAsFixed(1)} mi';

  @override
  Widget build(BuildContext context) {
    final r = route;
    final stats = [
      if (toPickupMiles case final m?) (_miles(m), 'Your home\nto pickup'),
      if (r.tripMiles case final m? when m > 0)
        (_miles(m), 'Pickup to\ndrop-off'),
      if (r.dropoffFromYouMiles case final m?)
        (_miles(m), 'Drop-off to\nyour home'),
    ];
    final pickup = r.pickup;
    final dropoff = r.dropoff;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (r.hasMap) SizedBox(height: 220, child: _RouteMap(route: r)),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Stop(
                  color: _RouteMap.pickupColor,
                  title: 'Pickup · $pickupLabel',
                  address: r.pickupAddress,
                  showLine: true,
                ),
                _Stop(
                  color: _RouteMap.dropoffColor,
                  title: 'Drop-off · $dropoffLabel',
                  address: r.dropoffAddress,
                ),
                if (stats.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: AppColors.screen,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        for (final (i, s) in stats.indexed) ...[
                          if (i > 0)
                            Container(
                              width: 1,
                              height: 32,
                              color: AppColors.borderSubtle,
                            ),
                          Expanded(
                            child: _Stat(value: s.$1, label: s.$2),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                if (pickup != null && dropoff != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => ExternalMapsLauncher.launchDirections(
                        pickup,
                        dropoff,
                      ),
                      icon: const Icon(Icons.directions_rounded, size: 20),
                      label: const Text('Open route in Maps'),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.ink,
                        padding: EdgeInsets.zero,
                        textStyle: AppTextStyles.label.copyWith(fontSize: 14),
                      ),
                    ),
                  )
                else
                  const SizedBox(height: 10),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A coloured dot, the stop's name and its address; [showLine] joins it
/// to the next stop.
class _Stop extends StatelessWidget {
  const _Stop({
    required this.color,
    required this.title,
    this.address,
    this.showLine = false,
  });

  final Color color;
  final String title;
  final String? address;
  final bool showLine;

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 14,
            child: Column(
              children: [
                const SizedBox(height: 4),
                Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: Border.all(color: AppColors.ink, width: 1.5),
                  ),
                ),
                if (showLine)
                  Expanded(
                    child: Container(
                      width: 2,
                      margin: const EdgeInsets.symmetric(vertical: 3),
                      color: AppColors.surfaceStrong,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: showLine ? 14 : 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.label.copyWith(fontSize: 15),
                  ),
                  if (address != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      address!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.caption,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '${label.replaceAll('\n', ' ')}: $value',
      excludeSemantics: true,
      child: Column(
        children: [
          Text(value, style: AppTextStyles.label),
          const SizedBox(height: 2),
          Text(
            label,
            textAlign: TextAlign.center,
            style: AppTextStyles.caption.copyWith(fontSize: 11, height: 1.2),
          ),
        ],
      ),
    );
  }
}

/// The drive on a map: green pick-up, red drop-off, blue home, and the
/// road route between them (dashed straight line until it loads). Pinch to
/// zoom and drag — also inside a scrolling page. Inline it has ⤢ (full
/// screen) and ⌖ (whole route again).
class _RouteMap extends StatefulWidget {
  const _RouteMap({required this.route, this.fullScreen = false});

  final RequestRoute route;
  final bool fullScreen;

  static const Color pickupColor = AppColors.lime;
  static const Color dropoffColor = Color(0xFFFF6B5B);
  static const Color homeColor = Color(0xFF4FA3FF);

  @override
  State<_RouteMap> createState() => _RouteMapState();
}

class _RouteMapState extends State<_RouteMap> {
  bool? _available;
  List<GeoPoint> _road = const [];

  /// The Ride Partner's drive from home to the pick-up (road route).
  List<GeoPoint> _homeLeg = const [];
  GoogleMapController? _controller;

  GeoPoint get _pickup => widget.route.pickup!;
  GeoPoint get _dropoff => widget.route.dropoff!;

  @override
  void initState() {
    super.initState();
    MapsAvailability.isNativeMapConfigured().then((ok) {
      if (!mounted) return;
      setState(() => _available = ok);
      if (ok) _loadRoad();
    });
  }

  Future<void> _loadRoad() async {
    if (!sl.isRegistered<RouteService>()) return;
    final service = sl<RouteService>();
    final home = widget.route.home;
    final (ride, leg) = await (
      service.routes(from: _pickup, to: _dropoff),
      home == null
          ? Future.value(const <List<GeoPoint>>[])
          : service.routes(from: home, to: _pickup),
    ).wait;
    if (!mounted) return;
    setState(() {
      if (ride.isNotEmpty && ride.first.length >= 2) _road = ride.first;
      if (leg.isNotEmpty && leg.first.length >= 2) _homeLeg = leg.first;
    });
    _fit(animate: false);
  }

  static LatLng _ll(GeoPoint p) => LatLng(p.latitude, p.longitude);

  /// Frames the pick-up, drop-off, home and route.
  void _fit({bool animate = true}) {
    final c = _controller;
    if (c == null) return;
    final points = [
      _pickup,
      _dropoff,
      ?widget.route.home,
      ..._road,
      ..._homeLeg,
    ];
    var s = points.first.latitude, n = s;
    var w = points.first.longitude, e = w;
    for (final p in points) {
      if (p.latitude < s) s = p.latitude;
      if (p.latitude > n) n = p.latitude;
      if (p.longitude < w) w = p.longitude;
      if (p.longitude > e) e = p.longitude;
    }
    final update = CameraUpdate.newLatLngBounds(
      LatLngBounds(southwest: LatLng(s, w), northeast: LatLng(n, e)),
      widget.fullScreen ? 72 : 40,
    );
    if (animate) {
      c.animateCamera(update);
    } else {
      c.moveCamera(update);
    }
  }

  void _openFullScreen() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _RouteMapPage(route: widget.route),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_available != true) {
      return _MapPlaceholder(loading: _available == null);
    }
    final home = widget.route.home;
    final map = GoogleMap(
      initialCameraPosition: CameraPosition(
        target: LatLng(
          (_pickup.latitude + _dropoff.latitude) / 2,
          (_pickup.longitude + _dropoff.longitude) / 2,
        ),
        zoom: 12,
      ),
      onMapCreated: (c) {
        _controller = c;
        // After the first layout, so the bounds fit the real size.
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _fit(animate: false),
        );
      },
      // The map takes pinch / drag even inside a scrolling page.
      gestureRecognizers: {
        Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
      },
      rotateGesturesEnabled: false,
      tiltGesturesEnabled: false,
      zoomControlsEnabled: widget.fullScreen,
      myLocationButtonEnabled: false,
      mapToolbarEnabled: false,
      compassEnabled: false,
      padding: widget.fullScreen
          ? EdgeInsets.only(
              top: MediaQuery.viewPaddingOf(context).top + 56,
              bottom: 140,
            )
          : EdgeInsets.zero,
      markers: {
        Marker(
          markerId: const MarkerId('pickup'),
          position: _ll(_pickup),
          icon: BitmapDescriptor.defaultMarkerWithHue(
            BitmapDescriptor.hueGreen,
          ),
          infoWindow: const InfoWindow(title: 'Pickup'),
        ),
        Marker(
          markerId: const MarkerId('dropoff'),
          position: _ll(_dropoff),
          icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
          infoWindow: const InfoWindow(title: 'Drop-off'),
        ),
        if (home != null)
          Marker(
            markerId: const MarkerId('home'),
            position: _ll(home),
            icon: BitmapDescriptor.defaultMarkerWithHue(
              BitmapDescriptor.hueAzure,
            ),
            infoWindow: const InfoWindow(title: 'Your home'),
          ),
      },
      polylines: {
        // Your home → pickup: the drive before the ride (blue).
        if (home != null)
          Polyline(
            polylineId: const PolylineId('home-leg'),
            points: [
              for (final p in _homeLeg.isEmpty ? [home, _pickup] : _homeLeg)
                _ll(p),
            ],
            color: _RouteMap.homeColor,
            width: 4,
            patterns: _homeLeg.isEmpty
                ? [PatternItem.dash(12), PatternItem.gap(10)]
                : const [],
          ),
        // The ride itself: pickup → drop-off (on top).
        Polyline(
          polylineId: const PolylineId('route'),
          zIndex: 1,
          points: [
            for (final p in _road.isEmpty ? [_pickup, _dropoff] : _road) _ll(p),
          ],
          color: AppColors.ink,
          width: 5,
          // Straight line until the road route loads.
          patterns: _road.isEmpty
              ? [PatternItem.dash(16), PatternItem.gap(10)]
              : const [],
        ),
      },
    );
    return Stack(
      children: [
        Positioned.fill(child: map),
        Positioned(
          right: 10,
          bottom: widget.fullScreen ? 150 : 10,
          child: Column(
            children: [
              if (!widget.fullScreen) ...[
                _MapButton(
                  icon: Icons.open_in_full_rounded,
                  tooltip: 'Full-screen map',
                  onPressed: _openFullScreen,
                ),
                const SizedBox(height: 8),
              ],
              _MapButton(
                icon: Icons.center_focus_strong_rounded,
                tooltip: 'Show the whole route',
                onPressed: _fit,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MapButton extends StatelessWidget {
  const _MapButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.screen,
      shape: const CircleBorder(),
      elevation: 3,
      shadowColor: Colors.black26,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, size: 20, color: AppColors.ink),
      ),
    );
  }
}

/// The route map on the whole screen: back, the legend and Open in Maps.
class _RouteMapPage extends StatelessWidget {
  const _RouteMapPage({required this.route});

  final RequestRoute route;

  @override
  Widget build(BuildContext context) {
    final pickup = route.pickup!;
    final dropoff = route.dropoff!;
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    return Scaffold(
      backgroundColor: AppColors.surfaceStrong,
      // Every child positioned, so the Stack takes the whole screen (a
      // loose child would shrink it to the back button's size).
      body: Stack(
        children: [
          Positioned.fill(child: _RouteMap(route: route, fullScreen: true)),
          Positioned(
            top: 0,
            left: 0,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: _MapButton(
                  icon: Icons.arrow_back_rounded,
                  tooltip: 'Back',
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: bottom + 16,
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
              decoration: BoxDecoration(
                color: AppColors.screen,
                borderRadius: BorderRadius.circular(20),
                boxShadow: const [
                  BoxShadow(color: Colors.black26, blurRadius: 16),
                ],
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 6,
                      children: [
                        const _Legend(
                          color: _RouteMap.pickupColor,
                          label: 'Pickup',
                        ),
                        const _Legend(
                          color: _RouteMap.dropoffColor,
                          label: 'Drop-off',
                        ),
                        if (route.home != null)
                          const _Legend(
                            color: _RouteMap.homeColor,
                            label: 'Your home → pickup',
                          ),
                      ],
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () =>
                        ExternalMapsLauncher.launchDirections(pickup, dropoff),
                    icon: const Icon(Icons.directions_rounded, size: 20),
                    label: const Text('Open in Maps'),
                    style: TextButton.styleFrom(foregroundColor: AppColors.ink),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.ink),
          ),
        ),
        const SizedBox(width: 6),
        Text(label, style: AppTextStyles.caption),
      ],
    );
  }
}

/// No native map (no key / tests): a calm placeholder with the legend.
class _MapPlaceholder extends StatelessWidget {
  const _MapPlaceholder({required this.loading});

  final bool loading;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColors.surfaceStrong,
      child: Center(
        child: loading
            ? const SizedBox.shrink()
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.map_outlined,
                    size: 32,
                    color: AppColors.textSecondary,
                  ),
                  const SizedBox(height: 6),
                  Text('Pickup → Drop-off', style: AppTextStyles.caption),
                ],
              ),
      ),
    );
  }
}
