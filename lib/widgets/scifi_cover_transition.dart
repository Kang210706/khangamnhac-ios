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
  final bool compact;
  final bool? lowEndMode;
  final bool honorFullDuration;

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
    this.transitionDuration = const Duration(milliseconds: 1300),
    this.compact = false,
    this.lowEndMode,
    this.honorFullDuration = false,
  });

  @override
  State<SciFiCoverTransition> createState() => _SciFiCoverTransitionState();
}

class _SciFiCoverTransitionState extends State<SciFiCoverTransition>
    with SingleTickerProviderStateMixin {
  static const Cubic _stageCurve = Cubic(0.22, 1.0, 0.36, 1.0);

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

  bool _isLowEnd(BuildContext context) {
    return widget.lowEndMode ?? KhangPerformanceScope.of(context);
  }

  Duration _effectiveDuration(BuildContext context) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      return Duration.zero;
    }
    if (widget.honorFullDuration) {
      return Duration(
        milliseconds: widget.transitionDuration.inMilliseconds.clamp(300, 15000),
      );
    }
    final isLowEnd = _isLowEnd(context);
    if (isLowEnd) {
      return Duration(milliseconds: widget.compact ? 450 : 550);
    }
    if (widget.compact) {
      return Duration(
        milliseconds: widget.transitionDuration.inMilliseconds.clamp(650, 950),
      );
    }
    return Duration(
      milliseconds: widget.transitionDuration.inMilliseconds.clamp(1100, 1600),
    );
  }

  @override
  void didUpdateWidget(covariant SciFiCoverTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    final keyChanged =
        widget.trackKey != null && widget.trackKey != _lastTrackKey;
    final urlChanged = widget.url != _currentUrl;

    if (keyChanged || (widget.trackKey == null && urlChanged)) {
      final dur = _effectiveDuration(context);
      _activeDirection = widget.direction >= 0 ? 1 : -1;
      _lastTrackKey = widget.trackKey;
      if (dur == Duration.zero) {
        _prevUrl = null;
        _currentUrl = widget.url;
        _controller.value = 1.0;
        return;
      }
      _prevUrl = _currentUrl;
      _currentUrl = widget.url;
      _controller.duration = dur;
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

  double _piecewiseLerp(
    double t,
    List<double> stops,
    List<double> values,
  ) {
    if (t <= stops.first) return values.first;
    for (var i = 0; i < stops.length - 1; i++) {
      final a = stops[i];
      final b = stops[i + 1];
      if (t <= b) {
        final local = (b - a) <= 0 ? 1.0 : ((t - a) / (b - a)).clamp(0.0, 1.0);
        return values[i] + (values[i + 1] - values[i]) * local;
      }
    }
    return values.last;
  }

  @override
  Widget build(BuildContext context) {
    final isLowEnd = _isLowEnd(context);
    final size = widget.size;
    final clipBehavior = isLowEnd ? Clip.hardEdge : Clip.antiAlias;

    // Hoist static ArtworkImage subtrees outside AnimatedBuilder ticks.
    final currentArtwork = ArtworkImage(
      url: _currentUrl,
      size: size,
      borderRadius: 0,
      highQuality: widget.highQuality,
      lowEndMode: isLowEnd,
    );
    final prevFramedArtwork = _prevUrl != null
        ? _FramedArtwork(
            url: _prevUrl!,
            size: size,
            borderRadius: widget.borderRadius,
            highQuality: widget.highQuality,
            lowEndMode: isLowEnd,
            ringAlpha: 0.15,
          )
        : null;

    return RepaintBoundary(
      child: SizedBox(
        width: size,
        height: size,
        child: AnimatedBuilder(
          animation: _controller,
          child: currentArtwork,
          builder: (context, hoistedCurrentArtwork) {
            final isAnimating =
                prevFramedArtwork != null && _controller.isAnimating;
            if (!isAnimating) {
              return ClipRRect(
                borderRadius: BorderRadius.circular(widget.borderRadius),
                clipBehavior: clipBehavior,
                child: hoistedCurrentArtwork!,
              );
            }

            final rawT = _controller.value.clamp(0.0, 1.0);
            final t = widget.honorFullDuration
                ? Curves.easeInOutCubic.transform(rawT)
                : _stageCurve.transform(rawT);
            final dir = _activeDirection.toDouble();
            final compact = widget.compact;

            // 1. Soft radial aura ring (scale 0.45 -> 1.02 -> 1.45, opacity 0 -> 0.85 -> 0)
            final auraScale = isLowEnd
                ? 1.0
                : _piecewiseLerp(
                    t,
                    const [0.0, 0.35, 1.0],
                    const [0.45, 1.02, 1.45],
                  );
            final auraOpacity = isLowEnd
                ? 0.0
                : _piecewiseLerp(
                    t,
                    const [0.0, 0.35, 1.0],
                    const [0.0, 0.85, 0.0],
                  );

            // 2. Outgoing cover (ElectronTransferStage automix-prev-stage / compact)
            final outStops = compact
                ? const [0.0, 0.20, 0.72, 1.0]
                : const [0.0, 0.18, 0.72, 1.0];
            final outDxFactor = _piecewiseLerp(
              t,
              outStops,
              compact
                  ? const [0.0, -0.28, -0.28, -0.54]
                  : const [0.0, -0.56, -0.56, -1.08],
            );
            final outScale = _piecewiseLerp(
              t,
              outStops,
              compact
                  ? const [1.0, 0.50, 0.50, 0.38]
                  : const [1.0, 0.46, 0.46, 0.36],
            );
            final outOpacity = _piecewiseLerp(
              t,
              outStops,
              const [1.0, 1.0, 0.96, 0.0],
            );

            // 3. Incoming cover (ElectronTransferStage automix-next-stage / compact)
            final inDxFactor = _piecewiseLerp(
              t,
              outStops,
              compact
                  ? const [0.52, 0.28, 0.28, 0.0]
                  : const [1.04, 0.56, 0.56, 0.0],
            );
            final inScale = _piecewiseLerp(
              t,
              outStops,
              compact
                  ? const [0.38, 0.50, 0.50, 1.0]
                  : const [0.36, 0.46, 0.46, 1.0],
            );
            final inOpacity = _piecewiseLerp(
              t,
              outStops,
              const [0.0, 1.0, 1.0, 1.0],
            );

            // 4. Diagonal sheen sweep across incoming cover (-135% -> +145%)
            final sheenDxFactor = isLowEnd
                ? 0.0
                : _piecewiseLerp(
                    t,
                    const [0.0, 0.75, 1.0],
                    const [-1.35, 1.45, 1.50],
                  );
            final sheenOpacity = isLowEnd
                ? 0.0
                : _piecewiseLerp(
                    t,
                    const [0.0, 0.30, 0.75, 1.0],
                    const [0.0, 0.75, 0.40, 0.0],
                  );

            final stack = Stack(
              clipBehavior: Clip.hardEdge,
              fit: StackFit.expand,
              children: [
                // Layer 1: Soft radial aura ring (skipped in lowEndMode)
                if (!isLowEnd && auraOpacity > 0.01)
                  Center(
                    child: Transform.scale(
                      scale: auraScale,
                      child: Container(
                        width: size * 0.82,
                        height: size * 0.82,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: RadialGradient(
                            colors: [
                              widget.accentColor
                                  .withValues(alpha: 0.40 * auraOpacity),
                              Colors.transparent,
                            ],
                            stops: const [0.0, 0.72],
                          ),
                        ),
                      ),
                    ),
                  ),

                // Layer 2: Outgoing cover
                if (outOpacity > 0.01)
                  Opacity(
                    opacity: outOpacity.clamp(0.0, 1.0),
                    child: Transform.translate(
                      offset: Offset(outDxFactor * size * dir, 0),
                      child: Transform.scale(
                        scale: outScale,
                        child: prevFramedArtwork,
                      ),
                    ),
                  ),

                // Layer 3: Incoming cover + Layer 4: Diagonal sheen sweep
                if (inOpacity > 0.01)
                  Opacity(
                    opacity: inOpacity.clamp(0.0, 1.0),
                    child: Transform.translate(
                      offset: Offset(inDxFactor * size * dir, 0),
                      child: Transform.scale(
                        scale: inScale,
                        child: ClipRRect(
                          borderRadius:
                              BorderRadius.circular(widget.borderRadius),
                          clipBehavior: clipBehavior,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              hoistedCurrentArtwork!,
                              if (!isLowEnd && sheenOpacity > 0.01)
                                Positioned.fill(
                                  child: IgnorePointer(
                                    child: Transform.translate(
                                      offset: Offset(sheenDxFactor * size, 0),
                                      child: Transform(
                                        alignment: Alignment.center,
                                        transform: Matrix4.skewX(-0.35),
                                        child: Container(
                                          width: size * 0.5,
                                          decoration: BoxDecoration(
                                            gradient: LinearGradient(
                                              colors: [
                                                Colors.transparent,
                                                Colors.white.withValues(
                                                  alpha: 0.24 * sheenOpacity,
                                                ),
                                                Colors.transparent,
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(
                                    widget.borderRadius,
                                  ),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.24),
                                    width: 1.0,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                // Layer 5: Orbital arcs & luminous electron pearls (skipped in lowEndMode)
                if (!isLowEnd)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _ElectronOrbitalPainter(
                          progress: rawT,
                          direction: _activeDirection,
                          compact: compact,
                          lowEndMode: false,
                        ),
                      ),
                    ),
                  ),
              ],
            );

            return ClipRRect(
              borderRadius: BorderRadius.circular(widget.borderRadius),
              clipBehavior: clipBehavior,
              child: stack,
            );
          },
        ),
      ),
    );
  }
}

class _FramedArtwork extends StatelessWidget {
  final String url;
  final double size;
  final double borderRadius;
  final bool highQuality;
  final bool lowEndMode;
  final double ringAlpha;

  const _FramedArtwork({
    required this.url,
    required this.size,
    required this.borderRadius,
    required this.highQuality,
    required this.lowEndMode,
    required this.ringAlpha,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          ArtworkImage(
            url: url,
            size: size,
            borderRadius: 0,
            highQuality: highQuality,
            lowEndMode: lowEndMode,
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(borderRadius),
              border: Border.all(
                color: Colors.white.withValues(alpha: ringAlpha),
                width: 1.0,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ElectronPearlSpec {
  final double topFactor;
  final double startT;
  final double spanT;
  final int arcLane; // 1..5
  final double radius;
  final Color color;

  const _ElectronPearlSpec({
    required this.topFactor,
    required this.startT,
    required this.spanT,
    required this.arcLane,
    required this.radius,
    required this.color,
  });
}

class _ElectronOrbitalPainter extends CustomPainter {
  static const List<_ElectronPearlSpec> _pearls = [
    _ElectronPearlSpec(topFactor: 0.42, startT: 0.09, spanT: 0.44, arcLane: 1, radius: 2.2, color: Color(0xFFFFFFFF)),
    _ElectronPearlSpec(topFactor: 0.47, startT: 0.11, spanT: 0.40, arcLane: 2, radius: 1.9, color: Color(0xFFE0F2FE)),
    _ElectronPearlSpec(topFactor: 0.50, startT: 0.10, spanT: 0.38, arcLane: 3, radius: 2.6, color: Color(0xFFFFFFFF)),
    _ElectronPearlSpec(topFactor: 0.53, startT: 0.13, spanT: 0.41, arcLane: 4, radius: 1.9, color: Color(0xFFBAE6FD)),
    _ElectronPearlSpec(topFactor: 0.58, startT: 0.11, spanT: 0.44, arcLane: 5, radius: 2.2, color: Color(0xFFFFFFFF)),
    _ElectronPearlSpec(topFactor: 0.45, startT: 0.21, spanT: 0.41, arcLane: 2, radius: 1.7, color: Color(0xFFFFFFFF)),
    _ElectronPearlSpec(topFactor: 0.50, startT: 0.23, spanT: 0.37, arcLane: 3, radius: 2.4, color: Color(0xFFE0F2FE)),
    _ElectronPearlSpec(topFactor: 0.55, startT: 0.25, spanT: 0.41, arcLane: 4, radius: 1.7, color: Color(0xFFFFFFFF)),
    _ElectronPearlSpec(topFactor: 0.43, startT: 0.33, spanT: 0.40, arcLane: 1, radius: 2.1, color: Color(0xFFBAE6FD)),
    _ElectronPearlSpec(topFactor: 0.50, startT: 0.35, spanT: 0.36, arcLane: 3, radius: 2.6, color: Color(0xFFFFFFFF)),
    _ElectronPearlSpec(topFactor: 0.57, startT: 0.36, spanT: 0.40, arcLane: 5, radius: 2.1, color: Color(0xFFE0F2FE)),
    _ElectronPearlSpec(topFactor: 0.48, startT: 0.43, spanT: 0.35, arcLane: 2, radius: 1.9, color: Color(0xFFFFFFFF)),
  ];

  static const Cubic _pearlEase = Cubic(0.4, 0.0, 0.2, 1.0);

  final double progress;
  final int direction;
  final bool compact;
  final bool lowEndMode;

  final Paint _arcPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.1
    ..strokeCap = StrokeCap.round;
  final Paint _glowPaint = Paint()..style = PaintingStyle.fill;
  final Paint _corePaint = Paint()..style = PaintingStyle.fill;
  final Path _arcPath = Path();

  _ElectronOrbitalPainter({
    required this.progress,
    required this.direction,
    required this.compact,
    required this.lowEndMode,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w * 0.5;
    final cy = h * 0.5;
    final dir = direction >= 0 ? 1.0 : -1.0;

    // 2 subtle curved orbital arcs in full non-lowEnd mode
    if (!compact && !lowEndMode) {
      final bridgeAlpha = progress <= 0.20
          ? (progress / 0.20) * 0.52
          : progress <= 0.70
              ? 0.52 - ((progress - 0.20) / 0.50) * 0.12
              : (1.0 - ((progress - 0.70) / 0.30)).clamp(0.0, 1.0) * 0.40;
      if (bridgeAlpha > 0.01) {
        final spanX = w * 0.52;
        _arcPaint.shader = LinearGradient(
          colors: [
            Colors.white.withValues(alpha: 0.0),
            const Color(0xFFE0F2FE).withValues(alpha: bridgeAlpha),
            Colors.white.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromLTWH(cx - spanX, 0, spanX * 2, h));

        _arcPath
          ..reset()
          ..moveTo(cx - spanX, cy + h * 0.04)
          ..quadraticBezierTo(cx, cy - h * 0.22, cx + spanX, cy - h * 0.03);
        canvas.drawPath(_arcPath, _arcPaint);

        _arcPath
          ..reset()
          ..moveTo(cx - spanX, cy - h * 0.04)
          ..quadraticBezierTo(cx, cy + h * 0.22, cx + spanX, cy + h * 0.03);
        canvas.drawPath(_arcPath, _arcPaint);
      }
    }

    final pearlCount = lowEndMode ? 4 : (compact ? 6 : _pearls.length);
    final travelSpan = compact ? w * 0.36 : math.min(w * 0.52, 110.0);
    final scaleFactor = compact ? (w / 42.0).clamp(0.75, 1.05) : (w / 180.0).clamp(0.8, 1.35);

    for (var i = 0; i < pearlCount; i++) {
      final spec = _pearls[i];
      final localRaw = ((progress - spec.startT) / spec.spanT).clamp(0.0, 1.0);
      if (localRaw <= 0.0 || localRaw >= 1.0) continue;

      final p = _pearlEase.transform(localRaw);
      final alpha = p < 0.18
          ? (p / 0.18) * 0.95
          : p > 0.84
              ? ((1.0 - p) / 0.16).clamp(0.0, 1.0) * 0.90
              : 1.0;
      if (alpha <= 0.01) continue;

      final x = cx + dir * (-travelSpan + 2.0 * travelSpan * p);
      final arcPeak = switch (spec.arcLane) {
        1 => -h * 0.18,
        2 => -h * 0.08,
        3 => 0.0,
        4 => h * 0.08,
        _ => h * 0.18,
      };
      final arcOffset = 4.0 * p * (1.0 - p) * arcPeak;
      final y = h * spec.topFactor + arcOffset;
      final sizeScale = p <= 0.5
          ? 0.5 + 0.6 * (p * 2.0)
          : 1.1 - 0.6 * ((p - 0.5) * 2.0);
      final r = spec.radius * scaleFactor * sizeScale;

      if (!lowEndMode) {
        _glowPaint.color = const Color(0xFF7DD3FC).withValues(alpha: 0.42 * alpha);
        canvas.drawCircle(Offset(x, y), r * 2.4, _glowPaint);
      }
      _corePaint.color = spec.color.withValues(alpha: alpha);
      canvas.drawCircle(Offset(x, y), r, _corePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _ElectronOrbitalPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.direction != direction ||
        oldDelegate.compact != compact ||
        oldDelegate.lowEndMode != lowEndMode;
  }
}
