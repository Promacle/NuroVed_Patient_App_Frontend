import 'dart:io';
import 'package:flutter/foundation.dart';
import '../../utils/app_logger.dart';
import '../intelligence/ocr_temporary_file_scavenger.dart';
import '../scanner/document_scanner_service.dart';
import '../../../features/records/widgets/medical_document_pdf_viewer.dart';

/// Detailed result metrics for temporary document cleanup operations.
class TemporaryCleanupResult {
  final int ocrFilesDeleted;
  final int pdfFilesDeleted;
  final int scannerFilesDeleted;
  final int errorsCount;

  const TemporaryCleanupResult({
    this.ocrFilesDeleted = 0,
    this.pdfFilesDeleted = 0,
    this.scannerFilesDeleted = 0,
    this.errorsCount = 0,
  });

  int get totalDeleted =>
      ocrFilesDeleted + pdfFilesDeleted + scannerFilesDeleted;
  bool get hasErrors => errorsCount > 0;

  @override
  String toString() =>
      'TemporaryCleanupResult(ocrDeleted: $ocrFilesDeleted, pdfDeleted: $pdfFilesDeleted, scannerDeleted: $scannerFilesDeleted, errors: $errorsCount)';
}

/// Centralized coordinator responsible for orchestrating the purge of NuroVed-owned
/// temporary medical document files across OCR, PDF viewer, and document scanner
/// pipelines upon user logout or account deletion (SEC-05 Phase 4).
class SecureTemporaryFileCoordinator {
  static SecureTemporaryFileCoordinator? _instance;
  static SecureTemporaryFileCoordinator get instance =>
      _instance ??= SecureTemporaryFileCoordinator();

  final Future<Directory> Function()? _tempDirProvider;
  final OcrTemporaryFileScavenger? _ocrScavenger;

  SecureTemporaryFileCoordinator({
    Future<Directory> Function()? tempDirProvider,
    OcrTemporaryFileScavenger? ocrScavenger,
  })  : _tempDirProvider = tempDirProvider,
        _ocrScavenger = ocrScavenger;

  @visibleForTesting
  static void setMockInstance(SecureTemporaryFileCoordinator? mock) {
    _instance = mock;
  }

  static bool _hasRunPdfScavenge = false;

  /// Resets PDF scavenger state for test isolation.
  @visibleForTesting
  static void resetPdfScavengeForTesting() {
    _hasRunPdfScavenge = false;
  }

  /// Dedicated subdirectory for rendered PDF document viewing cache.
  static const String pdfCacheDirName = 'nuroved_pdf_cache';

  /// Performs comprehensive, safe cleanup of all NuroVed-owned temporary medical
  /// files upon user logout.
  ///
  /// Guarantees:
  /// - Purges all inactive OCR temporary files via [OcrTemporaryFileScavenger].
  /// - Purges all inactive PDF viewer cache files in [pdfCacheDirName].
  /// - Purges any in-flight temporary scan/camera fallback files with containment checks.
  /// - Strictly preserves user-selected gallery images and persistent records.
  /// - Never deletes files actively held by open native viewers or in-flight OCR.
  /// - Idempotent, non-blocking, and safely handles missing directories and filesystem errors.
  Future<TemporaryCleanupResult> cleanOnLogout({
    Duration activeOcrTimeout = const Duration(milliseconds: 1500),
  }) async {
    int ocrDeleted = 0;
    int pdfDeleted = 0;
    int scannerDeleted = 0;
    int errorsCount = 0;

    AppLogger.info(
      '[SecureTemporaryFileCoordinator] Starting secure logout cache cleanup',
    );

    // 1. Purge OCR temporary files
    try {
      final scavenger = _ocrScavenger ??
          (OcrTemporaryFileScavenger(tempDirProvider: _tempDirProvider));
      ocrDeleted = await scavenger.purgeInactiveOcrFiles(
        activeWaitTimeout: activeOcrTimeout,
      );
    } catch (e, stack) {
      errorsCount++;
      AppLogger.warning(
        '[SecureTemporaryFileCoordinator] Failed during OCR cache purge',
        e,
        stack,
      );
    }

    // 2. Purge PDF viewer cache files
    try {
      pdfDeleted = await cleanPdfCache(tempDirProvider: _tempDirProvider);
    } catch (e, stack) {
      errorsCount++;
      AppLogger.warning(
        '[SecureTemporaryFileCoordinator] Failed during PDF cache purge',
        e,
        stack,
      );
    }

    // 3. Purge in-flight scanner temporary files
    try {
      scannerDeleted = await cleanInFlightScanFiles(
        tempDirProvider: _tempDirProvider,
      );
    } catch (e, stack) {
      errorsCount++;
      AppLogger.warning(
        '[SecureTemporaryFileCoordinator] Failed during scanner cache purge',
        e,
        stack,
      );
    }

    final result = TemporaryCleanupResult(
      ocrFilesDeleted: ocrDeleted,
      pdfFilesDeleted: pdfDeleted,
      scannerFilesDeleted: scannerDeleted,
      errorsCount: errorsCount,
    );

    AppLogger.info(
      '[SecureTemporaryFileCoordinator] Logout cleanup completed: $result',
    );
    return result;
  }

