import 'dart:async';
import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/app_state.dart';
import '../screens/now_playing_screen.dart';
import '../theme/app_theme.dart';
import 'glass_components.dart';
import 'track_widgets.dart';

class MiniPlayer extends ConsumerStatefulWidget {
  const MiniPlayer({super.key});

  @override
  ConsumerState<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends ConsumerState<MiniPlayer> {
  bool _hovered = false;
  bool _pressed = false;
  String? _lastPrecachedNextId;

  void _openNowPlaying(BuildContext context) {
    HapticFeedback.lightImpact();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: false,
      backgroundColor: Colors.transparent,
      builder: (_) => const NowPlayingDraggableSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);
    final track = state.currentTrack;
    if (track == null) return const SizedBox.shrink();

    final upcoming = state.nextTrack;
    if (upcoming != null && upcoming.id != _lastPrecachedNextId) {
      _lastPrecachedNextId = upcoming.id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(
          precacheImage(
            CachedNetworkImageProvider(upcoming.artworkUrl),
            context,
          ).catchError((_) {}),
        );
      });
    }

    final totalMs = state.duration.inMilliseconds;
    final progress = totalMs > 0
        ? (state.position.inMilliseconds / totalMs).clamp(0.0, 1.0)
        : 0.0;

    final tint = state.dominantArtworkColor;
    final blendedBg = Color.lerp(
      p.isLight ? const Color(0xFFFFFFFF) : const Color(0xFF141418),
      tint,
      p.isLight ? 0.14 : 0.34,
    )!
        .withValues(alpha: 0.86);

    return ResponsiveCenter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            onTap: () => _openNowPlaying(context),
            onTapDown: (_) => setState(() => _pressed = true),
            onTapUp: (_) => setState(() => _pressed = false),
            onTapCancel: () => setState(() => _pressed = false),
            child: AnimatedScale(
              scale: _pressed ? 0.985 : (_hovered ? 1.01 : 1.0),
              duration: kMicroDuration,
              curve: kMicroCurve,
              child: AnimatedContainer(
                duration: kMicroDuration,
                curve: kMicroCurve,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: [
                    BoxShadow(
                      color: tint.withValues(alpha: p.isLight ? 0.16 : 0.32),
                      blurRadius: 22,
                      offset: const Offset(0, 8),
                    ),
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: p.isLight ? 0.12 : 0.48,
                      ),
                      blurRadius: 16,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                    child: Container(
                      decoration: BoxDecoration(
                        color: blendedBg,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: _hovered
                              ? p.borderGlow
                              : Colors.white.withValues(
                                  alpha: p.isLight ? 0.3 : 0.12,
                                ),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                            child: Row(
                              children: [
                                Container(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(8),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black
                                            .withValues(alpha: 0.35),
                                        blurRadius: 8,
                                        offset: const Offset(0, 3),
                                      ),
                                    ],
                                  ),
                                  child: ArtworkImage(
                                    url: track.artworkUrl,
                                    size: 44,
                                    borderRadius: 8,
                                    memCacheSize: 240,
                                  ),
                                ),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          if (state.isPlaying) ...[
                                            MiniEqualizer(
                                              color: p.accent,
                                              height: 11,
                                            ),
                                            const SizedBox(width: 6),
                                          ],
                                          Expanded(
                                            child: _MarqueeText(
                                              text: track.title,
                                              style: TextStyle(
                                                fontSize: 13.5,
                                                letterSpacing: -0.2,
                                                fontWeight: FontWeight.w700,
                                                color: p.textPrimary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 1),
                                      Text(
                                        track.artist,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: p.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 4),
                                state.isLoadingStream
                                    ? SizedBox(
                                        width: 34,
                                        height: 34,
                                        child: Center(
                                          child: SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: p.accent,
                                            ),
                                          ),
                                        ),
                                      )
                                    : GlowPlayCircle(
                                        isPlaying: state.isPlaying,
                                        size: 34,
                                        onTap: state.togglePlayPause,
                                      ),
                                IconButton(
                                  onPressed: state.skipNext,
                                  iconSize: 20,
                                  visualDensity: VisualDensity.compact,
                                  icon: Icon(
                                    CupertinoIcons.forward_end_fill,
                                    color: p.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          LinearProgressIndicator(
                            value: progress,
                            minHeight: 2.5,
                            backgroundColor:
                                Colors.white.withValues(alpha: 0.08),
                            valueColor: AlwaysStoppedAnimation<Color>(p.accent),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MarqueeText extends StatefulWidget {
  final String text;
  final TextStyle style;

  const _MarqueeText({
    required this.text,
    required this.style,
  });

  @override
  State<_MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<_MarqueeText> {
  final ScrollController _scrollController = ScrollController();
  Timer? _timer;
  bool _scrollingForward = true;

  @override
  void initState() {
    super.initState();
    _startLoop();
  }

  @override
  void didUpdateWidget(covariant _MarqueeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
      _scrollingForward = true;
    }
  }

  void _startLoop() {
    _timer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted || !_scrollController.hasClients) return;
      final maxExtent = _scrollController.position.maxScrollExtent;
      if (maxExtent <= 4) return;
      final target = _scrollingForward ? maxExtent : 0.0;
      _scrollingForward = !_scrollingForward;
      _scrollController.animateTo(
        target,
        duration: Duration(milliseconds: (maxExtent * 28).round().clamp(1400, 4800)),
        curve: Curves.easeInOut,
      );
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      controller: _scrollController,
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      child: Text(
        widget.text,
        maxLines: 1,
        style: widget.style,
      ),
    );
  }
}
