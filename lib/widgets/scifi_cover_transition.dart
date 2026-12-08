import 'package:flutter/material.dart';
import 'track_widgets.dart';

class SciFiCoverTransition extends StatefulWidget {
  final String url;
  final String? trackKey;
  final double size;
  final double borderRadius;
  final bool highQuality;
  final double laserHeight;

  const SciFiCoverTransition({
    super.key,
    required this.url,
    this.trackKey,
    required this.size,
    this.borderRadius = 12,
    this.highQuality = true,
    this.laserHeight = 2.5,
  });

  @override
  State<SciFiCoverTransition> createState() => _SciFiCoverTransitionState();
}

class _SciFiCoverTransitionState extends State<SciFiCoverTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _scanCurve;
  String? _prevUrl;
  String? _lastTrackKey;
  late String _currentUrl;

  @override
  void initState() {
    super.initState();
    _currentUrl = widget.url;
    _lastTrackKey = widget.trackKey;
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 680),
      value: 1.0,
    );
    _scanCurve = CurvedAnimation(
      parent: _controller,
      curve: const Cubic(0.22, 1.0, 0.36, 1.0),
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

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.borderRadius),
        child: SizedBox(
          width: widget.size,
          height: widget.size,
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final isAnimating = _prevUrl != null && _controller.isAnimating;
              if (!isAnimating) {
                return ArtworkImage(
                  url: _currentUrl,
                  size: widget.size,
                  borderRadius: 0,
                  highQuality: widget.highQuality,
                );
              }
              final t = _scanCurve.value.clamp(0.0, 1.0);
              final oldScale = 1.0 + 0.06 * t;
              final oldOpacity = (1.0 - t).clamp(0.0, 1.0);
              final laserTop = (widget.size - widget.laserHeight) * t;

              return Stack(
                fit: StackFit.expand,
                children: [
                  Opacity(
                    opacity: oldOpacity,
                    child: Transform.scale(
                      scale: oldScale,
                      child: ArtworkImage(
                        url: _prevUrl!,
                        size: widget.size,
                        borderRadius: 0,
                        highQuality: widget.highQuality,
                      ),
                    ),
                  ),
                  Align(
                    alignment: Alignment.topCenter,
                    child: ClipRect(
                      child: Align(
                        alignment: Alignment.topCenter,
                        heightFactor: t.clamp(0.01, 1.0),
                        child: ArtworkImage(
                          url: _currentUrl,
                          size: widget.size,
                          borderRadius: 0,
                          highQuality: widget.highQuality,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    top: laserTop,
                    height: widget.laserHeight,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color(0xFF38BDF8),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF38BDF8)
                                  .withValues(alpha: 0.9),
                              blurRadius: 14,
                              spreadRadius: 2.5,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
