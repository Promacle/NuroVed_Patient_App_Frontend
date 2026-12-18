import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../errors/failures.dart';
import '../models/scanned_food_product.dart';
import '../utils/result.dart';
import 'nutrition_service.dart';

/// Cache entry representing a positive product lookup or confirmed not-found result.
class _NutritionCacheEntry {
  final Result<ScannedFoodProduct> result;
  final DateTime cachedAt;
  final DateTime expiresAt;
  DateTime lastAccessedAt;

  _NutritionCacheEntry({
    required this.result,
    required this.cachedAt,
    required this.expiresAt,
    required this.lastAccessedAt,
  });

  bool isExpired(DateTime now) => now.isAfter(expiresAt);
}

/// Concrete implementation of [NutritionService] querying the Open Food Facts API v2.
///
/// Documentation: https://openfoodfacts.github.io/documentation/
class OpenFoodFactsNutritionService implements NutritionService {
  final http.Client _client;
  final Duration _timeout;
  final DateTime Function() _clock;

  static const String _apiAuthority = 'world.openfoodfacts.org';
  static const String _apiBasePath = '/api/v2/product';
  static const String _requestedFields =
      'code,product_name,brands,image_url,serving_size,nutriments';
  static const String _userAgent =
      'NuroVed-PatientApp/1.0.0 (https://nuroved.com; contact@nuroved.com)';

  static final RegExp _numericOnlyRegex = RegExp(r'^[0-9]+$');

  static const int maxCacheEntries = 50;
  static const Duration positiveTtl = Duration(minutes: 5);
  static const Duration negativeTtl = Duration(seconds: 60);

  final Map<String, _NutritionCacheEntry> _cache = {};
  final Map<String, Future<Result<ScannedFoodProduct>>> _inFlightLookups = {};

  OpenFoodFactsNutritionService({
    http.Client? client,
    Duration timeout = const Duration(seconds: 10),
    DateTime Function()? clock,
  }) : _client = client ?? http.Client(),
       _timeout = timeout,
       _clock = clock ?? DateTime.now;

  @visibleForTesting
  int get cacheEntryCount => _cache.length;

  @visibleForTesting
  int get inFlightCount => _inFlightLookups.length;

  @visibleForTesting
  bool hasCached(String barcode) {
    final entry = _cache[barcode.trim()];
    if (entry == null) return false;
    return !entry.isExpired(_clock());
  }

  @visibleForTesting
  void clearCache() {
    _cache.clear();
    _inFlightLookups.clear();
  }

  @visibleForTesting
  void setInFlightForTesting(
    String barcode,
    Future<Result<ScannedFoodProduct>> future,
  ) {
    _inFlightLookups[barcode.trim()] = future;
  }

  @visibleForTesting
  Future<Result<ScannedFoodProduct>>? getInFlightForTesting(String barcode) {
    return _inFlightLookups[barcode.trim()];
  }

  @override
  Future<Result<ScannedFoodProduct>> lookupBarcode(String barcode) async {
    final sanitizedBarcode = barcode.trim();
    if (sanitizedBarcode.isEmpty) {
      return const Result.failure(
        ValidationFailure(message: 'Barcode cannot be empty.'),
      );
    }

    if (!_numericOnlyRegex.hasMatch(sanitizedBarcode)) {
      return const Result.failure(
        ValidationFailure(
          message:
              'Barcode must contain only numeric digits (no alphabetic characters, path separators, or symbols).',
        ),
      );
    }

    if (sanitizedBarcode.length < 8 || sanitizedBarcode.length > 14) {
      return const Result.failure(
        ValidationFailure(
          message:
              'Invalid barcode length. Retail food barcodes must be between 8 and 14 digits (EAN-8, UPC-A, EAN-13, ITF-14).',
        ),
      );
    }

    // 1. Check in-memory cache
    final now = _clock();
    final cached = _cache[sanitizedBarcode];
    if (cached != null) {
      if (!cached.isExpired(now)) {
        cached.lastAccessedAt = now;
        return cached.result;
      } else {
        _cache.remove(sanitizedBarcode);
      }
    }

    // 2. Coalesce in-flight lookups for identical barcode
    final inFlight = _inFlightLookups[sanitizedBarcode];
    if (inFlight != null) {
      return inFlight;
    }

    final future = _executeLookup(sanitizedBarcode);
    _inFlightLookups[sanitizedBarcode] = future;
    future.whenComplete(() {
      if (identical(_inFlightLookups[sanitizedBarcode], future)) {
        _inFlightLookups.remove(sanitizedBarcode);
      }
    });

    return future;
  }

