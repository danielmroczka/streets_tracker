import 'package:flutter/material.dart';

/// Compact vector Google Maps-style four-color pin icon (zero external assets).
class GoogleMapsPinIcon extends StatelessWidget {
  const GoogleMapsPinIcon({super.key, this.size = 22});

  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: const _GoogleMapsPinPainter(),
    );
  }
}

class _GoogleMapsPinPainter extends CustomPainter {
  const _GoogleMapsPinPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final pinPath = Path()
      ..moveTo(w * 0.50, h * 0.96)
      ..cubicTo(w * 0.44, h * 0.80, w * 0.16, h * 0.56, w * 0.16, h * 0.36)
      ..arcToPoint(
        Offset(w * 0.84, h * 0.36),
        radius: Radius.circular(w * 0.34),
        clockwise: true,
      )
      ..cubicTo(w * 0.84, h * 0.56, w * 0.56, h * 0.80, w * 0.50, h * 0.96)
      ..close();

    canvas.save();
    canvas.clipPath(pinPath);

    // Blue top/right
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, h * 0.50),
      Paint()..color = const Color(0xFF4285F4),
    );
    // Red left-top wedge
    canvas.drawPath(
      Path()
        ..moveTo(0, 0)
        ..lineTo(w * 0.50, h * 0.36)
        ..lineTo(0, h * 0.62)
        ..close(),
      Paint()..color = const Color(0xFFEA4335),
    );
    // Yellow bottom-left wedge
    canvas.drawPath(
      Path()
        ..moveTo(0, h * 0.62)
        ..lineTo(w * 0.50, h * 0.36)
        ..lineTo(w * 0.48, h)
        ..lineTo(0, h)
        ..close(),
      Paint()..color = const Color(0xFFFBBC04),
    );
    // Green right-bottom wedge
    canvas.drawPath(
      Path()
        ..moveTo(w * 0.88, h * 0.24)
        ..lineTo(w, h * 0.24)
        ..lineTo(w, h)
        ..lineTo(w * 0.22, h)
        ..close(),
      Paint()..color = const Color(0xFF34A853),
    );

    canvas.restore();

    // Inner white dot
    canvas.drawCircle(
      Offset(w * 0.50, h * 0.36),
      w * 0.145,
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
