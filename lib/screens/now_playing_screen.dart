import 'dart:async';
import 'dart:math';
import 'package:flutter/cupertino.dart' hide RepeatMode;
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../services/lyrics_service.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_components.dart';
import '../widgets/track_widgets.dart';

Future<void> openNowPlayingSheet(BuildContext context) {
  return Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.black54,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, __, ___) => const _GpuNowPlayingSheetHost(),
    ),
  );
}

class _GpuNowPlayingSheetHost extends StatefulWidget {
  const _GpuNowPlayingSheetHost();

  @override
  State<_GpuNowPlayingSheetHost> createState() =>
      _GpuNowPlayingSheetHostState();
}

class _GpuNowPlayingSheetHostState extends State<_GpuNowPlayingSheetHost>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      reverseDuration: const Duration(milliseconds: 260),
    );
    _controller.animateTo(
      1.0,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutQuart,
    );
  }

  Future<void> _dismiss() async {
    if (_closing) return;
    _closing = true;
    await _controller.animateTo(
      0.0,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  void _onDragUpdate(DragUpdateDetails details, double screenHeight) {
    if (_closing || screenHeight <= 0) return;
    final delta = (details.primaryDelta ?? 0) / screenHeight;
    _controller.value = (_controller.value - delta).clamp(0.0, 1.0);
  }

  void _onDragEnd(DragEndDetails details, double screenHeight) {
    if (_closing) return;
    final velocity = details.primaryVelocity ?? 0;
    final draggedPixels = (1.0 - _controller.value) * screenHeight;
    if (velocity > 500 || draggedPixels > 120.0) {
      _dismiss();
    } else {
      _controller.animateTo(
        1.0,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutBack,
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.sizeOf(context).height;
    return AnimatedBuilder(
      animation: _controller,
      child: NowPlayingScreen(
        onDismiss: _dismiss,
        onHeaderDragUpdate: (d) => _onDragUpdate(d, screenHeight),
        onHeaderDragEnd: (d) => _onDragEnd(d, screenHeight),
      ),
      builder: (context, child) {
        final v = _controller.value.clamp(0.0, 1.0);
        final dragProgress = 1.0 - v;
        final offsetY = dragProgress * screenHeight;
        final depthScale = 1.0 - (dragProgress * 0.06);
        final cornerRadius = 24.0 + (dragProgress * 14.0);
        return Transform.translate(
          offset: Offset(0, offsetY),
          child: Transform.scale(
            scale: depthScale,
            alignment: Alignment.topCenter,
            child: ClipRRect(
              borderRadius:
                  BorderRadius.vertical(top: Radius.circular(cornerRadius)),
              child: child,
            ),
          ),
        );
      },
    );
  }
}

class NowPlayingScreen extends ConsumerStatefulWidget {
  final VoidCallback onDismiss;
  final ValueChanged<DragUpdateDetails> onHeaderDragUpdate;
  final ValueChanged<DragEndDetails> onHeaderDragEnd;

  const NowPlayingScreen({
    super.key,
    required this.onDismiss,
    required this.onHeaderDragUpdate,
    required this.onHeaderDragEnd,
  });

  @override
  ConsumerState<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends ConsumerState<NowPlayingScreen> {
  bool _showLyrics = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final track = ref.watch(currentTrackProvider);
    if (track == null) return const SizedBox.shrink();

    final isPlaying = ref.watch(isPlayingProvider);
    final isBuffering = ref.watch(isBufferingProvider);
    final isLoadingStream = ref.watch(
      appStateProvider.select((s) => s.isLoadingStream),
    );
    final showSpinner = isLoadingStream || (isBuffering && !isPlaying);
    final isLiked = ref.watch(
      appStateProvider.select((s) => s.likedTrackIds.contains(track.id)),
    );
    final isShuffle = ref.watch(
      appStateProvider.select((s) => s.isShuffle),
    );
    final repeatMode = ref.watch(
      appStateProvider.select((s) => s.repeatMode),
    );
    final queueLength = ref.watch(
      appStateProvider.select((s) => s.queue.length),
    );
    final mesh = ref.watch(
      appStateProvider.select((s) => s.meshColors),
    );
    final transitionDirection = ref.watch(
      appStateProvider.select((s) => s.trackTransitionDirection),
    );
    final isNext = transitionDirection >= 0;

    final dominant = mesh[0];
    final vibrant = mesh[1];
    final darkMuted = mesh[2];

    final mediaQuery = MediaQuery.of(context);
    final maxArtSize =
        min(mediaQuery.size.width - 64, 344.0).clamp(190.0, 344.0);
    final modalTopCompensation = mediaQuery.padding.top == 0
        ? mediaQuery.viewPadding.top
        : 0.0;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragUpdate: widget.onHeaderDragUpdate,
      onVerticalDragEnd: widget.onHeaderDragEnd,
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        child: Stack(
        children: [
          Positioned.fill(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 650),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  stops: const [0.0, 0.48, 0.85, 1.0],
                  colors: [
                    Color.lerp(const Color(0xFF0A0A0D), dominant, 0.58)!,
                    Color.lerp(const Color(0xFF0A0A0D), vibrant, 0.34)!,
                    Color.lerp(const Color(0xFF0A0A0D), darkMuted, 0.42)!,
                    const Color(0xFF0A0A0D),
                  ],
                ),
              ),
            ),
          ),
          const Positioned.fill(
            child: ColoredBox(color: Color(0x660A0A0D)),
          ),
          Material(
            type: MaterialType.transparency,
            child: SafeArea(
              top: true,
              bottom: true,
              child: Padding(
                padding: EdgeInsets.only(top: modalTopCompensation + 10),
                child: ResponsiveCenter(
                  maxWidth: 560,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Column(
                      children: [
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onVerticalDragUpdate: widget.onHeaderDragUpdate,
                          onVerticalDragEnd: widget.onHeaderDragEnd,
                          child: Column(
                            children: [
                              Container(
                                width: 36,
                                height: 5,
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.30),
                                  borderRadius: BorderRadius.circular(2.5),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  _PressScaleIconButton(
                                    icon: CupertinoIcons.chevron_down,
                                    size: 23,
                                    color: Colors.white.withValues(alpha: 0.85),
                                    onTap: widget.onDismiss,
                                  ),
                                  Expanded(
                                    child: Column(
                                      children: [
                                        Text(
                                          'ĐANG PHÁT TỪ',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: 1.2,
                                            color: Colors.white
                                                .withValues(alpha: 0.55),
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          track.album,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  _PressScaleIconButton(
                                    icon: CupertinoIcons.ellipsis,
                                    size: 22,
                                    color: Colors.white.withValues(alpha: 0.85),
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      showTrackOptionsSheet(
                                        context,
                                        ref.read(appStateProvider),
                                        track,
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        Expanded(
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 260),
                            child: _showLyrics
                                ? const _SyncedLyricsView(
                                    key: ValueKey('lyrics'),
                                  )
                                : Center(
                                    key: const ValueKey('artwork'),
                                    child: RepaintBoundary(
                                      child: AnimatedScale(
                                        scale: isPlaying ? 1.0 : 0.84,
                                        duration:
                                            const Duration(milliseconds: 350),
                                        curve: Curves.easeOutCubic,
                                        child: AnimatedSwitcher(
                                          duration:
                                              const Duration(milliseconds: 380),
                                          reverseDuration:
                                              const Duration(milliseconds: 240),
                                          switchInCurve: Curves.easeOutQuart,
                                          switchOutCurve: Curves.easeInCubic,
                                          transitionBuilder:
                                              (child, animation) {
                                            final isIncoming = child.key ==
                                                ValueKey<String>(track.id);
                                            final scaleAnim = Tween<double>(
                                              begin: isIncoming ? 0.90 : 0.92,
                                              end: 1.0,
                                            ).animate(animation);
                                            final slideBegin = isIncoming
                                                ? Offset(
                                                    isNext ? 0.08 : -0.08,
                                                    0.0,
                                                  )
                                                : Offset(
                                                    isNext ? -0.06 : 0.06,
                                                    0.0,
                                                  );
                                            final slideAnim = Tween<Offset>(
                                              begin: slideBegin,
                                              end: Offset.zero,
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
                                          child: AnimatedContainer(
                                            key: ValueKey<String>(track.id),
                                            duration: const Duration(
                                              milliseconds: 550,
                                            ),
                                            curve: Curves.easeOutCubic,
                                            decoration: BoxDecoration(
                                              borderRadius:
                                                  BorderRadius.circular(
                                                isPlaying ? 16.0 : 18.0,
                                              ),
                                              border: Border.all(
                                                color: Colors.white
                                                    .withValues(alpha: 0.14),
                                                width: 1.0,
                                              ),
                                              boxShadow: [
                                                BoxShadow(
                                                  color: vibrant.withValues(
                                                    alpha:
                                                        isPlaying ? 0.35 : 0.20,
                                                  ),
                                                  blurRadius: 28,
                                                  offset: const Offset(0, 14),
                                                ),
                                                BoxShadow(
                                                  color:
                                                      Colors.black.withValues(
                                                    alpha:
                                                        isPlaying ? 0.38 : 0.24,
                                                  ),
                                                  blurRadius: 20,
                                                  offset: const Offset(0, 10),
                                                ),
                                              ],
                                            ),
                                            child: ArtworkImage(
                                              url: track.artworkUrl,
                                              size: maxArtSize,
                                              borderRadius:
                                                  isPlaying ? 15.0 : 17.0,
                                              memCacheSize: 600,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      if (isPlaying) ...[
                                        MiniEqualizer(
                                          color: p.accent,
                                          height: 14,
                                        ),
                                        const SizedBox(width: 8),
                                      ],
                                      Expanded(
                                        child: _NowPlayingMarquee(
                                          text: track.title,
                                          active: isPlaying,
                                          style: AppleTypography.nowPlayingTitle(
                                            Colors.white,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    track.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppleTypography.nowPlayingArtist(),
                                  ),
                                ],
                              ),
                            ),
                            OfflineDownloadButton(
                              track: track,
                              size: 23,
                              inactiveColor:
                                  Colors.white.withValues(alpha: 0.65),
                            ),
                            const SizedBox(width: 4),
                            _PressScaleIconButton(
                              icon: isLiked
                                  ? CupertinoIcons.heart_fill
                                  : CupertinoIcons.heart,
                              size: 23,
                              color: isLiked
                                  ? p.accent
                                  : Colors.white.withValues(alpha: 0.65),
                              onTap: () =>
                                  ref.read(appStateProvider).toggleLike(track),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        const RepaintBoundary(child: TrackScrubberWidget()),
                        const SizedBox(height: 18),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _PressScaleIconButton(
                              icon: CupertinoIcons.shuffle,
                              size: 20,
                              color: isShuffle
                                  ? p.accent
                                  : Colors.white.withValues(alpha: 0.55),
                              onTap: () =>
                                  ref.read(appStateProvider).toggleShuffle(),
                            ),
                            _PressScaleIconButton(
                              icon: CupertinoIcons.backward_fill,
                              size: 36,
                              color: Colors.white,
                              onTap: () =>
                                  ref.read(appStateProvider).skipPrevious(),
                            ),
                            showSpinner
                                ? const SizedBox(
                                    width: 64,
                                    height: 64,
                                    child: Center(
                                      child: SizedBox(
                                        width: 26,
                                        height: 26,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2.5,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  )
                                : _PressScaleIconButton(
                                    icon: isPlaying
                                        ? CupertinoIcons.pause_fill
                                        : CupertinoIcons.play_fill,
                                    size: 52,
                                    buttonExtent: 64,
                                    color: Colors.white,
                                    onTap: () => ref
                                        .read(appStateProvider)
                                        .togglePlayPause(),
                                  ),
                            _PressScaleIconButton(
                              icon: CupertinoIcons.forward_fill,
                              size: 36,
                              color: Colors.white,
                              onTap: () =>
                                  ref.read(appStateProvider).skipNext(),
                            ),
                            _PressScaleIconButton(
                              icon: repeatMode == RepeatMode.one
                                  ? CupertinoIcons.repeat_1
                                  : CupertinoIcons.repeat,
                              size: 20,
                              color: repeatMode != RepeatMode.off
                                  ? p.accent
                                  : Colors.white.withValues(alpha: 0.55),
                              onTap: () =>
                                  ref.read(appStateProvider).cycleRepeatMode(),
                            ),
                          ],
                        ),
                        const SizedBox(height: 22),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            _nowPlayingActionPill(
                              icon: CupertinoIcons.quote_bubble_fill,
                              label: 'Lời bài hát',
                              active: _showLyrics,
                              onTap: () {
                                HapticFeedback.lightImpact();
                                setState(() => _showLyrics = !_showLyrics);
                              },
                            ),
                            _nowPlayingActionPill(
                              icon: CupertinoIcons.list_bullet,
                              label: 'Danh sách chờ ($queueLength)',
                              active: false,
                              onTap: () {
                                HapticFeedback.lightImpact();
                                _showQueueSheet(context);
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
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
    );
  }

  Widget _nowPlayingActionPill({
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: kMicroDuration,
          curve: kMicroCurve,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          decoration: BoxDecoration(
            color: active
                ? Colors.white.withValues(alpha: 0.22)
                : Colors.white.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: active
                  ? Colors.white.withValues(alpha: 0.35)
                  : Colors.white.withValues(alpha: 0.10),
              width: 0.5,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 15,
                color: active
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.78),
              ),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: active
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.85),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showQueueSheet(BuildContext context) {
    final p = context.palette;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Consumer(
        builder: (ctx, ref, __) {
          final queue = ref.watch(appStateProvider.select((s) => s.queue));
          return ResponsiveCenter(
            maxWidth: 640,
            child: Container(
              height: MediaQuery.of(context).size.height * 0.58,
              decoration: BoxDecoration(
                color: p.isLight
                    ? const Color(0xFAFFFFFF)
                    : const Color(0xF7141416),
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(24)),
                border: Border.all(
                  color: p.isLight
                      ? Colors.black.withValues(alpha: 0.08)
                      : Colors.white12,
                  width: 0.5,
                ),
              ),
              child: SafeArea(
                child: Column(
                  children: [
                    const SizedBox(height: 12),
                    Container(
                      width: 36,
                      height: 5,
                      decoration: BoxDecoration(
                        color: p.textSecondary.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(2.5),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Danh sách chờ (${queue.length})',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: p.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Divider(color: p.border, height: 0.5),
                    Expanded(
                      child: ListView.builder(
                        physics: const BouncingScrollPhysics(
                          parent: AlwaysScrollableScrollPhysics(),
                        ),
                        padding: const EdgeInsets.all(10),
                        itemCount: queue.length,
                        itemBuilder: (_, idx) {
                          final t = queue[idx];
                          return TrackTile(
                            track: t,
                            contextQueue: queue,
                            trailing: IconButton(
                              icon: Icon(
                                CupertinoIcons.xmark,
                                size: 16,
                                color: p.textSecondary,
                              ),
                              onPressed: () => ref
                                  .read(appStateProvider)
                                  .removeFromQueue(t.id),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class TrackScrubberWidget extends ConsumerStatefulWidget {
  const TrackScrubberWidget({super.key});

  @override
  ConsumerState<TrackScrubberWidget> createState() =>
      _TrackScrubberWidgetState();
}

class _TrackScrubberWidgetState extends ConsumerState<TrackScrubberWidget> {
  bool _dragging = false;
  double? _dragSec;

  void _updateFromDx(double dx, double width, double maxSec) {
    if (width <= 0) return;
    final ratio = (dx / width).clamp(0.0, 1.0);
    setState(() => _dragSec = ratio * maxSec);
  }

  @override
  Widget build(BuildContext context) {
    final pos = ref.watch(positionProvider).valueOrNull ?? Duration.zero;
    final dur = ref.watch(durationProvider).valueOrNull ?? Duration.zero;
    final trackDur = ref.watch(
      currentTrackProvider.select((t) => t?.duration ?? 0),
    );

    final totalSec = dur.inSeconds > 0
        ? dur.inSeconds.toDouble()
        : (trackDur > 0 ? trackDur.toDouble() : 1.0);
    final currentSec =
        (_dragSec ?? pos.inMilliseconds / 1000.0).clamp(0.0, totalSec);
    final ratio = totalSec > 0 ? (currentSec / totalSec).clamp(0.0, 1.0) : 0.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (details) {
                HapticFeedback.selectionClick();
                setState(() => _dragging = true);
                _updateFromDx(details.localPosition.dx, width, totalSec);
              },
              onHorizontalDragUpdate: (details) {
                _updateFromDx(details.localPosition.dx, width, totalSec);
              },
              onHorizontalDragEnd: (_) {
                HapticFeedback.selectionClick();
                final targetSec = _dragSec ?? currentSec;
                ref.read(appStateProvider).seekTo(
                      Duration(milliseconds: (targetSec * 1000).round()),
                    );
                setState(() {
                  _dragging = false;
                  _dragSec = null;
                });
              },
              onTapDown: (details) {
                HapticFeedback.selectionClick();
                final next =
                    ((details.localPosition.dx / width).clamp(0.0, 1.0)) *
                        totalSec;
                ref.read(appStateProvider).seekTo(
                      Duration(milliseconds: (next * 1000).round()),
                    );
              },
              child: SizedBox(
                height: 26,
                child: Center(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOutCubic,
                    height: _dragging ? 7.0 : 3.5,
                    width: width,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: ratio,
                      child: Container(
                        decoration: BoxDecoration(
                          color: _dragging
                              ? Colors.white
                              : Colors.white.withValues(alpha: 0.88),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              formatDurationSeconds(currentSec.round()),
              style: AppleTypography.tabularTime(
                Colors.white.withValues(alpha: 0.6),
              ),
            ),
            Text(
              '-${formatDurationSeconds((totalSec - currentSec).clamp(0, totalSec).round())}',
              style: AppleTypography.tabularTime(
                Colors.white.withValues(alpha: 0.6),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SyncedLyricsView extends ConsumerStatefulWidget {
  const _SyncedLyricsView({super.key});

  @override
  ConsumerState<_SyncedLyricsView> createState() => _SyncedLyricsViewState();
}

class _SyncedLyricsViewState extends ConsumerState<_SyncedLyricsView> {
  final ScrollController _lyricsScroll = ScrollController();
  final Map<int, GlobalKey> _lineKeys = {};
  int _lastActiveIdx = -1;
  int? _pendingSeekIdx;
  Timer? _pendingSeekTimer;

  @override
  void dispose() {
    _pendingSeekTimer?.cancel();
    _lyricsScroll.dispose();
    super.dispose();
  }

  GlobalKey _keyForIndex(int index) {
    return _lineKeys.putIfAbsent(index, () => GlobalKey());
  }

  void _scrollToIndex(int index, {bool force = false}) {
    if (index < 0) return;
    if (!force && index == _lastActiveIdx) return;
    _lastActiveIdx = index;

    final ctx = _lineKeys[index]?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.45,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
      return;
    }

    if (!_lyricsScroll.hasClients) return;
    final target = (index * 58.0)
        .clamp(0.0, _lyricsScroll.position.maxScrollExtent);
    _lyricsScroll.animateTo(
      target,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _onTapLine(int index, LyricLine line) async {
    HapticFeedback.selectionClick();
    _pendingSeekTimer?.cancel();
    setState(() => _pendingSeekIdx = index);
    _scrollToIndex(index, force: true);

    final ctrl = ref.read(appStateProvider);
    await ctrl.seekTo(line.timestamp);
    if (!ctrl.isPlaying) {
      await ctrl.audioHandler.play();
    }

    _pendingSeekTimer = Timer(const Duration(milliseconds: 450), () {
      if (mounted) {
        setState(() => _pendingSeekIdx = null);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final isLoading = ref.watch(
      appStateProvider.select((s) => s.isLoadingLyrics),
    );
    final lyrics = ref.watch(
      appStateProvider.select((s) => s.currentLyrics),
    );
    final pos = ref.watch(positionProvider).valueOrNull ?? Duration.zero;

    if (isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }

    if (lyrics.synced.isNotEmpty) {
      final computedIdx = LyricsService.findActiveLineIndex(lyrics.synced, pos);
      final activeIdx = _pendingSeekIdx ?? computedIdx;

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pendingSeekIdx == null) {
          _scrollToIndex(activeIdx);
        }
      });

      return ListView.builder(
        controller: _lyricsScroll,
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        padding: const EdgeInsets.symmetric(vertical: 120),
        itemCount: lyrics.synced.length,
        itemBuilder: (_, idx) {
          final line = lyrics.synced[idx];
          return RepaintBoundary(
            key: _keyForIndex(idx),
            child: SyncedLyricsActiveLine(
              line: line,
              isActive: idx == activeIdx,
              isPast: idx < activeIdx,
              onTap: () => unawaited(_onTapLine(idx, line)),
            ),
          );
        },
      );
    }

    if (lyrics.plain != null) {
      return SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(
          lyrics.plain!,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            height: 1.65,
            color: Colors.white.withValues(alpha: 0.9),
          ),
        ),
      );
    }

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            CupertinoIcons.music_note,
            size: 38,
            color: Colors.white.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 10),
          Text(
            'Chưa có lời bài hát trên lrclib.net',
            style: TextStyle(
              fontSize: 14,
              color: Colors.white.withValues(alpha: 0.65),
            ),
          ),
        ],
      ),
    );
  }
}

class SyncedLyricsActiveLine extends StatelessWidget {
  final LyricLine line;
  final bool isActive;
  final bool isPast;
  final VoidCallback onTap;

  const SyncedLyricsActiveLine({
    super.key,
    required this.line,
    required this.isActive,
    required this.isPast,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: AnimatedDefaultTextStyle(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          style: TextStyle(
            fontFamily: AppleTypography.displayFont,
            fontSize: isActive ? 25 : 20,
            fontWeight: FontWeight.w700,
            height: 1.32,
            letterSpacing: -0.4,
            color: isActive
                ? Colors.white
                : Colors.white.withValues(alpha: isPast ? 0.30 : 0.45),
          ),
          child: Text(line.text),
        ),
      ),
    );
  }
}

class _PressScaleIconButton extends StatefulWidget {
  final IconData icon;
  final double size;
  final double? buttonExtent;
  final Color color;
  final VoidCallback onTap;

  const _PressScaleIconButton({
    required this.icon,
    required this.size,
    required this.color,
    required this.onTap,
    this.buttonExtent,
  });

  @override
  State<_PressScaleIconButton> createState() => _PressScaleIconButtonState();
}

class _PressScaleIconButtonState extends State<_PressScaleIconButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final extent = widget.buttonExtent ?? (widget.size + 16);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        child: AnimatedScale(
          scale: _pressed ? 0.90 : 1.0,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          child: SizedBox(
            width: extent,
            height: extent,
            child: Center(
              child: Icon(
                widget.icon,
                size: widget.size,
                color: widget.color,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NowPlayingMarquee extends StatefulWidget {
  final String text;
  final bool active;
  final TextStyle style;

  const _NowPlayingMarquee({
    required this.text,
    required this.active,
    required this.style,
  });

  @override
  State<_NowPlayingMarquee> createState() => _NowPlayingMarqueeState();
}

class _NowPlayingMarqueeState extends State<_NowPlayingMarquee> {
  final ScrollController _controller = ScrollController();
  Timer? _timer;
  bool _forward = true;

  @override
  void initState() {
    super.initState();
    if (widget.active) _startLoop();
  }

  @override
  void didUpdateWidget(covariant _NowPlayingMarquee oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      if (_controller.hasClients) _controller.jumpTo(0);
      _forward = true;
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
      if (!mounted || !widget.active || !_controller.hasClients) return;
      final maxExtent = _controller.position.maxScrollExtent;
      if (maxExtent <= 4) return;
      final target = _forward ? maxExtent : 0.0;
      _forward = !_forward;
      _controller.animateTo(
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
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      controller: _controller,
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      child: Text(widget.text, maxLines: 1, style: widget.style),
    );
  }
}
