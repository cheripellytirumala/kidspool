import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../common/core/constants/app_constants.dart';
import '../../../common/core/services/store_launcher.dart';
import '../../../common/presentation/state/view_state.dart';
import '../../../common/presentation/theme/app_colors.dart';
import '../../../common/presentation/theme/app_text_styles.dart';
import '../providers/app_version_provider.dart';
import '../../../common/presentation/theme/app_system_ui.dart';

/// S01 · Splash. Plays the RideHuddleAI intro ([animation]) full screen while
/// it checks the app version, then continues to sign-in or back to where a
/// signed-in user left off.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  /// The intro (Ridehuddleai connect 2s HD v2, new brand: navy + green on
  /// white): a car does its pickups while the circle connects, ending on the
  /// green pin logo with "Ridehuddleai · Ride with your circle" by the gate,
  /// then fades out. 720×1280, 100 frames × 20 ms = 2 s, loops.
  static const String animation = 'assets/images/splash.gif';

  /// The animation's background, white (also the native launch screen's,
  /// so the hand-off from the OS splash is seamless).
  static const Color background = AppColors.screen;

  /// Mandatory update: opens the store listing.
  static const Key updateNowKey = Key('splash_update_now');

  /// The app moves on once this frame of [animation] has been shown: 1.86 s
  /// in, the last frame with the pin logo, name and tagline fully on screen
  /// (held still from frame 85), just before the fade. Counted from frames
  /// actually displayed, so a slow start or a slow phone never cuts the
  /// ending off.
  static const int introEndFrame = 93;

  /// Used instead of frame counting if the animation can't be shown.
  static const Duration introLength = Duration(milliseconds: 1860);

  /// Never wait longer than this for the intro (e.g. a very slow decoder).
  static const Duration maximumDisplay = Duration(seconds: 6);

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  late final AppVersionProvider _provider;

  @override
  void initState() {
    super.initState();
    _provider = context.read<AppVersionProvider>()
      ..addListener(_onStatusChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_provider.status.isInitial) _provider.fetchAppVersion();
      _onStatusChanged();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_introStream != null) return;
    // Same provider and configuration as the Image below, so this listens
    // to the very frames being shown.
    _introStream = const AssetImage(
      SplashScreen.animation,
    ).resolve(createLocalImageConfiguration(context));
    _introListener = ImageStreamListener(_onIntroFrame, onError: _onIntroError);
    _introStream!.addListener(_introListener!);
    _introCap = Timer(SplashScreen.maximumDisplay, _finishIntro);
  }

  @override
  void dispose() {
    _provider.removeListener(_onStatusChanged);
    _stopWatchingIntro();
    _introCap?.cancel();
    _introFallback?.cancel();
    super.dispose();
  }

  // The intro plays up to [SplashScreen.introEndFrame] before moving on. A
  // slower version check keeps it looping, as the loading indicator.
  final Completer<void> _introPlayed = Completer<void>();
  ImageStream? _introStream;
  ImageStreamListener? _introListener;
  Timer? _introCap;
  Timer? _introFallback;
  int _framesShown = 0;
  bool _leaving = false;

  void _onIntroFrame(ImageInfo frame, bool synchronousCall) {
    frame.dispose();
    _framesShown++;
    if (_framesShown > SplashScreen.introEndFrame) _finishIntro();
  }

  /// Animation missing or undecodable: fall back to the clock.
  void _onIntroError(Object error, StackTrace? stackTrace) {
    _stopWatchingIntro();
    _introFallback ??= Timer(SplashScreen.introLength, _finishIntro);
  }

  void _finishIntro() {
    _stopWatchingIntro();
    _introCap?.cancel();
    _introFallback?.cancel();
    if (!_introPlayed.isCompleted) _introPlayed.complete();
  }

  void _stopWatchingIntro() {
    final listener = _introListener;
    if (listener != null) _introStream?.removeListener(listener);
    _introListener = null;
  }

  Future<void> _onStatusChanged() async {
    if (!mounted || _leaving || !_provider.status.isSuccess) return;
    // Mandatory update: stay here, the footer shows the Update button.
    if (_provider.isUpdateRequired) return;
    _leaving = true;
    await _introPlayed.future;
    if (!mounted) return;
    // Flexible update: offer it once per launch, then carry on either way.
    if (_provider.isUpdateAvailable) {
      await _offerUpdate();
      if (!mounted) return;
    }
    Navigator.of(context).pushReplacementNamed(_provider.nextRoute);
  }

  Future<void> _offerUpdate() async {
    final version = _provider.appVersion;
    if (version == null) return;
    final update = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _OptionalUpdateDialog(
        message: version.message,
        latestVersion: version.latestVersion,
      ),
    );
    if (update == true) await StoreLauncher.open(version.storeUrl);
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AppVersionProvider>();

    return AnnotatedRegion<SystemUiOverlayStyle>(
      // Light background: dark status bar icons.
      value: AppSystemUi.dark,
      child: Scaffold(
        backgroundColor: SplashScreen.background,
        body: Stack(
          fit: StackFit.expand,
          children: [
            Semantics(
              label:
                  'RideHuddleAI. Rides you can trust, from members you know.',
              image: true,
              excludeSemantics: true,
              child: Image.asset(
                SplashScreen.animation,
                // Fills any phone; taller screens trim the sides evenly.
                fit: BoxFit.cover,
                alignment: Alignment.center,
                gaplessPlayback: true,
                filterQuality: FilterQuality.medium,
                // Missing asset (e.g. a test build): just the background.
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
            Positioned(
              left: 24,
              right: 24,
              bottom: 0,
              child: SafeArea(
                top: false,
                minimum: const EdgeInsets.only(bottom: 16),
                child: _Footer(provider: provider),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Version, plus the update / retry messages when there are any — on a dark
/// pill so they read over the animation.
class _Footer extends StatelessWidget {
  const _Footer({required this.provider});

  final AppVersionProvider provider;

  @override
  Widget build(BuildContext context) {
    final message = provider.isUpdateRequired || provider.status.isFailure;
    return Center(
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: 14,
          vertical: message ? 12 : 4,
        ),
        decoration: BoxDecoration(
          color: AppColors.ink.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(message ? 20 : 999),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (provider.isUpdateRequired) ...[
              Text(
                provider.appVersion?.message ?? '',
                textAlign: TextAlign.center,
                style: AppTextStyles.bodyL.copyWith(
                  color: AppColors.textOnDark,
                ),
              ),
              const SizedBox(height: 4),
              TextButton(
                key: SplashScreen.updateNowKey,
                onPressed: () =>
                    StoreLauncher.open(provider.appVersion?.storeUrl ?? ''),
                child: Text(
                  'Update now',
                  style: AppTextStyles.label.copyWith(color: AppColors.lime),
                ),
              ),
              const SizedBox(height: 4),
            ],
            if (provider.status.isFailure) ...[
              Text(
                provider.errorMessage ?? '',
                textAlign: TextAlign.center,
                style: AppTextStyles.caption.copyWith(
                  color: AppColors.textOnDark,
                ),
              ),
              TextButton(
                onPressed: provider.fetchAppVersion,
                child: Text(
                  'Try again',
                  style: AppTextStyles.label.copyWith(color: AppColors.lime),
                ),
              ),
            ],
            Text(
              'v${AppConstants.appDisplayVersion}',
              style: AppTextStyles.caption.copyWith(
                color: AppColors.textOnDarkMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Flexible update: "Update" (pops true) or "Not now" (pops false).
class _OptionalUpdateDialog extends StatelessWidget {
  const _OptionalUpdateDialog({
    required this.message,
    required this.latestVersion,
  });

  final String message;
  final String latestVersion;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Update available', style: AppTextStyles.title),
      content: Text(
        latestVersion.isEmpty ? message : '$message\n\nVersion $latestVersion',
        style: AppTextStyles.body,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(
            'Not now',
            style: AppTextStyles.label.copyWith(color: AppColors.textSecondary),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(
            'Update',
            style: AppTextStyles.label.copyWith(color: AppColors.textPrimary),
          ),
        ),
      ],
    );
  }
}
