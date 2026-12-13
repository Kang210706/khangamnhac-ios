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
    this.transitionDuration = const Duration(milliseconds: 680),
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

  Duration _effectiveDuration(BuildContext context) {
    final isLowEnd = KhangPerformanceScope.of(context);
    if (isLowEnd) {
      return Duration(
        milliseconds: widget.transitionDuration.inMilliseconds.clamp(220, 320),
      );
    }
    return Duration(
      milliseconds: widget.transitionDuration.inMilliseconds.clamp(280, 1200),
    );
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
      _controller.duration = _effectiveDuration(context);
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

            // Calm studio crossfade + gentle ±14px directional slide + 0.96 -> 1.0 scale.
            final t = Curves.easeInOutCubic
                .transform(_controller.value.clamp(0.0, 1.0));
            final dir = _activeDirection.toDouble();

            final outOpacity = (1.0 - t).clamp(0.0, 1.0);
            final outDx = -dir * 14.0 * t;
            final outScale = 1.0 - 0.04 * t;

            final inOpacity = t;
            final inDx = dir * 14.0 * (1.0 - t);
            final inScale = 0.96 + 0.04 * t;

            return Stack(
              fit: StackFit.expand,
              children: [
                if (outOpacity > 0.01)
                  Opacity(
                    opacity: outOpacity,
                    child: Transform.translate(
                      offset: Offset(outDx, 0.0),
                      child: Transform.scale(
                        scale: outScale,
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
                if (inOpacity > 0.01)
                  Opacity(
                    opacity: inOpacity,
                    child: Transform.translate(
                      offset: Offset(inDx, 0.0),
                      child: Transform.scale(
                        scale: inScale,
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
              ],
            );
          },
        ),
      ),
    );
  }
}
