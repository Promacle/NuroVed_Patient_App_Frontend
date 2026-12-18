import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../../../core/localization/app_localizations_extension.dart';
import '../../../../core/services/scanner/document_processing_service.dart';
import '../../../../core/services/scanner/document_scan_session.dart';
import '../../../../core/services/scanner/document_scanner_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/app_logger.dart';
import '../widgets/corner_crop_painter.dart';
import 'add_record_screen.dart';

export '../../../../core/services/scanner/document_scan_session.dart';

/// Production-quality document scanner screen with live corner handles,
/// perspective rectification, legibility filters, multi-page capture,
/// repaired Add Pages & Retake flows, and prominent "Use Scan & Add Record" CTA.
class DocumentScannerScreen extends StatefulWidget {
  final List<Uint8List>? initialPages;
  final List<String>? initialPagePaths;
  final String? initialProfileName;
  final String? initialRecordType;
  final DocumentScannerService? scannerService;
  final DocumentScanSession? session;

  const DocumentScannerScreen({
    super.key,
    this.initialPages,
    this.initialPagePaths,
    this.initialProfileName,
    this.initialRecordType,
    this.scannerService,
    this.session,
  });

  @override
  State<DocumentScannerScreen> createState() => _DocumentScannerScreenState();
}

class _DocumentScannerScreenState extends State<DocumentScannerScreen> {
  late final DocumentScanSession _session;
  late final DocumentScannerService _scannerService;

  bool _isAdjustingCorners = false;
  DocumentCorner? _activeCorner;
  final GlobalKey _imageContainerKey = GlobalKey();
  Size _imageDisplaySize = Size.zero;

  @override
  void initState() {
    super.initState();
    _scannerService = widget.scannerService ?? DocumentScannerService();
    _session =
        widget.session ??
        DocumentScanSession(initialPages: widget.initialPages);
    _session.addListener(_onSessionUpdated);
    _loadInitialPages();
  }

