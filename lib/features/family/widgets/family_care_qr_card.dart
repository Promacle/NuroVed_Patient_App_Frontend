import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr/qr.dart';
import '../../../../core/localization/app_localizations_extension.dart';
import '../../../../core/services/qr_payload_service.dart';
import '../../../../core/theme/app_colors.dart';

/// Card displaying user's personal Family Care QR Code and NuroVed ID.
/// Uses standard ISO/IEC 18004 QR generation via [QrCode] and versioned deep links.
class FamilyCareQrCard extends StatelessWidget {
  final String userName;
  final String nurovedId;

  const FamilyCareQrCard({
    super.key,
    required this.userName,
    required this.nurovedId,
  });

  String get deepLink => QrPayloadService.encode(nurovedId: nurovedId);

  @override
  Widget build(BuildContext context) {
    final payload = deepLink;
    final qrCode = QrCode.fromData(
      data: payload,
      errorCorrectLevel: QrErrorCorrectLevel.M,
    );
    final qrImage = QrImage(qrCode);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 15,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.qr_code_2, color: AppColors.primaryTeal, size: 24),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  context.l10n.familyMyQrCode,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF2C4E4E),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            context.l10n.familyQrInstructions,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13,
              color: Color(0xFF5A6A6A),
            ),
          ),
          const SizedBox(height: 20),
          // Real QR Code Canvas Container
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFE2E8F0), width: 1.5),
            ),
            child: SizedBox(
              width: 200,
              height: 200,
              child: CustomPaint(
                painter: _QrImagePainter(qrImage: qrImage),
              ),
            ),
          ),
          const SizedBox(height: 18),
          // User display name & NuroVed ID
          Text(
            userName,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.bold,
              color: Color(0xFF2C4E4E),
            ),
          ),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: AppColors.mintBackground,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  nurovedId,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryTeal,
                    letterSpacing: 1.1,
                  ),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: nurovedId));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(context.l10n.familyIdCopiedToast),
                        backgroundColor: AppColors.primaryTeal,
                        duration: const Duration(seconds: 2),
                      ),
                    );
                  },
                  child: const Icon(
                    Icons.copy,
                    size: 16,
                    color: AppColors.primaryTeal,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          // Safety Notice
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF0FDF4),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFBBF7D0)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.verified_user_outlined,
                  color: Color(0xFF16A34A),
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    context.l10n.familyMedicalAccessSeparationNotice,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF166534),
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _QrImagePainter extends CustomPainter {
  final QrImage qrImage;

  const _QrImagePainter({required this.qrImage});

  @override
  void paint(Canvas canvas, Size size) {
    final int count = qrImage.moduleCount;
    final double moduleSize = size.width / count;
    final paint = Paint()
      ..color = const Color(0xFF1A3B3B)
      ..style = PaintingStyle.fill;

    for (int r = 0; r < count; r++) {
      for (int c = 0; c < count; c++) {
        if (qrImage.isDark(r, c)) {
          final rect = Rect.fromLTWH(
            c * moduleSize,
            r * moduleSize,
            moduleSize,
            moduleSize,
          );
          canvas.drawRRect(
            RRect.fromRectAndRadius(rect, Radius.circular(moduleSize * 0.2)),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrImagePainter oldDelegate) =>
      oldDelegate.qrImage != qrImage;
}
