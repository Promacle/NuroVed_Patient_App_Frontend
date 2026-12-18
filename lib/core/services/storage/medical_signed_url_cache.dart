import 'dart:convert';
import 'package:flutter/foundation.dart';

import '../../../core/utils/result.dart';

/// Represents a cached medical signed URL entry with explicit expiration metadata.
@immutable
class MedicalSignedUrlCacheEntry {
  final String userId;
  final String recordId;
  final String url;
  final DateTime expiresAt;
  final DateTime cachedAt;

  const MedicalSignedUrlCacheEntry({
    required this.userId,
    required this.recordId,
    required this.url,
    required this.expiresAt,
    required this.cachedAt,
  });

  /// Evaluates whether the cached URL is expired or within the [safetyMargin].
  bool isExpired(DateTime now, Duration safetyMargin) {
    final effectiveExpiry = expiresAt.subtract(safetyMargin);
    return now.isAfter(effectiveExpiry) || now.isAtSameMomentAs(effectiveExpiry);
  }
}

/// Secure, user-isolated, in-memory cache for medical document signed URLs.
///
/// Designed to prevent redundant calls to the server-side authorization RPC
/// (`public.authorize_medical_file_access`), conserving the rolling 5-minute quota.
///
/// Security Guarantees:
/// 1. **User Scoping:** Entries are keyed strictly by `(userId, recordId)`. Users
///    can never access or share each other's cached URLs.
/// 2. **Deterministic Expiry:** Extracts token `exp` timestamp from JWTs or URL
///    parameters, defaulting to the requested TTL.
/// 3. **Safety Margin:** Rejects and evicts URLs within 60s of expiration to prevent
///    downloads being aborted mid-transfer by CDN/storage proxies.
/// 4. **Fail-Closed:** Failed authorizations never return stale URLs and immediately
///    evict any prior cache entry.
/// 5. **Thundering Herd Protection:** Coalesces simultaneous requests for the same
///    `(userId, recordId)` into a single in-flight network call.
/// 6. **Zero Disk Persistence:** Kept strictly in memory and cleared on logout/account switch.
class MedicalSignedUrlCache {
  /// Default safety margin before actual URL expiration.
  static const Duration defaultSafetyMargin = Duration(seconds: 60);

  /// Default signed URL TTL when no explicit expiry is extracted.
  static const Duration defaultTtl = Duration(minutes: 15);

  final Duration safetyMargin;
  final DateTime Function() _clock;

  final Map<String, MedicalSignedUrlCacheEntry> _entries = {};
  final Map<String, Future<Result<String>>> _inFlightRequests = {};

  int _globalGeneration = 0;
  final Map<String, int> _userGenerations = {};
  final Map<String, int> _keyGenerations = {};

  int _getUserGeneration(String userId) => _userGenerations[userId] ?? 0;
  int _getKeyGeneration(String key) => _keyGenerations[key] ?? 0;

  /// Global cache generation counter for lifecycle tracking.
  @visibleForTesting
  int get globalGeneration => _globalGeneration;

  /// Active user generation counter for diagnostic tests.
  @visibleForTesting
  int getUserGeneration(String userId) => _getUserGeneration(userId.trim());

  /// Active key generation counter for diagnostic tests.
  @visibleForTesting
  int getKeyGeneration(String userId, String recordId) =>
      _getKeyGeneration(buildKey(userId, recordId));

