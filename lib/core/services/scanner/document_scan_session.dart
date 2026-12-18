import 'package:flutter/foundation.dart';
import '../../utils/platform_file.dart';
import 'document_processing_service.dart';

/// Representation of an in-flight scanned page before final export.
class ScannedPageData {
  Uint8List originalBytes;
  Uint8List? rectifiedBytes;
  Uint8List? displayBytes;
  DocumentFilter filter;
  DocumentQuad? quad;

  ScannedPageData({
    required this.originalBytes,
    this.rectifiedBytes,
    this.displayBytes,
    this.filter = DocumentFilter.document,
    this.quad,
  });

  Uint8List get activeBytes => displayBytes ?? rectifiedBytes ?? originalBytes;

  ScannedPageData copyWith({
    Uint8List? originalBytes,
    Uint8List? rectifiedBytes,
    Uint8List? displayBytes,
    DocumentFilter? filter,
    DocumentQuad? quad,
  }) {
    return ScannedPageData(
      originalBytes: originalBytes ?? this.originalBytes,
      rectifiedBytes: rectifiedBytes ?? this.rectifiedBytes,
      displayBytes: displayBytes ?? this.displayBytes,
      filter: filter ?? this.filter,
      quad: quad ?? this.quad,
    );
  }
}

/// Explicit scan-session state controller managing multi-page scanning,
/// page ordering, retake replacements, filter states, and PDF finalization.
class DocumentScanSession extends ChangeNotifier {
  final List<ScannedPageData> _pages = [];
  int _currentPageIndex = 0;
  bool _isProcessing = false;
  String? _processingStatus;
  String? _errorMessage;
  DocumentOptimizationResult? _lastOptimizationResult;

  DocumentScanSession({List<Uint8List>? initialPages}) {
    if (initialPages != null && initialPages.isNotEmpty) {
      for (final bytes in initialPages) {
        _pages.add(ScannedPageData(originalBytes: bytes));
      }
    }
  }

  List<ScannedPageData> get pages => List.unmodifiable(_pages);
  int get pageCount => _pages.length;
  int get currentPageIndex => _currentPageIndex;
  bool get isProcessing => _isProcessing;
  String? get processingStatus => _processingStatus;
  String? get errorMessage => _errorMessage;
  DocumentOptimizationResult? get lastOptimizationResult => _lastOptimizationResult;

  bool get canFinalize => _pages.isNotEmpty;

  ScannedPageData? get currentPage =>
      _pages.isNotEmpty && _currentPageIndex < _pages.length
      ? _pages[_currentPageIndex]
      : null;

  Uint8List? get currentPageBytes =>
      currentPage?.displayBytes ?? currentPage?.originalBytes;

  set isProcessing(bool value) => setProcessing(value);

  void selectPage(int index) {
    if (index >= 0 && index < _pages.length && index != _currentPageIndex) {
      _currentPageIndex = index;
      notifyListeners();
    }
  }

  /// Appends one or more newly captured pages to the session, preserving
  /// all earlier pages, edits, and filters.
  void appendPages(List<Uint8List> newPages) {
    if (newPages.isEmpty) return;
    for (final bytes in newPages) {
      _pages.add(
        ScannedPageData(originalBytes: bytes, filter: DocumentFilter.document),
      );
    }
    _currentPageIndex = _pages.length - 1;
    notifyListeners();
  }

  /// Appends a single newly captured page to the session.
  void appendPage(Uint8List bytes) {
    appendPages([bytes]);
  }

  /// Replaces strictly the page at [index] (or the current page) with newly captured bytes,
  /// preserving all other pages, their filters, and their order.
  void replacePageAt(int index, Uint8List newBytes) {
    if (index < 0 || index >= _pages.length) return;
    _pages[index] = ScannedPageData(
      originalBytes: newBytes,
      filter: DocumentFilter.document,
    );
    _currentPageIndex = index;
    notifyListeners();
  }

