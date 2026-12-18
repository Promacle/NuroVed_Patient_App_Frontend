import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../../../core/config/app_config.dart';
import '../../../../core/localization/app_localizations_extension.dart';
import '../../../../core/models/medical_record.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/app_logger.dart';
import '../../../../core/utils/binary_file_validator.dart';
import '../../profile/controllers/profile_controller.dart';
import '../controllers/records_controller.dart';
import '../widgets/medical_document_pdf_viewer.dart';

/// Represents the result of validating a medical document signed URL against trusted origin policies.
@immutable
class DocumentSignedUrlValidationResult {
  final bool isValid;
  final bool isFake;
  final Uri? uri;
  final String? failureReason;

  const DocumentSignedUrlValidationResult.valid(Uri this.uri)
      : isValid = true,
        isFake = false,
        failureReason = null;

  const DocumentSignedUrlValidationResult.fake(Uri this.uri)
      : isValid = true,
        isFake = true,
        failureReason = null;

  const DocumentSignedUrlValidationResult.invalid(this.failureReason)
      : isValid = false,
        isFake = false,
        uri = null;

  @override
  String toString() {
    if (isValid) {
      return isFake
          ? 'DocumentSignedUrlValidationResult.fake'
          : 'DocumentSignedUrlValidationResult.valid';
    }
    return 'DocumentSignedUrlValidationResult.invalid($failureReason)';
  }
}

/// Secure, authenticated in-app viewer for medical documents (PDFs and images).
///
/// Strictly enforces patient authorization, retrieves files via authenticated channels,
/// validates magic bytes signatures to prevent binary display corruption,
/// and delegates PDF rendering to native mobile PDF engines (PDFKit / PdfRenderer).
class SecureDocumentViewerScreen extends StatefulWidget {
  final MedicalRecord record;
  final Uint8List? initialBytes;
  final bool? isTestMode;
  final http.Client? httpClient;

  const SecureDocumentViewerScreen({
    super.key,
    required this.record,
    this.initialBytes,
    this.isTestMode,
    this.httpClient,
  });

  /// Strictly validates a signed storage URL against trusted origins and security constraints.
  ///
  /// Enforces:
  /// - Non-empty, valid URI format.
  /// - Strict HTTPS scheme (HTTP and non-HTTPS rejected).
  /// - Non-empty authority and host.
  /// - No embedded credentials (userInfo is empty).
  /// - No URI fragment (hasFragment is false).
  /// - Port must match expected port (default 443).
  /// - Strict host match against the configured Supabase project URL (`AppConfig.supabaseUrl`).
  /// - Supabase storage object path prefix (`/storage/v1/object/`).
  /// - Explicit handling of mock/test URLs in development/test mode without network dispatch.
  static DocumentSignedUrlValidationResult validateSignedUrl(
    String? urlString, {
    Uri? trustedBaseUri,
    bool? isTestMode,
  }) {
    if (urlString == null || urlString.trim().isEmpty) {
      return const DocumentSignedUrlValidationResult.invalid(
        'Signed URL is null or empty.',
      );
    }

    final rawTrimmed = urlString.trim();
    final uri = Uri.tryParse(rawTrimmed);
    if (uri == null || !uri.hasScheme) {
      return const DocumentSignedUrlValidationResult.invalid(
        'Malformed or unparseable URL.',
      );
    }

    // 1. Strict HTTPS scheme enforcement
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'https') {
      return DocumentSignedUrlValidationResult.invalid(
        'Insecure scheme "$scheme". Only HTTPS is permitted.',
      );
    }

    // 2. Authority and Host checks
    if (!uri.hasAuthority || uri.host.trim().isEmpty) {
      return const DocumentSignedUrlValidationResult.invalid(
        'URL is missing host authority.',
      );
    }

    // 3. Reject embedded user credentials
    if (uri.userInfo.isNotEmpty) {
      return const DocumentSignedUrlValidationResult.invalid(
        'URL contains embedded user credentials.',
      );
    }

    // 4. Reject URI fragments
    if (uri.hasFragment || rawTrimmed.contains('#')) {
      return const DocumentSignedUrlValidationResult.invalid(
        'URL contains disallowed fragment component.',
      );
    }

    // 5. Determine trusted base URI
    final effectiveTrustedBase = trustedBaseUri ??
        (AppConfig.supabaseUrl.trim().isNotEmpty
            ? Uri.tryParse(AppConfig.supabaseUrl.trim())
            : null);

    final expectedPort =
        (effectiveTrustedBase != null && effectiveTrustedBase.hasPort)
            ? effectiveTrustedBase.port
            : 443;