  MedicalSignedUrlCache({
    this.safetyMargin = defaultSafetyMargin,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Builds a secure composite cache key.
  static String buildKey(String userId, String recordId) {
    return '${userId.trim()}::${recordId.trim()}';
  }

  /// Number of active cache entries (including potentially expired ones before cleanup).
  int get entryCount => _entries.length;

  /// Number of currently coalesced in-flight requests.
  int get inFlightCount => _inFlightRequests.length;

  /// Retrieves an active, unexpired signed URL from the cache if available.
  String? get({
    required String userId,
    required String recordId,
  }) {
    final uId = userId.trim();
    final rId = recordId.trim();
    if (uId.isEmpty || rId.isEmpty) return null;

    final key = buildKey(uId, rId);
    final entry = _entries[key];
    if (entry == null) return null;

    final now = _clock().toUtc();
    if (entry.isExpired(now, safetyMargin)) {
      _entries.remove(key);
      return null;
    }

    return entry.url;
  }

  /// Stores a signed URL in the cache with computed or explicit expiration.
  void put({
    required String userId,
    required String recordId,
    required String url,
    Duration expiresIn = defaultTtl,
    DateTime? explicitExpiresAt,
  }) {
    final uId = userId.trim();
    final rId = recordId.trim();
    final trimmedUrl = url.trim();

    if (uId.isEmpty || rId.isEmpty || trimmedUrl.isEmpty) return;

    final now = _clock().toUtc();
    final expiresAt = (explicitExpiresAt != null)
        ? explicitExpiresAt.toUtc()
        : parseExpiry(trimmedUrl, now, fallbackDuration: expiresIn);

    // If already expired or within safety margin, do not cache
    final effectiveExpiry = expiresAt.subtract(safetyMargin);
    if (now.isAfter(effectiveExpiry) || now.isAtSameMomentAs(effectiveExpiry)) {
      return;
    }

    final key = buildKey(uId, rId);
    _entries[key] = MedicalSignedUrlCacheEntry(
      userId: uId,
      recordId: rId,
      url: trimmedUrl,
      expiresAt: expiresAt,
      cachedAt: now,
    );
  }

  /// Orchestrates cache lookup, in-flight request coalescing, and server fetch.
  ///
  /// - If a valid cached URL exists, returns it immediately without invoking [fetcher].
  /// - If an identical request is already in-flight for `(userId, recordId)`, waits
  ///   for that single future rather than duplicating authorization.
  /// - On fetch success, stores and returns the URL.
  /// - On fetch failure, evicts any stale cache entry and returns the error fail-closed.
  Future<Result<String>> getOrFetch({
    required String userId,
    required String recordId,
    required Future<Result<String>> Function() fetcher,
    Duration expiresIn = defaultTtl,
  }) async {
    final uId = userId.trim();
    final rId = recordId.trim();

    // If user or record is unauthenticated/empty, bypass caching entirely
    if (uId.isEmpty || rId.isEmpty) {
      return fetcher();
    }

    // 1. Cache hit check
    final cachedUrl = get(userId: uId, recordId: rId);
    if (cachedUrl != null) {
      return Result.success(cachedUrl);
    }

    final key = buildKey(uId, rId);

    // 2. In-flight request coalescing (avoid thundering herd)
    final existingFuture = _inFlightRequests[key];
    if (existingFuture != null) {
      return existingFuture;
    }

    // Capture generation snapshot at request dispatch
    final startGlobalGen = _globalGeneration;
    final startUserGen = _getUserGeneration(uId);
    final startKeyGen = _getKeyGeneration(key);

    bool isStillValid() =>
        _globalGeneration == startGlobalGen &&
        _getUserGeneration(uId) == startUserGen &&
        _getKeyGeneration(key) == startKeyGen;

    // 3. Initiate fetch and register in-flight tracker
    late final Future<Result<String>> future;
    future = () async {
      try {
        final result = await fetcher();
        if (result.isSuccess && result.dataOrNull != null) {
          // Stale completion defense: only populate if generation is still valid
          if (isStillValid()) {
            put(
              userId: uId,
              recordId: rId,
              url: result.dataOrNull!,
              expiresIn: expiresIn,
            );
          }
        } else {
          // Fail-closed: ensure any prior entry is purged only if generation is still valid
          if (isStillValid()) {
            invalidate(userId: uId, recordId: rId);
          }
        }
        return result;
      } catch (e) {
        if (isStillValid()) {
          invalidate(userId: uId, recordId: rId);
        }
        rethrow;
      } finally {
        // Prevent an old request's finally block from removing a newer in-flight request
        if (identical(_inFlightRequests[key], future)) {
          _inFlightRequests.remove(key);
        }
      }
    }();

    _inFlightRequests[key] = future;
    return future;
  }

  static final DateTime _epochZero = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

  /// Extracts the expiration [DateTime] from URL query parameters or token claims.
  ///
  /// Security Guarantees (SEC09-ADV-03):
  /// 1. Explicit non-positive values (exp=0, exp<0, expires=0, expires<0) are treated as expired,
  ///    never triggering the requested TTL fallback.
  /// 2. Malformed numeric values (e.g. exp=abc) or contradictory explicit expiry metadata fail closed (epoch 0).
  /// 3. JWT exp claims are handled consistently (positive epoch, non-positive expired, malformed fail closed).
  /// 4. Only URLs genuinely missing all expiry metadata use the requested [fallbackDuration] TTL.
  /// 5. Never extends the cryptographic lifetime of a signed URL.
  static DateTime parseExpiry(
    String url,
    DateTime now, {
    Duration fallbackDuration = defaultTtl,
  }) {
    try {
      final uri = Uri.tryParse(url);
      if (uri == null) {
        return _epochZero;
      }

      final jwtResult = _parseJwtExp(uri.queryParameters['token']);
      final expResult = _parseQueryParamExp(uri.queryParameters, 'exp', now);
      final expiresResult = _parseQueryParamExp(uri.queryParameters, 'expires', now);

      // If any explicit metadata source was present but malformed, fail closed
      if (jwtResult.isInvalid || expResult.isInvalid || expiresResult.isInvalid) {
        return _epochZero;
      }

      final validDates = <DateTime>[];
      if (jwtResult.isValid) validDates.add(jwtResult.value!);
      if (expResult.isValid) validDates.add(expResult.value!);
      if (expiresResult.isValid) validDates.add(expiresResult.value!);

      // If no explicit expiry metadata was provided anywhere, use safe requested TTL
      if (validDates.isEmpty) {
        return now.add(fallbackDuration);
      }

      // If multiple sources exist, ensure they do not contradict each other
      if (validDates.length > 1) {
        final firstUtc = validDates.first.toUtc();
        for (int i = 1; i < validDates.length; i++) {
          final diff = (firstUtc.difference(validDates[i].toUtc()).inSeconds).abs();
          if (diff > 1) {
            // Contradictory explicit metadata: fail closed
            return _epochZero;
          }
        }
      }

      // Always return the earliest expiry among valid sources to never extend lifetime
      return validDates.reduce((a, b) => a.isBefore(b) ? a : b);
    } catch (_) {
      // Unhandled parse error: fail closed
      return _epochZero;
    }
  }

  static _ExpiryResult _parseJwtExp(String? token) {
    if (token == null || token.isEmpty) {
      return const _ExpiryResult.absent();
    }
    try {
      final parts = token.split('.');
      if (parts.length != 3) {
        // Not a 3-part JWT (e.g. opaque token like Supabase token=valid)
        return const _ExpiryResult.absent();
      }
      final normalized = base64Url.normalize(parts[1]);
      final decodedString = utf8.decode(base64Url.decode(normalized));
      final dynamic payload = jsonDecode(decodedString);
      if (payload is! Map<String, dynamic>) {
        return const _ExpiryResult.invalid();
      }
      if (!payload.containsKey('exp')) {
        return const _ExpiryResult.absent();
      }
      final exp = payload['exp'];
      if (exp is! num) {
        return const _ExpiryResult.invalid();
      }
      if (exp <= 0) {
        return _ExpiryResult.valid(_epochZero);
      }
      return _ExpiryResult.valid(
        DateTime.fromMillisecondsSinceEpoch(exp.toInt() * 1000, isUtc: true),
      );
    } catch (_) {
      // Unparseable 3-part token
      return const _ExpiryResult.absent();
    }
  }

  static _ExpiryResult _parseQueryParamExp(
    Map<String, String> queryParams,
    String paramName,
    DateTime now,
  ) {
    if (!queryParams.containsKey(paramName)) {
      return const _ExpiryResult.absent();
    }
    final raw = queryParams[paramName]!.trim();
    if (raw.isEmpty) {
      return const _ExpiryResult.invalid();
    }
    final parsed = int.tryParse(raw);
    if (parsed == null) {
      return const _ExpiryResult.invalid();
    }

    if (paramName == 'exp') {
      if (parsed <= 0) {
        return _ExpiryResult.valid(_epochZero);
      }
      if (parsed > 1000000000) {
        return _ExpiryResult.valid(
          DateTime.fromMillisecondsSinceEpoch(parsed * 1000, isUtc: true),
        );
      }
      return _ExpiryResult.valid(now.add(Duration(seconds: parsed)));
    } else {
      // 'expires' parameter
      if (parsed > 1000000000) {
        return _ExpiryResult.valid(
          DateTime.fromMillisecondsSinceEpoch(parsed * 1000, isUtc: true),
        );
      }
      return _ExpiryResult.valid(now.add(Duration(seconds: parsed)));
    }
  }

  /// Invalidates a specific document cache entry and increments its key generation.
  void invalidate({
    required String userId,
    required String recordId,
  }) {
    final key = buildKey(userId, recordId);
    _keyGenerations[key] = _getKeyGeneration(key) + 1;
    _entries.remove(key);
    _inFlightRequests.remove(key);
  }

  /// Invalidates all entries for a specific authenticated user and increments user generation.
  void invalidateForUser(String userId) {
    final uId = userId.trim();
    if (uId.isEmpty) return;

    _userGenerations[uId] = _getUserGeneration(uId) + 1;
    final prefix = '$uId::';
    _entries.removeWhere((key, _) => key.startsWith(prefix));
    _inFlightRequests.removeWhere((key, _) => key.startsWith(prefix));
  }

  /// Completely clears the cache, flushes in-flight trackers, and increments global generation.
  void clear() {
    _globalGeneration++;
    _entries.clear();
    _inFlightRequests.clear();
  }

  /// Diagnostic inspection helper for unit tests.
  @visibleForTesting
  MedicalSignedUrlCacheEntry? getEntry(String userId, String recordId) {
    return _entries[buildKey(userId, recordId)];
  }
}

enum _ExpirySourceStatus { absent, invalid, valid }

@immutable
class _ExpiryResult {
  final _ExpirySourceStatus status;
  final DateTime? value;

  bool get isAbsent => status == _ExpirySourceStatus.absent;
  bool get isInvalid => status == _ExpirySourceStatus.invalid;
  bool get isValid => status == _ExpirySourceStatus.valid;

  const _ExpiryResult.absent()
      : status = _ExpirySourceStatus.absent,
        value = null;

  const _ExpiryResult.invalid()
      : status = _ExpirySourceStatus.invalid,
        value = null;

  const _ExpiryResult.valid(this.value) : status = _ExpirySourceStatus.valid;
}
