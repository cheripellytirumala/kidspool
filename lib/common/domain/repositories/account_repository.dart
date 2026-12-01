import 'package:fpdart/fpdart.dart';

import '../../core/error/failures.dart';
import '../entities/my_status.dart';

/// The signed-in account, shared by every feature group.
abstract interface class AccountRepository {
  /// True when a Supabase session is stored on the device.
  bool get isSignedIn;

  Future<Either<Failure, MyStatus>> getMyStatus();

  /// Records (or clears) "Skip for now" on the license scan for this
  /// account (`set_license_skipped`).
  Future<Either<Failure, Unit>> setLicenseSkipped({required bool skipped});

  /// Tells the server this account gives rides (or only needs them).
  /// Returns whether it can give rides now (`canGiveRides`).
  Future<Either<Failure, bool>> setGivesRides({required bool givesRides});

  Future<void> signOut();
}
