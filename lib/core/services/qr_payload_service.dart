import 'package:flutter/foundation.dart';

/// Base exception for all QR payload errors.
abstract class QrPayloadException implements Exception {
  final String message;
  const QrPayloadException(this.message);

  @override
  String toString() => message;
}

/// Thrown when the scanned payload is malformed or not a valid NuroVed payload.
class InvalidQrPayloadException extends QrPayloadException {
  const InvalidQrPayloadException(super.message);
}

/// Thrown when the payload version is newer than supported by this client.
class UnsupportedQrVersionException extends QrPayloadException {
  final int payloadVersion;
  final int maxSupportedVersion;

  const UnsupportedQrVersionException({
    required this.payloadVersion,
    required this.maxSupportedVersion,
  }) : super(
          'Payload version $payloadVersion is not supported (maximum supported: $maxSupportedVersion). Please update NuroVed to the latest version.',
        );
}

/// Represents the validated and decoded result of a NuroVed Family Care QR code.
@immutable
class QrPayloadResult {
  final String nurovedId;
  final int version;

  const QrPayloadResult({
    required this.nurovedId,
    required this.version,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is QrPayloadResult &&
          runtimeType == other.runtimeType &&
          nurovedId == other.nurovedId &&
          version == other.version;

  @override
  int get hashCode => nurovedId.hashCode ^ version.hashCode;

  @override
  String toString() => 'QrPayloadResult(nurovedId: $nurovedId, version: $version)';
}

/// Service handling encoding, decoding, and schema validation of Family Care QR payloads.
class QrPayloadService {
  QrPayloadService._();

  /// Maximum permitted raw payload length in characters to prevent buffer attacks.
  static const int maxPayloadLength = 256;

  /// Current QR protocol version supported by this client.
  static const int currentVersion = 1;

  /// Canonical URI scheme for NuroVed deep links.
  static const String scheme = 'nuroved';

  /// Canonical host for care connection endpoints.
  static const String host = 'care';

  /// Canonical path for connection intents.
  static const String connectPath = '/connect';

  /// Set of permitted query parameter keys.
  static const Set<String> allowedQueryParams = {'v', 'uid'};

  /// Regex validating the unique public canonical hexadecimal NuroVed User ID format (e.g., NV-8821-4402).
  static final RegExp nurovedIdRegex = RegExp(r'^NV-[0-9A-F]{4}-[0-9A-F]{4}$');

  /// Encodes a public NuroVed User ID into a versioned, secure deep link payload.
  ///
  /// Example: `nuroved://care/connect?v=1&uid=NV-8821-4402`
  static String encode({
    required String nurovedId,
    int version = currentVersion,
  }) {
    final cleanId = nurovedId.trim().toUpperCase();
    return '$scheme://$host$connectPath?v=$version&uid=$cleanId';
  }

  /// Decodes and strictly validates a raw QR code string.
  ///
  /// Accepts ONLY the canonical NuroVed Family Care deep link format:
  /// `nuroved://care/connect?v=1&uid=NV-XXXX-XXXX`
  ///
  /// Throws [InvalidQrPayloadException] or [UnsupportedQrVersionException] on validation failure.
  static QrPayloadResult decode(String rawCode) {
    // 1. Guard against empty or whitespace input
    final trimmed = rawCode.trim();
    if (trimmed.isEmpty) {
      throw const InvalidQrPayloadException('Empty QR payload received.');
    }

    // 2. Guard against oversized payloads
    if (trimmed.length > maxPayloadLength) {
      throw const InvalidQrPayloadException('QR payload exceeds maximum permitted size.');
    }

    // 3. Guard against illegal control characters or malicious script tags
    for (int i = 0; i < trimmed.length; i++) {
      final code = trimmed.codeUnitAt(i);
      if (code < 32 || code == 127) {
        throw const InvalidQrPayloadException('Payload contains illegal control characters.');
      }
    }
    if (trimmed.contains('<') || trimmed.contains('>') || trimmed.contains('"')) {
      throw const InvalidQrPayloadException('Payload contains illegal characters.');
    }

    // 4. Parse URI
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme) {
      throw const InvalidQrPayloadException(
        'Scanned code is not a valid NuroVed Family Care QR code.',
      );
    }

    // 5. Strict scheme, host, and path validation
    final schemeLower = uri.scheme.toLowerCase();
    final hostLower = uri.host.toLowerCase();
    final pathLower = uri.path.toLowerCase();

    if (schemeLower != scheme) {
      throw const InvalidQrPayloadException(
        'Unsupported QR code link scheme.',
      );
    }

    if (hostLower != host || pathLower != connectPath) {
      throw const InvalidQrPayloadException(
        'Unsupported QR code endpoint.',
      );
    }

    // 6. Strict query parameters validation (reject unexpected fields)
    for (final param in uri.queryParameters.keys) {
      if (!allowedQueryParams.contains(param.toLowerCase())) {
        throw const InvalidQrPayloadException(
          'QR payload contains unexpected fields.',
        );
      }
    }

    // 7. Validate version parameter
    final versionStr = uri.queryParameters['v'];
    if (versionStr == null || versionStr.trim().isEmpty) {
      throw const InvalidQrPayloadException(
        'Missing payload version query parameter.',
      );
    }

    final int? parsedVersion = int.tryParse(versionStr);
    if (parsedVersion == null || parsedVersion <= 0) {
      throw const InvalidQrPayloadException(
        'Invalid payload version query parameter.',
      );
    }

    if (parsedVersion > currentVersion) {
      throw UnsupportedQrVersionException(
        payloadVersion: parsedVersion,
        maxSupportedVersion: currentVersion,
      );
    }

    // 8. Validate User ID parameter
    final uid = uri.queryParameters['uid']?.trim().toUpperCase();
    if (uid == null || uid.isEmpty) {
      throw const InvalidQrPayloadException(
        'Missing user identifier query parameter in QR code.',
      );
    }

    if (!isValidNurovedId(uid)) {
      throw const InvalidQrPayloadException(
        'Invalid NuroVed ID format in QR payload.',
      );
    }

    return QrPayloadResult(nurovedId: uid, version: parsedVersion);
  }

  /// Returns true if [id] strictly matches the `NV-XXXX-XXXX` format.
  static bool isValidNurovedId(String id) {
    return nurovedIdRegex.hasMatch(id.trim().toUpperCase());
  }
}
