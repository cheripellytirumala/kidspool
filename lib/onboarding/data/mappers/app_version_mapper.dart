import '../../domain/entities/app_version.dart';
import '../models/app_version_model.dart';

/// Model → Entity mapping. The only place wire defaults are decided.
extension AppVersionModelMapper on AppVersionModel {
  AppVersion toEntity() {
    final type = switch (status) {
      AppVersionModel.statusForceUpdate => AppUpdateType.required,
      AppVersionModel.statusOptionalUpdate => AppUpdateType.optional,
      // "ok" or a status this build doesn't know yet: don't block the user.
      _ => AppUpdateType.none,
    };
    return AppVersion(
      updateType: type,
      minSupportedVersion: minSupportedVersion ?? '',
      latestVersion: latestVersion ?? minSupportedVersion ?? '',
      storeUrl: storeUrl ?? '',
      message: message ?? _defaultMessage(type),
    );
  }

  static String _defaultMessage(AppUpdateType type) => switch (type) {
    AppUpdateType.required =>
      'A new version is required to continue. Please update.',
    AppUpdateType.optional =>
      'A new version of RideHuddleAI is available. Update now for the '
          'latest features and fixes.',
    AppUpdateType.none => '',
  };
}
