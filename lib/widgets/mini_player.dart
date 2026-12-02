import 'dart:async';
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
  double _dragDx = 0.0;
  String? _lastPrecachedNextId;

  void _onHorizontalDragUpdate(DragUpdateDetails details) {
    setState(() {
      _dragDx = (_dragDx + (details.primaryDelta ?? 0)).clamp(-42.0, 42.0);
    });
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity < -260 || _dragDx < -32) {
      HapticFeedback.lightImpact();
      ref.read(appStateProvider).skipNext();
    } else if (velocity > 260 || _dragDx > 32) {
      HapticFeedback.lightImpact();
      ref.read(appStateProvider).skipPrevious();
    }
    setState(() => _dragDx = 0.0);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final track = ref.watch(currentTrackProvider);
    if (track == null) return const SizedBox.shrink();

    final isPlaying = ref.watch(isPlayingProvider);
    final isBuffering = ref.watch(isBufferingProvider);
    final isLoading = ref.watch(
      appStateProvider.select((s) => s.isLoadingStream),
    );
    final showSpinner = isLoading || (isBuffering && !isPlaying);
    final upcoming = ref.watch(
      appStateProvider.select((s) => s.nextTrack),
    );
    final transitionDirection = ref.watch(
      appStateProvider.select((s) => s.trackTransitionDirection),
    );
    final isNext = transitionDirection >= 0;

    if (upcoming != null && upcoming.id != _lastPrecachedNextId) {
      _lastPrecachedNextId = upcoming.id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(
          precacheImage(
            CachedNetworkImageProvider(
              upcoming.artworkUrl,
              maxWidth: 600,
              maxHeight: 600,
            ),
            context,
          ).catchError((_) {}),
        );
      });
    }

    final pillBg = p.isLight
        ? const Color(0xF5FFFFFF)
        : const Color(0xEE18181C);

    return ResponsiveCenter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            onTap: () {
              HapticFeedback.lightImpact();
              openNowPlayingSheet(context);
            },
            onHorizontalDragUpdate: _onHorizontalDragUpdate,
            onHorizontalDragEnd: _onHorizontalDragEnd,
            onHorizontalDragCancel: () => setState(() => _dragDx = 0.0),
            onTapDown: (_) => setState(() => _pressed = true),
            onTapUp: (_) => setState(() => _pressed = false),
            onTapCancel: () => setState(() => _pressed = false),
            child: AnimatedContainer(
              duration: Duration(milliseconds: _dragDx == 0 ? 180 : 0),
              curve: Curves.easeOutCubic,
              transform: Matrix4.translationValues(_dragDx * 0.45, 0, 0),
              child: AnimatedScale(
                scale: _pressed ? 0.95 : (_hovered ? 1.008 : 1.0),
                duration: Duration(milliseconds: _pressed ? 90 : 140),
                curve: _pressed ? Curves.easeOut : Curves.easeOutCubic,
                child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  decoration: BoxDecoration(
                    color: pillBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: _hovered
                          ? p.borderGlow
                          : (p.isLight
                              ? Colors.black.withValues(alpha: 0.08)
                              : Colors.white12),
                      width: 0.5,
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                        child: Row(
                          children: [
                            RepaintBoundary(
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 250),
                                switchInCurve: Curves.easeOutQuart,
                                switchOutCurve: Curves.easeInCubic,
                                transitionBuilder: (child, animation) {
                                  final isIncoming = child.key ==
                                      ValueKey<String>('mini_art_${track.id}');
                                  final slideAnim = Tween<Offset>(
                                    begin: Offset(
                                      isIncoming
                                          ? (isNext ? 0.14 : -0.14)
                                          : (isNext ? -0.10 : 0.10),
                                      0.0,
                                    ),
                                    end: Offset.zero,
                                  ).animate(animation);
                                  final scaleAnim = Tween<double>(
                                    begin: 0.92,
                                    end: 1.0,
                                  ).animate(animation);
                                  return FadeTransition(
                                    opacity: animation,
                                    child: SlideTransition(
                                      position: slideAnim,
                                      child: ScaleTransition(
                                        scale: scaleAnim,
                                        child: child,
                                      ),
                                    ),
                                  );
                                },
                                child: ArtworkImage(
                                  key: ValueKey<String>('mini_art_${track.id}'),
                                  url: track.artworkUrl,
                                  size: 44,
                                  borderRadius: 8,
                                  memCacheSize: 120,
                                ),
                              ),
                            ),
                            const SizedBox(width: 11),
                            Expanded(
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 250),
                                switchInCurve: Curves.easeOutQuart,
                                switchOutCurve: Curves.easeInCubic,
                                layoutBuilder: (currentChild, previousChildren) {
                                  return Stack(
                                    alignment: Alignment.centerLeft,
                                    children: [
                                      ...previousChildren,
                                      if (currentChild != null) currentChild,
                                    ],
                                  );
                                },
                                transitionBuilder: (child, animation) {
                                  final isIncoming = child.key ==
                                      ValueKey<String>('mini_meta_${track.id}');
                                  final slideAnim = Tween<Offset>(
                                    begin: Offset(
                                      isIncoming
                                          ? (isNext ? 0.06 : -0.06)
                                          : (isNext ? -0.04 : 0.04),
                                      0.0,
                                    ),
                                    end: Offset.zero,
                                  ).animate(animation);
                                  return FadeTransition(
                                    opacity: animation,
                                    child: SlideTransition(
                                      position: slideAnim,
                                      child: child,
                                    ),
                                  );
                                },
                                child: Column(
                                  key: ValueKey<String>('mini_meta_${track.id}'),
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        if (isPlaying) ...[
                                          MiniEqualizer(
                                            color: p.accent,
                                            height: 11,
                                          ),
                                          const SizedBox(width: 6),
                                        ],
                                        Expanded(
                                          child: _MarqueeText(
                                            text: track.title,
                                            active: isPlaying,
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
                            ),
                            const SizedBox(width: 4),
                            showSpinner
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
                                    isPlaying: isPlaying,
                                    size: 34,
                                    onTap: () => ref
                                        .read(appStateProvider)
                                        .togglePlayPause(),
                                  ),
                            IconButton(
                              onPressed: () =>
                                  ref.read(appStateProvider).skipNext(),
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
                      const RepaintBoundary(child: _MiniPlayerProgressBar()),
                    ],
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

class _MiniPlayerProgressBar extends ConsumerWidget {
  const _MiniPlayerProgressBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final pos = ref.watch(positionProvider).valueOrNull ?? Duration.zero;
    final dur = ref.watch(durationProvider).valueOrNull ?? Duration.zero;
    final totalMs = dur.inMilliseconds;
    final progress = totalMs > 0
        ? (pos.inMilliseconds / totalMs).clamp(0.0, 1.0)
        : 0.0;

    return LinearProgressIndicator(
      value: progress,
      minHeight: 2.0,
      backgroundColor: Colors.white.withValues(alpha: 0.08),
      valueColor: AlwaysStoppedAnimation<Color>(p.accent),
    );
  }
}

class _MarqueeText extends StatefulWidget {
  final String text;
  final bool active;
  final TextStyle style;

  const _MarqueeText({
    required this.text,
    required this.active,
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
    if (widget.active) _startLoop();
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
    if (oldWidget.active != widget.active) {
      if (widget.active) {
        _startLoop();
      } else {
        _timer?.cancel();
        _timer = null;
      }
    }
  }

  void _startLoop() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted || !widget.active || !_scrollController.hasClients) return;
      final maxExtent = _scrollController.position.maxScrollExtent;
      if (maxExtent <= 4) return;
      final target = _scrollingForward ? maxExtent : 0.0;
      _scrollingForward = !_scrollingForward;
      _scrollController.animateTo(
        target,
        duration: Duration(
          milliseconds: (maxExtent * 28).round().clamp(1400, 4800),
        ),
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
