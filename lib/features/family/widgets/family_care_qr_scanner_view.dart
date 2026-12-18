import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../core/localization/app_localizations_extension.dart';
import '../../../../core/models/family_connection_request.dart';
import '../../../../core/models/user_public_profile.dart';
import '../../../../core/services/qr_payload_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../profile/controllers/profile_controller.dart';
import '../controllers/family_controller.dart';
import 'reciprocal_consent_sheet.dart';

/// Represents the explicit state machine of the Family Care QR scanner.
enum FamilyScannerState {
  checkingPermission,
  permissionRequired,
  permissionDenied,
  permanentlyDenied,
  initializingCamera,
  cameraReady,
  scanning,
  initializationFailed,
  cameraUnavailable,
  cameraBusy,
}

/// Camera view scanning a Family Care QR Code reusing the proven Food Barcode Scanner
/// camera architecture for robust single-owner lifecycle, native permission handling,
/// zero text clutter, and secure payload validation.
class FamilyCareQrScannerView extends StatefulWidget {
  final ValueChanged<UserPublicProfile>? onUserResolved;
  final VoidCallback? onClose;
  final MobileScannerController? controller;

  const FamilyCareQrScannerView({
    super.key,
    this.onUserResolved,
    this.onClose,
    this.controller,
  });

  @override
  State<FamilyCareQrScannerView> createState() => FamilyCareQrScannerViewState();
}