    // 6. Port validation
    if (uri.hasPort && uri.port != expectedPort) {
      return DocumentSignedUrlValidationResult.invalid(
        'Unexpected port "${uri.port}". Expected $expectedPort.',
      );
    }

    // 7. Trusted Origin Check
    if (effectiveTrustedBase == null ||
        !effectiveTrustedBase.hasAuthority ||
        effectiveTrustedBase.host.trim().isEmpty) {
      return const DocumentSignedUrlValidationResult.invalid(
        'Backend Supabase URL is not configured.',
      );
    }

    final trustedHost = effectiveTrustedBase.host.trim().toLowerCase();
    final candidateHost = uri.host.trim().toLowerCase();

    // 8. Explicit mock / test URL isolation
    final isDevMockOrTest = (isTestMode == true) ||
        (AppConfig.isDevMocksEnabled && !AppConfig.isReleaseMode);

    if (candidateHost == 'fake.supabase.co' || candidateHost.contains('fake.')) {
      if (!isDevMockOrTest) {
        return const DocumentSignedUrlValidationResult.invalid(
          'Mock or fake URLs are not allowed in production.',
        );
      }
      return DocumentSignedUrlValidationResult.fake(uri);
    }

    // Strict host equality
    if (candidateHost != trustedHost) {
      return DocumentSignedUrlValidationResult.invalid(
        'Untrusted host "$candidateHost". Does not match configured origin.',
      );
    }

    // 9. Storage Object Path Scope & Dot-Segment Traversal Hardening
    // Extract raw path between authority and query/fragment to inspect unparsed path encoding
    int pathStart = 0;
    if (uri.hasAuthority && uri.authority.isNotEmpty) {
      final authIdx = rawTrimmed.indexOf(uri.authority);
      if (authIdx != -1) {
        pathStart = authIdx + uri.authority.length;
      }
    }

    int pathEnd = rawTrimmed.length;
    final qIdx = rawTrimmed.indexOf('?', pathStart);
    final fIdx = rawTrimmed.indexOf('#', pathStart);
    if (qIdx != -1 && qIdx < pathEnd) pathEnd = qIdx;
    if (fIdx != -1 && fIdx < pathEnd) pathEnd = fIdx;

    final rawPath = rawTrimmed.substring(pathStart, pathEnd);
    final rawPathLower = rawPath.toLowerCase();

    // 9a. Reject literal backslashes and percent-encoded backslashes (%5c / %5C)
    if (rawPath.contains('\\') || rawPathLower.contains('%5c')) {
      return const DocumentSignedUrlValidationResult.invalid(
        'URL path contains disallowed backslash or encoded separator.',
      );
    }

    // 9b. Reject percent-encoded slashes (%2f / %2F)
    if (rawPathLower.contains('%2f')) {
      return const DocumentSignedUrlValidationResult.invalid(
        'URL path contains disallowed percent-encoded separator.',
      );
    }

    // 9c. Reject percent-encoded dot variations (%2e / %2E, including %2e%2e, .%2e, %2e.)
    if (rawPathLower.contains('%2e')) {
      return const DocumentSignedUrlValidationResult.invalid(
        'URL path contains disallowed percent-encoded dot segments.',
      );
    }

    // 9d. Reject literal dot segments (. or ..) in raw path segments
    final rawSegments = rawPath.split('/');
    for (final seg in rawSegments) {
      if (seg == '.' || seg == '..') {
        return const DocumentSignedUrlValidationResult.invalid(
          'URL path contains disallowed dot segments.',
        );
      }
    }

    // 9e. Reject literal dot segments in parsed URI path segments
    for (final seg in uri.pathSegments) {
      if (seg == '.' || seg == '..') {
        return const DocumentSignedUrlValidationResult.invalid(
          'URL path contains disallowed dot segments.',
        );
      }
    }

    // 9f. Ensure raw/unnormalized URI path strictly targets /storage/v1/object/
    final path = uri.path.toLowerCase();
    if (!path.startsWith('/storage/v1/object/')) {
      return const DocumentSignedUrlValidationResult.invalid(
        'URL path does not target Supabase storage objects.',
      );
    }

    // 9g. Ensure normalized path strictly targets /storage/v1/object/
    final normalizedUri = uri.normalizePath();
    final normalizedPath = normalizedUri.path.toLowerCase();
    if (!normalizedPath.startsWith('/storage/v1/object/')) {
      return const DocumentSignedUrlValidationResult.invalid(
        'URL path does not target Supabase storage objects.',
      );
    }

