import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import '../../utils/app_logger.dart';

/// Service responsible for managing the dedicated application-private OCR temporary directory
/// and scavenging stale OCR intermediate files left behind by crashes or process terminations.
class OcrTemporaryFileScavenger {
  static OcrTemporaryFileScavenger? _instance;
  static OcrTemporaryFileScavenger get instance =>
      _instance ??= OcrTemporaryFileScavenger();

  /// Dedicated subdirectory for on-device OCR temporary files.
  static const String ocrTempDirName = 'nuroved_ocr_temp';

  /// Default conservative age threshold: 24 hours.
  static const Duration defaultMaxAge = Duration(hours: 24);

  final Future<Directory> Function()? _tempDirProvider;
  final DateTime Function()? _nowProvider;
  final Duration _maxAge;

  static final Set<String> _activeSessionFiles = <String>{};
  static bool _hasRun = false;

  OcrTemporaryFileScavenger({
    Future<Directory> Function()? tempDirProvider,
    DateTime Function()? nowProvider,
    Duration maxAge = defaultMaxAge,
  })  : _tempDirProvider = tempDirProvider,
        _nowProvider = nowProvider,
        _maxAge = maxAge;

  /// Registers a file created during the current application session.
  /// The scavenger will NEVER delete active session files.
  static void registerActiveSessionFile(String path) {
    _activeSessionFiles.add(path);
  }

  /// Unregisters an active session file upon normal completion or cleanup.
  static void unregisterActiveSessionFile(String path) {
    _activeSessionFiles.remove(path);
  }

  /// Checks if a path is actively tracked as a current session file.
  static bool isCurrentSessionFile(String path) {
    return _activeSessionFiles.contains(path);
  }

  /// Clears active session tracking and resets the execution guard for deterministic testing.
  @visibleForTesting
  static void resetForTesting({OcrTemporaryFileScavenger? mockInstance}) {
    _hasRun = false;
    _activeSessionFiles.clear();
    _instance = mockInstance;
  }

  /// Resolves the base application temporary directory via [path_provider]
  /// with fallback for headless test environments.
  static Future<Directory> resolveBaseTempDir({
    Future<Directory> Function()? provider,
  }) async {
    if (provider != null) {
      return await provider();
    }
    try {
      return await getTemporaryDirectory();
    } catch (_) {
      final systemTemp = Directory.systemTemp;
      final fallbackDir = Directory('${systemTemp.path}/nuroved_app_cache');
      if (!fallbackDir.existsSync()) {
        fallbackDir.createSync(recursive: true);
      }
      return fallbackDir;
    }
  }

  /// Resolves this instance's base temporary directory.
  Future<Directory> resolveBaseTempDirInstance() async {
    return await resolveBaseTempDir(provider: _tempDirProvider);
  }

  /// Generates a cryptographically unpredictable, collision-resistant filename
  /// strictly for temporary OCR processing. Never contains patient data.
  static String generateSecureOcrFilename({DateTime? timestamp}) {
    final time = timestamp ?? DateTime.now();
    final millis = time.millisecondsSinceEpoch;

    // 128-bit CSPRNG token
    final random = Random.secure();
    final bytes = Uint8List(16);
    for (int i = 0; i < 16; i++) {
      bytes[i] = random.nextInt(256);
    }

    // RFC 4122 v4 UUID format
    bytes[6] = (bytes[6] & 0x0f) | 0x40; // Version 4
    bytes[8] = (bytes[8] & 0x3f) | 0x80; // Variant RFC 4122
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final uuid =
        '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';

    return 'nuroved_ocr_${millis}_$uuid.jpg';
  }

