import 'dart:io';
import 'package:flutter/foundation.dart';

/// Structured result of parsing an HTTP `Retry-After` header.
@immutable
class RetryAfterResult {
  final Duration? retryAfter;
  final DateTime? resetAt;

  const RetryAfterResult({this.retryAfter, this.resetAt});

  static const RetryAfterResult empty = RetryAfterResult();

  bool get hasValue => retryAfter != null || resetAt != null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RetryAfterResult &&
          runtimeType == other.runtimeType &&
          retryAfter == other.retryAfter &&
          resetAt == other.resetAt;

  @override
  int get hashCode => retryAfter.hashCode ^ resetAt.hashCode;

  @override
  String toString() =>
      'RetryAfterResult(retryAfter: $retryAfter, resetAt: $resetAt)';
}

/// Safe parser for RFC 7231 / RFC 9110 HTTP `Retry-After` headers.
///
/// Supports:
/// - Delta-seconds (e.g. `Retry-After: 120`)
/// - HTTP-date format (e.g. `Retry-After: Wed, 21 Oct 2026 07:28:00 GMT`)
/// - ISO-8601 timestamps (e.g. `Retry-After: 2026-10-21T07:28:00Z`)
/// - Case-insensitive header lookup
/// - Clamping negative and overflow values safely
/// - Never throws on malformed or empty headers
class RetryAfterParser {
  RetryAfterParser._();

  /// Maximum allowed retry delay: 365 days in seconds to prevent unbounded cooldowns.
  static const int _maxRetrySeconds = 365 * 24 * 60 * 60;

  /// Parses `Retry-After` header value from a response headers map.
  static RetryAfterResult parse(
    Map<String, String>? headers, {
    DateTime Function()? nowProvider,
  }) {
    if (headers == null || headers.isEmpty) {
      return RetryAfterResult.empty;
    }

    String? headerValue;
    for (final entry in headers.entries) {
      if (entry.key.trim().toLowerCase() == 'retry-after') {
        headerValue = entry.value;
        break;
      }
    }

    return parseValue(headerValue, nowProvider: nowProvider);
  }

  /// Parses a raw `Retry-After` header string value.
  static RetryAfterResult parseValue(
    String? rawValue, {
    DateTime Function()? nowProvider,
  }) {
    if (rawValue == null) return RetryAfterResult.empty;
    final trimmed = rawValue.trim();
    if (trimmed.isEmpty) return RetryAfterResult.empty;

    final now = nowProvider?.call() ?? DateTime.now();

    // 1. Attempt delta-seconds integer parse
    if (RegExp(r'^-?\d+$').hasMatch(trimmed)) {
      final seconds = int.tryParse(trimmed);
      if (seconds != null) {
        if (seconds <= 0) {
          return RetryAfterResult(
            retryAfter: Duration.zero,
            resetAt: now,
          );
        }
        final effectiveSeconds =
            seconds > _maxRetrySeconds ? _maxRetrySeconds : seconds;
        final duration = Duration(seconds: effectiveSeconds);
        return RetryAfterResult(
          retryAfter: duration,
          resetAt: now.add(duration),
        );
      }
    }

    // 2. Attempt HTTP-date parse (RFC 1123, RFC 850, asctime)
    try {
      final parsedHttpDate = HttpDate.parse(trimmed);
      return _buildFromDate(parsedHttpDate, now);
    } catch (_) {}

    // 3. Fallback: ISO-8601 date parse
    final parsedIsoDate = DateTime.tryParse(trimmed);
    if (parsedIsoDate != null) {
      return _buildFromDate(parsedIsoDate, now);
    }

    // Malformed / unsupported header format -> fail safe without throwing
    return RetryAfterResult.empty;
  }

  static RetryAfterResult _buildFromDate(DateTime date, DateTime now) {
    if (date.isBefore(now)) {
      return RetryAfterResult(
        retryAfter: Duration.zero,
        resetAt: date,
      );
    }
    final diff = date.difference(now);
    return RetryAfterResult(
      retryAfter: diff,
      resetAt: date,
    );
  }
}
