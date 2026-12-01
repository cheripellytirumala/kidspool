import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

import '../theme/app_assets.dart';
import '../theme/app_colors.dart';
import 'app_icon.dart';

/// Activity indicator: the RideHuddleAI loader animation
/// ([animation], Lottie, transparent) while work is in progress.
///
/// Timing, so it never flashes a single frame:
/// * it appears only after [delay] (fast calls show nothing),
/// * one loop takes [loop],
/// * [AppLoadingOverlay] keeps it up until that loop has played.
///
/// With reduced motion it holds still; if the file can't load, the lime app
/// mark gently pulses instead.
///
/// Use [AppLoader.glyph] inside small surfaces such as buttons, where only the
/// route glyph is shown in the given [color].
class AppLoader extends StatefulWidget {
  const AppLoader({
    super.key,
    this.size = 72,
    this.semanticsLabel = 'Loading',
    this.delay = defaultDelay,
  }) : color = null,
       _glyphOnly = false;

  const AppLoader.glyph({
    super.key,
    this.size = 26,
    this.color = AppColors.ink,
    this.semanticsLabel = 'Loading',
  }) : _glyphOnly = true,
       delay = Duration.zero;

  /// The loader animation (Lottie, 240×240; drawn at [loop] speed).
  static const String animation = 'assets/animations/loader.json';

  /// One full loop (the file's own 2 s, played faster).
  static const Duration loop = Duration(milliseconds: 1200);

  /// Calls that finish sooner never show a loader.
  static const Duration defaultDelay = Duration(milliseconds: 300);

  /// Wait before appearing (the space is kept, so nothing moves).
  final Duration delay;

  /// Edge length of the mark (or of the glyph in [AppLoader.glyph]).
  final double size;
  final Color? color;
  final String semanticsLabel;
  final bool _glyphOnly;

  @override
  State<AppLoader> createState() => _AppLoaderState();
}

class _AppLoaderState extends State<AppLoader> with TickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 850),
  )..repeat(reverse: true);

  /// Drives the Lottie animation: one loop per [AppLoader.loop].
  late final AnimationController _lottie = AnimationController(
    vsync: this,
    duration: AppLoader.loop,
  );

  late bool _visible = widget.delay <= Duration.zero;
  Timer? _delay;

  @override
  void initState() {
    super.initState();
    if (!_visible) {
      _delay = Timer(widget.delay, () {
        if (mounted) setState(() => _visible = true);
      });
    }
  }

  late final Animation<double> _t = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeInOut,
  );

  @override
  void dispose() {
    _delay?.cancel();
    _lottie.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    // The pulse is only for the button glyph; the full loader is Lottie.
    if (reduceMotion || !widget._glyphOnly) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }

    return Semantics(
      label: widget.semanticsLabel,
      liveRegion: true,
      child: ExcludeSemantics(
        child: widget._glyphOnly
            ? _buildGlyph()
            : _buildAnimation(animate: !reduceMotion),
      ),
    );
  }

  /// Same footprint as the old pulsing mark (size × 1.3), so no screen
  /// layout moves.
  Widget _buildAnimation({required bool animate}) {
    final box = widget.size * 1.3;
    if (!_visible) return SizedBox.square(dimension: box);
    if (animate && !_lottie.isAnimating) {
      _lottie.repeat();
    } else if (!animate) {
      _lottie.stop();
    }
    return SizedBox.square(
      dimension: box,
      child: Lottie.asset(
        AppLoader.animation,
        controller: _lottie,
        width: box,
        height: box,
        fit: BoxFit.contain,
        frameRate: FrameRate.max,
        errorBuilder: (_, _, _) => _buildMark(),
      ),
    );
  }

  Widget _buildGlyph() {
    return FadeTransition(
      opacity: Tween<double>(begin: 1, end: 0.35).animate(_t),
      child: AppIcon(
        AppAssets.logoGlyph,
        size: widget.size,
        color: widget.color,
      ),
    );
  }

  Widget _buildMark() {
    // Proportions of the Figma "Mark": 104px square, 36px radius, 56px glyph.
    final size = widget.size;
    final radius = size * 36 / 104;
    final glyph = size * 56 / 104;

    return SizedBox.square(
      dimension: size * 1.3, // room for the glow
      child: Center(
        child: AnimatedBuilder(
          animation: _t,
          builder: (context, child) {
            final t = _t.value;
            return Transform.scale(
              scale: 1 - 0.08 * t,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: AppColors.lime,
                  borderRadius: BorderRadius.circular(radius),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.lime.withValues(alpha: 0.45 - 0.25 * t),
                      offset: Offset(0, size * 8 / 104),
                      blurRadius: size * 24 / 104,
                      spreadRadius: -2,
                    ),
                  ],
                ),
                child: child,
              ),
            );
          },
          child: SizedBox.square(
            dimension: size,
            child: Center(child: AppIcon(AppAssets.logoGlyph, size: glyph)),
          ),
        ),
      ),
    );
  }
}

