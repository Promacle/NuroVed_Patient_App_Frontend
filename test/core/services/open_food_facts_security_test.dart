import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nuroved_patient/core/errors/failures.dart';
import 'package:nuroved_patient/core/models/scanned_food_product.dart';
import 'package:nuroved_patient/core/services/open_food_facts_service.dart';
import 'package:nuroved_patient/core/utils/result.dart';

void main() {
  const sampleSuccessJson = '''{
    "status": 1,
    "code": "3017620422003",
    "product": {
      "product_name": "Nutella Hazelnut Spread",
      "brands": "Ferrero",
      "nutriments": {
        "energy-kcal_100g": 539.0,
        "carbohydrates_100g": 57.5,
        "proteins_100g": 6.3,
        "fat_100g": 30.9
      }
    }
  }''';

  group('SEC-03: OpenFoodFactsNutritionService Hardened Input Validation & URI Security', () {
    test('1. Valid supported barcode formats produce successful lookups', () async {
      final validBarcodes = [
        '12345670', // 8 digits (EAN-8)
        '012345678905', // 12 digits (UPC-A)
        '3017620422003', // 13 digits (EAN-13)
        '12345678901231', // 14 digits (ITF-14)
      ];

      for (final code in validBarcodes) {
        int requestCount = 0;
        final client = MockClient((request) async {
          requestCount++;
          expect(request.url.scheme, equals('https'));
          expect(request.url.host, equals('world.openfoodfacts.org'));
          expect(request.url.path, equals('/api/v2/product/$code.json'));
          return http.Response(sampleSuccessJson, 200);
        });

        final service = OpenFoodFactsNutritionService(client: client);
        final result = await service.lookupBarcode(code);

        expect(result.isSuccess, isTrue, reason: 'Barcode $code should succeed');
        expect(requestCount, equals(1));
      }
    });

    test('2. Leading and trailing whitespace is normalized safely', () async {
      int requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        expect(request.url.path, equals('/api/v2/product/3017620422003.json'));
        return http.Response(sampleSuccessJson, 200);
      });

      final service = OpenFoodFactsNutritionService(client: client);
      final result = await service.lookupBarcode('   3017620422003\t\n  ');

      expect(result.isSuccess, isTrue);
      expect(requestCount, equals(1));
    });

    test('3. Empty and whitespace-only input is rejected without network request', () async {
      int requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        return http.Response(sampleSuccessJson, 200);
      });

      final service = OpenFoodFactsNutritionService(client: client);

      final emptyResult = await service.lookupBarcode('');
      expect(emptyResult.isFailure, isTrue);
      expect(emptyResult.failureOrNull, isA<ValidationFailure>());
      expect(emptyResult.failureOrNull?.message, contains('cannot be empty'));

      final whitespaceResult = await service.lookupBarcode('   \t\n  ');
      expect(whitespaceResult.isFailure, isTrue);
      expect(whitespaceResult.failureOrNull, isA<ValidationFailure>());

      expect(requestCount, equals(0), reason: 'Zero network calls should be made');
    });

    test('4. Alphabetic and alphanumeric input is rejected without network request', () async {
      final invalidInputs = [
        'ABCDEFGH',
        'abcdefgh',
        '301762A422003',
        '301762-422003',
        'barcode123',
      ];

      int requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        return http.Response(sampleSuccessJson, 200);
      });

      final service = OpenFoodFactsNutritionService(client: client);

      for (final input in invalidInputs) {
        final result = await service.lookupBarcode(input);
        expect(result.isFailure, isTrue, reason: 'Input "$input" should be rejected');
        expect(result.failureOrNull, isA<ValidationFailure>());
        expect(result.failureOrNull?.message, contains('only numeric digits'));
      }

      expect(requestCount, equals(0), reason: 'Zero network calls should be made');
    });

    test('5. URL injection attempts are rejected without network request', () async {
      final urlInjections = [
        'https://attacker.com/evil',
        'http://127.0.0.1:8000',
        '//world.openfoodfacts.org/api/v2/product/evil',
        'ftp://evil.com/file',
      ];

      int requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        return http.Response(sampleSuccessJson, 200);
      });

      final service = OpenFoodFactsNutritionService(client: client);

      for (final payload in urlInjections) {
        final result = await service.lookupBarcode(payload);
        expect(result.isFailure, isTrue, reason: 'URL injection "$payload" should be rejected');
        expect(result.failureOrNull, isA<ValidationFailure>());
      }

      expect(requestCount, equals(0));
    });

    test('6. Path traversal attempts are rejected without network request', () async {
      final pathTraversals = [
        '../../etc/passwd',
        '../3017620422003',
        '3017620422003/../product',
        '..\\..\\windows\\system32',
        '/3017620422003',
        '3017620422003/details',
      ];

      int requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        return http.Response(sampleSuccessJson, 200);
      });

      final service = OpenFoodFactsNutritionService(client: client);

      for (final payload in pathTraversals) {
        final result = await service.lookupBarcode(payload);
        expect(result.isFailure, isTrue, reason: 'Path traversal "$payload" should be rejected');
        expect(result.failureOrNull, isA<ValidationFailure>());
      }

      expect(requestCount, equals(0));
    });

    test('7. Query and fragment injection attempts are rejected without network request', () async {
      final injections = [
        '3017620422003?fields=all',
        '3017620422003#fragment',
        '3017620422003&admin=true',
        '3017620422003;drop table products',
      ];

      int requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        return http.Response(sampleSuccessJson, 200);
      });

      final service = OpenFoodFactsNutritionService(client: client);

      for (final payload in injections) {
        final result = await service.lookupBarcode(payload);
        expect(result.isFailure, isTrue, reason: 'Injection "$payload" should be rejected');
        expect(result.failureOrNull, isA<ValidationFailure>());
      }

      expect(requestCount, equals(0));
    });

    test('8. Control characters and unexpected symbols are rejected without network request', () async {
      final symbolPayloads = [
        '30176204\x0022003',
        '30176204\n22003',
        '30176204\r22003',
        '30176204!22003',
        '30176204@22003',
        '30176204\$22003',
        '30176204*22003',
      ];

      int requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        return http.Response(sampleSuccessJson, 200);
      });

      final service = OpenFoodFactsNutritionService(client: client);

      for (final payload in symbolPayloads) {
        final result = await service.lookupBarcode(payload);
        expect(result.isFailure, isTrue);
        expect(result.failureOrNull, isA<ValidationFailure>());
      }

      expect(requestCount, equals(0));
    });

    test('9. Unsupported lengths and malformed formats are rejected', () async {
      final invalidLengths = [
        '1',
        '12',
        '12345',
        '1234567', // 7 digits (too short for EAN-8)
        '123456789012345', // 15 digits (exceeds GTIN-14)
        '12345678901234567890',
      ];

      int requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        return http.Response(sampleSuccessJson, 200);
      });

      final service = OpenFoodFactsNutritionService(client: client);

      for (final code in invalidLengths) {
        final result = await service.lookupBarcode(code);
        expect(result.isFailure, isTrue, reason: 'Length ${code.length} should be rejected');
        expect(result.failureOrNull, isA<ValidationFailure>());
        expect(result.failureOrNull?.message, contains('between 8 and 14 digits'));
      }

      expect(requestCount, equals(0));
    });

    test('10. Invalid input never triggers a network request', () async {
      int requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        return http.Response(sampleSuccessJson, 200);
      });

      final service = OpenFoodFactsNutritionService(client: client);

      await service.lookupBarcode('');
      await service.lookupBarcode('not_a_barcode');
      await service.lookupBarcode('../../evil');
      await service.lookupBarcode('123');
      await service.lookupBarcode('1234567890123456');

      expect(requestCount, equals(0));
    });

    test('11. Valid barcode produces expected structured URI', () async {
      late Uri capturedUri;
      late Map<String, String> capturedHeaders;

      final client = MockClient((request) async {
        capturedUri = request.url;
        capturedHeaders = request.headers;
        return http.Response(sampleSuccessJson, 200);
      });

      final service = OpenFoodFactsNutritionService(client: client);
      await service.lookupBarcode('3017620422003');

      expect(capturedUri.scheme, equals('https'));
      expect(capturedUri.host, equals('world.openfoodfacts.org'));
      expect(capturedUri.path, equals('/api/v2/product/3017620422003.json'));
      expect(capturedUri.queryParameters['fields'], equals('code,product_name,brands,image_url,serving_size,nutriments'));
      expect(capturedUri.fragment, isEmpty);
      expect(capturedHeaders['User-Agent'], contains('NuroVed-PatientApp/1.0.0'));
      expect(capturedHeaders['Accept'], equals('application/json'));
    });

    test('12. Existing response parsing and nutrition mapping remain unchanged', () async {
      final client = MockClient((request) async {
        return http.Response(sampleSuccessJson, 200);
      });

      final service = OpenFoodFactsNutritionService(client: client);
      final result = await service.lookupBarcode('3017620422003');

      expect(result.isSuccess, isTrue);
      final product = result.dataOrNull!;
      expect(product.barcode, equals('3017620422003'));
      expect(product.name, equals('Nutella Hazelnut Spread'));
      expect(product.brand, equals('Ferrero'));
      expect(product.energyKcal, equals(539.0));
      expect(product.carbohydrates, equals(57.5));
      expect(product.proteins, equals(6.3));
      expect(product.fat, equals(30.9));
      expect(product.dataSource, equals('Open Food Facts'));
    });
  });

  group('SEC09-F06: OpenFoodFactsNutritionService Caching & Coalescing Tests', () {
    late DateTime currentTime;
    DateTime mockClock() => currentTime;

    setUp(() {
      currentTime = DateTime.utc(2026, 11, 9, 12, 0, 0);
    });

    test('1. Successful result cache hit makes exactly one HTTP request for repeated lookups', () async {
      int requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        return http.Response(sampleSuccessJson, 200);
      });

      final service = OpenFoodFactsNutritionService(client: client, clock: mockClock);

      final result1 = await service.lookupBarcode('3017620422003');
      expect(result1.isSuccess, isTrue);
      expect(requestCount, 1);
      expect(service.cacheEntryCount, 1);
      expect(service.hasCached('3017620422003'), isTrue);

      final result2 = await service.lookupBarcode('3017620422003');
      expect(result2.isSuccess, isTrue);
      expect(requestCount, 1, reason: 'Cache hit must not trigger network request');
      expect(result2.dataOrNull?.name, equals('Nutella Hazelnut Spread'));
    });

    test('2. Positive cache expires after 5 minutes and dispatches new HTTP request', () async {
      int requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        return http.Response(sampleSuccessJson, 200);
      });

      final service = OpenFoodFactsNutritionService(client: client, clock: mockClock);

      await service.lookupBarcode('3017620422003');
      expect(requestCount, 1);

      // Advance by 4 minutes 59 seconds: still cached
      currentTime = currentTime.add(const Duration(minutes: 4, seconds: 59));
      await service.lookupBarcode('3017620422003');
      expect(requestCount, 1);

      // Advance past 5 minutes: expired
      currentTime = currentTime.add(const Duration(seconds: 2));
      await service.lookupBarcode('3017620422003');
      expect(requestCount, 2);
    });

    test('3. In-flight coalescing shares a single HTTP request across concurrent lookups', () async {
      int requestCount = 0;
      final completer = Completer<http.Response>();

      final client = MockClient((request) async {
        requestCount++;
        return completer.future;
      });

      final service = OpenFoodFactsNutritionService(client: client, clock: mockClock);

      // Fire 3 simultaneous requests for the same barcode
      final future1 = service.lookupBarcode('3017620422003');
      final future2 = service.lookupBarcode('3017620422003');
      final future3 = service.lookupBarcode('3017620422003');

      expect(service.inFlightCount, 1);

      // Yield event loop to let the async client.get dispatch
      await Future<void>.delayed(Duration.zero);
      expect(requestCount, 1);

      // Complete HTTP request
      completer.complete(http.Response(sampleSuccessJson, 200));

      final results = await Future.wait([future1, future2, future3]);
      expect(results[0].isSuccess, isTrue);
      expect(results[1].isSuccess, isTrue);
      expect(results[2].isSuccess, isTrue);
      expect(requestCount, 1);
      expect(service.inFlightCount, 0);
    });

    test('4. Different barcodes dispatch independently and are not coalesced', () async {
      int requestCount = 0;
      final completer1 = Completer<http.Response>();
      final completer2 = Completer<http.Response>();

      final client = MockClient((request) async {
        requestCount++;
        if (request.url.path.contains('3017620422003')) {
          return completer1.future;
        } else {
          return completer2.future;
        }
      });

      final service = OpenFoodFactsNutritionService(client: client, clock: mockClock);

      final future1 = service.lookupBarcode('3017620422003');
      final future2 = service.lookupBarcode('8901030000000');

      expect(service.inFlightCount, 2);

      // Yield event loop to let both async calls reach client.get
      await Future<void>.delayed(Duration.zero);
      expect(requestCount, 2);

      completer1.complete(http.Response(sampleSuccessJson, 200));
      completer2.complete(http.Response(sampleSuccessJson, 200));

      final results = await Future.wait([future1, future2]);
      expect(results[0].isSuccess, isTrue);
      expect(results[1].isSuccess, isTrue);
      expect(service.inFlightCount, 0);
    });

    test('5. Not-found negative cache hit caches for 60 seconds and expires appropriately', () async {
      int requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        return http.Response('{"status": 0, "status_verbose": "product not found"}', 200);
      });

      final service = OpenFoodFactsNutritionService(client: client, clock: mockClock);

      final result1 = await service.lookupBarcode('9999999999999');
      expect(result1.isFailure, isTrue);
      expect(result1.failureOrNull, isA<NotFoundFailure>());
      expect(requestCount, 1);
      expect(service.hasCached('9999999999999'), isTrue);

      // Second call within 60s should return cached NotFoundFailure
      final result2 = await service.lookupBarcode('9999999999999');
      expect(result2.isFailure, isTrue);
      expect(result2.failureOrNull, isA<NotFoundFailure>());
      expect(requestCount, 1, reason: 'Negative cache must suppress network request within 60s');

      // Advance clock past 60s
      currentTime = currentTime.add(const Duration(seconds: 61));
      final result3 = await service.lookupBarcode('9999999999999');
      expect(result3.isFailure, isTrue);
      expect(requestCount, 2, reason: 'Negative cache must expire after 60s');
    });

    test('6. Transient network and server failures are not cached and subsequent call retries', () async {
      int requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        if (requestCount == 1) {
          throw const SocketException('Connection refused');
        }
        return http.Response(sampleSuccessJson, 200);
      });

      final service = OpenFoodFactsNutritionService(client: client, clock: mockClock);

      final result1 = await service.lookupBarcode('3017620422003');
      expect(result1.isFailure, isTrue);
      expect(result1.failureOrNull, isA<NetworkFailure>());
      expect(requestCount, 1);
      expect(service.hasCached('3017620422003'), isFalse, reason: 'Network failure must not be cached');

      final result2 = await service.lookupBarcode('3017620422003');
      expect(result2.isSuccess, isTrue);
      expect(requestCount, 2, reason: 'Retry must dispatch a fresh HTTP request');
    });

    test('7. HTTP 429 rate limit is not cached as not-found or success', () async {
      int requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        return http.Response('Rate limit exceeded', 429);
      });

      final service = OpenFoodFactsNutritionService(client: client, clock: mockClock);

      final result = await service.lookupBarcode('3017620422003');
      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<ServerFailure>());
      expect(result.failureOrNull?.code, 'RATE_LIMIT');
      expect(requestCount, 1);
      expect(service.hasCached('3017620422003'), isFalse, reason: '429 must not be cached as success or not-found');
    });

    test('8. Cache is bounded to 50 entries and performs LRU eviction', () async {
      final client = MockClient((request) async {
        return http.Response(sampleSuccessJson, 200);
      });

      final service = OpenFoodFactsNutritionService(client: client, clock: mockClock);

      // Populate 50 entries: barcodes 100000000000 to 100000000049
      for (int i = 0; i < 50; i++) {
        final code = '${100000000000 + i}';
        currentTime = currentTime.add(const Duration(seconds: 1));
        await service.lookupBarcode(code);
      }
      expect(service.cacheEntryCount, 50);
      expect(service.hasCached('100000000000'), isTrue);

      // Touch the first entry '100000000000' at a newer time to update its LRU status
      currentTime = currentTime.add(const Duration(seconds: 1));
      await service.lookupBarcode('100000000000');

      // Now add 51st entry '100000000050'. The least recently accessed should be '100000000001'
      currentTime = currentTime.add(const Duration(seconds: 1));
      await service.lookupBarcode('100000000050');

      expect(service.cacheEntryCount, 50);
      expect(service.hasCached('100000000000'), isTrue, reason: 'Recently touched entry must not be evicted');
      expect(service.hasCached('100000000001'), isFalse, reason: 'Least recently accessed entry must be evicted');
      expect(service.hasCached('100000000050'), isTrue);
    });

    test('9. Failed request cleans up in-flight map allowing immediate retry', () async {
      int requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        throw const SocketException('Connection reset');
      });

      final service = OpenFoodFactsNutritionService(client: client, clock: mockClock);

      final result1 = await service.lookupBarcode('3017620422003');
      expect(result1.isFailure, isTrue);
      expect(service.inFlightCount, 0, reason: 'Failed request must be removed from in-flight map');

      final result2 = await service.lookupBarcode('3017620422003');
      expect(result2.isFailure, isTrue);
      expect(requestCount, 2, reason: 'Subsequent attempt must be permitted');
      expect(service.inFlightCount, 0);
    });

    test('10. Older completed request cannot remove a newer in-flight entry', () async {
      final olderCompleter = Completer<http.Response>();
      final client = MockClient((request) async {
        return olderCompleter.future;
      });

      final service = OpenFoodFactsNutritionService(client: client, clock: mockClock);

      // Start older request
      final olderFuture = service.lookupBarcode('3017620422003');
      expect(service.inFlightCount, 1);

      // Simulate that a newer in-flight request was assigned to the same key
      final newerCompleter = Completer<Result<ScannedFoodProduct>>();
      service.setInFlightForTesting('3017620422003', newerCompleter.future);

      // Complete the older request
      olderCompleter.complete(http.Response(sampleSuccessJson, 200));
      final olderResult = await olderFuture;
      expect(olderResult.isSuccess, isTrue);

      // Verify that the newer in-flight entry was NOT removed by older completion
      expect(
        service.getInFlightForTesting('3017620422003'),
        same(newerCompleter.future),
        reason: 'Older request must not remove a newer in-flight future with different identity',
      );

      // Clean up newer completer
      newerCompleter.complete(olderResult);
    });
  });
}
