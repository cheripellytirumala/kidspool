import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:kidspool/common/core/error/failures.dart';
import 'package:kidspool/common/core/services/store_launcher.dart';
import 'package:kidspool/common/domain/entities/my_status.dart';
import 'package:kidspool/common/domain/repositories/account_repository.dart';
import 'package:kidspool/onboarding/domain/entities/app_version.dart';
import 'package:kidspool/onboarding/domain/repositories/app_version_repository.dart';
import 'package:kidspool/onboarding/domain/usecases/get_app_version.dart';
import 'package:kidspool/onboarding/presentation/providers/app_version_provider.dart';
import 'package:kidspool/onboarding/presentation/screens/splash_screen.dart';
import 'package:provider/provider.dart';

class _Versions implements AppVersionRepository {
  _Versions(this.result);

  final AppVersion result;
  GetAppVersionParams? lastParams;

  @override
  Future<Either<Failure, AppVersion>> getAppVersion(
    GetAppVersionParams params,
  ) async {
    lastParams = params;
    return Right(result);
  }
}

class _SignedOut implements AccountRepository {
  @override
  bool get isSignedIn => false;

  @override
  Future<Either<Failure, MyStatus>> getMyStatus() => throw UnimplementedError();

  @override
  Future<Either<Failure, Unit>> setLicenseSkipped({required bool skipped}) =>
      throw UnimplementedError();

  @override
  Future<Either<Failure, bool>> setGivesRides({required bool givesRides}) =>
      throw UnimplementedError();

  @override
  Future<void> signOut() async {}
}

AppVersion _version(AppUpdateType type) => AppVersion(
  updateType: type,
  minSupportedVersion: '1.0.0',
  latestVersion: '1.2.0',
  storeUrl: 'https://play.google.com/store/apps/details?id=x',
  message: 'Get the new version.',
);

const _next = 'next';

Future<_Versions> _pumpSplash(WidgetTester tester, AppUpdateType type) async {
  final versions = _Versions(_version(type));
  await tester.pumpWidget(
    ChangeNotifierProvider(
      create: (_) => AppVersionProvider(
        getAppVersion: GetAppVersion(versions),
        account: _SignedOut(),
        installedVersion: () async => '1.0.1',
      ),
      child: MaterialApp(
        home: const SplashScreen(),
        onGenerateRoute: (settings) => MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text(_next)),
        ),
      ),
    ),
  );
  await tester.pump(); // post-frame fetch
  await tester.pump(); // result
  await tester.pump(SplashScreen.maximumDisplay); // no GIF decoding in tests
  await tester.pump();
  return versions;
}

void main() {
  late List<Uri> opened;

  setUp(() {
    opened = [];
    StoreLauncher.launcher = (uri) async {
      opened.add(uri);
      return true;
    };
  });
  tearDown(() => StoreLauncher.launcher = (_) async => false);

  testWidgets('sends the installed version to check_app_version', (
    tester,
  ) async {
    final versions = await _pumpSplash(tester, AppUpdateType.none);
    expect(versions.lastParams?.appVersion, '1.0.1');
    await tester.pumpAndSettle();
    expect(find.text(_next), findsOneWidget);
  });

  testWidgets('mandatory: stays on the splash, Update now opens the store', (
    tester,
  ) async {
    await _pumpSplash(tester, AppUpdateType.required);
    await tester.pump(const Duration(seconds: 5));
    expect(find.text(_next), findsNothing);
    expect(find.text('Get the new version.'), findsOneWidget);
    expect(find.text('Update available'), findsNothing);

    await tester.tap(find.byKey(SplashScreen.updateNowKey));
    await tester.pump();
    expect(opened.single.host, 'play.google.com');
    expect(find.text(_next), findsNothing); // still blocked
  });

  testWidgets('flexible: "Not now" carries on without the store', (
    tester,
  ) async {
    await _pumpSplash(tester, AppUpdateType.optional);
    expect(find.text('Update available'), findsOneWidget);
    expect(find.textContaining('1.2.0'), findsOneWidget);

    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    expect(find.text(_next), findsOneWidget);
  });

  testWidgets('flexible: "Update" opens the store, then carries on', (
    tester,
  ) async {
    await _pumpSplash(tester, AppUpdateType.optional);
    await tester.tap(find.text('Update'));
    await tester.pumpAndSettle();
    expect(opened.single.host, 'play.google.com');
    expect(find.text(_next), findsOneWidget);
  });

  test('StoreLauncher ignores empty or relative links', () async {
    expect(await StoreLauncher.open(''), isFalse);
    expect(await StoreLauncher.open('not a url'), isFalse);
    expect(opened, isEmpty);
  });
}