  Future<Result<ScannedFoodProduct>> _executeLookup(
    String sanitizedBarcode,
  ) async {
    final result = await _performNetworkLookup(sanitizedBarcode);
    final now = _clock();

    if (result.isSuccess) {
      _putCache(
        sanitizedBarcode,
        _NutritionCacheEntry(
          result: result,
          cachedAt: now,
          expiresAt: now.add(positiveTtl),
          lastAccessedAt: now,
        ),
      );
    } else if (result.isFailure && result.failureOrNull is NotFoundFailure) {
      _putCache(
        sanitizedBarcode,
        _NutritionCacheEntry(
          result: result,
          cachedAt: now,
          expiresAt: now.add(negativeTtl),
          lastAccessedAt: now,
        ),
      );
    }

    return result;
  }

  void _putCache(String key, _NutritionCacheEntry entry) {
    if (_cache.containsKey(key)) {
      _cache[key] = entry;
      return;
    }

    if (_cache.length >= maxCacheEntries) {
      final now = _clock();
      String? toEvictKey;

      for (final e in _cache.entries) {
        if (e.value.isExpired(now)) {
          toEvictKey = e.key;
          break;
        }
      }

      if (toEvictKey == null) {
        DateTime? oldestAccess;
        for (final e in _cache.entries) {
          if (oldestAccess == null ||
              e.value.lastAccessedAt.isBefore(oldestAccess)) {
            oldestAccess = e.value.lastAccessedAt;
            toEvictKey = e.key;
          }
        }
      }

      if (toEvictKey != null) {
        _cache.remove(toEvictKey);
      }
    }

    _cache[key] = entry;
  }

  Future<Result<ScannedFoodProduct>> _performNetworkLookup(
    String sanitizedBarcode,
  ) async {
    final uri = Uri.https(
      _apiAuthority,
      '$_apiBasePath/$sanitizedBarcode.json',
      {'fields': _requestedFields},
    );

    try {
      final response = await _client
          .get(
            uri,
            headers: {'User-Agent': _userAgent, 'Accept': 'application/json'},
          )
          .timeout(_timeout);

      if (response.statusCode == 200) {
        final Map<String, dynamic> body =
            json.decode(response.body) as Map<String, dynamic>;

        final status = body['status'];
        if (status == 1 || status == '1') {
          final product = ScannedFoodProduct.fromOpenFoodFactsJson(
            sanitizedBarcode,
            body,
          );
          return Result.success(product);
        } else {
          final statusVerbose = body['status_verbose'] ?? 'Product not found';
          return Result.failure(
            NotFoundFailure(
              message:
                  'Product not found in Open Food Facts database ($statusVerbose).',
            ),
          );
        }
      } else if (response.statusCode == 404) {
        return Result.failure(
          NotFoundFailure(
            message:
                'Product with barcode "$sanitizedBarcode" was not found in the nutrition database.',
          ),
        );
      } else if (response.statusCode == 429) {
        return const Result.failure(
          ServerFailure(
            message:
                'Open Food Facts rate limit reached. Please wait a moment and try again.',
            code: 'RATE_LIMIT',
          ),
        );
      } else if (response.statusCode >= 500) {
        return const Result.failure(
          ServerFailure(
            message:
                'Open Food Facts servers are currently experiencing issues. Please try again later.',
          ),
        );
      } else {
        return Result.failure(
          ServerFailure(
            message:
                'Unable to retrieve nutrition facts (HTTP ${response.statusCode}).',
          ),
        );
      }
    } on TimeoutException {
      return const Result.failure(
        NetworkFailure(
          message:
              'Nutrition database lookup timed out. Please check your network connection and retry.',
        ),
      );
    } on SocketException catch (e) {
      return Result.failure(
        NetworkFailure(
          message:
              'Unable to reach Open Food Facts. Please verify your internet connection.',
          cause: e,
        ),
      );
    } on FormatException catch (e) {
      return Result.failure(
        UnexpectedFailure(
          message: 'Received an invalid response from Open Food Facts.',
          cause: e,
        ),
      );
    } catch (e) {
      return Result.failure(
        UnexpectedFailure(
          message: 'An error occurred during barcode lookup: $e',
          cause: e,
        ),
      );
    }
  }

  void dispose() {
    clearCache();
    _client.close();
  }
}
