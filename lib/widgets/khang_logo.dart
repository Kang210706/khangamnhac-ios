import 'package:flutter/material.dart';

class KhangLogo extends StatelessWidget {
  final double size;
  final double? borderRadius;
  final bool showBorder;

  const KhangLogo({
    super.key,
    this.size = 36,
    this.borderRadius,
    this.showBorder = false,
  });

  @override
  Widget build(BuildContext context) {
    final radius = borderRadius ?? size * 0.24;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(radius),
        border: showBorder
            ? Border.all(color: Colors.black.withValues(alpha: 0.08))
            : null,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.22),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: CustomPaint(
        size: Size(size, size),
        painter: const _KhangBarsLogoPainter(),
      ),
    );
  }
}

class _KhangBarsLogoPainter extends CustomPainter {
  const _KhangBarsLogoPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final barPaint = Paint()
      ..color = const Color(0xFF09090B)
      ..style = PaintingStyle.fill;

    final bw = s * 0.088;
    final gap = s * 0.085;
    final totalW = bw * 3 + gap * 2;
    final startX = (s - totalW) / 2;
    final bottomY = s * 0.74;
    final heights = [s * 0.28, s * 0.48, s * 0.36];
    final radius = Radius.circular(bw / 2);

    for (int i = 0; i < 3; i++) {
      final x = startX + i * (bw + gap);
      final h = heights[i];
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, bottomY - h, bw, h),
        radius,
      );
      canvas.drawRRect(rect, barPaint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class KhangBrandWordmark extends StatelessWidget {
  final double logoSize;
  final double fontSize;

  const KhangBrandWordmark({
    super.key,
    this.logoSize = 32,
    this.fontSize = 20,
  });

  @override
  Widget build(BuildContext context) {
    final isLight = Theme.of(context).brightness == Brightness.light;
    final khangColor =
        isLight ? const Color(0xFF111827) : const Color(0xFFF4F4F5);
    final musicColor =
        isLight ? const Color(0xFF6B7280) : const Color(0xFFA1A1AA);

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        KhangLogo(size: logoSize, showBorder: isLight),
        const SizedBox(width: 10),
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: 'Khang',
                style: TextStyle(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                  color: khangColor,
                  height: 1.0,
                ),
              ),
              TextSpan(
                text: '  MUSIC',
                style: TextStyle(
                  fontSize: fontSize * 0.56,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.8,
                  color: musicColor,
                  height: 1.0,
                ),
              ),
            ],
          ),
          textHeightBehavior: const TextHeightBehavior(
            applyHeightToFirstAscent: false,
            applyHeightToLastDescent: false,
          ),
        ),
      ],
    );
  }
}
