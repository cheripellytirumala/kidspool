import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/entities/my_status.dart';
import '../di/injection_container.dart';
import '../network/auth_token_provider.dart';
import '../services/add_members_skip_store.dart';
import '../services/ride_mode_store.dart';
import 'app_routes.dart';

/// Where a signed-in user should land, based on `get_my_status`.
abstract final class OnboardingRoute {
  static String of(MyStatus status, {bool? riderOnly}) {
    if (!status.hasRole || !status.hasDefaultAddress) {
      return AppRoutes.aboutYou;
    }
    final kidsOrHome = membersOrHome(status.kidsCount);
    return switch (status.onboardingStatus) {
      // Parents who only need rides skip the ID / license step, and so do
      // parents who tapped "Skip for now" on it.
      OnboardingStatus.notStarted =>
        (riderOnly ?? isRiderOnly()) || status.licenseSkipped
            ? kidsOrHome
            : AppRoutes.scanPhotoId,
      // Only a rejected ID stops the flow (retake photos). While the ID is
      // in review the parent keeps going.
      OnboardingStatus.rejected => AppRoutes.reviewPending,
      OnboardingStatus.pendingReview || OnboardingStatus.approved => kidsOrHome,
    };
  }

  /// After sign-up's ID step: "Add a member", unless the user already added
  /// someone ([kidsCount], not counting "You") or skipped it.
  static String membersOrHome(int kidsCount) =>
      kidsCount > 0 || skippedAddMembers() ? AppRoutes.home : AppRoutes.addChild;

  /// "Skip for now" was tapped on "Add a member" for this account.
  static bool skippedAddMembers() =>
      sl.isRegistered<SharedPreferences>() &&
      sl.isRegistered<AuthTokenProvider>() &&
      AddMembersSkipStore.hasSkipped(
        sl<SharedPreferences>(),
        sl<AuthTokenProvider>().session?.userId,
      );

  /// "I need rides" was chosen on this device (no license needed).
  static bool isRiderOnly() =>
      sl.isRegistered<SharedPreferences>() &&
      RideModeStore.isRiderOnly(sl<SharedPreferences>());

  /// Can this parent use the app past sign-up? An ID sent (in review or
  /// approved), or none needed: they only need rides, or this account
  /// skipped the license for now ([MyStatus.licenseSkipped]).
  static bool canUseApp(MyStatus status, {bool? riderOnly}) =>
      status.hasSubmittedId ||
      (status.onboardingStatus == OnboardingStatus.notStarted &&
          status.hasRole &&
          status.hasDefaultAddress &&
          ((riderOnly ?? isRiderOnly()) || status.licenseSkipped));
}
