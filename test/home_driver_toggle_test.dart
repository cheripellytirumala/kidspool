import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:kidspool/common/core/error/failures.dart';
import 'package:kidspool/common/domain/entities/my_status.dart';
import 'package:kidspool/common/domain/repositories/account_repository.dart';
import 'package:kidspool/home/domain/entities/family.dart';
import 'package:kidspool/home/domain/entities/upcoming_ride.dart';
import 'package:kidspool/home/domain/repositories/home_repository.dart';
import 'package:kidspool/home/domain/usecases/get_families_near_me.dart';
import 'package:kidspool/home/presentation/providers/home_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _offline = ServerFailure('offline');

class _Home implements HomeRepository {
  _Home([this.drives = const []]);

  final List<UpcomingRide> drives;

  @override
  Future<Either<Failure, List<UpcomingRide>>> getUpcomingRides() async =>
      const Right([]);

  @override
  Future<Either<Failure, List<UpcomingRide>>> getUpcomingDrives() async =>
      Right(drives);

  @override
  Future<Either<Failure, bool>> hasUnseenNotifications() async =>
      const Right(false);

  @override
  Future<Either<Failure, FamiliesNearMe>> getFamiliesNearMe({
    String? schoolId,
    double? radiusMiles,
    RidePickup? pickup,
  }) async => const Left(_offline);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Account implements AccountRepository {
  _Account(this.license, {this.givesRides, this.canGiveRides});
  final OnboardingStatus license;

  /// Server copies (null = an older server without them).
  bool? givesRides;
  bool? canGiveRides;

  /// `set_gives_rides` calls.
  final synced = <bool>[];

  /// What `set_gives_rides` answers for canGiveRides.
  bool canAfterSync = false;

  @override
  Future<Either<Failure, bool>> setGivesRides({
    required bool givesRides,
  }) async {
    synced.add(givesRides);
    this.givesRides = givesRides;
    return Right(canAfterSync);
  }

  @override
  Future<Either<Failure, MyStatus>> getMyStatus() async => Right(
    MyStatus(
      role: 'parent',
      firstName: 'Jordan',
      lastName: 'K',
      onboardingStatus: OnboardingStatus.approved,
      rejectionReason: null,
      kidsCount: 1,
      hasDefaultAddress: true,
      licenseStatus: license,
      givesRides: givesRides,
      serverCanGiveRides: canGiveRides,
    ),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<HomeProvider> _home({
  required String? rideRole,
  required OnboardingStatus license,
  _Account? account,
  List<UpcomingRide> drives = const [],
}) async {
  SharedPreferences.setMockInitialValues({'ride_role': ?rideRole});
  final repo = _Home(drives);
  final p = HomeProvider(
    repository: repo,
    account: account ?? _Account(license),
    preferences: await SharedPreferences.getInstance(),
    getFamiliesNearMe: GetFamiliesNearMe(repo),
  );
  await p.load();
  return p;
}

void main() {
  test('Available switch: approved driver who gives rides only', () async {
    expect(
      (await _home(
        rideRole: 'both',
        license: OnboardingStatus.approved,
      )).isDriver,
      isTrue,
    );
  });

  test('no switch for a parent without an approved licence', () async {
    for (final license in [
      OnboardingStatus.notStarted,
      OnboardingStatus.pendingReview,
      OnboardingStatus.rejected,
    ]) {
      expect(
        (await _home(rideRole: 'both', license: license)).isDriver,
        isFalse,
        reason: '$license',
      );
    }
  });

  test('no switch for a parent who only needs rides', () async {
    expect(
      (await _home(
        rideRole: 'seeker',
        license: OnboardingStatus.approved,
      )).isDriver,
      isFalse,
    );
  });

  group(
    'license not required (app_settings.license_required_to_drive = 0)',
    () {
      test(
        'gives rides without a licence: gets the Available switch',
        () async {
          final account = _Account(
            OnboardingStatus.notStarted,
            givesRides: true,
            canGiveRides: true,
          );
          final home = await _home(
            rideRole: 'both',
            license: OnboardingStatus.notStarted,
            account: account,
          );
          expect(home.isDriver, isTrue);
          expect(account.synced, isEmpty); // server already knew
        },
      );

      test('ride mode not on the server yet: synced, then can drive', () async {
        final account = _Account(
          OnboardingStatus.notStarted,
          givesRides: false,
          canGiveRides: false,
        )..canAfterSync = true;
        final home = await _home(
          rideRole: 'both',
          license: OnboardingStatus.notStarted,
          account: account,
        );
        expect(account.synced, [true]);
        expect(home.isDriver, isTrue);
      });

      test('switched to "rides only": server told, no switch', () async {
        final account = _Account(
          OnboardingStatus.approved,
          givesRides: true,
          canGiveRides: true,
        );
        final home = await _home(
          rideRole: 'seeker',
          license: OnboardingStatus.approved,
          account: account,
        );
        expect(account.synced, [false]);
        expect(home.isDriver, isFalse);
      });
    },
  );

  group('Home card while driving several riders', () {
    final at = DateTime.now().add(const Duration(hours: 1));
    UpcomingRide drive(String id, String kid, int minutes) => UpcomingRide(
      id: id,
      status: RideStatus.confirmed,
      kidNames: [kid],
      schoolName: 'Lincoln',
      pickupAt: at.add(Duration(minutes: minutes)),
      pickupLabel: 'Home',
      isDrive: true,
    );

    Future<HomeProvider> home(List<UpcomingRide> drives) => _home(
      rideRole: 'both',
      license: OnboardingStatus.approved,
      drives: drives,
    );

    test('one rider: their name', () async {
      expect(
        (await home([drive('a', 'Emma', 0)])).featuredHeadline,
        'You drive Emma',
      );
    });

    test('two riders on the trip: both names', () async {
      expect(
        (await home([
          drive('a', 'Emma', 0),
          drive('b', 'Noah', 15),
        ])).featuredHeadline,
        'You drive Emma & Noah',
      );
    });

    test('three or more: the count', () async {
      final p = await home([
        drive('a', 'Emma', 0),
        drive('b', 'Noah', 15),
        drive('c', 'Mia', 30),
      ]);
      expect(p.featuredHeadline, 'You drive 3 riders');
      expect(p.featuredTrip, hasLength(3));
    });

    test('a drive hours later is another trip', () async {
      expect(
        (await home([
          drive('a', 'Emma', 0),
          drive('b', 'Noah', 180),
        ])).featuredHeadline,
        'You drive Emma',
      );
    });
  });
}
