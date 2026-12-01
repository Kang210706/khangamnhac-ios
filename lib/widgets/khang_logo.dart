import 'package:flutter/material.dart';

class KhangLogo extends StatelessWidget {
  final double size;
  final double borderRadius;
  final bool showBorder;

  const KhangLogo({
    super.key,
    this.size = 36,
    this.borderRadius = 10,
    this.showBorder = true,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        border: showBorder
            ? Border.all(color: Colors.white.withValues(alpha: 0.14))
            : null,
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF38BDF8).withValues(alpha: 0.25),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: Image.asset(
          'assets/images/khang_logo.png',
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => CustomPaint(
            size: Size(size, size),
            painter: _KhangVectorMarkPainter(),
          ),
        ),
      ),
    );
  }
}

class _KhangVectorMarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 120;
    final sy = size.height / 120;

    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF09090B),
    );

    final kPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7.5 * sx
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFFF4F4F5), Color(0xFF38BDF8)],
      ).createShader(Offset.zero & size);

    final kPath = Path()
      ..moveTo(36 * sx, 24 * sy)
      ..lineTo(36 * sx, 96 * sy)
      ..moveTo(36 * sx, 60 * sy)
      ..lineTo(78 * sx, 24 * sy)
      ..moveTo(48 * sx, 50 * sy)
      ..lineTo(82 * sx, 96 * sy);
    canvas.drawPath(kPath, kPaint);

    final wavePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.0 * sx
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFF38BDF8);

    final wavePath = Path()
      ..moveTo(20 * sx, 48 * sy)
      ..lineTo(20 * sx, 72 * sy)
      ..moveTo(96 * sx, 42 * sy)
      ..lineTo(96 * sx, 78 * sy)
      ..moveTo(106 * sx, 52 * sy)
      ..lineTo(106 * sx, 68 * sy);
    canvas.drawPath(wavePath, wavePaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
