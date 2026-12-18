import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../utils/app_logger.dart';

enum ShareOutcome {
  shared,
  copiedToClipboard,
  failed,
}

/// Service providing platform-native text sharing with graceful clipboard fallback.
class PlatformShareService {
  /// Test hook to simulate or verify sharing in widget and unit tests.
  @visibleForTesting
  static Future<ShareOutcome> Function(String text, String? subject)? testShareHandler;

  static const MethodChannel _channel = MethodChannel('plugins.flutter.io/share');

  /// Shares [text] using the platform's native share sheet.
  /// If native sharing is unsupported or unavailable, copies to clipboard.
  static Future<ShareOutcome> shareText({
    required String text,
    String? subject,
  }) async {
    if (testShareHandler != null) {
      return await testShareHandler!(text, subject);
    }

    try {
      final Map<String, dynamic> params = <String, dynamic>{
        'text': text,
      };
      if (subject != null && subject.isNotEmpty) {
        params['subject'] = subject;
      }
      await _channel.invokeMethod<void>('share', params);
      return ShareOutcome.shared;
    } on MissingPluginException {
      AppLogger.info('Native share plugin not available; falling back to clipboard.');
      return await _fallbackToClipboard(text);
    } on PlatformException catch (e) {
      AppLogger.warning('Native share platform exception: ${e.message}; falling back.');
      return await _fallbackToClipboard(text);
    } catch (e, stack) {
      AppLogger.error('Failed to invoke native share', e, stack);
      return await _fallbackToClipboard(text);
    }
  }

  static Future<ShareOutcome> _fallbackToClipboard(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      return ShareOutcome.copiedToClipboard;
    } catch (e) {
      AppLogger.error('Clipboard fallback also failed', e);
      return ShareOutcome.failed;
    }
  }
}
