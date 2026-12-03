import 'package:url_launcher/url_launcher.dart';

/// Opens the app's Play Store / App Store listing (for updates).
abstract final class StoreLauncher {
  /// Replaced in tests.
  static Future<bool> Function(Uri uri) launcher = _launch;

  static Future<bool> _launch(Uri uri) =>
      launchUrl(uri, mode: LaunchMode.externalApplication);

  /// Opens [storeUrl]. False when it is empty / not a link, or nothing on
  /// the device can open it.
  static Future<bool> open(String storeUrl) async {
    final uri = Uri.tryParse(storeUrl.trim());
    if (uri == null || !uri.hasScheme) return false;
    try {
      return await launcher(uri);
    } catch (_) {
      return false;
    }
  }
}
