import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../common/core/constants/app_constants.dart';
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

  /// The intro: the route line draws itself, becomes the app icon with
  /// "RideHuddleAI", then cars drive along the road. 360×640, 4 s, loops.
  static const String animation = 'assets/images/splash.gif';

  /// The animation's background (also the native launch screen's, so the
  /// hand-off from the OS splash is seamless).
  static const Color background = Color(0xFFBEF32D);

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
  void dispose() {
    _provider.removeListener(_onStatusChanged);
    super.dispose();
  }

  /// The intro plays through once before moving on (50 frames × 80 ms). A
  /// slower version check keeps it looping, as the loading indicator.
  static const Duration minimumDisplay = Duration(milliseconds: 4000);

  final Stopwatch _shown = Stopwatch()..start();
  bool _leaving = false;

  Future<void> _onStatusChanged() async {
    if (!mounted || _leaving || !_provider.status.isSuccess) return;
    if (_provider.isUpdateRequired) return; // Stay here: update message.
    _leaving = true;
    final wait = minimumDisplay - _shown.elapsed;
    if (wait > Duration.zero) await Future<void>.delayed(wait);
    if (!mounted) return;
    Navigator.of(context).pushReplacementNamed(_provider.nextRoute);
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
              const SizedBox(height: 8),
              SelectableText(
                provider.appVersion?.storeUrl ?? '',
                textAlign: TextAlign.center,
                style: AppTextStyles.caption.copyWith(color: AppColors.lime),
              ),
              const SizedBox(height: 12),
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
