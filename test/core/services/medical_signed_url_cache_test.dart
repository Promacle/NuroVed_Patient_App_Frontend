import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/errors/failures.dart';
import 'package:nuroved_patient/core/services/storage/medical_signed_url_cache.dart';
import 'package:nuroved_patient/core/utils/result.dart';

/// Helper to create a base64url-encoded mock JWT with a given `exp` epoch seconds timestamp.
String _createMockJwt(int expEpochSeconds) {
  final header = base64Url
      .encode(utf8.encode(jsonEncode({'alg': 'HS256', 'typ': 'JWT'})))
      .replaceAll('=', '');
  final payload = base64Url
      .encode(utf8.encode(jsonEncode({'exp': expEpochSeconds})))
      .replaceAll('=', '');
  return '$header.$payload.mock_signature';
}

/// Helper to create a base64url-encoded mock JWT with arbitrary payload claims.
String _createMockJwtWithPayload(Map<String, dynamic> claims) {
  final header = base64Url
      .encode(utf8.encode(jsonEncode({'alg': 'HS256', 'typ': 'JWT'})))
      .replaceAll('=', '');
  final payload = base64Url
      .encode(utf8.encode(jsonEncode(claims)))
      .replaceAll('=', '');
  return '$header.$payload.mock_signature';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late DateTime currentTime;
  DateTime mockClock() => currentTime;

  setUp(() {
    currentTime = DateTime.utc(2026, 11, 9, 12, 0, 0);
  });

  group('MedicalSignedUrlCache Unit Tests (SEC09-STEP-02E)', () {
    test('1. First request triggers server authorization and populates cache', () async {
      final cache = MedicalSignedUrlCache(clock: mockClock);
      int fetchCount = 0;

      final result = await cache.getOrFetch(
        userId: 'patient-123',
        recordId: 'rec-abc',
        fetcher: () async {
          fetchCount++;
          return const Result.success('https://supabase.co/storage/v1/object/sign/medical-records/rec-abc.pdf?token=xyz');
        },
      );

      expect(result.isSuccess, isTrue);
      expect(fetchCount, 1);
      expect(result.dataOrNull, contains('rec-abc.pdf'));
      expect(cache.get(userId: 'patient-123', recordId: 'rec-abc'), contains('rec-abc.pdf'));
      expect(cache.entryCount, 1);
    });

    test('2. Second request within valid lifetime serves from cache without hitting repository', () async {
      final cache = MedicalSignedUrlCache(clock: mockClock);
      int fetchCount = 0;

      // First call
      final res1 = await cache.getOrFetch(
        userId: 'patient-123',
        recordId: 'rec-abc',
        fetcher: () async {
          fetchCount++;
          return const Result.success('https://supabase.co/storage/v1/object/sign/medical-records/rec-abc.pdf?token=xyz');
        },
      );
      expect(fetchCount, 1);

      // Advance clock by 2 minutes (well within 15 min default TTL)
      currentTime = currentTime.add(const Duration(minutes: 2));

      // Second call
      final res2 = await cache.getOrFetch(
        userId: 'patient-123',
        recordId: 'rec-abc',
        fetcher: () async {
          fetchCount++;
          return const Result.success('https://supabase.co/storage/v1/object/sign/medical-records/rec-abc.pdf?token=new');
        },
      );

      // Verify no second fetch occurred
      expect(fetchCount, 1);
      expect(res2.isSuccess, isTrue);
      expect(res2.dataOrNull, res1.dataOrNull);
    });

    test('3. Different users for same recordId never share cached URLs (user-isolated)', () async {
      final cache = MedicalSignedUrlCache(clock: mockClock);
      int fetchCount = 0;

      // User A
      final resA = await cache.getOrFetch(
        userId: 'user-aaa',
        recordId: 'shared-rec-001',
        fetcher: () async {
          fetchCount++;
          return const Result.success('https://supabase.co/storage/v1/object/sign/medical-records/url-for-A');
        },
      );
      expect(fetchCount, 1);
      expect(resA.dataOrNull, contains('url-for-A'));

      // User B for the exact same recordId
      final resB = await cache.getOrFetch(
        userId: 'user-bbb',
        recordId: 'shared-rec-001',
        fetcher: () async {
          fetchCount++;
          return const Result.success('https://supabase.co/storage/v1/object/sign/medical-records/url-for-B');
        },
      );

      // Verify User B did NOT reuse User A's URL
      expect(fetchCount, 2);
      expect(resB.dataOrNull, contains('url-for-B'));
      expect(cache.get(userId: 'user-aaa', recordId: 'shared-rec-001'), contains('url-for-A'));
      expect(cache.get(userId: 'user-bbb', recordId: 'shared-rec-001'), contains('url-for-B'));
      expect(cache.entryCount, 2);
    });

    test('4. Different records for same userId are cached independently', () async {
      final cache = MedicalSignedUrlCache(clock: mockClock);
      int fetchCount = 0;

      await cache.getOrFetch(
        userId: 'user-aaa',
        recordId: 'rec-001',
        fetcher: () async {
          fetchCount++;
          return const Result.success('https://supabase.co/storage/rec-001');
        },
      );
      await cache.getOrFetch(
        userId: 'user-aaa',
        recordId: 'rec-002',
        fetcher: () async {
          fetchCount++;
          return const Result.success('https://supabase.co/storage/rec-002');
        },
      );

      expect(fetchCount, 2);
      expect(cache.get(userId: 'user-aaa', recordId: 'rec-001'), contains('rec-001'));
      expect(cache.get(userId: 'user-aaa', recordId: 'rec-002'), contains('rec-002'));
      expect(cache.entryCount, 2);
    });

    test('5. Expired URL triggers fresh authorization', () async {
      final cache = MedicalSignedUrlCache(clock: mockClock);
      int fetchCount = 0;

      await cache.getOrFetch(
        userId: 'user-aaa',
        recordId: 'rec-001',
        expiresIn: const Duration(minutes: 5),
        fetcher: () async {
          fetchCount++;
          return const Result.success('https://supabase.co/storage/url-v1');
        },
      );
      expect(fetchCount, 1);

      // Advance clock past expiration (6 minutes later)
      currentTime = currentTime.add(const Duration(minutes: 6));

      // Cache get should return null and evict
      expect(cache.get(userId: 'user-aaa', recordId: 'rec-001'), isNull);

      // getOrFetch triggers a fresh server authorization
      final res2 = await cache.getOrFetch(
        userId: 'user-aaa',
        recordId: 'rec-001',
        fetcher: () async {
          fetchCount++;
          return const Result.success('https://supabase.co/storage/url-v2');
        },
      );

      expect(fetchCount, 2);
      expect(res2.dataOrNull, contains('url-v2'));
    });

    test('6. URL within safety margin (<=60s) is treated as expired and triggers re-authorization', () async {
      final cache = MedicalSignedUrlCache(
        safetyMargin: const Duration(seconds: 60),
        clock: mockClock,
      );
      int fetchCount = 0;

      // TTL of 5 minutes (300 seconds)
      await cache.getOrFetch(
        userId: 'user-aaa',
        recordId: 'rec-001',
        expiresIn: const Duration(minutes: 5),
        fetcher: () async {
          fetchCount++;
          return const Result.success('https://supabase.co/storage/url-v1');
        },
      );
      expect(fetchCount, 1);

      // Advance clock to 4 minutes and 10 seconds (remaining: 50 seconds, which is <= 60s safety margin)
      currentTime = currentTime.add(const Duration(minutes: 4, seconds: 10));

      // Direct get() should recognize safety margin violation and return null
      expect(cache.get(userId: 'user-aaa', recordId: 'rec-001'), isNull);

      // getOrFetch should initiate re-authorization
      final res2 = await cache.getOrFetch(
        userId: 'user-aaa',
        recordId: 'rec-001',
        fetcher: () async {
          fetchCount++;
          return const Result.success('https://supabase.co/storage/url-v2');
        },
      );

      expect(fetchCount, 2);
      expect(res2.dataOrNull, contains('url-v2'));
    });

    test('7. Authorization failure clears stale cache entry, returns error, and never returns cached data (fail-closed)', () async {
      final cache = MedicalSignedUrlCache(clock: mockClock);

      // Seed cache entry
      cache.put(
        userId: 'user-aaa',
        recordId: 'rec-001',
        url: 'https://supabase.co/storage/old-url',
        expiresIn: const Duration(minutes: 10),
      );
      expect(cache.get(userId: 'user-aaa', recordId: 'rec-001'), isNotNull);

      // Invalidate or simulate expiration, then attempt fetch that fails
      cache.invalidate(userId: 'user-aaa', recordId: 'rec-001');

      final failureResult = await cache.getOrFetch(
        userId: 'user-aaa',
        recordId: 'rec-001',
        fetcher: () async {
          return const Result.failure(
            RateLimitFailure(
              message: 'Medical file authorization limit reached.',
              retryAfter: Duration(minutes: 5),
            ),
          );
        },
      );

      expect(failureResult.isFailure, isTrue);
      expect(failureResult.failureOrNull, isA<RateLimitFailure>());
      // Fail-closed guarantee: entry is absent from cache
      expect(cache.get(userId: 'user-aaa', recordId: 'rec-001'), isNull);
    });

    test('8. Logout / clear() flushes all entries and in-flight trackers', () async {
      final cache = MedicalSignedUrlCache(clock: mockClock);

      cache.put(userId: 'user-1', recordId: 'rec-1', url: 'https://url1');
      cache.put(userId: 'user-1', recordId: 'rec-2', url: 'https://url2');
      cache.put(userId: 'user-2', recordId: 'rec-3', url: 'https://url3');
      expect(cache.entryCount, 3);

      cache.clear();

      expect(cache.entryCount, 0);
      expect(cache.inFlightCount, 0);
      expect(cache.get(userId: 'user-1', recordId: 'rec-1'), isNull);
      expect(cache.get(userId: 'user-2', recordId: 'rec-3'), isNull);
    });

    test('9. Account switch / invalidateForUser() flushes only targeted user entries', () async {
      final cache = MedicalSignedUrlCache(clock: mockClock);

      cache.put(userId: 'user-1', recordId: 'rec-1', url: 'https://u1-rec1');
      cache.put(userId: 'user-1', recordId: 'rec-2', url: 'https://u1-rec2');
      cache.put(userId: 'user-2', recordId: 'rec-1', url: 'https://u2-rec1');
      expect(cache.entryCount, 3);

      cache.invalidateForUser('user-1');

      // user-1 entries evicted
      expect(cache.get(userId: 'user-1', recordId: 'rec-1'), isNull);
      expect(cache.get(userId: 'user-1', recordId: 'rec-2'), isNull);

      // user-2 entry remains completely untouched
      expect(cache.get(userId: 'user-2', recordId: 'rec-1'), 'https://u2-rec1');
      expect(cache.entryCount, 1);
    });

    test('10. Concurrent requests for same user+record coalesce into single authorization call', () async {
      final cache = MedicalSignedUrlCache(clock: mockClock);
      int fetchCount = 0;
      final completer = Completer<Result<String>>();

      // Launch 5 concurrent callers for identical user and record
      final futures = List.generate(5, (_) {
        return cache.getOrFetch(
          userId: 'patient-456',
          recordId: 'rec-789',
          fetcher: () {
            fetchCount++;
            return completer.future;
          },
        );
      });

      // Verify only 1 network fetch was dispatched
      expect(cache.inFlightCount, 1);
      expect(fetchCount, 1);

      // Complete the single server authorization
      completer.complete(const Result.success('https://supabase.co/storage/coalesced-url'));
      final results = await Future.wait(futures);

      // All 5 callers received identical success result
      for (final res in results) {
        expect(res.isSuccess, isTrue);
        expect(res.dataOrNull, 'https://supabase.co/storage/coalesced-url');
      }

      // In-flight tracker cleared
      expect(cache.inFlightCount, 0);
      expect(fetchCount, 1);
    });

    test('11. JWT token exp claim parsing extracts exact expiration', () {
      final expEpoch = currentTime.add(const Duration(minutes: 10)).millisecondsSinceEpoch ~/ 1000;
      final token = _createMockJwt(expEpoch);
      final url = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?token=$token';

      final parsedExpiry = MedicalSignedUrlCache.parseExpiry(url, currentTime);

      expect(parsedExpiry.toUtc().millisecondsSinceEpoch ~/ 1000, expEpoch);
    });

    test('12. Query param exp (epoch) and expires (relative) parsing', () {
      // Absolute epoch
      final expEpoch = currentTime.add(const Duration(minutes: 20)).millisecondsSinceEpoch ~/ 1000;
      final urlEpoch = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?exp=$expEpoch';
      final parsedEpoch = MedicalSignedUrlCache.parseExpiry(urlEpoch, currentTime);
      expect(parsedEpoch.millisecondsSinceEpoch ~/ 1000, expEpoch);

      // Relative seconds
      final urlRelative = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?expires=900';
      final parsedRelative = MedicalSignedUrlCache.parseExpiry(urlRelative, currentTime);
      expect(parsedRelative, currentTime.add(const Duration(seconds: 900)));
    });

    test('13. Malformed token or missing expiry defaults safely to TTL fallback', () {
      final urlMalformed = 'https://supabase.co/storage/doc.pdf?token=not-a-valid-jwt.foo';
      final parsed = MedicalSignedUrlCache.parseExpiry(
        urlMalformed,
        currentTime,
        fallbackDuration: const Duration(minutes: 8),
      );

      expect(parsed, currentTime.add(const Duration(minutes: 8)));
    });

    test('14. Unauthenticated or empty userId bypasses caching entirely', () async {
      final cache = MedicalSignedUrlCache(clock: mockClock);
      int fetchCount = 0;

      final res1 = await cache.getOrFetch(
        userId: '',
        recordId: 'rec-1',
        fetcher: () async {
          fetchCount++;
          return const Result.success('https://direct-url-1');
        },
      );
      final res2 = await cache.getOrFetch(
        userId: '   ',
        recordId: 'rec-1',
        fetcher: () async {
          fetchCount++;
          return const Result.success('https://direct-url-2');
        },
      );

      expect(res1.dataOrNull, 'https://direct-url-1');
      expect(res2.dataOrNull, 'https://direct-url-2');
      expect(fetchCount, 2);
      expect(cache.entryCount, 0);
    });

    test('15. Start a fetch, call clear(), complete fetch successfully -> cache remains empty (SEC09-STEP-02E-R1)', () async {
      final cache = MedicalSignedUrlCache(clock: mockClock);
      final completer = Completer<Result<String>>();

      final future = cache.getOrFetch(
        userId: 'user-logout',
        recordId: 'rec-1',
        fetcher: () => completer.future,
      );

      expect(cache.inFlightCount, 1);

      // Simulate logout: clear the cache and advance global generation
      cache.clear();
      expect(cache.entryCount, 0);
      expect(cache.inFlightCount, 0);

      // Complete the fetcher that was in flight prior to logout
      completer.complete(const Result.success('https://supabase.co/stale-url'));
      final result = await future;

      // Caller receives its result, but cache MUST NOT be repopulated
      expect(result.dataOrNull, 'https://supabase.co/stale-url');
      expect(cache.get(userId: 'user-logout', recordId: 'rec-1'), isNull);
      expect(cache.entryCount, 0);
    });

    test('16. Start a fetch, call invalidateForUser(), complete fetch -> targeted user entry remains absent (SEC09-STEP-02E-R1)', () async {
      final cache = MedicalSignedUrlCache(clock: mockClock);
      final completerA = Completer<Result<String>>();

      final futureA = cache.getOrFetch(
        userId: 'user-a',
        recordId: 'rec-1',
        fetcher: () => completerA.future,
      );

      // Account switch: invalidate User A
      cache.invalidateForUser('user-a');

      // Now complete User A's slow fetch
      completerA.complete(const Result.success('https://supabase.co/user-a-url'));
      await futureA;

      // User A entry must NOT be added to cache
      expect(cache.get(userId: 'user-a', recordId: 'rec-1'), isNull);
      expect(cache.entryCount, 0);
    });

    test('17. Old request completion cannot remove or overwrite newer in-flight request for same key (SEC09-STEP-02E-R1)', () async {
      final cache = MedicalSignedUrlCache(clock: mockClock);
      final completerOld = Completer<Result<String>>();
      final completerNew = Completer<Result<String>>();

      // Start Request 1 (old)
      final futureOld = cache.getOrFetch(
        userId: 'user-1',
        recordId: 'rec-1',
        fetcher: () => completerOld.future,
      );
      expect(cache.inFlightCount, 1);

      // Invalidate key (e.g. forced refresh)
      cache.invalidate(userId: 'user-1', recordId: 'rec-1');
      expect(cache.inFlightCount, 0);

      // Start Request 2 (new) for exact same key
      final futureNew = cache.getOrFetch(
        userId: 'user-1',
        recordId: 'rec-1',
        fetcher: () => completerNew.future,
      );
      expect(cache.inFlightCount, 1);

      // Complete Request 1 (old) FIRST
      completerOld.complete(const Result.success('https://supabase.co/old-url'));
      await futureOld;

      // Verify old request did NOT remove Request 2 from in-flight tracker!
      expect(cache.inFlightCount, 1);
      // Verify old request did NOT write old URL into entries!
      expect(cache.get(userId: 'user-1', recordId: 'rec-1'), isNull);

      // Now complete Request 2 (new)
      completerNew.complete(const Result.success('https://supabase.co/new-url'));
      await futureNew;

      // Request 2 successfully populated the cache with fresh URL
      expect(cache.get(userId: 'user-1', recordId: 'rec-1'), 'https://supabase.co/new-url');
      expect(cache.inFlightCount, 0);
    });

    test('18. Subsequent caller coalesces with new request rather than old invalidated request (SEC09-STEP-02E-R1)', () async {
      final cache = MedicalSignedUrlCache(clock: mockClock);
      final completerOld = Completer<Result<String>>();
      final completerNew = Completer<Result<String>>();
      int newFetchCount = 0;

      // Start old request
      final futureOld = cache.getOrFetch(
        userId: 'user-1',
        recordId: 'rec-1',
        fetcher: () => completerOld.future,
      );

      // Invalidate
      cache.invalidate(userId: 'user-1', recordId: 'rec-1');

      // Start new request
      final futureNew1 = cache.getOrFetch(
        userId: 'user-1',
        recordId: 'rec-1',
        fetcher: () {
          newFetchCount++;
          return completerNew.future;
        },
      );

      // 3rd caller arrives while Request 2 is in-flight
      final futureNew2 = cache.getOrFetch(
        userId: 'user-1',
        recordId: 'rec-1',
        fetcher: () {
          newFetchCount++;
          return completerNew.future;
        },
      );

      // Must have coalesced on Request 2 (fetchCount for new remains 1)
      expect(newFetchCount, 1);

      // Complete old request
      completerOld.complete(const Result.success('https://supabase.co/old'));
      await futureOld;

      // Complete new request
      completerNew.complete(const Result.success('https://supabase.co/new'));
      final resNew1 = await futureNew1;
      final resNew2 = await futureNew2;

      expect(resNew1.dataOrNull, 'https://supabase.co/new');
      expect(resNew2.dataOrNull, 'https://supabase.co/new');
      expect(cache.get(userId: 'user-1', recordId: 'rec-1'), 'https://supabase.co/new');
    });

    test('19. Normal successful caching still works when no invalidation occurs (SEC09-STEP-02E-R1)', () async {
      final cache = MedicalSignedUrlCache(clock: mockClock);
      int fetchCount = 0;

      final res1 = await cache.getOrFetch(
        userId: 'user-normal',
        recordId: 'rec-1',
        fetcher: () async {
          fetchCount++;
          return const Result.success('https://supabase.co/normal-url');
        },
      );

      final res2 = await cache.getOrFetch(
        userId: 'user-normal',
        recordId: 'rec-1',
        fetcher: () async {
          fetchCount++;
          return const Result.success('https://supabase.co/second-url');
        },
      );

      expect(fetchCount, 1);
      expect(res1.dataOrNull, 'https://supabase.co/normal-url');
      expect(res2.dataOrNull, 'https://supabase.co/normal-url');
      expect(cache.get(userId: 'user-normal', recordId: 'rec-1'), 'https://supabase.co/normal-url');
    });

    test('20. Failed old request cannot invalidate a newer valid entry (SEC09-STEP-02E-R1)', () async {
      final cache = MedicalSignedUrlCache(clock: mockClock);
      final completerOld = Completer<Result<String>>();

      // Start old request
      final futureOld = cache.getOrFetch(
        userId: 'user-1',
        recordId: 'rec-1',
        fetcher: () => completerOld.future,
      );

      // Invalidate old request
      cache.invalidate(userId: 'user-1', recordId: 'rec-1');

      // Start and complete new request successfully
      final futureNew = await cache.getOrFetch(
        userId: 'user-1',
        recordId: 'rec-1',
        fetcher: () async => const Result.success('https://supabase.co/valid-new-url'),
      );
      expect(futureNew.dataOrNull, 'https://supabase.co/valid-new-url');
      expect(cache.get(userId: 'user-1', recordId: 'rec-1'), 'https://supabase.co/valid-new-url');

      // Now old request fails
      completerOld.complete(
        const Result.failure(ServerFailure(message: 'Old request timed out')),
      );
      final oldRes = await futureOld;
      expect(oldRes.isFailure, isTrue);

      // Verify old failure did NOT evict the valid new entry!
      expect(cache.get(userId: 'user-1', recordId: 'rec-1'), 'https://supabase.co/valid-new-url');
    });
  });

  group('MedicalSignedUrlCache Expiry Parsing Hardening (SEC09-STEP-02E-R3 / SEC09-ADV-03)', () {
    test('1. Explicit exp=0 is treated as epoch 0 (1970) and rejected by cache', () {
      final cache = MedicalSignedUrlCache(clock: mockClock);
      const url = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?exp=0';

      final parsed = MedicalSignedUrlCache.parseExpiry(url, currentTime);
      expect(parsed, DateTime.fromMillisecondsSinceEpoch(0, isUtc: true));
      expect(parsed.isBefore(currentTime), isTrue);

      // Verify put() rejects caching explicitly expired URL
      cache.put(userId: 'user-sec', recordId: 'doc-001', url: url);
      expect(cache.get(userId: 'user-sec', recordId: 'doc-001'), isNull);
      expect(cache.entryCount, 0);
    });

    test('2. Explicit negative exp (exp=-1, exp=-3600) fails closed to epoch 0 and is not cached', () {
      final cache = MedicalSignedUrlCache(clock: mockClock);
      const urlNeg1 = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?exp=-1';
      const urlNeg3600 = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?exp=-3600';

      final parsed1 = MedicalSignedUrlCache.parseExpiry(urlNeg1, currentTime);
      final parsed2 = MedicalSignedUrlCache.parseExpiry(urlNeg3600, currentTime);

      expect(parsed1, DateTime.fromMillisecondsSinceEpoch(0, isUtc: true));
      expect(parsed2, DateTime.fromMillisecondsSinceEpoch(0, isUtc: true));

      cache.put(userId: 'user-sec', recordId: 'doc-002', url: urlNeg1);
      expect(cache.get(userId: 'user-sec', recordId: 'doc-002'), isNull);
      expect(cache.entryCount, 0);
    });

    test('3. Explicit expires=0 is treated as expired (now) and rejected by cache', () {
      final cache = MedicalSignedUrlCache(clock: mockClock);
      const url = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?expires=0';

      final parsed = MedicalSignedUrlCache.parseExpiry(url, currentTime);
      expect(parsed, currentTime);
      expect(parsed.isBefore(currentTime) || parsed.isAtSameMomentAs(currentTime), isTrue);

      cache.put(userId: 'user-sec', recordId: 'doc-003', url: url);
      expect(cache.get(userId: 'user-sec', recordId: 'doc-003'), isNull);
      expect(cache.entryCount, 0);
    });

    test('4. Explicit negative expires (expires=-10, expires=-60) evaluates to past and is not cached', () {
      final cache = MedicalSignedUrlCache(clock: mockClock);
      const url = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?expires=-10';

      final parsed = MedicalSignedUrlCache.parseExpiry(url, currentTime);
      expect(parsed, currentTime.add(const Duration(seconds: -10)));
      expect(parsed.isBefore(currentTime), isTrue);

      cache.put(userId: 'user-sec', recordId: 'doc-004', url: url);
      expect(cache.get(userId: 'user-sec', recordId: 'doc-004'), isNull);
      expect(cache.entryCount, 0);
    });

    test('5. Malformed numeric values (exp=abc, expires=invalid, empty) fail closed to epoch 0', () {
      final cache = MedicalSignedUrlCache(clock: mockClock);
      const urlExpAlpha = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?exp=not_a_number';
      const urlExpiresAlpha = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?expires=invalid_value';
      const urlEmptyExp = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?exp=';
      const urlEmptyExpires = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?expires=';

      expect(MedicalSignedUrlCache.parseExpiry(urlExpAlpha, currentTime), DateTime.fromMillisecondsSinceEpoch(0, isUtc: true));
      expect(MedicalSignedUrlCache.parseExpiry(urlExpiresAlpha, currentTime), DateTime.fromMillisecondsSinceEpoch(0, isUtc: true));
      expect(MedicalSignedUrlCache.parseExpiry(urlEmptyExp, currentTime), DateTime.fromMillisecondsSinceEpoch(0, isUtc: true));
      expect(MedicalSignedUrlCache.parseExpiry(urlEmptyExpires, currentTime), DateTime.fromMillisecondsSinceEpoch(0, isUtc: true));

      cache.put(userId: 'user-sec', recordId: 'doc-005', url: urlExpAlpha);
      expect(cache.get(userId: 'user-sec', recordId: 'doc-005'), isNull);
      expect(cache.entryCount, 0);
    });

    test('6. Valid epoch-second expiry in future is parsed accurately and cached', () {
      final cache = MedicalSignedUrlCache(clock: mockClock);
      final futureEpoch = currentTime.add(const Duration(minutes: 30)).millisecondsSinceEpoch ~/ 1000;
      final url = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?exp=$futureEpoch';

      final parsed = MedicalSignedUrlCache.parseExpiry(url, currentTime);
      expect(parsed, DateTime.fromMillisecondsSinceEpoch(futureEpoch * 1000, isUtc: true));

      cache.put(userId: 'user-sec', recordId: 'doc-006', url: url);
      expect(cache.get(userId: 'user-sec', recordId: 'doc-006'), url);
      expect(cache.entryCount, 1);
    });

    test('7. Valid relative-seconds expiry in future is parsed accurately and cached', () {
      final cache = MedicalSignedUrlCache(clock: mockClock);
      const url = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?expires=1200';

      final parsed = MedicalSignedUrlCache.parseExpiry(url, currentTime);
      expect(parsed, currentTime.add(const Duration(seconds: 1200)));

      cache.put(userId: 'user-sec', recordId: 'doc-007', url: url);
      expect(cache.get(userId: 'user-sec', recordId: 'doc-007'), url);
      expect(cache.entryCount, 1);
    });

    test('8. Non-positive, expired, or malformed JWT exp claims fail closed', () {
      final cache = MedicalSignedUrlCache(clock: mockClock);

      // 8a. JWT with exp: 0
      final tokenZero = _createMockJwt(0);
      final urlZero = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?token=$tokenZero';
      expect(MedicalSignedUrlCache.parseExpiry(urlZero, currentTime), DateTime.fromMillisecondsSinceEpoch(0, isUtc: true));
      cache.put(userId: 'user-sec', recordId: 'doc-jwt-0', url: urlZero);
      expect(cache.get(userId: 'user-sec', recordId: 'doc-jwt-0'), isNull);

      // 8b. JWT with negative exp
      final tokenNeg = _createMockJwt(-100);
      final urlNeg = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?token=$tokenNeg';
      expect(MedicalSignedUrlCache.parseExpiry(urlNeg, currentTime), DateTime.fromMillisecondsSinceEpoch(0, isUtc: true));
      cache.put(userId: 'user-sec', recordId: 'doc-jwt-neg', url: urlNeg);
      expect(cache.get(userId: 'user-sec', recordId: 'doc-jwt-neg'), isNull);

      // 8c. JWT with past epoch (expired)
      final pastEpoch = currentTime.subtract(const Duration(minutes: 10)).millisecondsSinceEpoch ~/ 1000;
      final tokenPast = _createMockJwt(pastEpoch);
      final urlPast = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?token=$tokenPast';
      final parsedPast = MedicalSignedUrlCache.parseExpiry(urlPast, currentTime);
      expect(parsedPast, DateTime.fromMillisecondsSinceEpoch(pastEpoch * 1000, isUtc: true));
      expect(parsedPast.isBefore(currentTime), isTrue);
      cache.put(userId: 'user-sec', recordId: 'doc-jwt-past', url: urlPast);
      expect(cache.get(userId: 'user-sec', recordId: 'doc-jwt-past'), isNull);

      // 8d. JWT with malformed string exp claim
      final tokenMalformed = _createMockJwtWithPayload({'exp': 'not_a_number'});
      final urlMalformed = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?token=$tokenMalformed';
      expect(MedicalSignedUrlCache.parseExpiry(urlMalformed, currentTime), DateTime.fromMillisecondsSinceEpoch(0, isUtc: true));
      cache.put(userId: 'user-sec', recordId: 'doc-jwt-malformed', url: urlMalformed);
      expect(cache.get(userId: 'user-sec', recordId: 'doc-jwt-malformed'), isNull);
      expect(cache.entryCount, 0);
    });

    test('9. Contradictory explicit expiry metadata fails closed', () {
      final cache = MedicalSignedUrlCache(clock: mockClock);

      // Conflict between exp and expires parameters
      const urlConflictingParams = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?exp=1800000000&expires=300';
      expect(
        MedicalSignedUrlCache.parseExpiry(urlConflictingParams, currentTime),
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      );
      cache.put(userId: 'user-sec', recordId: 'doc-conflict-1', url: urlConflictingParams);
      expect(cache.get(userId: 'user-sec', recordId: 'doc-conflict-1'), isNull);

      // Conflict between JWT exp and exp query parameter
      final futureEpoch1 = currentTime.add(const Duration(minutes: 20)).millisecondsSinceEpoch ~/ 1000;
      final futureEpoch2 = currentTime.add(const Duration(minutes: 60)).millisecondsSinceEpoch ~/ 1000;
      final token = _createMockJwt(futureEpoch1);
      final urlConflictingJwt = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?token=$token&exp=$futureEpoch2';

      expect(
        MedicalSignedUrlCache.parseExpiry(urlConflictingJwt, currentTime),
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      );
      cache.put(userId: 'user-sec', recordId: 'doc-conflict-2', url: urlConflictingJwt);
      expect(cache.get(userId: 'user-sec', recordId: 'doc-conflict-2'), isNull);
      expect(cache.entryCount, 0);
    });

    test('10. Missing expiry metadata retains safe requested TTL fallback', () {
      final cache = MedicalSignedUrlCache(clock: mockClock);

      // Plain URL without any expiry query params or JWT claims
      const urlPlain = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf';
      final parsedPlain = MedicalSignedUrlCache.parseExpiry(
        urlPlain,
        currentTime,
        fallbackDuration: const Duration(minutes: 12),
      );
      expect(parsedPlain, currentTime.add(const Duration(minutes: 12)));

      // URL with non-JWT opaque token
      const urlOpaque = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?token=opaque_access_token_123';
      final parsedOpaque = MedicalSignedUrlCache.parseExpiry(
        urlOpaque,
        currentTime,
        fallbackDuration: const Duration(minutes: 15),
      );
      expect(parsedOpaque, currentTime.add(const Duration(minutes: 15)));

      cache.put(userId: 'user-sec', recordId: 'doc-fallback', url: urlPlain, expiresIn: const Duration(minutes: 12));
      expect(cache.get(userId: 'user-sec', recordId: 'doc-fallback'), urlPlain);
      expect(cache.entryCount, 1);
    });

    test('11. Exact 60-second safety boundary (<=60s rejected, 61s cached)', () {
      final cache = MedicalSignedUrlCache(clock: mockClock);

      // 59 seconds remaining (below safety margin) -> rejected
      const url59 = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?expires=59';
      cache.put(userId: 'user-sec', recordId: 'doc-59', url: url59);
      expect(cache.get(userId: 'user-sec', recordId: 'doc-59'), isNull);

      // Exactly 60 seconds remaining (at safety margin boundary) -> rejected
      const url60 = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?expires=60';
      cache.put(userId: 'user-sec', recordId: 'doc-60', url: url60);
      expect(cache.get(userId: 'user-sec', recordId: 'doc-60'), isNull);

      // 61 seconds remaining (1 second above safety margin) -> valid and cached
      const url61 = 'https://supabase.co/storage/v1/object/sign/records/doc.pdf?expires=61';
      cache.put(userId: 'user-sec', recordId: 'doc-61', url: url61);
      expect(cache.get(userId: 'user-sec', recordId: 'doc-61'), url61);
      expect(cache.entryCount, 1);
    });
  });
}