  /// Purges inactive PDF viewer files in [pdfCacheDirName].
  /// Never deletes files currently held by an active [MedicalDocumentPdfViewer].
  Future<int> cleanPdfCache({
    Future<Directory> Function()? tempDirProvider,
  }) async {
    int deleted = 0;
    try {
      final baseDir = await OcrTemporaryFileScavenger.resolveBaseTempDir(
        provider: tempDirProvider ?? _tempDirProvider,
      );
      final pdfDir = Directory('${baseDir.path}/$pdfCacheDirName');

      if (!pdfDir.existsSync()) {
        return 0;
      }

      final canonicalDirPath = pdfDir.resolveSymbolicLinksSync();
      final canonicalPrefix = canonicalDirPath.endsWith(Platform.pathSeparator)
          ? canonicalDirPath
          : '$canonicalDirPath${Platform.pathSeparator}';

      final pdfPattern = RegExp(r'^nuroved_pdf_.*\.pdf$');
      final entities = pdfDir.listSync(followLinks: false);

      for (final entity in entities) {
        try {
          if (FileSystemEntity.isLinkSync(entity.path) || entity is! File) {
            continue;
          }

          final filename = entity.uri.pathSegments.isNotEmpty
              ? entity.uri.pathSegments.last
              : entity.path.split(Platform.pathSeparator).last;

          if (!pdfPattern.hasMatch(filename)) {
            continue;
          }

          final resolvedPath = entity.resolveSymbolicLinksSync();
          if (!resolvedPath.startsWith(canonicalPrefix)) {
            AppLogger.warning(
              '[SecureTemporaryFileCoordinator] Path containment violation in PDF cache: ${entity.path}',
            );
            continue;
          }

          // Never delete a file being read by an actively mounted native PDF viewer
          if (MedicalDocumentPdfViewer.isActiveViewerFile(entity.path) ||
              MedicalDocumentPdfViewer.isActiveViewerFile(resolvedPath)) {
            continue;
          }

          entity.deleteSync();
          deleted++;
        } catch (e, stack) {
          AppLogger.warning(
            '[SecureTemporaryFileCoordinator] Failed to delete temp PDF file: ${entity.path}',
            e,
            stack,
          );
        }
      }
    } catch (e, stack) {
      AppLogger.warning(
        '[SecureTemporaryFileCoordinator] Error cleaning PDF cache directory',
        e,
        stack,
      );
      rethrow;
    }
    return deleted;
  }