class FamilyCareQrScannerViewState extends State<FamilyCareQrScannerView>
    with WidgetsBindingObserver {
  final FamilyController _familyController = FamilyController();
  late MobileScannerController _scannerController;

  bool _isCameraDeniedOrUnavailable = false;
  MobileScannerException? _scannerError;
  bool _isProcessing = false;
  bool _hasDetected = false;
  bool _isTorchOn = false;
  CameraFacing _cameraFacing = CameraFacing.back;
  bool _isRetrying = false;
  bool _hasAutoRecovered = false;

  @visibleForTesting
  FamilyScannerState get scannerState {
    if (_isRetrying) {
      return FamilyScannerState.initializingCamera;
    }
    if (_isCameraDeniedOrUnavailable) {
      final code = _scannerError?.errorCode;
      if (code == MobileScannerErrorCode.permissionDenied) {
        return FamilyScannerState.permissionDenied;
      }
      if (code == MobileScannerErrorCode.unsupported) {
        return FamilyScannerState.cameraUnavailable;
      }
      if (code == MobileScannerErrorCode.controllerAlreadyInitialized) {
        return FamilyScannerState.cameraBusy;
      }
      if (code == MobileScannerErrorCode.controllerInitializing) {
        return FamilyScannerState.initializingCamera;
      }
      return FamilyScannerState.initializationFailed;
    }
    if (_isProcessing) return FamilyScannerState.scanning;
    return FamilyScannerState.cameraReady;
  }

  @visibleForTesting
  bool get isProcessing => _isProcessing;

  @visibleForTesting
  bool get hasDetected => _hasDetected;

  @visibleForTesting
  bool get isRetrying => _isRetrying;

  @visibleForTesting
  MobileScannerController get scannerController => _scannerController;

  void _diagnosticLog(String message) {
    if (kDebugMode) {
      debugPrint('[NuroVed Family QR Scanner] $message');
    }
  }

  MobileScannerController _createController() {
    return MobileScannerController(
      detectionSpeed: DetectionSpeed.noDuplicates,
      facing: _cameraFacing,
      formats: const [BarcodeFormat.qrCode],
      torchEnabled: _isTorchOn,
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _diagnosticLog('Controller initialization started');
    _scannerController = widget.controller ?? _createController();
    _diagnosticLog('Controller initialization completed');
  }

  @override
  void dispose() {
    _diagnosticLog('Controller disposal started');
    WidgetsBinding.instance.removeObserver(this);
    if (widget.controller == null) {
      _scannerController.dispose();
      // Ensure platform session is released so another scanner can use the camera
      try {
        final dynamic platform = MobileScannerPlatform.instance;
        unawaited(platform.stop(force: true));
      } catch (_) {
        try {
          unawaited(MobileScannerPlatform.instance.stop());
        } catch (_) {}
      }
    }
    _diagnosticLog('Controller disposal completed');
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_scannerController.value.isInitialized) {
      return;
    }

    _diagnosticLog('App lifecycle state changed: $state');
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _scannerController.stop();
    } else if (state == AppLifecycleState.resumed) {
      if (_isCameraDeniedOrUnavailable) {
        if (mounted) {
          setState(() {
            _isCameraDeniedOrUnavailable = false;
            _scannerError = null;
          });
        }
      }
      if (!_isProcessing && !_hasDetected) {
        _scannerController.start();
      }
    }
  }

  Future<void> retryCamera() async {
    if (_isRetrying || !mounted) return;
    setState(() {
      _isRetrying = true;
    });

    try {
      _diagnosticLog('Retrying camera: releasing previous session...');
      // 1. Force stop and release any platform-level session
      try {
        final dynamic platform = MobileScannerPlatform.instance;
        await platform.stop(force: true);
      } catch (e) {
        _diagnosticLog('Error force-stopping platform scanner: $e');
        try {
          await MobileScannerPlatform.instance.stop();
        } catch (_) {}
      }

      // 2. Safely dispose the old controller if internally created
      if (widget.controller == null) {
        try {
          await _scannerController.dispose();
        } catch (e) {
          _diagnosticLog('Error disposing previous controller: $e');
        }
      }

      // 3. Create fresh controller
      _scannerController = widget.controller ?? _createController();

      if (mounted) {
        setState(() {
          _isCameraDeniedOrUnavailable = false;
          _scannerError = null;
          _isRetrying = false;
        });
      }
    } catch (e) {
      _diagnosticLog('Exception during camera retry: $e');
      if (mounted) {
        setState(() {
          _isRetrying = false;
          _isCameraDeniedOrUnavailable = true;
        });
      }
    }
  }

  Future<void> _toggleTorch() async {
    try {
      _diagnosticLog('Toggling torch');
      await _scannerController.toggleTorch();
      if (mounted) {
        setState(() => _isTorchOn = !_isTorchOn);
      }
    } catch (e) {
      _diagnosticLog('Error toggling torch: $e');
    }
  }

  Future<void> _switchCamera() async {
    try {
      _diagnosticLog('Switching camera');
      await _scannerController.switchCamera();
      if (mounted) {
        setState(() {
          _cameraFacing = (_cameraFacing == CameraFacing.back)
              ? CameraFacing.front
              : CameraFacing.back;
        });
      }
    } catch (e) {
      _diagnosticLog('Error switching camera: $e');
    }
  }

  Future<void> _openAppSettings() async {
    _diagnosticLog('Opening device settings...');
    final uri = Uri.parse('app-settings:');
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri);
      }
    } catch (e) {
      _diagnosticLog('Exception opening app settings: $e');
    }
  }

  /// Extracts and validates NuroVed ID from QR payload using [QrPayloadService].
  static String extractNurovedId(String payload) {
    try {
      final result = QrPayloadService.decode(payload);
      return result.nurovedId;
    } catch (_) {
      return payload.trim();
    }
  }

  @visibleForTesting
  Future<void> handleScannedCode(String rawCode) async {
    if (_isProcessing) return;

    setState(() {
      _isProcessing = true;
      _hasDetected = true;
    });

    // Stop camera stream while processing
    if (_scannerController.value.isRunning) {
      await _scannerController.stop();
    }

    try {
      // 1. Strict decode & validate QR payload
      late final QrPayloadResult payloadResult;
      try {
        payloadResult = QrPayloadService.decode(rawCode);
      } on UnsupportedQrVersionException {
        if (mounted) {
          _showErrorFeedback(context.l10n.familyUnsupportedQrVersionError);
        }
        return;
      } on QrPayloadException {
        if (mounted) {
          _showErrorFeedback(context.l10n.familyInvalidQrError);
        }
        return;
      } catch (_) {
        if (mounted) {
          _showErrorFeedback(context.l10n.familyInvalidQrError);
        }
        return;
      }

      final targetId = payloadResult.nurovedId;
      final currentProfile = ProfileController.instance.profile;

      // 2. Self-connection guard
      if (targetId.toUpperCase() == currentProfile.nurovedId.toUpperCase()) {
        if (mounted) {
          _showErrorFeedback(context.l10n.familySelfConnectionError);
        }
        return;
      }

      // 3. Already-connected guard
      final isAlreadyConnected = _familyController.typedMembers.any(
        (m) =>
            m.nurovedId?.toUpperCase() == targetId.toUpperCase() ||
            m.id.toUpperCase() == targetId.toUpperCase(),
      );
      if (isAlreadyConnected) {
        if (mounted) {
          _showErrorFeedback(context.l10n.familyAlreadyConnectedError);
        }
        return;
      }

      // 4. Already-pending request guard
      final isAlreadyPending = _familyController.outgoingRequests.any(
            (r) =>
                r.recipientNurovedId.toUpperCase() == targetId.toUpperCase() &&
                r.status == ConnectionRequestStatus.pending,
          ) ||
          _familyController.incomingRequests.any(
            (r) =>
                r.senderNurovedId.toUpperCase() == targetId.toUpperCase() &&
                r.status == ConnectionRequestStatus.pending,
          );
      if (isAlreadyPending) {
        if (mounted) {
          _showErrorFeedback(context.l10n.familyRequestAlreadyPendingError);
        }
        return;
      }

      // 5. Backend user lookup
      final lookup = await _familyController.lookupUserByNurovedId(targetId);
      if (!mounted) return;

      if (lookup.isSuccess && lookup.dataOrNull != null) {
        final target = lookup.dataOrNull!;
        if (widget.onUserResolved != null) {
          widget.onUserResolved!(target);
        } else {
          // Open reciprocal connection request modal
          await showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            builder: (ctx) => SendConnectionRequestSheet(targetUser: target),
          );
        }
      } else if (lookup.isFailure) {
        _showErrorFeedback(lookup.failureOrNull?.message ?? context.l10n.familyUserNotFoundError(targetId));
      } else {
        _showErrorFeedback(context.l10n.familyUserNotFoundError(targetId));
      }
    } finally {
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _hasDetected = false;
        });
        if (!_isCameraDeniedOrUnavailable && !_scannerController.value.isRunning) {
          try {
            await _scannerController.start();
          } catch (_) {}
        }
      }
    }
  }

  void _showErrorFeedback(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.redAccent,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = constraints.maxWidth.clamp(280.0, 380.0);
        final reticleSize = (side * 0.62).clamp(190.0, 230.0);

        return Center(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: SizedBox(
              width: side,
              height: side,
              child: Stack(
                alignment: Alignment.center,
                fit: StackFit.expand,
                children: [
                  // 1. Camera Preview (Background layer) or Error/Permission fallback
                  if (_isCameraDeniedOrUnavailable || _isRetrying)
                    _buildFallbackView(context)
                  else
                    MobileScanner(
                      key: ValueKey(_scannerController),
                      controller: _scannerController,
                      fit: BoxFit.cover,
                      errorBuilder: (context, error) {
                        _diagnosticLog(
                          'MobileScanner errorBuilder: ${error.errorCode}, message: ${error.errorDetails?.message}',
                        );
                        // Auto-recovery: if controller already initialized because previous screen
                        // did not release in time, attempt a single controlled cleanup
                        if (error.errorCode == MobileScannerErrorCode.controllerAlreadyInitialized &&
                            !_hasAutoRecovered) {
                          _hasAutoRecovered = true;
                          _diagnosticLog('Auto-recovering from session conflict...');
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted) {
                              retryCamera();
                            }
                          });
                          return const Center(
                            child: CircularProgressIndicator(
                              valueColor: AlwaysStoppedAnimation<Color>(
                                AppColors.primaryTeal,
                              ),
                            ),
                          );
                        }

                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted && !_isCameraDeniedOrUnavailable) {
                            setState(() {
                              _isCameraDeniedOrUnavailable = true;
                              _scannerError = error;
                            });
                          }
                        });
                        return _buildFallbackView(context, error: error);
                      },
                      onDetect: (capture) {
                        if (_isProcessing || _hasDetected) return;
                        final List<Barcode> barcodes = capture.barcodes;
                        for (final barcode in barcodes) {
                          final raw = barcode.rawValue;
                          if (raw != null && raw.isNotEmpty) {
                            handleScannedCode(raw);
                            break;
                          }
                        }
                      },
                    ),

                  // 2. Transparent scanning-frame overlay (reticle)
                  if (!_isCameraDeniedOrUnavailable)
                    IgnorePointer(
                      child: Center(
                        child: Container(
                          width: reticleSize,
                          height: reticleSize,
                          decoration: BoxDecoration(
                            color: Colors.transparent,
                            border: Border.all(
                              color: AppColors.primaryTeal,
                              width: 2.5,
                            ),
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                      ),
                    ),

                  // 3. Top Icon-Only Controls Bar (ABSOLUTELY NO TEXT)
                  Positioned(
                    top: 14,
                    left: 14,
                    right: 14,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        // Close / Back action (Icon Only)
                        _buildCircleIconButton(
                          icon: Icons.close_rounded,
                          tooltip: 'Close',
                          onPressed: () {
                            if (widget.onClose != null) {
                              widget.onClose!();
                            } else {
                              Navigator.maybePop(context);
                            }
                          },
                        ),
                        // Camera controls (Icons Only)
                        if (!_isCameraDeniedOrUnavailable)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Torch toggle
                              _buildCircleIconButton(
                                icon: _isTorchOn
                                    ? Icons.flash_on_rounded
                                    : Icons.flash_off_rounded,
                                tooltip: 'Torch',
                                onPressed: _toggleTorch,
                              ),
                              const SizedBox(width: 8),
                              // Switch camera toggle
                              _buildCircleIconButton(
                                icon: Icons.cameraswitch_outlined,
                                tooltip: 'Switch Camera',
                                onPressed: _switchCamera,
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),

                  // 4. Processing overlay
                  if (_isProcessing)
                    Container(
                      color: Colors.black54,
                      child: const Center(
                        child: CircularProgressIndicator(
                          valueColor: AlwaysStoppedAnimation<Color>(
                            AppColors.primaryTeal,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildCircleIconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return Material(
      color: Colors.black45,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        icon: Icon(icon, color: Colors.white, size: 22),
        tooltip: tooltip,
        onPressed: onPressed,
        padding: const EdgeInsets.all(8),
        constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
      ),
    );
  }

  Widget _buildFallbackView(BuildContext context, {MobileScannerException? error}) {
    if (_isRetrying) {
      return Container(
        color: const Color(0xFF1E293B),
        padding: const EdgeInsets.all(24),
        child: const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(
                valueColor: AlwaysStoppedAnimation<Color>(
                  AppColors.primaryTeal,
                ),
              ),
              SizedBox(height: 16),
              Text(
                'Starting camera...',
                style: TextStyle(
                  color: Color(0xFF94A3B8),
                  fontSize: 14,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final effectiveError = error ?? _scannerError;
    if (effectiveError?.errorCode == MobileScannerErrorCode.permissionDenied) {
      return _buildPermissionView(context);
    }

    if (effectiveError?.errorCode == MobileScannerErrorCode.controllerAlreadyInitialized) {
      return _buildBusyView(context);
    }

    if (effectiveError?.errorCode == MobileScannerErrorCode.unsupported) {
      return _buildUnavailableView(context);
    }

    return _buildErrorView(
      context,
      effectiveError ??
          const MobileScannerException(
            errorCode: MobileScannerErrorCode.genericError,
          ),
    );
  }

  Widget _buildBusyView(BuildContext context) {
    return Container(
      color: const Color(0xFF1E293B),
      padding: const EdgeInsets.all(24),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.sync_problem_rounded,
              color: Color(0xFF94A3B8),
              size: 44,
            ),
            const SizedBox(height: 14),
            const Text(
              'Camera Session Busy',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Another feature was using the camera. Tap Retry Camera to take control.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Color(0xFF94A3B8),
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryTeal,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 10,
                ),
              ),
              onPressed: retryCamera,
              child: const Text(
                'Retry Camera',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUnavailableView(BuildContext context) {
    return Container(
      color: const Color(0xFF1E293B),
      padding: const EdgeInsets.all(24),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.videocam_off_outlined,
              color: Color(0xFF94A3B8),
              size: 44,
            ),
            const SizedBox(height: 14),
            Text(
              context.l10n.familyScannerCameraUnavailable,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'A camera could not be found or initialized on this device.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Color(0xFF94A3B8),
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryTeal,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 10,
                ),
              ),
              onPressed: retryCamera,
              child: const Text(
                'Retry Camera',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorView(BuildContext context, MobileScannerException error) {
    return Container(
      color: const Color(0xFF1E293B),
      padding: const EdgeInsets.all(24),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.error_outline_rounded,
              color: Color(0xFF94A3B8),
              size: 44,
            ),
            const SizedBox(height: 14),
            const Text(
              'Camera Initialization Failed',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Unable to start the camera preview. Tap Retry Camera to try again.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Color(0xFF94A3B8),
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryTeal,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 10,
                ),
              ),
              onPressed: retryCamera,
              child: const Text(
                'Retry Camera',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPermissionView(BuildContext context) {
    return Container(
      color: const Color(0xFF1E293B),
      padding: const EdgeInsets.all(24),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.no_photography_outlined,
              color: Color(0xFF94A3B8),
              size: 44,
            ),
            const SizedBox(height: 14),
            Text(
              context.l10n.familyScannerPermissionDeniedTitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              context.l10n.familyScannerPermissionDeniedBody,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xFF94A3B8),
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryTeal,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 10,
                ),
              ),
              onPressed: _openAppSettings,
              child: Text(
                context.l10n.familyScannerGrantPermission,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
