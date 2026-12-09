import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'track_widgets.dart';

class SciFiCoverTransition extends StatefulWidget {
  final String url;
  final String? trackKey;
  final double size;
  final double borderRadius;
  final bool highQuality;
  final double laserHeight;
  final int direction; // 1 = next, -1 = prev
  final Color accentColor;

  const SciFiCoverTransition({
    super.key,
    required this.url,
    this.trackKey,
    required this.size,
    this.borderRadius = 15,
    this.highQuality = true,
    this.laserHeight = 2.5,
    this.direction = 1,
    this.accentColor = const Color(0xFF38BDF8),
  });

  @override
  State<SciFiCoverTransition> createState() => _SciFiCoverTransitionState();
}

class _SciFiCoverTransitionState extends State<SciFiCoverTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  String? _prevUrl;
  String? _lastTrackKey;
  late String _currentUrl;
  int _activeDirection = 1;

  @override
  void initState() {
    super.initState();
    _currentUrl = widget.url;
    _lastTrackKey = widget.trackKey;
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
      value: 1.0,
    );
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed && _prevUrl != null && mounted) {
        setState(() => _prevUrl = null);
      }
    });
  }

  @override
  void didUpdateWidget(covariant SciFiCoverTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    final keyChanged =
        widget.trackKey != null && widget.trackKey != _lastTrackKey;
    final urlChanged = widget.url != _currentUrl;

    if (keyChanged || (widget.trackKey == null && urlChanged)) {
      _prevUrl = _currentUrl;
      _currentUrl = widget.url;
      _lastTrackKey = widget.trackKey;
      _activeDirection = widget.direction >= 0 ? 1 : -1;
      _controller.forward(from: 0.0);
    } else if (urlChanged) {
      _currentUrl = widget.url;
      _lastTrackKey = widget.trackKey;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double _smooth(double t) => Curves.easeInOutCubic.transform(t.clamp(0.0, 1.0));

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final isAnimating = _prevUrl != null && _controller.isAnimating;
            if (!isAnimating) {
              return ClipRRect(
                borderRadius: BorderRadius.circular(widget.borderRadius),
                child: ArtworkImage(
                  url: _currentUrl,
                  size: widget.size,
                  borderRadius: 0,
                  highQuality: widget.highQuality,
                ),
              );
            }

            final raw = _controller.value.clamp(0.0, 1.0);
            final dir = _activeDirection.toDouble(); // 1 = old left, new right -> center

            // Phase 1 (0.0 -> 0.28): Shrink old & separate both covers
            // Phase 2 (0.22 -> 0.72): Electron arcs travel from old -> new
            // Phase 3 (0.68 -> 1.0): Old fades out, new zooms 0.44 -> 1.0 to center
            final sepT = _smooth(raw / 0.28);
            final arcT = ((raw - 0.20) / 0.54).clamp(0.0, 1.0);
            final zoomT = _smooth(((raw - 0.66) / 0.34).clamp(0.0, 1.0));

            const miniScale = 0.44;
            final sideOffset = widget.size * 0.29;

            // Old cover: starts at center (scale 1.0), shrinks to 0.44 at -dir * sideOffset, fades out in phase 3
            final oldScale = 1.0 - (1.0 - miniScale) * sepT;
            final oldDx = -dir * sideOffset * sepT;
            final oldOpacity = (1.0 - zoomT).clamp(0.0, 1.0);

            // New cover: appears at +dir * sideOffset (scale 0.44), then glides to 0 & zooms to 1.0
            final newScale = miniScale + (1.0 - miniScale) * zoomT;
            final newDx = dir * sideOffset * (1.0 - zoomT);
            final newOpacity = (sepT * 1.15).clamp(0.0, 1.0);

            // Ambient rounded backdrop card behind the dual mini covers (matches desktop video)
            final cardOpacity = (sepT * (1.0 - zoomT)).clamp(0.0, 1.0);

            final oldCenter = Offset(widget.size / 2 + oldDx, widget.size / 2);
            final newCenter = Offset(widget.size / 2 + newDx, widget.size / 2);

            return Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                if (cardOpacity > 0.01)
                  Opacity(
                    opacity: cardOpacity,
                    child: Container(
                      width: widget.size * 0.76,
                      height: widget.size * 0.76,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(24),
                        color: Colors.white.withValues(alpha: 0.08),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.14),
                          width: 0.8,
                        ),
                      ),
                    ),
                  ),
                if (oldOpacity > 0.01)
                  Opacity(
                    opacity: oldOpacity,
                    child: Transform.translate(
                      offset: Offset(oldDx, 0),
                      child: Transform.scale(
                        scale: oldScale,
                        child: ClipRRect(
                          borderRadius:
                              BorderRadius.circular(widget.borderRadius),
                          child: ArtworkImage(
                            url: _prevUrl!,
                            size: widget.size,
                            borderRadius: 0,
                            highQuality: widget.highQuality,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (newOpacity > 0.01)
                  Opacity(
                    opacity: newOpacity,
                    child: Transform.translate(
                      offset: Offset(newDx, 0),
                      child: Transform.scale(
                        scale: newScale,
                        child: ClipRRect(
                          borderRadius:
                              BorderRadius.circular(widget.borderRadius),
                          child: ArtworkImage(
                            url: _currentUrl,
                            size: widget.size,
                            borderRadius: 0,
                            highQuality: widget.highQuality,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (arcT > 0.0 && arcT < 1.0)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _ElectronTransferPainter(
                          progress: arcT,
                          from: oldCenter,
                          to: newCenter,
                          accent: widget.accentColor,
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ElectronTransferPainter extends CustomPainter {
  final double progress;
  final Offset from;
  final Offset to;
  final Color accent;

  _ElectronTransferPainter({
    required this.progress,
    required this.from,
    required this.to,
    required this.accent,
  });

  Offset _quadBezier(Offset p0, Offset p1, Offset p2, double t) {
    final u = 1.0 - t;
    return Offset(
      u * u * p0.dx + 2 * u * t * p1.dx + t * t * p2.dx,
      u * u * p0.dy + 2 * u * t * p1.dy + t * t * p2.dy,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final mid = Offset((from.dx + to.dx) / 2, (from.dy + to.dy) / 2);
    final span = (to.dx - from.dx).abs().clamp(40.0, size.width);

    final controlOffsets = <double>[
      -span * 0.42,
      span * 0.36,
      -span * 0.16,
    ];

    final fade = math.sin(progress * math.pi).clamp(0.0, 1.0);
    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..color = Colors.white.withValues(alpha: 0.24 * fade);

    final glowPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = accent.withValues(alpha: 0.38 * fade);

    final corePaint = Paint()
      ..style = PaintingStyle.fill
      ..color = Colors.white.withValues(alpha: 0.96 * fade);

    for (int i = 0; i < controlOffsets.length; i++) {
      final ctrl = Offset(mid.dx, mid.dy + controlOffsets[i]);
      final path = Path()
        ..moveTo(from.dx, from.dy)
        ..quadraticBezierTo(ctrl.dx, ctrl.dy, to.dx, to.dy);
      canvas.drawPath(path, trackPaint);

      final localT = ((progress * 1.18) - i * 0.09).clamp(0.0, 1.0);
      if (localT > 0.0 && localT < 1.0) {
        final pos = _quadBezier(from, ctrl, to, localT);
        canvas.drawCircle(pos, 7.5, glowPaint);
        canvas.drawCircle(pos, 3.0, corePaint);

        // Short trailing spark
        final tailT = (localT - 0.08).clamp(0.0, 1.0);
        final tailPos = _quadBezier(from, ctrl, to, tailT);
        final tailPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round
          ..color = Colors.white.withValues(alpha: 0.55 * fade);
        canvas.drawLine(tailPos, pos, tailPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ElectronTransferPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.from != from ||
        oldDelegate.to != to;
  }
}
