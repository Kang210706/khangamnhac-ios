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
  final Duration transitionDuration;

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
    this.transitionDuration = const Duration(milliseconds: 1150),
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
      duration: widget.transitionDuration,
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
      _controller.duration = widget.transitionDuration;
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
            final dir = _activeDirection.toDouble();
            final durMs = widget.transitionDuration.inMilliseconds;
            final isLongCrossfade = durMs >= 2500;
            final cycles = math.max(1, (durMs / 2000).round());

            final sepEnd = isLongCrossfade ? 0.16 : 0.28;
            final lockStart = isLongCrossfade ? 0.78 : 0.64;

            final sepT = _smooth(raw / sepEnd);
            final arcT = ((raw - sepEnd * 0.65) / (lockStart - sepEnd * 0.45))
                .clamp(0.0, 1.0);
            final zoomT = Curves.easeOutBack
                .transform(((raw - lockStart) / (1.0 - lockStart)).clamp(0.0, 1.0));
            final sweepT = ((raw - (lockStart + 0.08)) / (1.0 - lockStart - 0.08))
                .clamp(0.0, 1.0);

            const miniScale = 0.44;
            final sideOffset = widget.size * 0.29;

            final oldScale = 1.0 - (1.0 - miniScale) * sepT;
            final oldDx = -dir * sideOffset * sepT;
            final oldTilt = dir * 0.28 * sepT;
            final oldOpacity =
                (1.0 - _smooth(((raw - (lockStart - 0.04)) / 0.24).clamp(0.0, 1.0)))
                    .clamp(0.0, 1.0);

            final newScale =
                (miniScale + (1.0 - miniScale) * zoomT).clamp(0.3, 1.05);
            final newDx = dir * sideOffset * (1.0 - zoomT.clamp(0.0, 1.0));
            final newTilt = -dir * 0.26 * (1.0 - zoomT.clamp(0.0, 1.0));
            final newOpacity = (sepT * 1.25).clamp(0.0, 1.0);

            final auraOpacity =
                (math.sin(raw * math.pi) * 0.56).clamp(0.0, 0.56);
            final cardOpacity =
                (sepT * (1.0 - zoomT.clamp(0.0, 1.0))).clamp(0.0, 1.0);

            final oldCenter = Offset(widget.size / 2 + oldDx, widget.size / 2);
            final newCenter = Offset(widget.size / 2 + newDx, widget.size / 2);

            return Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                if (auraOpacity > 0.01)
                  Opacity(
                    opacity: auraOpacity,
                    child: Container(
                      width: widget.size * 0.96,
                      height: widget.size * 0.96,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            widget.accentColor.withValues(alpha: 0.48),
                            widget.accentColor.withValues(alpha: 0.0),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (cardOpacity > 0.01)
                  Opacity(
                    opacity: cardOpacity,
                    child: Container(
                      width: widget.size * 0.80,
                      height: widget.size * 0.80,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(24),
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Colors.white.withValues(alpha: 0.10),
                            widget.accentColor.withValues(alpha: 0.06),
                          ],
                        ),
                        border: Border.all(
                          color: widget.accentColor.withValues(alpha: 0.32),
                          width: 0.9,
                        ),
                      ),
                    ),
                  ),
                if (oldOpacity > 0.01)
                  Opacity(
                    opacity: oldOpacity,
                    child: Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.identity()
                        ..setEntry(3, 2, 0.0014)
                        ..translateByDouble(oldDx, 0.0, 0.0, 1.0)
                        ..rotateY(oldTilt)
                        ..scaleByDouble(oldScale, oldScale, 1.0, 1.0),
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
                if (newOpacity > 0.01)
                  Opacity(
                    opacity: newOpacity,
                    child: Transform(
                      alignment: Alignment.center,
                      transform: Matrix4.identity()
                        ..setEntry(3, 2, 0.0014)
                        ..translateByDouble(newDx, 0.0, 0.0, 1.0)
                        ..rotateY(newTilt)
                        ..scaleByDouble(newScale, newScale, 1.0, 1.0),
                      child: ClipRRect(
                        borderRadius:
                            BorderRadius.circular(widget.borderRadius),
                        child: Stack(
                          children: [
                            ArtworkImage(
                              url: _currentUrl,
                              size: widget.size,
                              borderRadius: 0,
                              highQuality: widget.highQuality,
                            ),
                            if (sweepT > 0.0 && sweepT < 1.0)
                              Positioned.fill(
                                child: IgnorePointer(
                                  child: Transform.translate(
                                    offset: Offset(
                                      (sweepT * 2.4 - 1.2) * widget.size,
                                      0,
                                    ),
                                    child: Container(
                                      width: widget.size * 0.45,
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          begin: Alignment.topLeft,
                                          end: Alignment.bottomRight,
                                          colors: [
                                            Colors.white.withValues(alpha: 0.0),
                                            Colors.white.withValues(alpha: 0.28),
                                            Colors.white.withValues(alpha: 0.0),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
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
                          cycles: cycles,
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
  final int cycles;

  _ElectronTransferPainter({
    required this.progress,
    required this.from,
    required this.to,
    required this.accent,
    required this.cycles,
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
      -span * 0.54,
      span * 0.48,
      -span * 0.24,
      span * 0.20,
      0.0,
    ];

    final fade = math.sin(progress * math.pi).clamp(0.0, 1.0);
    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.35
      ..color = accent.withValues(alpha: 0.30 * fade);

    final glowPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = accent.withValues(alpha: 0.48 * fade);

    final corePaint = Paint()
      ..style = PaintingStyle.fill
      ..color = Colors.white.withValues(alpha: 0.98 * fade);

    for (int i = 0; i < controlOffsets.length; i++) {
      final ctrl = Offset(mid.dx, mid.dy + controlOffsets[i]);
      final path = Path()
        ..moveTo(from.dx, from.dy)
        ..quadraticBezierTo(ctrl.dx, ctrl.dy, to.dx, to.dy);
      canvas.drawPath(path, trackPaint);

      final phase = (progress * cycles + i * 0.18) % 1.0;
      final localT = phase.clamp(0.0, 1.0);
      if (localT > 0.02 && localT < 0.98) {
        final pos = _quadBezier(from, ctrl, to, localT);
        canvas.drawCircle(pos, 8.8, glowPaint);
        canvas.drawCircle(pos, 3.4, corePaint);

        final tailT = (localT - 0.12).clamp(0.0, 1.0);
        final tailPos = _quadBezier(from, ctrl, to, tailT);
        final tailPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round
          ..color = Colors.white.withValues(alpha: 0.68 * fade);
        canvas.drawLine(tailPos, pos, tailPaint);
      }
    }

    if (progress > 0.72) {
      final ringT = ((progress - 0.72) / 0.28).clamp(0.0, 1.0);
      final ringPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2 * (1.0 - ringT)
        ..color = accent.withValues(alpha: (1.0 - ringT) * 0.72);
      canvas.drawCircle(to, 10.0 + ringT * (size.width * 0.24), ringPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _ElectronTransferPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.from != from ||
        oldDelegate.to != to ||
        oldDelegate.cycles != cycles;
  }
}