  /// Deletes the page at [index]. If only 1 page remains, deletion is prevented.
  bool deletePageAt(int index) {
    if (_pages.length <= 1 || index < 0 || index >= _pages.length) {
      return false;
    }
    _pages.removeAt(index);
    if (_currentPageIndex >= _pages.length) {
      _currentPageIndex = _pages.length - 1;
    }
    notifyListeners();
    return true;
  }

  /// Reorders a page from [oldIndex] to [newIndex] within the session.
  bool reorderPage(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _pages.length) return false;
    var targetIndex = newIndex;
    if (targetIndex > oldIndex) {
      targetIndex -= 1;
    }
    if (targetIndex < 0 ||
        targetIndex >= _pages.length ||
        targetIndex == oldIndex) {
      return false;
    }
    final page = _pages.removeAt(oldIndex);
    _pages.insert(targetIndex, page);
    _currentPageIndex = targetIndex;
    notifyListeners();
    return true;
  }

  /// Rotates the page at [index] clockwise by [degrees] (default 90).
  Future<bool> rotatePage(int index, {int degrees = 90}) async {
    if (index < 0 || index >= _pages.length) return false;
    try {
      final page = _pages[index];
      final baseBytes = page.rectifiedBytes ?? page.originalBytes;
      final rotated = await DocumentProcessingService.rotateImage(
        baseBytes,
        degrees: degrees,
      );
      _pages[index] = page.copyWith(
        originalBytes: rotated,
        rectifiedBytes: rotated,
        displayBytes: null,
      );
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  void updatePageFilter(int index, DocumentFilter filter) {
    if (index < 0 || index >= _pages.length) return;
    _pages[index].filter = filter;
    notifyListeners();
  }

  void updatePageQuad(int index, DocumentQuad quad) {
    if (index < 0 || index >= _pages.length) return;
    _pages[index].quad = quad;
    notifyListeners();
  }

  void updatePageProcessedBytes(
    int index, {
    Uint8List? rectifiedBytes,
    Uint8List? displayBytes,
  }) {
    if (index < 0 || index >= _pages.length) return;
    if (rectifiedBytes != null) _pages[index].rectifiedBytes = rectifiedBytes;
    if (displayBytes != null) _pages[index].displayBytes = displayBytes;
    notifyListeners();
  }

  void setProcessing(bool value) {
    if (_isProcessing != value) {
      _isProcessing = value;
      notifyListeners();
    }
  }

  /// Compiles all pages in their current order with applied filters into an optimized multi-page PDF.
  Future<AppPlatformFile> finalizeDocument({
    String? title,
    CompressionPreset preset = CompressionPreset.auto,
    void Function(String status, double progress)? onProgress,
  }) async {
    if (_pages.isEmpty) {
      throw StateError('Cannot finalize an empty document scan session.');
    }

    setProcessing(true);
    _processingStatus = 'Preparing pages...';
    notifyListeners();

    try {
      final List<Uint8List> basePages = [];
      final List<DocumentFilter> pageFilters = [];
      for (final page in _pages) {
        basePages.add(page.rectifiedBytes ?? page.originalBytes);
        pageFilters.add(page.filter);
      }

      final optResult = await DocumentProcessingService.compileOptimizedPdf(
        basePages,
        title: title ?? 'NuroVed Scanned Document',
        pageFilters: pageFilters,
        preset: preset,
        onProgress: (status, progress) {
          _processingStatus = status;
          notifyListeners();
          onProgress?.call(status, progress);
        },
      );

      _lastOptimizationResult = optResult;
      _processingStatus = 'Validating document...';
      notifyListeners();

      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final fileName = 'Scanned_Doc_$timestamp.pdf';

      final platformFile = AppPlatformFile(
        name: fileName,
        bytes: optResult.pdfBytes,
        size: optResult.finalPdfBytes,
      );

      _processingStatus = null;
      setProcessing(false);
      return platformFile;
    } catch (e) {
      _processingStatus = null;
      setProcessing(false);
      rethrow;
    }
  }
}