  void _onSessionUpdated() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _session.removeListener(_onSessionUpdated);
    super.dispose();
  }

  Future<void> _loadInitialPages() async {
    _session.setProcessing(true);

    if (widget.initialPagePaths != null &&
        widget.initialPagePaths!.isNotEmpty) {
      final List<Uint8List> pagesFromPaths = [];
      for (final path in widget.initialPagePaths!) {
        try {
          final file = File(path);
          if (await file.exists()) {
            final bytes = await file.readAsBytes();
            pagesFromPaths.add(bytes);
          }
        } catch (e, stack) {
          AppLogger.error(
            '[DocumentScannerScreen] Failed to read page file',
            e,
            stack,
          );
        }
      }
      if (pagesFromPaths.isNotEmpty) {
        _session.appendPages(pagesFromPaths);
      }
    }

    if (_session.pages.isEmpty) {
      // Prompt initial scan if no initial pages were supplied
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _startInitialScan();
      });
    } else {
      // Process initial page filter asynchronously
      _refreshCurrentPageDisplay();
    }

    _session.setProcessing(false);
  }

  Future<void> _startInitialScan() async {
    final newPages = await _scannerService.captureDocumentPages(maxPages: 20);
    if (!mounted) return;

    if (newPages != null && newPages.isNotEmpty) {
      _session.appendPages(newPages);
      await _refreshCurrentPageDisplay();
    } else if (_session.pages.isEmpty && mounted) {
      // User cancelled initial capture
      Navigator.of(context).pop();
    }
  }

  ScannedPageData? get _currentPage => _session.currentPage;

  Future<void> _refreshCurrentPageDisplay() async {
    final page = _currentPage;
    if (page == null) return;

    _session.setProcessing(true);

    try {
      final baseBytes = page.rectifiedBytes ?? page.originalBytes;
      final processedBytes = await DocumentProcessingService.applyFilter(
        baseBytes,
        page.filter,
      );

      _session.updatePageProcessedBytes(
        _session.currentPageIndex,
        displayBytes: processedBytes,
      );
    } catch (e, stack) {
      AppLogger.error(
        '[DocumentScannerScreen] Filter processing error',
        e,
        stack,
      );
    } finally {
      _session.setProcessing(false);
    }
  }

  void _onFilterChanged(DocumentFilter filter) async {
    final page = _currentPage;
    if (page == null || page.filter == filter || _session.isProcessing) return;

    _session.updatePageFilter(_session.currentPageIndex, filter);
    await _refreshCurrentPageDisplay();
  }

  void _toggleCornerAdjustment() {
    final page = _currentPage;
    if (page == null || _session.isProcessing) return;

    setState(() {
      _isAdjustingCorners = !_isAdjustingCorners;
      if (_isAdjustingCorners &&
          page.quad == null &&
          _imageDisplaySize != Size.zero) {
        page.quad = DocumentQuad.initial(_imageDisplaySize);
      }
    });
  }

  Future<void> _applyCrop() async {
    final page = _currentPage;
    if (page == null || page.quad == null || _session.isProcessing) return;

    _session.setProcessing(true);

    try {
      final rectified = await DocumentProcessingService.rectifyDocument(
        page.originalBytes,
        quad: page.quad!,
        displaySize: _imageDisplaySize,
      );

      final filtered = await DocumentProcessingService.applyFilter(
        rectified,
        page.filter,
      );

      _session.updatePageProcessedBytes(
        _session.currentPageIndex,
        rectifiedBytes: rectified,
        displayBytes: filtered,
      );

      setState(() => _isAdjustingCorners = false);
    } catch (e, stack) {
      AppLogger.error('[DocumentScannerScreen] Crop error', e, stack);
    } finally {
      _session.setProcessing(false);
    }
  }

  /// Retakes strictly the active page being viewed, preserving all other pages.
  Future<void> _handleRetake() async {
    if (_session.isProcessing || _session.pages.isEmpty) return;

    final targetIndex = _session.currentPageIndex;
    final newPages = await _scannerService.captureDocumentPages(maxPages: 1);

    if (!mounted) return;

    if (newPages != null && newPages.isNotEmpty) {
      _session.replacePageAt(targetIndex, newPages.first);
      setState(() => _isAdjustingCorners = false);
      await _refreshCurrentPageDisplay();
    }
    // If user cancelled, target page remains unchanged.
  }

  /// Appends additional pages to the session using the document scanner.
  Future<void> _handleAddPages() async {
    if (_session.isProcessing) return;

    final newPages = await _scannerService.captureDocumentPages(maxPages: 20);
    if (!mounted) return;

    if (newPages != null && newPages.isNotEmpty) {
      _session.appendPages(newPages);
      setState(() => _isAdjustingCorners = false);
      await _refreshCurrentPageDisplay();
    }
  }

  /// Appends an image picked from the device gallery.
  Future<void> _handleAddPagesFromGallery() async {
    if (_session.isProcessing) return;

    final imageBytes = await _scannerService.captureSinglePageFromGallery();
    if (!mounted) return;

    if (imageBytes != null) {
      _session.appendPage(imageBytes);
      setState(() => _isAdjustingCorners = false);
      await _refreshCurrentPageDisplay();
    }
  }

  Future<void> _deleteCurrentPage() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: const Color(0xFF1E2828),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          context.l10n.scannerDeletePage,
          style: const TextStyle(color: Colors.white),
        ),
        content: Text(
          'Delete page ${_session.currentPageIndex + 1} of ${_session.pageCount}?',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: Text(
              context.l10n.commonCancel,
              style: const TextStyle(color: Colors.white60),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      if (_session.deletePageAt(_session.currentPageIndex)) {
        setState(() => _isAdjustingCorners = false);
        _refreshCurrentPageDisplay();
      }
    }
  }

  Future<void> _rotateCurrentPage() async {
    _session.setProcessing(true);
    await _session.rotatePage(_session.currentPageIndex);
    _session.setProcessing(false);
    if (mounted) {
      await _refreshCurrentPageDisplay();
    }
  }

  void _movePageEarlier() {
    final idx = _session.currentPageIndex;
    if (idx > 0) {
      _session.reorderPage(idx, idx - 1);
      _refreshCurrentPageDisplay();
    }
  }

  void _movePageLater() {
    final idx = _session.currentPageIndex;
    if (idx < _session.pageCount - 1) {
      _session.reorderPage(idx, idx + 2);
      _refreshCurrentPageDisplay();
    }
  }

  /// Finalizes the scan session, compiles into a multi-page PDF, and passes
  /// to the medical-record creation flow.
  Future<void> _finalizeAndComplete() async {
    if (!_session.canFinalize) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.scannerNoPagesError),
          backgroundColor: Colors.red[700],
        ),
      );
      return;
    }

    if (_session.isProcessing) return;

    try {
      final platformFile = await _session.finalizeDocument(
        title: 'NuroVed Scanned Document',
      );

      if (!mounted) return;

      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop(platformFile);
      } else {
        // Standalone transition to AddRecordScreen
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (context) => AddRecordScreen(
              initialFile: platformFile,
              initialProfileName: widget.initialProfileName,
              initialRecordType: widget.initialRecordType,
            ),
          ),
        );
      }
    } catch (e, stack) {
      AppLogger.error('[DocumentScannerScreen] Finalize error', e, stack);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'Failed to compile scanned document. Please try again.',
            ),
            backgroundColor: Colors.red[700],
          ),
        );
      }
    }
  }

  void _updateDisplaySize(Size size) {
    if (_imageDisplaySize != size && size.width > 0 && size.height > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {
            _imageDisplaySize = size;
            if (_currentPage != null && _currentPage!.quad == null) {
              _currentPage!.quad = DocumentQuad.initial(size);
            }
          });
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF1B2A2A),
      appBar: _buildAppBar(context),
      body: SafeArea(
        child: Column(
          children: [
            // Top page indicator banner
            _buildPageIndicatorBanner(context),

            // Main Document Preview & Interactive Quad
            Expanded(child: _buildDocumentPreviewArea()),

            // Mode & Filter Toolbar
            _buildControlsToolbar(context),

            // Bottom Multi-page Thumbnail Strip
            _buildThumbnailStrip(context),

            // Prominent Bottom Completion CTA: "Use Scan & Add Record"
            _buildCompletionBottomBar(context),
          ],
        ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(BuildContext context) {
    return AppBar(
      backgroundColor: const Color(0xFF142020),
      elevation: 0,
      leading: IconButton(
        icon: const Icon(Icons.close, color: Colors.white),
        onPressed: () => Navigator.of(context).pop(),
      ),
      title: Text(
        context.l10n.scannerTitle,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.bold,
        ),
      ),
      actions: [
        if (_session.pages.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: ElevatedButton.icon(
              onPressed: _session.isProcessing ? null : _finalizeAndComplete,
              icon: const Icon(Icons.check, size: 18, color: Colors.white),
              label: Text(
                context.l10n.scannerDone,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                  fontSize: 14,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryTeal,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPageIndicatorBanner(BuildContext context) {
    if (_session.pages.isEmpty) return const SizedBox.shrink();

    final pageCountText = context.l10n.scannerPageCount(
      _session.currentPageIndex + 1,
      _session.pageCount,
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
      color: Colors.black26,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: AppColors.primaryTeal.withValues(alpha: 0.25),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: AppColors.primaryTeal.withValues(alpha: 0.5),
              ),
            ),
            child: Text(
              pageCountText,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 13,
              ),
            ),
          ),
          Row(
            children: [
              // Reorder buttons (when multiple pages exist)
              if (_session.pageCount > 1) ...[
                IconButton(
                  onPressed:
                      _session.isProcessing || _session.currentPageIndex == 0
                      ? null
                      : _movePageEarlier,
                  icon: const Icon(
                    Icons.arrow_back,
                    color: Colors.white70,
                    size: 18,
                  ),
                  tooltip: 'Move page earlier',
                ),
                IconButton(
                  onPressed:
                      _session.isProcessing ||
                          _session.currentPageIndex >= _session.pageCount - 1
                      ? null
                      : _movePageLater,
                  icon: const Icon(
                    Icons.arrow_forward,
                    color: Colors.white70,
                    size: 18,
                  ),
                  tooltip: 'Move page later',
                ),
              ],
              // Rotate button
              IconButton(
                onPressed: _session.isProcessing ? null : _rotateCurrentPage,
                icon: const Icon(
                  Icons.rotate_right,
                  color: Colors.white70,
                  size: 20,
                ),
                tooltip: 'Rotate page 90°',
              ),
              // Retake button (reopens document scanner workflow to replace only this page)
              TextButton.icon(
                onPressed: _session.isProcessing ? null : _handleRetake,
                icon: const Icon(
                  Icons.refresh,
                  color: Colors.white70,
                  size: 16,
                ),
                label: Text(
                  context.l10n.scannerRetake,
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ),
              // Delete page button (enabled when > 1 page)
              if (_session.pageCount > 1)
                IconButton(
                  onPressed: _session.isProcessing ? null : _deleteCurrentPage,
                  icon: const Icon(
                    Icons.delete_outline,
                    color: Colors.redAccent,
                    size: 20,
                  ),
                  tooltip: context.l10n.scannerDeletePage,
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDocumentPreviewArea() {
    final page = _currentPage;
    if (page == null) {
      return Center(
        child: CircularProgressIndicator(color: AppColors.primaryTeal),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        _updateDisplaySize(Size(constraints.maxWidth, constraints.maxHeight));

        return Center(
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Document Image Container
              Container(
                key: _imageContainerKey,
                width: constraints.maxWidth,
                height: constraints.maxHeight,
                padding: const EdgeInsets.all(12),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.memory(
                    _isAdjustingCorners ? page.originalBytes : page.activeBytes,
                    fit: BoxFit.contain,
                  ),
                ),
              ),

              // Interactive Corner Crop Overlay
              if (_isAdjustingCorners && page.quad != null)
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanStart: (details) {
                      final corner = CornerCropPainter.hitTestCorner(
                        details.localPosition,
                        page.quad!,
                      );
                      setState(() => _activeCorner = corner);
                    },
                    onPanUpdate: (details) {
                      if (_activeCorner == null || page.quad == null) return;

                      final double clampedX = details.localPosition.dx.clamp(
                        0.0,
                        constraints.maxWidth,
                      );
                      final double clampedY = details.localPosition.dy.clamp(
                        0.0,
                        constraints.maxHeight,
                      );
                      final newPoint = Offset(clampedX, clampedY);

                      setState(() {
                        switch (_activeCorner!) {
                          case DocumentCorner.topLeft:
                            page.quad = page.quad!.copyWith(topLeft: newPoint);
                            break;
                          case DocumentCorner.topRight:
                            page.quad = page.quad!.copyWith(topRight: newPoint);
                            break;
                          case DocumentCorner.bottomLeft:
                            page.quad = page.quad!.copyWith(
                              bottomLeft: newPoint,
                            );
                            break;
                          case DocumentCorner.bottomRight:
                            page.quad = page.quad!.copyWith(
                              bottomRight: newPoint,
                            );
                            break;
                        }
                      });
                    },
                    onPanEnd: (_) {
                      setState(() => _activeCorner = null);
                    },
                    child: CustomPaint(
                      painter: CornerCropPainter(
                        quad: page.quad!,
                        activeCorner: _activeCorner,
                      ),
                    ),
                  ),
                ),

              // Progress overlay
              if (_session.isProcessing)
                Container(
                  color: Colors.black54,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(color: AppColors.primaryTeal),
                        const SizedBox(height: 12),
                        Text(
                          _session.processingStatus ?? context.l10n.scannerProcessing,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildControlsToolbar(BuildContext context) {
    final page = _currentPage;
    if (page == null) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: const BoxDecoration(
        color: Color(0xFF142020),
        border: Border(top: BorderSide(color: Colors.white12, width: 0.8)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Crop mode action bar
          if (_isAdjustingCorners) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    context.l10n.scannerCropSubtitle,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  onPressed: _session.isProcessing ? null : _applyCrop,
                  icon: const Icon(Icons.check, size: 16, color: Colors.white),
                  label: const Text(
                    'Apply Crop',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: Colors.white,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryTeal,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ],
            ),
          ] else ...[
            // Normal viewing mode: Crop button + 3 Legibility Filter options
            Row(
              children: [
                // Crop mode toggle button
                IconButton.filledTonal(
                  onPressed: _session.isProcessing
                      ? null
                      : _toggleCornerAdjustment,
                  icon: const Icon(Icons.crop, size: 20),
                  tooltip: context.l10n.scannerCropTitle,
                  style: IconButton.styleFrom(
                    backgroundColor: AppColors.navyGreen,
                    foregroundColor: AppColors.primaryTeal,
                  ),
                ),
                const SizedBox(width: 12),

                // Filters segment
                Expanded(
                  child: Row(
                    children: [
                      _buildFilterChip(
                        label: context.l10n.scannerFilterDocument,
                        filter: DocumentFilter.document,
                        isSelected: page.filter == DocumentFilter.document,
                      ),
                      const SizedBox(width: 6),
                      _buildFilterChip(
                        label: context.l10n.scannerFilterGrayscale,
                        filter: DocumentFilter.grayscale,
                        isSelected: page.filter == DocumentFilter.grayscale,
                      ),
                      const SizedBox(width: 6),
                      _buildFilterChip(
                        label: context.l10n.scannerFilterOriginal,
                        filter: DocumentFilter.original,
                        isSelected: page.filter == DocumentFilter.original,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFilterChip({
    required String label,
    required DocumentFilter filter,
    required bool isSelected,
  }) {
    return Expanded(
      child: GestureDetector(
        onTap: _session.isProcessing ? null : () => _onFilterChanged(filter),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? AppColors.primaryTeal : Colors.white10,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isSelected ? AppColors.primaryTeal : Colors.white24,
              width: 1.0,
            ),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                color: isSelected ? Colors.white : Colors.white70,
                fontSize: 11,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildThumbnailStrip(BuildContext context) {
    return Container(
      height: 78,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      color: const Color(0xFF0F1818),
      child: Row(
        children: [
          // Thumbnails
          Expanded(
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: _session.pageCount,
              itemBuilder: (context, index) {
                final page = _session.pages[index];
                final isSelected = index == _session.currentPageIndex;

                return GestureDetector(
                  onTap: () {
                    _session.selectPage(index);
                    setState(() => _isAdjustingCorners = false);
                    _refreshCurrentPageDisplay();
                  },
                  child: Container(
                    width: 50,
                    margin: const EdgeInsets.only(right: 8),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: isSelected
                            ? AppColors.primaryTeal
                            : Colors.transparent,
                        width: 2.5,
                      ),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: Image.memory(
                            page.activeBytes,
                            fit: BoxFit.cover,
                          ),
                        ),
                        // Page badge
                        Positioned(
                          bottom: 2,
                          right: 2,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black87,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              '${index + 1}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),

          // Add Page (+) Button
          GestureDetector(
            onTap: _session.isProcessing ? null : _showAddPageSheet,
            child: Container(
              width: 50,
              height: double.infinity,
              decoration: BoxDecoration(
                color: AppColors.navyGreen,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: AppColors.primaryTeal.withValues(alpha: 0.6),
                ),
              ),
              child: const Icon(
                Icons.add_a_photo_outlined,
                color: AppColors.primaryTeal,
                size: 22,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Prominent, accessible bottom CTA: "Use Scan & Add Record"
  Widget _buildCompletionBottomBar(BuildContext context) {
    final canSubmit = _session.canFinalize && !_session.isProcessing;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      decoration: const BoxDecoration(
        color: Color(0xFF142020),
        border: Border(top: BorderSide(color: Colors.white12, width: 0.8)),
      ),
      child: SizedBox(
        height: 52,
        child: ElevatedButton.icon(
          onPressed: canSubmit ? _finalizeAndComplete : null,
          icon: _session.isProcessing
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    color: Colors.white,
                    strokeWidth: 2,
                  ),
                )
              : const Icon(
                  Icons.check_circle_outline,
                  size: 22,
                  color: Colors.white,
                ),
          label: Text(
            _session.isProcessing
                ? context.l10n.scannerProcessing
                : context.l10n.scannerUseScanAndAddRecord,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: Colors.white,
              letterSpacing: 0.3,
            ),
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primaryTeal,
            disabledBackgroundColor: AppColors.primaryTeal.withValues(
              alpha: 0.4,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            elevation: 3,
          ),
        ),
      ),
    );
  }

  void _showAddPageSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  context.l10n.scannerAddMorePages,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF2C4E4E),
                  ),
                ),
                const SizedBox(height: 20),
                ListTile(
                  leading: const Icon(
                    Icons.document_scanner_outlined,
                    color: AppColors.primaryTeal,
                  ),
                  title: Text(context.l10n.recordsScanDocumentOption),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _handleAddPages();
                  },
                ),
                ListTile(
                  leading: const Icon(
                    Icons.photo_library_outlined,
                    color: AppColors.primaryTeal,
                  ),
                  title: Text(context.l10n.recordsUploadFilesOption),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _handleAddPagesFromGallery();
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