  /// Scavenges stale OCR temporary files older than [_maxAge] (default 24h).
  ///
  /// Guarantees:
  /// - Idempotent: runs once per application lifecycle unless [force] is true.
  /// - Confined: only operates within [ocrTempDirName], never following symlinks or parent directories.
  /// - Non-destructive: ignores non-OCR files and active session files.
  /// - Non-blocking: logs failures safely without crashing or delaying application startup.
  Future<int> scavengeStaleFiles({bool force = false}) async {
    if (_hasRun && !force) {
      return 0;
    }
    _hasRun = true;

    int deletedCount = 0;
    try {
      final baseDir = await resolveBaseTempDirInstance();
      final ocrDir = Directory('${baseDir.path}/$ocrTempDirName');

      if (!ocrDir.existsSync()) {
        return 0;
      }

      final canonicalDirPath = ocrDir.resolveSymbolicLinksSync();
      final canonicalPrefix = canonicalDirPath.endsWith(Platform.pathSeparator)
          ? canonicalDirPath
          : '$canonicalDirPath${Platform.pathSeparator}';
      final nowProvider = _nowProvider;
      final now = nowProvider != null ? nowProvider() : DateTime.now();

      // Strict regex matching genuine NuroVed OCR temporary files
      final ocrFilePattern = RegExp(
        r'^nuroved_ocr_(\d+)_([0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12})\.jpg$',
      );

      // List entities without following symbolic links
      final entities = ocrDir.listSync(followLinks: false);

      for (final entity in entities) {
        try {
          // 1. Avoid following symlinks
          if (FileSystemEntity.isLinkSync(entity.path)) {
            continue;
          }

          // 2. Target regular files only (never subdirectories)
          if (entity is! File) {
            continue;
          }

          final filename = entity.uri.pathSegments.isNotEmpty
              ? entity.uri.pathSegments.last
              : entity.path.split(Platform.pathSeparator).last;

          // 3. Ignore unrelated files
          if (!ocrFilePattern.hasMatch(filename)) {
            continue;
          }

          // 4. Path containment verification (enforce strict directory boundary)
          final resolvedFilePath = entity.resolveSymbolicLinksSync();
          if (!resolvedFilePath.startsWith(canonicalPrefix)) {
            AppLogger.warning(
              '[OcrTemporaryFileScavenger] Path containment violation detected: ${entity.path}',
            );
            continue;
          }

          // 5. Never delete files belonging to the active application session
          if (isCurrentSessionFile(entity.path) ||
              isCurrentSessionFile(resolvedFilePath)) {
            continue;
          }

          // 6. Age threshold calculation
          final stat = entity.statSync();
          final age = now.difference(stat.modified);

          final match = ocrFilePattern.firstMatch(filename);
          DateTime? filenameTime;
          if (match != null && match.group(1) != null) {
            final millis = int.tryParse(match.group(1)!);
            if (millis != null) {
              filenameTime = DateTime.fromMillisecondsSinceEpoch(millis);
            }
          }

          final effectiveAge =
              filenameTime != null && filenameTime.isBefore(stat.modified)
                  ? now.difference(filenameTime)
                  : age;

          // Only delete if strictly older than _maxAge (24 hours)
          if (effectiveAge >= _maxAge) {
            entity.deleteSync();
            deletedCount++;
          }
        } catch (e, stack) {
          AppLogger.warning(
            '[OcrTemporaryFileScavenger] Failed to delete stale OCR file: ${entity.path}',
            e,
            stack,
          );
        }
      }
    } catch (e, stack) {
      AppLogger.warning(
        '[OcrTemporaryFileScavenger] Error during startup OCR scavenging',
        e,
        stack,
      );
    }

    return deletedCount;
  }

  /// Returns the current number of active session files in flight.
  static int get activeSessionFilesCount => _activeSessionFiles.length;

  /// Purges all non-active OCR temporary files in [ocrTempDirName] on logout.
  ///
  /// If active OCR operations are in flight, optionally waits up to [activeWaitTimeout]
  /// for them to complete. Active session files are never deleted while in use; their
  /// respective operations will delete them upon completion in `finally`.
  Future<int> purgeInactiveOcrFiles({
    Duration activeWaitTimeout = const Duration(milliseconds: 1500),
  }) async {
    // 1. If in-flight OCR operations exist, allow a bounded wait window for completion
    if (_activeSessionFiles.isNotEmpty && activeWaitTimeout > Duration.zero) {
      final deadline = DateTime.now().add(activeWaitTimeout);
      while (_activeSessionFiles.isNotEmpty &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
    }

    int deletedCount = 0;
    try {
      final baseDir = await resolveBaseTempDirInstance();
      final ocrDir = Directory('${baseDir.path}/$ocrTempDirName');

      if (!ocrDir.existsSync()) {
        return 0;
      }

      final canonicalDirPath = ocrDir.resolveSymbolicLinksSync();
      final canonicalPrefix = canonicalDirPath.endsWith(Platform.pathSeparator)
          ? canonicalDirPath
          : '$canonicalDirPath${Platform.pathSeparator}';

      final ocrFilePattern = RegExp(
        r'^nuroved_ocr_(\d+)_([0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12})\.jpg$',
      );

      final entities = ocrDir.listSync(followLinks: false);

      for (final entity in entities) {
        try {
          // Avoid following symlinks
          if (FileSystemEntity.isLinkSync(entity.path)) {
            continue;
          }

          // Target regular files only
          if (entity is! File) {
            continue;
          }

          final filename = entity.uri.pathSegments.isNotEmpty
              ? entity.uri.pathSegments.last
              : entity.path.split(Platform.pathSeparator).last;

          if (!ocrFilePattern.hasMatch(filename)) {
            continue;
          }

          final resolvedFilePath = entity.resolveSymbolicLinksSync();
          if (!resolvedFilePath.startsWith(canonicalPrefix)) {
            AppLogger.warning(
              '[OcrTemporaryFileScavenger] Path containment violation detected during purge: ${entity.path}',
            );
            continue;
          }

          // Never delete files belonging to an active OCR session
          if (isCurrentSessionFile(entity.path) ||
              isCurrentSessionFile(resolvedFilePath)) {
            continue;
          }

          // Purge all non-active OCR files on logout regardless of age
          entity.deleteSync();
          deletedCount++;
        } catch (e, stack) {
          AppLogger.warning(
            '[OcrTemporaryFileScavenger] Failed to purge OCR temp file: ${entity.path}',
            e,
            stack,
          );
        }
      }
    } catch (e, stack) {
      AppLogger.warning(
        '[OcrTemporaryFileScavenger] Error during logout OCR purging',
        e,
        stack,
      );
      rethrow;
    }

    return deletedCount;
  }
}
