import 'package:flutter/material.dart';
import '../../../../core/services/scanner/document_processing_service.dart';
import '../../../../core/theme/app_colors.dart';

/// Enumeration of the 4 corners of a document.
enum DocumentCorner { topLeft, topRight, bottomLeft, bottomRight }

/// Custom painter rendering a perspective crop quadrilateral with corner handles,
/// translucent backdrop cutout, and alignment guide lines.
class CornerCropPainter extends CustomPainter {
  final DocumentQuad quad;
  final DocumentCorner? activeCorner;

  CornerCropPainter({required this.quad, this.activeCorner});

  @override
  void paint(Canvas canvas, Size size) {
    final Path quadPath = Path()
      ..moveTo(quad.topLeft.dx, quad.topLeft.dy)
      ..lineTo(quad.topRight.dx, quad.topRight.dy)
      ..lineTo(quad.bottomRight.dx, quad.bottomRight.dy)
      ..lineTo(quad.bottomLeft.dx, quad.bottomLeft.dy)
      ..close();

    // 1. Dark translucent backdrop cutout
    final Path fullPath = Path()
      ..addRect(Rect.fromLTWH(0, 0, size.width, size.height));
    final Path backdropPath = Path.combine(
      PathOperation.difference,
      fullPath,
      quadPath,
    );

    final Paint backdropPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.5)
      ..style = PaintingStyle.fill;
    canvas.drawPath(backdropPath, backdropPaint);

    // 2. Guide lines inside quadrilateral (3x3 grid)
    final Paint gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.35)
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;

    // Horizontal grid lines
    for (int i = 1; i <= 2; i++) {
      final double t = i / 3.0;
      final Offset left = Offset.lerp(quad.topLeft, quad.bottomLeft, t)!;
      final Offset right = Offset.lerp(quad.topRight, quad.bottomRight, t)!;
      canvas.drawLine(left, right, gridPaint);
    }

    // Vertical grid lines
    for (int i = 1; i <= 2; i++) {
      final double t = i / 3.0;
      final Offset top = Offset.lerp(quad.topLeft, quad.topRight, t)!;
      final Offset bottom = Offset.lerp(quad.bottomLeft, quad.bottomRight, t)!;
      canvas.drawLine(top, bottom, gridPaint);
    }

    // 3. Document outline border
    final Paint borderPaint = Paint()
      ..color = AppColors.primaryTeal
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(quadPath, borderPaint);

    // 4. Corner drag handles
    _drawHandle(canvas, quad.topLeft, activeCorner == DocumentCorner.topLeft);
    _drawHandle(canvas, quad.topRight, activeCorner == DocumentCorner.topRight);
    _drawHandle(
      canvas,
      quad.bottomLeft,
      activeCorner == DocumentCorner.bottomLeft,
    );
    _drawHandle(
      canvas,
      quad.bottomRight,
      activeCorner == DocumentCorner.bottomRight,
    );
  }

  void _drawHandle(Canvas canvas, Offset point, bool isActive) {
    final double outerRadius = isActive ? 18.0 : 14.0;
    final double innerRadius = isActive ? 12.0 : 9.0;

    // Shadow
    final Paint shadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.4)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.0);
    canvas.drawCircle(point.translate(0, 2), outerRadius, shadowPaint);

    // Outer white halo
    final Paint outerPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    canvas.drawCircle(point, outerRadius, outerPaint);

    // Inner teal circle
    final Paint innerPaint = Paint()
      ..color = isActive ? AppColors.darkTeal : AppColors.primaryTeal
      ..style = PaintingStyle.fill;
    canvas.drawCircle(point, innerRadius, innerPaint);

    // Center white dot
    final Paint centerDotPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    canvas.drawCircle(point, 3.0, centerDotPaint);
  }

  @override
  bool shouldRepaint(covariant CornerCropPainter oldDelegate) {
    return oldDelegate.quad != quad || oldDelegate.activeCorner != activeCorner;
  }

  /// Determines which corner (if any) was touched within [hitRadius].
  static DocumentCorner? hitTestCorner(
    Offset position,
    DocumentQuad quad, {
    double hitRadius = 36.0,
  }) {
    if ((position - quad.topLeft).distance <= hitRadius) {
      return DocumentCorner.topLeft;
    }
    if ((position - quad.topRight).distance <= hitRadius) {
      return DocumentCorner.topRight;
    }
    if ((position - quad.bottomLeft).distance <= hitRadius) {
      return DocumentCorner.bottomLeft;
    }
    if ((position - quad.bottomRight).distance <= hitRadius) {
      return DocumentCorner.bottomRight;
    }
    return null;
  }
}