  /// Scavenges stale PDF temporary cache files older than [maxAge] (default 24 hours).
  ///
  /// Guarantees:
  /// - Idempotent: runs once per app launch unless [force] is true.
  /// - Confined: only operates within [pdfCacheDirName], never following symlinks.
  /// - Exact matching: only targets valid NuroVed PDF cache files with v4 UUIDs.
  /// - Non-destructive: preserves active viewer files and files younger than [maxAge].
  /// - Non-blocking: failures are logged safely without exposing medical or sensitive data.
  Future<int> scavengeStalePdfFiles({
    bool force = false,
    Duration maxAge = const Duration(hours: 24),
    DateTime Function()? nowProvider,
    Future<Directory> Function()? tempDirProvider,
  }) async {
    if (_hasRunPdfScavenge && !force) {
      return 0;
    }
    _hasRunPdfScavenge = true;

    int deleted = 0;
    try {
      final baseDir = await OcrTemporaryFileScavenger.resolveBaseTempDir(
        provider: tempDirProvider ?? _tempDirProvider,
      );
      final pdfDir = Directory('${baseDir.path}/$pdfCacheDirName');

      if (!pdfDir.existsSync()) {
        return 0;
      }

      final canonicalDirPath = pdfDir.resolveSymbolicLinksSync();
      final canonicalPrefix = canonicalDirPath.endsWith(Platform.pathSeparator)
          ? canonicalDirPath
          : '$canonicalDirPath${Platform.pathSeparator}';

      final pdfPattern = RegExp(
        r'^nuroved_pdf_[a-zA-Z0-9_\-]+_([0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12})\.pdf$',
      );
      final entities = pdfDir.listSync(followLinks: false);
      final now = nowProvider != null ? nowProvider() : DateTime.now();

      for (final entity in entities) {
        try {
          if (FileSystemEntity.isLinkSync(entity.path) || entity is! File) {
            continue;
          }

          final filename = entity.uri.pathSegments.isNotEmpty
              ? entity.uri.pathSegments.last
              : entity.path.split(Platform.pathSeparator).last;

          if (!pdfPattern.hasMatch(filename)) {
            continue;
          }

          final resolvedPath = entity.resolveSymbolicLinksSync();
          if (!resolvedPath.startsWith(canonicalPrefix)) {
            AppLogger.warning(
              '[SecureTemporaryFileCoordinator] Path containment violation in PDF scavenger: ${entity.path}',
            );
            continue;
          }

          // Never delete a file actively rendered by an open viewer
          if (MedicalDocumentPdfViewer.isActiveViewerFile(entity.path) ||
              MedicalDocumentPdfViewer.isActiveViewerFile(resolvedPath)) {
            continue;
          }

          final stat = entity.statSync();
          if (now.difference(stat.modified) >= maxAge) {
            entity.deleteSync();
            deleted++;
          }
        } catch (e, stack) {
          AppLogger.warning(
            '[SecureTemporaryFileCoordinator] Failed to delete stale PDF cache file',
            e,
            stack,
          );
        }
      }
    } catch (e, stack) {
      AppLogger.warning(
        '[SecureTemporaryFileCoordinator] Error during startup PDF cache scavenging',
        e,
        stack,
      );
    }
    return deleted;
  }

  /// Cleans up any in-flight scanner/camera fallback files tracked by [DocumentScannerService].
  /// Strictly verifies that each path resides within an approved application temporary directory.
  /// User-selected gallery images and persistent records are never tracked or deleted.
  Future<int> cleanInFlightScanFiles({
    Future<Directory> Function()? tempDirProvider,
  }) async {
    int deleted = 0;
    final activeFiles =
        List<String>.from(DocumentScannerService.activeScanFiles);

    String? canonicalPrefix;
    try {
      final baseDir = await OcrTemporaryFileScavenger.resolveBaseTempDir(
        provider: tempDirProvider ?? _tempDirProvider,
      );
      final canonicalBase = baseDir.resolveSymbolicLinksSync();
      canonicalPrefix = canonicalBase.endsWith(Platform.pathSeparator)
          ? canonicalBase
          : '$canonicalBase${Platform.pathSeparator}';
    } catch (e, stack) {
      AppLogger.warning(
        '[SecureTemporaryFileCoordinator] Failed to resolve base temp dir for scanner cleanup',
        e,
        stack,
      );
    }

    for (final path in activeFiles) {
      try {
        DocumentScannerService.unregisterActiveScanFile(path);

        // 1. Path format validation: reject relative paths and traversal attempts
        if (path.isEmpty || !File(path).isAbsolute || path.contains('..')) {
          AppLogger.warning(
            '[SecureTemporaryFileCoordinator] Rejected relative or traversal scan path',
          );
          continue;
        }

        final file = File(path);

        // 2. Reject non-existent, symlinks, and directories
        if (!file.existsSync() ||
            FileSystemEntity.isLinkSync(path) ||
            FileSystemEntity.isDirectorySync(path)) {
          continue;
        }

        // 3. Verify canonical path containment within approved base directory
        if (canonicalPrefix != null) {
          final canonicalPath = file.resolveSymbolicLinksSync();
          if (!canonicalPath.startsWith(canonicalPrefix)) {
            AppLogger.warning(
              '[SecureTemporaryFileCoordinator] Path containment violation for in-flight scan file',
            );
            continue;
          }
        }

        file.deleteSync();
        deleted++;
      } catch (e, stack) {
        AppLogger.warning(
          '[SecureTemporaryFileCoordinator] Failed to clean in-flight scan file',
          e,
          stack,
        );
      }
    }
    return deleted;
  }
}
