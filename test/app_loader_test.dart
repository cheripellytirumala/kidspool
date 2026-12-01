import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kidspool/common/presentation/widgets/app_loader.dart';
import 'package:lottie/lottie.dart';

/// The loader is the RideHuddleAI Lottie animation; the button glyph stays
/// code-drawn (it takes the button's colour). Timing: nothing for fast calls,
/// and once it's up the overlay plays one full loop.
void main() {
  testWidgets('full loader: waits, then plays the animation (same footprint)', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Center(child: AppLoader(size: 100))),
    );
    // Space kept, nothing drawn yet.
    expect(find.byType(LottieBuilder), findsNothing);
    expect(tester.getSize(find.byType(AppLoader)), const Size(130, 130));
    expect(find.bySemanticsLabel('Loading'), findsOneWidget);

    await tester.pump(AppLoader.defaultDelay);
    final lottie = tester.widget<LottieBuilder>(find.byType(LottieBuilder));
    expect((lottie.lottie as AssetLottie).assetName, AppLoader.animation);
    expect(
      (lottie.controller! as AnimationController).duration,
      AppLoader.loop,
    );
    expect(tester.getSize(find.byType(AppLoader)), const Size(130, 130));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('button glyph is not the animation', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Center(child: AppLoader.glyph())),
    );
    await tester.pump(AppLoader.defaultDelay);
    expect(find.byType(LottieBuilder), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reduced motion: the animation holds still', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Center(child: AppLoader(delay: Duration.zero)),
        ),
      ),
    );
    final lottie = tester.widget<LottieBuilder>(find.byType(LottieBuilder));
    expect(lottie.controller!.isAnimating, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  group('overlay timing', () {
    Widget overlay(bool loading, {VoidCallback? onTap}) => MaterialApp(
      home: AppLoadingOverlay(
        isLoading: loading,
        child: Center(
          child: TextButton(onPressed: onTap, child: const Text('Save')),
        ),
      ),
    );

    bool loaderShown(WidgetTester tester) =>
        find.byType(AppLoader).evaluate().isNotEmpty;

    testWidgets('a fast call never shows the loader', (tester) async {
      await tester.pumpWidget(overlay(true));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpWidget(overlay(false)); // answered in 150 ms
      await tester.pump(const Duration(seconds: 2));
      expect(loaderShown(tester), isFalse);
    });

    testWidgets('taps are blocked while working, even before it shows', (
      tester,
    ) async {
      var taps = 0;
      await tester.pumpWidget(overlay(true, onTap: () => taps++));
      await tester.tap(find.text('Save'), warnIfMissed: false);
      expect(taps, 0);
      await tester.pumpWidget(overlay(false, onTap: () => taps++));
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('once shown, it stays until one full loop has played', (
      tester,
    ) async {
      await tester.pumpWidget(overlay(true));
      await tester.pump(AppLoader.defaultDelay);
      expect(loaderShown(tester), isTrue);
      // The call returns right after the loader appeared.
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpWidget(overlay(false));
      await tester.pump(const Duration(milliseconds: 900)); // 1000 ms shown
      expect(loaderShown(tester), isTrue);
      await tester.pump(const Duration(milliseconds: 300)); // loop done
      await tester.pump(const Duration(milliseconds: 200)); // fade out
      expect(loaderShown(tester), isFalse);
    });

    testWidgets('a slow call: hides right when it finishes', (tester) async {
      await tester.pumpWidget(overlay(true));
      await tester.pump(AppLoader.defaultDelay);
      await tester.pump(const Duration(seconds: 3)); // several loops
      await tester.pumpWidget(overlay(false));
      await tester.pump(const Duration(milliseconds: 200)); // fade out
      expect(loaderShown(tester), isFalse);
    });
  });
}