    // 9h. Reject any path whose structure or segment count was altered by normalization
    if (normalizedUri.pathSegments.length != uri.pathSegments.length) {
      return const DocumentSignedUrlValidationResult.invalid(
        'URL path structure is invalid or altered by normalization.',
      );
    }

    return DocumentSignedUrlValidationResult.valid(uri);
  }

  @override
  State<SecureDocumentViewerScreen> createState() =>
      _SecureDocumentViewerScreenState();
}

class _SecureDocumentViewerScreenState
    extends State<SecureDocumentViewerScreen> {
  late final http.Client _client;
  bool _isLoading = true;
  String? _errorMessage;
  bool _isUnauthorized = false;
  Uint8List? _fileBytes;
  bool _isPdf = false;
  int _currentPageIndex = 0;
  int _totalPages = 0;

  final TransformationController _transformController =
      TransformationController();

  @override
  void initState() {
    super.initState();
    _client = widget.httpClient ?? http.Client();
    if (widget.initialBytes != null && widget.initialBytes!.isNotEmpty) {
      _processLoadedBytes(widget.initialBytes!);
    } else {
      _loadDocumentBytes();
    }
  }

  @override
  void dispose() {
    if (widget.httpClient == null) {
      _client.close();
    }
    _transformController.dispose();
    super.dispose();
  }

  bool _verifyAuthorization() {
    final activeOwnerId = ProfileController.instance.profile.id;
    final activeSubjectId = ProfileController.instance.activeSubjectId;

    // Check if the current user is owner or active subject for this record
    if (widget.record.userId.isNotEmpty &&
        activeOwnerId.isNotEmpty &&
        widget.record.userId != activeOwnerId) {
      return false;
    }
    if (widget.record.subjectId.isNotEmpty &&
        activeSubjectId.isNotEmpty &&
        widget.record.subjectId != activeSubjectId &&
        !ProfileController.instance.isMainPatientActive) {
      return false;
    }
    return true;
  }

  Future<void> _loadDocumentBytes() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _isUnauthorized = false;
    });

    // 1. Enforce client-side authorization check before network access
    if (!_verifyAuthorization()) {
      setState(() {
        _isLoading = false;
        _isUnauthorized = true;
      });
      return;
    }

    final storagePath = widget.record.storagePath;
    if (storagePath == null || storagePath.isEmpty) {
      setState(() {
        _isLoading = false;
        _errorMessage = 'No document file is attached to this medical record.';
      });
      return;
    }

    try {
      // 2. Attempt authenticated repository byte fetch
      final bytesResult = await RecordsController.instance.getFileBytes(
        storagePath,
      );

      if (bytesResult.isSuccess && bytesResult.dataOrNull != null) {
        _processLoadedBytes(bytesResult.dataOrNull!);
        return;
      }

      // 3. Fallback: Authenticated signed URL download
      final signedUrlResult = await RecordsController.instance.getSignedUrl(
        widget.record.id,
      );

      if (signedUrlResult.isSuccess && signedUrlResult.dataOrNull != null) {
        final url = signedUrlResult.dataOrNull!;
        final validation = SecureDocumentViewerScreen.validateSignedUrl(
          url,
          isTestMode: widget.isTestMode,
        );

        if (!validation.isValid) {
          AppLogger.warning(
            '[SecureDocumentViewer] Blocked download from untrusted or invalid URL: ${validation.failureReason}',
          );
        } else if (!validation.isFake && validation.uri != null) {
          final response = await _client
              .get(validation.uri!)
              .timeout(const Duration(seconds: 10));
          if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
            _processLoadedBytes(response.bodyBytes);
            return;
          }
        }
      }

      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage =
              bytesResult.failureOrNull?.message ??
              'Failed to retrieve document from storage.';
        });
      }
    } catch (e, stack) {
      AppLogger.error(
        '[SecureDocumentViewer] Error loading document',
        e,
        stack,
      );
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage =
              'An error occurred while loading the document. Please try again.';
        });
      }
    }
  }

  void _processLoadedBytes(Uint8List bytes) {
    // 4. Validate binary bytes integrity and detect HTML/JSON error responses
    final validation = BinaryFileValidator.validate(
      bytes,
      claimedFileName: widget.record.fileName,
      claimedMimeType: widget.record.mimeType,
    );

    if (!validation.isValid) {
      setState(() {
        _fileBytes = null;
        _isLoading = false;
        _errorMessage = validation.errorMessage ?? 'Invalid document format.';
      });
      return;
    }

    _fileBytes = bytes;
    _isPdf = validation.isPdf;
    _isLoading = false;
    _currentPageIndex = 0;
    _totalPages = _isPdf ? 1 : 1;

    if (mounted) {
      setState(() {});
    }
  }

  void _zoomIn() {
    final currentScale = _transformController.value.getMaxScaleOnAxis();
    if (currentScale < 4.0) {
      final newScale = currentScale + 0.5;
      _transformController.value = Matrix4.diagonal3Values(
        newScale,
        newScale,
        1.0,
      );
    }
  }

  void _zoomOut() {
    final currentScale = _transformController.value.getMaxScaleOnAxis();
    if (currentScale > 1.0) {
      final newScale = (currentScale - 0.5).clamp(1.0, 4.0);
      _transformController.value = Matrix4.diagonal3Values(
        newScale,
        newScale,
        1.0,
      );
    }
  }

  void _resetZoom() {
    _transformController.value = Matrix4.identity();
  }

  @override
  Widget build(BuildContext context) {
    final fileName = widget.record.fileName ?? 'Medical Document';

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: const Color(0xFF1E2828),
        iconTheme: const IconThemeData(color: Colors.white),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.record.title.isNotEmpty
                  ? widget.record.title
                  : context.l10n.recordsViewerTitle,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              fileName,
              style: const TextStyle(color: Colors.white70, fontSize: 11),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: context.l10n.recordsViewerResetZoom,
            icon: const Icon(Icons.fit_screen_outlined),
            onPressed: _resetZoom,
          ),
          IconButton(
            tooltip: context.l10n.recordsViewerZoomOut,
            icon: const Icon(Icons.zoom_out),
            onPressed: _zoomOut,
          ),
          IconButton(
            tooltip: context.l10n.recordsViewerZoomIn,
            icon: const Icon(Icons.zoom_in),
            onPressed: _zoomIn,
          ),
        ],
      ),
      body: SafeArea(child: _buildBody()),
      bottomNavigationBar: _buildBottomBar(),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: AppColors.primaryTeal),
            SizedBox(height: 16),
            Text(
              'Loading secure document...',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ],
        ),
      );
    }

    if (_isUnauthorized) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.shield_outlined,
                color: Colors.redAccent,
                size: 56,
              ),
              const SizedBox(height: 16),
              Text(
                context.l10n.recordsViewerUnauthorized,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    if (_errorMessage != null || _fileBytes == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline,
                color: Colors.amberAccent,
                size: 56,
              ),
              const SizedBox(height: 16),
              Text(
                _errorMessage ?? context.l10n.recordsViewerLoadError,
                style: const TextStyle(color: Colors.white, fontSize: 14),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primaryTeal,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: _loadDocumentBytes,
                icon: const Icon(Icons.refresh, color: Colors.white),
                label: Text(
                  context.l10n.recordsViewerRetry,
                  style: const TextStyle(color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      );
    }

    // 1. Genuine PDF Document — Rendered natively
    if (_isPdf) {
      return MedicalDocumentPdfViewer(
        key: ValueKey('pdf_viewer_${widget.record.id}'),
        pdfBytes: _fileBytes!,
        documentId: widget.record.id,
        initialPage: _currentPageIndex,
        isTestMode: widget.isTestMode,
        onDocumentReady: (total) {
          if (mounted) {
            setState(() {
              _totalPages = total;
            });
          }
        },
        onPageChanged: (page, total) {
          if (mounted) {
            setState(() {
              _currentPageIndex = page;
              _totalPages = total;
            });
          }
        },
        onError: (err) {
          if (mounted) {
            setState(() {
              _errorMessage = 'Failed to render PDF: $err';
            });
          }
        },
      );
    }

    // 2. Genuine Image Document (JPG, PNG, WebP) — High-Res Interactive Viewer
    return InteractiveViewer(
      transformationController: _transformController,
      minScale: 0.5,
      maxScale: 5.0,
      child: Center(
        child: Image.memory(
          _fileBytes!,
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) =>
              const Icon(Icons.broken_image, color: Colors.white54, size: 48),
        ),
      ),
    );
  }

  Widget? _buildBottomBar() {
    // Only display multi-page controls when there are multiple pages
    if (_totalPages <= 1) {
      return null;
    }

    final total = _totalPages;
    final current = _currentPageIndex + 1;

    return Container(
      color: const Color(0xFF1E2828),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            context.l10n.recordsViewerPageIndicator(current, total),
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 14,
            ),
          ),
        ],
      ),
    );
  }
}
