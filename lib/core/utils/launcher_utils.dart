import 'package:url_launcher/url_launcher.dart';

import 'app_logger.dart';

class LauncherUtils {
  /// Strict whitelist of permissible URL schemes for external launching.
  static const Set<String> _allowedSchemes = {'https', 'http', 'tel', 'mailto'};

  /// Safely launches an external URL if it satisfies the scheme whitelist.
  static Future<bool> launchURL(String url) async {
    try {
      final Uri uri = Uri.parse(url.trim());
      if (!_allowedSchemes.contains(uri.scheme.toLowerCase())) {
        AppLogger.warning(
          'Blocked unsafe external URL scheme: "${uri.scheme}" for $url',
        );
        return false;
      }
      if (!await launchUrl(uri, mode: LaunchMode.platformDefault)) {
        AppLogger.warning('Could not launch URL: $url');
        return false;
      }
      return true;
    } catch (e, stack) {
      AppLogger.error('Failed to launch URL: $url', e, stack);
      return false;
    }
  }
}
