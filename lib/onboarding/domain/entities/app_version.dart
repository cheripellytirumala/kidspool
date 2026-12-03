import 'package:equatable/equatable.dart';

/// What `check_app_version` asks of the running build.
enum AppUpdateType {
  /// Up to date (or newer than anything configured).
  none,

  /// Flexible: a newer version exists; the user may update or skip.
  optional,

  /// Mandatory: older than the minimum supported version; the app stays
  /// blocked on the splash until the user updates.
  required,
}

/// Result of the launch-time version check (`check_app_version`).
///
/// Pure domain object: strongly typed, no JSON knowledge.
class AppVersion extends Equatable {
  const AppVersion({
    required this.updateType,
    required this.minSupportedVersion,
    required this.latestVersion,
    required this.storeUrl,
    required this.message,
  });

  final AppUpdateType updateType;
  final String minSupportedVersion;
  final String latestVersion;
  final String storeUrl;
  final String message;

  /// True when the running build is older than [minSupportedVersion].
  bool get isUpdateRequired => updateType == AppUpdateType.required;

  /// True when a newer, but not mandatory, version is available.
  bool get isUpdateAvailable => updateType == AppUpdateType.optional;

  @override
  List<Object?> get props => [
    updateType,
    minSupportedVersion,
    latestVersion,
    storeUrl,
    message,
  ];
}