/// Shows a centered [AppLoader] over [child] while [isLoading] is true, on
/// a dim backdrop. The page stays visible (dimmed) underneath and touches
/// are blocked so actions can't be repeated.
///
/// Timing: the loader appears only if the work takes longer than
/// [AppLoader.defaultDelay] (touches are blocked from the start anyway), and
/// once it's up it stays until one full [AppLoader.loop] has played — so it
/// never flashes a single frame.
class AppLoadingOverlay extends StatefulWidget {
  const AppLoadingOverlay({
    super.key,
    required this.isLoading,
    required this.child,
    this.message,
    this.dark = false,
  });

  final bool isLoading;
  final Widget child;

  /// Optional line shown under the loader, e.g. "Saving…".
  final String? message;

  /// Use on dark screens (camera, splash) so the message pill matches.
  final bool dark;

  /// Dim behind the loader on every screen.
  static const Color scrimColor = Color(0x59000000); // black 35%

  @override
  State<AppLoadingOverlay> createState() => _AppLoadingOverlayState();
}

class _AppLoadingOverlayState extends State<AppLoadingOverlay> {
  bool _shown = false;

  /// One full loop has played since the loader appeared.
  bool _loopDone = false;
  Timer? _showTimer;
  Timer? _loopTimer;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(AppLoadingOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isLoading != widget.isLoading) _sync();
  }

  @override
  void dispose() {
    _showTimer?.cancel();
    _loopTimer?.cancel();
    super.dispose();
  }

  void _sync() {
    if (widget.isLoading) {
      if (!_shown) {
        _showTimer ??= Timer(AppLoader.defaultDelay, () {
          _showTimer = null;
          if (!mounted || !widget.isLoading) return;
          setState(() {
            _shown = true;
            _loopDone = false;
          });
          // When the first loop ends: hide then if the work is done.
          _loopTimer?.cancel();
          _loopTimer = Timer(AppLoader.loop, () {
            _loopTimer = null;
            _loopDone = true;
            _hideIfDone();
          });
        });
      }
      return;
    }
    // Done before the loader appeared: it never shows.
    _showTimer?.cancel();
    _showTimer = null;
    _hideIfDone();
  }

  /// Hides once the work is done AND one loop has played.
  void _hideIfDone() {
    if (!mounted || widget.isLoading || !_shown || !_loopDone) return;
    setState(() => _shown = false);
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          // Blocks taps while working, even before the loader shows (so an
          // action can't be sent twice); lets them through otherwise.
          child: AbsorbPointer(
            absorbing: widget.isLoading || _shown,
            child: AnimatedOpacity(
              opacity: _shown ? 1 : 0,
              duration: const Duration(milliseconds: 180),
              child: _shown
                  ? ColoredBox(
                      // Dims the page and blocks taps while working.
                      color: AppLoadingOverlay.scrimColor,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // The overlay already waited: no second delay.
                            const AppLoader(delay: Duration.zero),
                            if (message != null) ...[
                              const SizedBox(height: 8),
                              _MessagePill(message: message, dark: widget.dark),
                            ],
                          ],
                        ),
                      ),
                    )
                  : const SizedBox.expand(),
            ),
          ),
        ),
      ],
    );
  }
}

/// Keeps the loading message readable on any background without a scrim.
class _MessagePill extends StatelessWidget {
  const _MessagePill({required this.message, required this.dark});

  final String message;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: dark ? AppColors.ink : AppColors.screen,
        borderRadius: BorderRadius.circular(999),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1F000000),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Text(
          message,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: dark ? AppColors.textOnDark : AppColors.textPrimary,
          ),
        ),
      ),
    );
  }
}
