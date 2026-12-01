import 'package:shared_preferences/shared_preferences.dart';

/// "Skip for now" on the sign-up "Add a member" screen, remembered on this
/// device per account. Everyone is a member already ("You"), so adding
/// others is optional; once skipped, sign-up doesn't ask again.
abstract final class AddMembersSkipStore {
  static String _key(String userId) => 'add_members_skipped_$userId';

  static bool hasSkipped(SharedPreferences preferences, String? userId) =>
      userId != null && (preferences.getBool(_key(userId)) ?? false);

  static Future<void> markSkipped(
    SharedPreferences preferences,
    String? userId,
  ) async {
    if (userId == null) return;
    await preferences.setBool(_key(userId), true);
  }
}
