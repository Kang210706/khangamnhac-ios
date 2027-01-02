import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:flutter/cupertino.dart' hide RepeatMode;
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../services/artist_info_service.dart';
import '../services/hive_cache_service.dart';
import '../services/khang_jam_service.dart';
import '../services/lyrics_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../widgets/glass_components.dart';
import '../widgets/lyrics_card_sheet.dart';
import '../widgets/scifi_cover_transition.dart';
import '../widgets/sleep_timer_sheet.dart';
import '../widgets/track_widgets.dart';
import 'artist_profile_screen.dart';
import 'jam_room_screen.dart';
import 'now_playing/now_playing_lyrics_view.dart';
import 'now_playing/now_playing_queue_sheet.dart';

export 'now_playing/now_playing_lyrics_view.dart' show InlineLyricsCardHeader;

Future<void> openNowPlayingSheet(BuildContext context) {
  return Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.transparent,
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
  final ValueNotifier<double> _dragOffsetNotifier = ValueNotifier<double>(1.0);
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController.unbounded(vsync: this, value: 1.0)
      ..addListener(() {
        _dragOffsetNotifier.value = _controller.value.clamp(0.0, 1.0);
      });
    _controller.animateTo(
      0.0,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutQuart,
    );
  }

  Future<void> _dismiss() async {
    if (_closing) return;
    _closing = true;
    _controller.value = _dragOffsetNotifier.value;
    await _controller.animateTo(
      1.0,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  void _onDragUpdate(DragUpdateDetails details, double screenHeight) {
    if (_closing || screenHeight <= 0) return;
    if (_controller.isAnimating) _controller.stop();
    final delta = (details.primaryDelta ?? 0) / screenHeight;
    _dragOffsetNotifier.value =
        (_dragOffsetNotifier.value + delta).clamp(0.0, 1.0);
  }

  void _onDragEnd(DragEndDetails details, double screenHeight) {
    if (_closing) return;
    final velocity = details.primaryVelocity ?? 0;
    final draggedPixels = _dragOffsetNotifier.value * screenHeight;
    if (velocity > 500 || draggedPixels > 120.0) {
      _dismiss();
    } else {
      final start = _dragOffsetNotifier.value;
      final normVel =
          screenHeight > 0 ? (velocity / screenHeight).clamp(-4.0, 4.0) : 0.0;
      const spring = SpringDescription(mass: 1, stiffness: 340, damping: 28);
      _controller.animateWith(
        SpringSimulation(spring, start, 0.0, normVel),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _dragOffsetNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.sizeOf(context).height;
    final sheetChild = RepaintBoundary(
      child: NowPlayingScreen(
        onDismiss: _dismiss,
        onHeaderDragUpdate: (d) => _onDragUpdate(d, screenHeight),
        onHeaderDragEnd: (d) => _onDragEnd(d, screenHeight),
      ),
    );
    return AnimatedBuilder(
      animation: _dragOffsetNotifier,
      child: sheetChild,
      builder: (context, child) {
        final dragProgress = _dragOffsetNotifier.value.clamp(0.0, 1.0);
        final offsetY = dragProgress * screenHeight;
        final radius = 24.0 + dragProgress * 12.0;
        return Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: Colors.black.withValues(
                    alpha: (0.60 * (1.0 - dragProgress)).clamp(0.0, 0.60),
                  ),
                ),
              ),
            ),
            Transform.translate(
              offset: Offset(0, offsetY),
              child: Transform.scale(
                scale: 1.0 - dragProgress * 0.045,
                alignment: Alignment.topCenter,
                child: ClipRRect(
                  borderRadius:
                      BorderRadius.vertical(top: Radius.circular(radius)),
                  child: child,
                ),
              ),
            ),
          ],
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

class _NowPlayingScreenState extends ConsumerState<NowPlayingScreen>
    with TickerProviderStateMixin {
  final ValueNotifier<double> _artSwipeDx = ValueNotifier<double>(0.0);
  final ScrollController _sheetScrollCtrl = ScrollController();
  late final AnimationController _heartCtrl;
  late final AnimationController _artSnapCtrl;
  double _artSnapStartDx = 0.0;
  bool _artCrossedThreshold = false;
  bool _heartLikedState = true;
  bool _showHeartOverlay = false;
  bool _draggingDismiss = false;

  @override
  void initState() {
    super.initState();
    _heartCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() => _showHeartOverlay = false);
        }
      });
    _artSnapCtrl = AnimationController.unbounded(vsync: this)
      ..addListener(() {
        if (!mounted) return;
        final t = _artSnapCtrl.value.clamp(0.0, 1.0);
        _artSwipeDx.value = _artSnapStartDx * (1.0 - t);
      });
  }

  @override
  void dispose() {
    _heartCtrl.dispose();
    _artSnapCtrl.dispose();
    _artSwipeDx.dispose();
    _sheetScrollCtrl.dispose();
    super.dispose();
  }

  void _animateArtSnapBack() {
    _artSnapStartDx = _artSwipeDx.value;
    _artCrossedThreshold = false;
    if (_artSnapStartDx.abs() < 0.5) {
      _artSwipeDx.value = 0.0;
      return;
    }
    _artSnapCtrl.value = 0.0;
    const spring = SpringDescription(mass: 1, stiffness: 360, damping: 26);
    _artSnapCtrl.animateWith(SpringSimulation(spring, 0.0, 1.0, 0.0));
  }

  void _triggerDoubleTapLike(Track track) {
    final state = ref.read(appStateProvider);
    final willLike = !state.likedTrackIds.contains(track.id);
    HapticFeedback.mediumImpact();
    state.toggleLike(track);
    setState(() {
      _heartLikedState = willLike;
      _showHeartOverlay = true;
    });
    _heartCtrl.forward(from: 0.0);
  }

  void _onArtHorizontalDragUpdate(DragUpdateDetails details) {
    if (KhangJamService.instance.isGuest) return;
    if (_artSnapCtrl.isAnimating) _artSnapCtrl.stop();
    final next = (_artSwipeDx.value + (details.primaryDelta ?? 0))
        .clamp(-72.0, 72.0);
    _artSwipeDx.value = next;
    final crossed = next.abs() >= 48.0;
    if (crossed && !_artCrossedThreshold) {
      _artCrossedThreshold = true;
      HapticFeedback.selectionClick();
    } else if (!crossed) {
      _artCrossedThreshold = false;
    }
  }

  void _onArtHorizontalDragEnd(DragEndDetails details) {
    if (KhangJamService.instance.isGuest) {
      ref.read(appStateProvider).showNotice(
            'Chỉ Host mới có quyền phát nhạc & tua trong Phòng Jam',
          );
      _animateArtSnapBack();
      return;
    }
    final v = details.primaryVelocity ?? 0;
    if (v < -300 || _artSwipeDx.value <= -48) {
      HapticFeedback.lightImpact();
      ref.read(appStateProvider).skipNext();
    } else if (v > 300 || _artSwipeDx.value >= 48) {
      HapticFeedback.lightImpact();
      ref.read(appStateProvider).skipPrevious();
    }
    _animateArtSnapBack();
  }

  void _onControlsVerticalDragUpdate(DragUpdateDetails details) {
    final atTop =
        !_sheetScrollCtrl.hasClients || _sheetScrollCtrl.offset <= 1.0;
    final delta = details.primaryDelta ?? 0;
    if (_draggingDismiss || (atTop && delta > 0)) {
      _draggingDismiss = true;
      widget.onHeaderDragUpdate(details);
    }
  }

  void _onControlsVerticalDragEnd(DragEndDetails details) {
    if (_draggingDismiss) {
      _draggingDismiss = false;
      widget.onHeaderDragEnd(details);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final track = ref.watch(currentTrackProvider);
    if (track == null) return const SizedBox.shrink();

    final lowEndMode = ref.watch(
      appStateProvider.select((s) => s.lowEndMode),
    );
    final transitionDir = ref.watch(
      appStateProvider.select((s) => s.trackTransitionDirection),
    );
    final bannerTrack = ref.watch(
          appStateProvider.select((s) => s.bannerTrack ?? s.currentTrack),
        ) ??
        track;
    final bannerDurationMs = ref.watch(
      appStateProvider.select((s) => s.bannerTransitionDurationMs),
    );
    final isCrossfadeSynced = ref.watch(
      appStateProvider.select((s) => s.isBannerCrossfadeSynced),
    );
    final isPlaying = ref.watch(isPlayingProvider);
    final isBuffering = ref.watch(isBufferingProvider);
    final isLoadingStream = ref.watch(
      appStateProvider.select((s) => s.isLoadingStream),
    );
    final isJamGuest = ref.watch(jamProvider.select((j) => j.isGuest));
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
    final sleepTimer = ref.watch(sleepTimerProvider);
    final playbackSpeed = ref.watch(
      appStateProvider.select((s) => s.playbackSpeed),
    );
    final speedLabel = playbackSpeed == playbackSpeed.roundToDouble()
        ? '${playbackSpeed.round()}x'
        : '${playbackSpeed}x';
    final dynamicBg = ref.watch(
      appStateProvider.select((s) => s.dynamicPlayerBgEnabled),
    );
    final mesh = ref.watch(
      appStateProvider.select((s) => s.meshColors),
    );

    final dominant = mesh[0];
    final vibrant = mesh[1];
    final darkMuted = mesh[2];

    final mediaQuery = MediaQuery.of(context);
    final disableAnimations =
        lowEndMode || (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    final maxArtSize =
        min(mediaQuery.size.width - 64, 344.0).clamp(190.0, 344.0);
    final modalTopCompensation = mediaQuery.padding.top == 0
        ? mediaQuery.viewPadding.top
        : 0.0;

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: Stack(
        children: [
          Positioned.fill(
            child: dynamicBg && !lowEndMode
                ? AnimatedArtworkMeshBackground(
                    dominant: dominant,
                    vibrant: vibrant,
                    darkMuted: darkMuted,
                  )
                : AnimatedContainer(
                    duration: Duration(milliseconds: lowEndMode ? 240 : 520),
                    curve: Curves.easeOutCubic,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        stops: const [0.0, 0.55, 1.0],
                        colors: [
                          Color.lerp(const Color(0xFF07080C), dominant, 0.48)!,
                          Color.lerp(const Color(0xFF07080C), darkMuted, 0.30)!,
                          const Color(0xFF07080C),
                        ],
                      ),
                    ),
                  ),
          ),
          const Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x590A0A0D),
                      Color(0x8C0A0A0D),
                      Color(0xC70A0A0D),
                    ],
                    stops: [0.0, 0.55, 1.0],
                  ),
                ),
              ),
            ),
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
                                        Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (track.source == 'soundcloud' ||
                                                track.id.startsWith('sc-')) ...[
                                              const SoundCloudBadge(
                                                showLabel: false,
                                                iconSize: 12,
                                              ),
                                              const SizedBox(width: 6),
                                            ],
                                            Flexible(
                                              child: Text(
                                                track.album,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w600,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ),
                                          ],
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
                        const SizedBox(height: 10),
                        Expanded(
                          child: SingleChildScrollView(
                            controller: _sheetScrollCtrl,
                            physics: const BouncingScrollPhysics(),
                            padding: const EdgeInsets.only(bottom: 36),
                            child: Column(
                              children: [
                                GestureDetector(
                                  key: const ValueKey('artwork'),
                                  onDoubleTap: () =>
                                      _triggerDoubleTapLike(track),
                                  onHorizontalDragUpdate:
                                      _onArtHorizontalDragUpdate,
                                  onHorizontalDragEnd:
                                      _onArtHorizontalDragEnd,
                                  onHorizontalDragCancel: _animateArtSnapBack,
                                  onVerticalDragUpdate:
                                      _onControlsVerticalDragUpdate,
                                  onVerticalDragEnd: _onControlsVerticalDragEnd,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 8),
                                    child: Center(
                                      child: ValueListenableBuilder<double>(
                                        valueListenable: _artSwipeDx,
                                        builder: (_, dx, child) {
                                          final hintAlpha = dx.abs() > 14
                                              ? ((dx.abs() - 14) / 34.0)
                                                  .clamp(0.0, 0.92)
                                              : 0.0;
                                          final isNextHint = dx < 0;
                                          return Stack(
                                            alignment: Alignment.center,
                                            clipBehavior: Clip.none,
                                            children: [
                                              if (hintAlpha > 0.02)
                                                Positioned(
                                                  left: isNextHint ? null : 6,
                                                  right: isNextHint ? 6 : null,
                                                  child: IgnorePointer(
                                                    child: Opacity(
                                                      opacity: hintAlpha,
                                                      child: Container(
                                                        padding:
                                                            const EdgeInsets
                                                                .all(10),
                                                        decoration:
                                                            BoxDecoration(
                                                          shape:
                                                              BoxShape.circle,
                                                          color: Colors.black
                                                              .withValues(
                                                            alpha: 0.45,
                                                          ),
                                                        ),
                                                        child: Icon(
                                                          isNextHint
                                                              ? CupertinoIcons
                                                                  .forward_fill
                                                              : CupertinoIcons
                                                                  .backward_fill,
                                                          size: 20,
                                                          color: Colors.white,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              Transform.translate(
                                                offset: Offset(dx * 0.58, 0),
                                                child: Transform.rotate(
                                                  angle: dx * 0.00085,
                                                  child: child,
                                                ),
                                              ),
                                            ],
                                          );
                                        },
                                        child: RepaintBoundary(
                                          child: AnimatedScale(
                                            scale: isPlaying ? 1.0 : 0.89,
                                            duration: disableAnimations
                                                ? Duration.zero
                                                : Duration(
                                                    milliseconds:
                                                        lowEndMode ? 140 : 300,
                                                  ),
                                            curve: Curves.easeOutCubic,
                                            child: Stack(
                                              clipBehavior: Clip.none,
                                              alignment: Alignment.center,
                                              children: [
                                                DecoratedBox(
                                                  decoration: BoxDecoration(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            16.0),
                                                    boxShadow: lowEndMode
                                                        ? null
                                                        : [
                                                            BoxShadow(
                                                              color: Colors
                                                                  .black
                                                                  .withValues(
                                                                      alpha: isPlaying
                                                                          ? 0.48
                                                                          : 0.28),
                                                              blurRadius:
                                                                  isPlaying
                                                                      ? 28
                                                                      : 16,
                                                              offset:
                                                                  const Offset(
                                                                      0, 12),
                                                            ),
                                                          ],
                                                  ),
                                                  child: SciFiCoverTransition(
                                                    url: bannerTrack.artworkUrl,
                                                    trackKey: bannerTrack.id,
                                                    size: maxArtSize,
                                                    borderRadius: 16.0,
                                                    highQuality: true,
                                                    lowEndMode: lowEndMode,
                                                    direction: transitionDir,
                                                    accentColor: vibrant,
                                                    honorFullDuration:
                                                        isCrossfadeSynced,
                                                    transitionDuration:
                                                        Duration(
                                                      milliseconds:
                                                          isCrossfadeSynced
                                                              ? bannerDurationMs
                                                              : (lowEndMode
                                                                  ? 550
                                                                  : bannerDurationMs
                                                                      .clamp(
                                                                          1300,
                                                                          1600)),
                                                    ),
                                                  ),
                                                ),
                                                if (_showHeartOverlay)
                                                  IgnorePointer(
                                                    child: AnimatedBuilder(
                                                      animation: _heartCtrl,
                                                      builder: (_, __) {
                                                        final t =
                                                            _heartCtrl.value;
                                                        final scale = t < 0.28
                                                            ? 0.5 +
                                                                (t / 0.28) *
                                                                    0.72
                                                            : (t < 0.5
                                                                ? 1.22 -
                                                                    ((t - 0.28) /
                                                                            0.22) *
                                                                        0.22
                                                                : 1.0 +
                                                                    (t - 0.5) *
                                                                        0.12);
                                                        final opacity = t < 0.65
                                                            ? 1.0
                                                            : (1.0 -
                                                                    (t - 0.65) /
                                                                        0.35)
                                                                .clamp(
                                                                    0.0, 1.0);
                                                        return Opacity(
                                                          opacity: opacity,
                                                          child: Transform.scale(
                                                            scale: scale,
                                                            child: Icon(
                                                              _heartLikedState
                                                                  ? CupertinoIcons
                                                                      .heart_fill
                                                                  : CupertinoIcons
                                                                      .heart_slash_fill,
                                                              size: 84,
                                                              color: _heartLikedState
                                                                  ? const Color(
                                                                      0xFFFA2D48)
                                                                  : Colors
                                                                      .white70,
                                                              shadows: const [
                                                                Shadow(
                                                                  color: Colors
                                                                      .black45,
                                                                  blurRadius:
                                                                      18,
                                                                ),
                                                              ],
                                                            ),
                                                          ),
                                                        );
                                                      },
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 20),
                                GestureDetector(
                                  behavior: HitTestBehavior.translucent,
                                  onVerticalDragUpdate:
                                      _onControlsVerticalDragUpdate,
                                  onVerticalDragEnd: _onControlsVerticalDragEnd,
                                  onVerticalDragCancel: () =>
                                      _draggingDismiss = false,
                                  child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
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
                                                  style: AppleTypography
                                                      .nowPlayingTitle(
                                                    Colors.white,
                                                  ),
                                                ),
                                              ),
                                              if (track.source == 'soundcloud' ||
                                                  track.id.startsWith('sc-')) ...[
                                                const SizedBox(width: 8),
                                                const SoundCloudBadge(
                                                  showLabel: true,
                                                  iconSize: 13,
                                                ),
                                              ],
                                            ],
                                          ),
                                          const SizedBox(height: 4),
                                          GestureDetector(
                                            behavior: HitTestBehavior.opaque,
                                            onTap: () {
                                              HapticFeedback.selectionClick();
                                              openArtistProfileScreen(
                                                context,
                                                artistName: track.artist,
                                                fallbackTrackTitle: track.title,
                                                initialArtworkUrl:
                                                    track.artworkUrl,
                                              );
                                            },
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Flexible(
                                                  child: Text(
                                                    track.artist,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: AppleTypography
                                                        .nowPlayingArtist()
                                                        .copyWith(
                                                      color: Colors.white
                                                          .withValues(
                                                              alpha: 0.80),
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 3),
                                                Icon(
                                                  CupertinoIcons
                                                      .chevron_forward,
                                                  size: 13,
                                                  color: Colors.white
                                                      .withValues(alpha: 0.62),
                                                ),
                                              ],
                                            ),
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
                                          : Colors.white
                                              .withValues(alpha: 0.65),
                                      animateIconChange: true,
                                      onTap: () {
                                        HapticFeedback.mediumImpact();
                                        ref
                                            .read(appStateProvider)
                                            .toggleLike(track);
                                      },
                                    ),
                                  ],
                                ),
                                ),
                                const SizedBox(height: 18),
                                RepaintBoundary(
                                  child: TrackScrubberWidget(
                                    readOnly: isJamGuest,
                                  ),
                                ),
                                if (isJamGuest) ...[
                                  const SizedBox(height: 10),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF34C759)
                                          .withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: const Color(0xFF34C759)
                                            .withValues(alpha: 0.42),
                                        width: 0.6,
                                      ),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          CupertinoIcons.lock_fill,
                                          size: 11.5,
                                          color: Color(0xFF34C759),
                                        ),
                                        SizedBox(width: 5),
                                        Text(
                                          'Đang đồng bộ theo Host · Chỉ Host điều khiển',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF34C759),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 16),
                                Opacity(
                                  opacity: isJamGuest ? 0.50 : 1.0,
                                  child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    _PressScaleIconButton(
                                      icon: CupertinoIcons.shuffle,
                                      size: 20,
                                      color: isShuffle
                                          ? p.accent
                                          : Colors.white
                                              .withValues(alpha: 0.58),
                                      onTap: () {
                                        if (isJamGuest) {
                                          ref.read(appStateProvider).showNotice(
                                                'Chỉ Host mới có quyền phát nhạc & tua trong Phòng Jam',
                                              );
                                          return;
                                        }
                                        HapticFeedback.selectionClick();
                                        ref
                                            .read(appStateProvider)
                                            .toggleShuffle();
                                      },
                                    ),
                                    _PressScaleIconButton(
                                      icon: CupertinoIcons.backward_fill,
                                      size: 34,
                                      color: Colors.white,
                                      onTap: () {
                                        HapticFeedback.lightImpact();
                                        ref
                                            .read(appStateProvider)
                                            .skipPrevious();
                                      },
                                    ),
                                    showSpinner
                                        ? Container(
                                            width: 68,
                                            height: 68,
                                            decoration: const BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: Colors.white,
                                            ),
                                            child: const Center(
                                              child: SizedBox(
                                                width: 24,
                                                height: 24,
                                                child:
                                                    CircularProgressIndicator(
                                                  strokeWidth: 2.5,
                                                  color: Color(0xFF07080C),
                                                ),
                                              ),
                                            ),
                                          )
                                        : TactileScaleButton(
                                            pressedScale: 0.92,
                                            onTap: () {
                                              HapticFeedback.lightImpact();
                                              ref
                                                  .read(appStateProvider)
                                                  .togglePlayPause();
                                            },
                                            child: Container(
                                              width: 68,
                                              height: 68,
                                              decoration: BoxDecoration(
                                                shape: BoxShape.circle,
                                                color: Colors.white,
                                                border: Border.all(
                                                  color: Colors.white
                                                      .withValues(alpha: 0.85),
                                                  width: 1.0,
                                                ),
                                                boxShadow: lowEndMode
                                                    ? null
                                                    : [
                                                        BoxShadow(
                                                          color: vibrant
                                                              .withValues(
                                                                  alpha:
                                                                      isPlaying
                                                                          ? 0.28
                                                                          : 0.14),
                                                          blurRadius: 18,
                                                          spreadRadius: 1,
                                                        ),
                                                        BoxShadow(
                                                          color: Colors.black
                                                              .withValues(
                                                                  alpha: 0.28),
                                                          blurRadius: 12,
                                                          offset:
                                                              const Offset(0, 4),
                                                        ),
                                                      ],
                                              ),
                                              child: AnimatedSwitcher(
                                                duration: Duration(
                                                  milliseconds:
                                                      disableAnimations
                                                          ? 0
                                                          : 160,
                                                ),
                                                transitionBuilder:
                                                    (child, anim) =>
                                                        ScaleTransition(
                                                  scale: Tween<double>(
                                                    begin: 0.72,
                                                    end: 1.0,
                                                  ).animate(
                                                    CurvedAnimation(
                                                      parent: anim,
                                                      curve: Curves.easeOutBack,
                                                    ),
                                                  ),
                                                  child: FadeTransition(
                                                    opacity: anim,
                                                    child: child,
                                                  ),
                                                ),
                                                child: Icon(
                                                  isPlaying
                                                      ? CupertinoIcons
                                                          .pause_fill
                                                      : CupertinoIcons
                                                          .play_fill,
                                                  key: ValueKey<bool>(
                                                    isPlaying,
                                                  ),
                                                  size: 31,
                                                  color:
                                                      const Color(0xFF07080C),
                                                ),
                                              ),
                                            ),
                                          ),
                                    _PressScaleIconButton(
                                      icon: CupertinoIcons.forward_fill,
                                      size: 34,
                                      color: Colors.white,
                                      onTap: () {
                                        HapticFeedback.lightImpact();
                                        ref.read(appStateProvider).skipNext();
                                      },
                                    ),
                                    _PressScaleIconButton(
                                      icon: repeatMode == RepeatMode.one
                                          ? CupertinoIcons.repeat_1
                                          : CupertinoIcons.repeat,
                                      size: 20,
                                      color: repeatMode != RepeatMode.off
                                          ? p.accent
                                          : Colors.white
                                              .withValues(alpha: 0.58),
                                      onTap: () {
                                        if (isJamGuest) {
                                          ref.read(appStateProvider).showNotice(
                                                'Chỉ Host mới có quyền phát nhạc & tua trong Phòng Jam',
                                              );
                                          return;
                                        }
                                        HapticFeedback.selectionClick();
                                        ref
                                            .read(appStateProvider)
                                            .cycleRepeatMode();
                                      },
                                    ),
                                  ],
                                ),
                                ),
                                const SizedBox(height: 18),
                                SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.center,
                                    children: [
                                      _AirPlayButtonPill(accentColor: p.accent),
                                      const SizedBox(width: 8),
                                      Consumer(
                                        builder: (_, ref, __) {
                                          final jam = ref.watch(jamProvider);
                                          final connected = jam.isConnected;
                                          return _nowPlayingActionPill(
                                            key: const Key('now_playing_jam_button'),
                                            icon: CupertinoIcons.person_2_fill,
                                            label: connected
                                                ? '${jam.roomCode ?? 'Jam'} · ${jam.memberCount}'
                                                : 'Jam',
                                            active: connected,
                                            accentColor: connected
                                                ? const Color(0xFF34C759)
                                                : p.accent,
                                            onTap: () => openJamRoomScreen(context),
                                          );
                                        },
                                      ),
                                      const SizedBox(width: 8),
                                      _nowPlayingActionPill(
                                        key: const Key('now_playing_speed_button'),
                                        icon: CupertinoIcons.gauge,
                                        label: speedLabel,
                                        active: (playbackSpeed - 1.0).abs() > 0.01,
                                        accentColor: p.accent,
                                        onTap: () {
                                          HapticFeedback.lightImpact();
                                          _showPlaybackSpeedDialog(context);
                                        },
                                      ),
                                      const SizedBox(width: 8),
                                      _nowPlayingActionPill(
                                        icon: sleepTimer.isActive
                                            ? Icons.timer_rounded
                                            : Icons.bedtime_rounded,
                                        label: sleepTimer.isActive
                                            ? sleepTimer.formattedLabel
                                            : 'Hẹn giờ',
                                        active: sleepTimer.isActive,
                                        accentColor: p.accent,
                                        onTap: () {
                                          HapticFeedback.lightImpact();
                                          showSleepTimerSheet(context);
                                        },
                                      ),
                                      const SizedBox(width: 8),
                                      _nowPlayingActionPill(
                                        icon: Icons.queue_music_rounded,
                                        label: 'Chờ ($queueLength)',
                                        active: false,
                                        onTap: () {
                                          HapticFeedback.lightImpact();
                                          showNowPlayingQueueSheet(context);
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 24),
                                RepaintBoundary(
                                  child: InlineSyncedLyricsCard(
                                    accentColor: p.accent,
                                    onExpand: () {
                                      HapticFeedback.lightImpact();
                                      _showLyricsSheet(context);
                                    },
                                  ),
                                ),
                                const SizedBox(height: 16),
                                RepaintBoundary(
                                  child: _ArtistInfoCard(
                                    track: track,
                                    accentColor: p.accent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showLyricsSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (sheetCtx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.86,
          minChildSize: 0.45,
          maxChildSize: 0.94,
          expand: false,
          builder: (_, __) => Container(
            decoration: BoxDecoration(
              color: const Color(0xF5101014),
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(28)),
              border: Border(
                top: BorderSide(
                  color: Colors.white.withValues(alpha: 0.14),
                  width: 0.8,
                ),
              ),
            ),
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 38,
                  height: 4.5,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.28),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 12, 4),
                  child: Row(
                    children: [
                      const Text(
                        'Lời bài hát',
                        style: TextStyle(
                          fontFamily: AppleTypography.displayFont,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                      const Spacer(),
                      Consumer(
                        builder: (ctx, ref, _) {
                          final lyrics = ref.watch(
                            appStateProvider.select((s) => s.currentLyrics),
                          );
                          final track = ref.watch(currentTrackProvider);
                          final lines = extractLyricCardLines(lyrics);
                          if (track == null || lines.isEmpty) {
                            return const SizedBox.shrink();
                          }
                          final pos = ref.watch(positionProvider).valueOrNull ??
                              Duration.zero;
                          final activeIdx = lyrics.synced.isNotEmpty
                              ? LyricsService.findActiveLineIndex(
                                  lyrics.synced,
                                  pos,
                                  offsetMs:
                                      HiveCacheService.getLyricOffsetMs(track.id),
                                )
                              : -1;
                          return Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: GestureDetector(
                              key: const Key('sheet_lyrics_card_button'),
                              onTap: () => showLyricsCardSheet(
                                ctx,
                                lines: lines,
                                initialActiveIndex: activeIdx,
                                title: track.title,
                                artist: track.artist,
                                artworkUrl: track.artworkUrl,
                                accentColor: ctx.palette.accent,
                              ),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 11,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.16),
                                    width: 0.6,
                                  ),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      CupertinoIcons.photo_on_rectangle,
                                      size: 13,
                                      color: Colors.white,
                                    ),
                                    SizedBox(width: 5),
                                    Text(
                                      'Thẻ lyrics',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                      IconButton(
                        icon: Icon(
                          CupertinoIcons.chevron_down,
                          color: Colors.white.withValues(alpha: 0.8),
                          size: 20,
                        ),
                        onPressed: () => Navigator.of(sheetCtx).pop(),
                      ),
                    ],
                  ),
                ),
                const Expanded(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 20),
                    child: _SyncedLyricsView(),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _nowPlayingActionPill({
    Key? key,
    required IconData icon,
    required String label,
    required bool active,
    Color? accentColor,
    required VoidCallback onTap,
  }) {
    final activeBg = accentColor != null
        ? accentColor.withValues(alpha: 0.24)
        : Colors.white.withValues(alpha: 0.22);
    final activeFg = accentColor ?? Colors.white;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        key: key,
        onTap: onTap,
        child: AnimatedContainer(
          duration: kMicroDuration,
          curve: kMicroCurve,
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
          decoration: BoxDecoration(
            color: active ? activeBg : Colors.white.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: active
                  ? activeFg.withValues(alpha: 0.45)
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
                color: active ? activeFg : Colors.white.withValues(alpha: 0.78),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: active ? activeFg : Colors.white.withValues(alpha: 0.85),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showPlaybackSpeedDialog(BuildContext context) {
    showAppleCenterDialog<void>(
      context: context,
      maxWidth: 340,
      builder: (ctx) {
        final p = ctx.palette;
        return Consumer(
          builder: (_, ref, __) {
            final state = ref.watch(appStateProvider);
            final current = state.playbackSpeed;
            final isPodcast = AppState.isPodcastTrack(state.currentTrack);
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    tr('Tốc độ phát', 'Playback Speed'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    isPodcast
                        ? tr(
                            'Podcast tự nhớ tốc độ riêng của bạn.',
                            'Podcasts remember your preferred speed.',
                          )
                        : tr(
                            'Nhạc luôn tự động về 1x khi chuyển bài mới.',
                            'Music resets to 1x on the next track.',
                          ),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: p.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: AppState.playbackSpeedPresets.map((speed) {
                      final active = (current - speed).abs() < 0.01;
                      final label = speed == speed.roundToDouble()
                          ? '${speed.round()}x'
                          : '${speed}x';
                      return SizedBox(
                        width: 88,
                        height: 44,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor:
                                active ? p.accent : p.cardHover,
                            foregroundColor:
                                active ? Colors.white : p.textPrimary,
                            padding: EdgeInsets.zero,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            state.setPlaybackSpeed(speed);
                            Navigator.of(ctx).pop();
                          },
                          child: Text(
                            label,
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class TrackScrubberWidget extends ConsumerStatefulWidget {
  final bool readOnly;

  const TrackScrubberWidget({super.key, this.readOnly = false});

  @override
  ConsumerState<TrackScrubberWidget> createState() =>
      _TrackScrubberWidgetState();
}

class _TrackScrubberWidgetState extends ConsumerState<TrackScrubberWidget> {
  bool _dragging = false;
  double? _dragSec;
  double? _pendingSeekSec;
  Timer? _pendingSeekTimer;
  bool _showRemaining = false;
  bool _hitEdgeHaptic = false;

  @override
  void dispose() {
    _pendingSeekTimer?.cancel();
    super.dispose();
  }

  void _lockPendingSeek(double targetSec) {
    _pendingSeekTimer?.cancel();
    _pendingSeekSec = targetSec;
    _pendingSeekTimer = Timer(const Duration(milliseconds: 450), () {
      if (mounted && _pendingSeekSec != null) {
        setState(() => _pendingSeekSec = null);
      }
    });
  }

  void _updateFromDx(double dx, double width, double maxSec) {
    if (width <= 0) return;
    final ratio = (dx / width).clamp(0.0, 1.0);
    final atEdge = ratio <= 0.0 || ratio >= 1.0;
    if (atEdge && !_hitEdgeHaptic) {
      _hitEdgeHaptic = true;
      HapticFeedback.lightImpact();
    } else if (!atEdge) {
      _hitEdgeHaptic = false;
    }
    setState(() => _dragSec = ratio * maxSec);
  }

  @override
  Widget build(BuildContext context) {
    final pos = ref.watch(positionProvider).valueOrNull ?? Duration.zero;
    final buffered =
        ref.watch(bufferedPositionProvider).valueOrNull ?? Duration.zero;
    final dur = ref.watch(durationProvider).valueOrNull ?? Duration.zero;
    final trackDur = ref.watch(
      currentTrackProvider.select((t) => t?.duration ?? 0),
    );
    final expectedDur = ref.watch(
      appStateProvider.select((s) => s.expectedDurationSeconds),
    );

    final rawTotalSec = dur.inSeconds > 0
        ? dur.inSeconds
        : (expectedDur > 0 ? expectedDur : trackDur);
    final safeTotalSec = (expectedDur >= 30 &&
            rawTotalSec > (expectedDur * 1.35 + 20))
        ? expectedDur
        : rawTotalSec;
    final totalSec = safeTotalSec > 0 ? safeTotalSec.toDouble() : 1.0;
    final livePosSec = pos.inMilliseconds / 1000.0;
    if (_pendingSeekSec != null &&
        (livePosSec - _pendingSeekSec!).abs() <= 1.5) {
      _pendingSeekTimer?.cancel();
      _pendingSeekSec = null;
    }
    final currentSec =
        (_dragSec ?? _pendingSeekSec ?? livePosSec).clamp(0.0, totalSec);
    final ratio = totalSec > 0 ? (currentSec / totalSec).clamp(0.0, 1.0) : 0.0;
    final bufferedRatio = totalSec > 0
        ? (buffered.inMilliseconds / 1000.0 / totalSec).clamp(0.0, 1.0)
        : 0.0;
    final remainingRounded =
        (totalSec - currentSec).round().clamp(0, totalSec.round());

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            return GestureDetector(
              key: const Key('track_scrubber_gesture'),
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (details) {
                if (widget.readOnly) {
                  ref.read(appStateProvider).showNotice(
                        'Chỉ Host mới có quyền phát nhạc & tua trong Phòng Jam',
                      );
                  return;
                }
                HapticFeedback.selectionClick();
                _hitEdgeHaptic = false;
                setState(() => _dragging = true);
                _updateFromDx(details.localPosition.dx, width, totalSec);
              },
              onHorizontalDragUpdate: (details) {
                if (widget.readOnly) return;
                _updateFromDx(details.localPosition.dx, width, totalSec);
              },
              onHorizontalDragEnd: (_) {
                if (widget.readOnly) return;
                HapticFeedback.selectionClick();
                final targetSec = _dragSec ?? currentSec;
                ref.read(appStateProvider).seekTo(
                      Duration(milliseconds: (targetSec * 1000).round()),
                    );
                setState(() {
                  _lockPendingSeek(targetSec);
                  _dragging = false;
                  _dragSec = null;
                  _hitEdgeHaptic = false;
                });
              },
              onHorizontalDragCancel: () {
                if (widget.readOnly) return;
                setState(() {
                  _dragging = false;
                  _dragSec = null;
                  _hitEdgeHaptic = false;
                });
              },
              onTapDown: (details) {
                if (widget.readOnly) {
                  ref.read(appStateProvider).showNotice(
                        'Chỉ Host mới có quyền phát nhạc & tua trong Phòng Jam',
                      );
                  return;
                }
                HapticFeedback.selectionClick();
                final next =
                    ((details.localPosition.dx / width).clamp(0.0, 1.0)) *
                        totalSec;
                setState(() => _lockPendingSeek(next));
                ref.read(appStateProvider).seekTo(
                      Duration(milliseconds: (next * 1000).round()),
                    );
              },
              child: SizedBox(
                height: 44,
                child: Center(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOutCubic,
                    height: _dragging ? 9.5 : 5.0,
                    width: width,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.20),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      alignment: Alignment.centerLeft,
                      children: [
                        if (bufferedRatio > 0.0)
                          FractionallySizedBox(
                            widthFactor: bufferedRatio,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.26),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: const SizedBox.expand(),
                            ),
                          ),
                        FractionallySizedBox(
                          widthFactor: ratio,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(999),
                              boxShadow: _dragging
                                  ? [
                                      BoxShadow(
                                        color: Colors.white
                                            .withValues(alpha: 0.35),
                                        blurRadius: 8,
                                      ),
                                    ]
                                  : null,
                            ),
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            AnimatedScale(
              scale: _dragging ? 1.08 : 1.0,
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOutCubic,
              alignment: Alignment.centerLeft,
              child: Text(
                formatDurationSeconds(currentSec.round()),
                key: const Key('scrubber_elapsed_text'),
                style: AppleTypography.tabularTime(
                  Colors.white.withValues(alpha: _dragging ? 0.96 : 0.82),
                ),
              ),
            ),
            GestureDetector(
              key: const Key('scrubber_duration_toggle'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _showRemaining = !_showRemaining);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
                child: Text(
                  _showRemaining
                      ? '-${formatDurationSeconds(remainingRounded)}'
                      : formatDurationSeconds(totalSec.round()),
                  style: AppleTypography.tabularTime(
                    Colors.white.withValues(alpha: 0.72),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SyncedLyricsView extends ConsumerStatefulWidget {
  const _SyncedLyricsView();

  @override
  ConsumerState<_SyncedLyricsView> createState() => _SyncedLyricsViewState();
}

class _SyncedLyricsViewState extends ConsumerState<_SyncedLyricsView> {
  final ScrollController _lyricsScroll = ScrollController();
  final Map<int, GlobalKey> _lineKeys = {};
  int _lastActiveIdx = -1;
  int? _pendingSeekIdx;
  bool _manualScrollPaused = false;
  Timer? _pendingSeekTimer;
  bool _showTranslation = true;
  bool _showRomanization = false;
  LyricsTranslationBundle? _translationBundle;
  String? _translationKey;

  @override
  void initState() {
    super.initState();
    unawaited(_loadBilingualPrefs());
  }

  Future<void> _loadBilingualPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        _showTranslation = prefs.getBool('khang_lyrics_bilingual_v1') ?? true;
        _showRomanization = prefs.getBool('khang_lyrics_roman_v1') ?? false;
      });
    } catch (_) {}
  }

  Future<void> _toggleTranslation() async {
    HapticFeedback.selectionClick();
    final next = !_showTranslation;
    setState(() => _showTranslation = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('khang_lyrics_bilingual_v1', next);
    } catch (_) {}
  }

  Future<void> _toggleRomanization() async {
    HapticFeedback.selectionClick();
    final next = !_showRomanization;
    setState(() => _showRomanization = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('khang_lyrics_roman_v1', next);
    } catch (_) {}
  }

  void _ensureTranslation(Track? track, List<LyricLine> lines) {
    if (track == null ||
        lines.isEmpty ||
        (!_showTranslation && !_showRomanization)) {
      return;
    }
    final key = '${track.id}::${lines.length}';
    if (_translationKey == key) return;
    _translationKey = key;
    final rawLines = lines.map((l) => l.text).toList();
    unawaited(
      LyricsService.fetchLyricsTranslation(track.id, rawLines).then((bundle) {
        if (mounted && _translationKey == key && bundle != null) {
          setState(() => _translationBundle = bundle);
        }
      }),
    );
  }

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
    if (!force && (_manualScrollPaused || index == _lastActiveIdx)) return;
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
    final track = ref.watch(currentTrackProvider);
    final savedOffsetMs =
        track != null ? HiveCacheService.getLyricOffsetMs(track.id) : 0;
    final pos = ref.watch(positionProvider).valueOrNull ?? Duration.zero;

    if (isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }

    if (lyrics.synced.isNotEmpty) {
      _ensureTranslation(track, lyrics.synced);
      final hasRom = _translationBundle?.hasRomanization ?? false;
      final computedIdx = LyricsService.findActiveLineIndex(
        lyrics.synced,
        pos,
        offsetMs: savedOffsetMs,
      );
      final activeIdx = _pendingSeekIdx ?? computedIdx;

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pendingSeekIdx == null) {
          _scrollToIndex(activeIdx);
        }
      });

      return Stack(
        children: [
          Column(
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    GestureDetector(
                      onTap: _toggleTranslation,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: _showTranslation
                              ? context.palette.accent.withValues(alpha: 0.24)
                              : Colors.white.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'Song ngữ',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: _showTranslation
                                ? context.palette.accent
                                : Colors.white70,
                          ),
                        ),
                      ),
                    ),
                    if (hasRom) ...[
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: _toggleRomanization,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: _showRomanization
                                ? context.palette.accent.withValues(alpha: 0.24)
                                : Colors.white.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            'Rom',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: _showRomanization
                                  ? context.palette.accent
                                  : Colors.white70,
                            ),
                          ),
                        ),
                      ),
                    ],
                    const Spacer(),
                    if (track != null)
                      GestureDetector(
                        onTap: () => showCustomLyricsDialog(
                          context,
                          ref.read(appStateProvider),
                          track,
                        ),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: lyrics.isCustom
                                ? context.palette.accent.withValues(alpha: 0.24)
                                : Colors.white.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            lyrics.isCustom ? 'Sửa lời*' : 'Sửa lời',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: lyrics.isCustom
                                  ? context.palette.accent
                                  : Colors.white70,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: NotificationListener<UserScrollNotification>(
                  onNotification: (n) {
                    if (!_manualScrollPaused) {
                      setState(() => _manualScrollPaused = true);
                    }
                    return false;
                  },
                  child: ListView.builder(
                    controller: _lyricsScroll,
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 110),
                    itemCount: lyrics.synced.length,
                    itemBuilder: (_, idx) {
                      final line = lyrics.synced[idx];
                      final rom = (_showRomanization &&
                              _translationBundle != null &&
                              idx < _translationBundle!.romanizedLines.length)
                          ? _translationBundle!.romanizedLines[idx]
                          : null;
                      final trLine = (_showTranslation &&
                              _translationBundle != null &&
                              idx < _translationBundle!.translatedLines.length)
                          ? _translationBundle!.translatedLines[idx]
                          : null;
                      return RepaintBoundary(
                        key: _keyForIndex(idx),
                        child: SyncedLyricsActiveLine(
                          line: line,
                          romanized: rom,
                          translated: trLine,
                          isActive: idx == activeIdx,
                          isPast: idx < activeIdx,
                          onTap: () {
                            if (_manualScrollPaused) {
                              setState(() => _manualScrollPaused = false);
                            }
                            unawaited(_onTapLine(idx, line));
                          },
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
          if (_manualScrollPaused)
            Positioned(
              bottom: 8,
              left: 0,
              right: 0,
              child: Center(
                child: GestureDetector(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _manualScrollPaused = false);
                    _scrollToIndex(activeIdx, force: true);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.25),
                        width: 0.8,
                      ),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          CupertinoIcons.arrow_down_to_line,
                          size: 13,
                          color: Colors.white,
                        ),
                        SizedBox(width: 6),
                        Text(
                          'Tiếp tục cuộn tự động',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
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

class AnimatedArtworkMeshBackground extends StatefulWidget {
  final Color dominant;
  final Color vibrant;
  final Color darkMuted;

  const AnimatedArtworkMeshBackground({
    super.key,
    required this.dominant,
    required this.vibrant,
    required this.darkMuted,
  });

  @override
  State<AnimatedArtworkMeshBackground> createState() =>
      _AnimatedArtworkMeshBackgroundState();
}

class _AnimatedArtworkMeshBackgroundState
    extends State<AnimatedArtworkMeshBackground>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 12000),
    )..repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.of(context);
    if (!enabled && _controller.isAnimating) {
      _controller.stop();
    } else if (enabled && !_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _controller.stop();
    } else if (state == AppLifecycleState.resumed &&
        TickerMode.of(context) &&
        !_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  static Color _boostColor(Color c, {double satBoost = 0.22, double lightMin = 0.36}) {
    final hsl = HSLColor.fromColor(c);
    return hsl
        .withSaturation((hsl.saturation + satBoost).clamp(0.35, 0.95))
        .withLightness(hsl.lightness.clamp(lightMin, 0.64))
        .toColor();
  }

  @override
  Widget build(BuildContext context) {
    final c1 = _boostColor(widget.dominant, satBoost: 0.24, lightMin: 0.36);
    final c2 = _boostColor(widget.vibrant, satBoost: 0.28, lightMin: 0.42);
    final c3 = _boostColor(widget.darkMuted, satBoost: 0.20, lightMin: 0.28);

    return RepaintBoundary(
      child: CustomPaint(
        painter: _ArtworkMeshPainter(
          animation: _controller,
          c1: c1,
          c2: c2,
          c3: c3,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _ArtworkMeshPainter extends CustomPainter {
  final Animation<double> animation;
  final Color c1;
  final Color c2;
  final Color c3;

  _ArtworkMeshPainter({
    required this.animation,
    required this.c1,
    required this.c2,
    required this.c3,
  }) : super(repaint: animation);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = const Color(0xFF0A0A0D));

    final theta = animation.value * 2 * pi;
    final w = size.width;
    final h = size.height;
    final maxDim = max(w, h);

    final blobs = [
      (
        Offset(w * (0.30 + 0.26 * cos(theta)), h * (0.24 + 0.18 * sin(theta))),
        maxDim * 0.68,
        c1.withValues(alpha: 0.82),
      ),
      (
        Offset(
          w * (0.72 + 0.24 * sin(theta + 1.4)),
          h * (0.50 + 0.22 * cos(theta + 1.4)),
        ),
        maxDim * 0.62,
        c2.withValues(alpha: 0.68),
      ),
      (
        Offset(
          w * (0.42 + 0.26 * cos(theta + 3.1)),
          h * (0.78 + 0.16 * sin(theta + 3.1)),
        ),
        maxDim * 0.66,
        c3.withValues(alpha: 0.72),
      ),
    ];

    for (final (center, radius, color) in blobs) {
      final paint = Paint()
        ..blendMode = BlendMode.plus
        ..shader = RadialGradient(
          colors: [color, color.withValues(alpha: 0.0)],
          stops: const [0.0, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _ArtworkMeshPainter oldDelegate) {
    return oldDelegate.c1 != c1 || oldDelegate.c2 != c2 || oldDelegate.c3 != c3;
  }
}

class _AirPlayButtonPill extends StatefulWidget {
  final Color accentColor;

  const _AirPlayButtonPill({required this.accentColor});

  @override
  State<_AirPlayButtonPill> createState() => _AirPlayButtonPillState();
}

class _AirPlayButtonPillState extends State<_AirPlayButtonPill> {
  static const MethodChannel _routeChannel =
      MethodChannel('khang_music/audio_route');

  bool _isExternal = false;
  String _deviceName = Platform.isAndroid ? 'Loa điện thoại' : 'iPhone';
  String _portType = 'builtInSpeaker';
  List<Map<String, dynamic>> _androidDevices = const [];

  @override
  void initState() {
    super.initState();
    if (Platform.isIOS || Platform.isAndroid) {
      _routeChannel.setMethodCallHandler(_handleNativeRouteCall);
      unawaited(_fetchCurrentRoute());
    }
  }

  @override
  void dispose() {
    if (Platform.isIOS || Platform.isAndroid) {
      _routeChannel.setMethodCallHandler(null);
    }
    super.dispose();
  }

  Future<dynamic> _handleNativeRouteCall(MethodCall call) async {
    if (call.method == 'onRouteChanged' && call.arguments is Map) {
      _applyRouteMap(Map<dynamic, dynamic>.from(call.arguments as Map));
    }
  }

  Future<void> _fetchCurrentRoute() async {
    try {
      final raw = await _routeChannel.invokeMethod<dynamic>('getCurrentRoute');
      if (raw is Map) {
        _applyRouteMap(Map<dynamic, dynamic>.from(raw));
      }
    } catch (_) {}
  }

  void _applyRouteMap(Map<dynamic, dynamic> map) {
    if (!mounted) return;
    final external = map['isExternal'] == true;
    final name = (map['name'] ?? (Platform.isAndroid ? 'Loa điện thoại' : 'iPhone'))
        .toString()
        .trim();
    final port = (map['portType'] ?? 'builtInSpeaker').toString();
    final rawDevices = map['devices'];
    final parsedDevices = rawDevices is List
        ? rawDevices
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : const <Map<String, dynamic>>[];

    setState(() {
      _isExternal = external;
      _deviceName = name.isNotEmpty ? name : 'Thiết bị ngoài';
      _portType = port;
      _androidDevices = parsedDevices;
    });
  }

  bool get _isHeadphonePort {
    final lower = _portType.toLowerCase();
    return lower.contains('bluetooth') ||
        lower.contains('headphone') ||
        lower.contains('headset') ||
        lower.contains('usb');
  }

  IconData _iconForPort(String port) {
    final lower = port.toLowerCase();
    if (lower.contains('bluetooth')) return Icons.bluetooth_audio_rounded;
    if (lower.contains('headphone') || lower.contains('headset')) {
      return CupertinoIcons.headphones;
    }
    if (lower.contains('usb')) return Icons.usb_rounded;
    return Platform.isAndroid ? Icons.speaker_rounded : Icons.airplay_rounded;
  }

  Future<void> _openAudioRoutePicker() async {
    HapticFeedback.lightImpact();
    if (Platform.isIOS) {
      try {
        await _routeChannel.invokeMethod<dynamic>('showRoutePicker');
      } catch (_) {}
      return;
    }
    if (!Platform.isAndroid) return;
    await _fetchCurrentRoute();
    if (!mounted) return;
    final accent = widget.accentColor;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF12141A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Icon(Icons.speaker_group_rounded, color: accent, size: 20),
                  const SizedBox(width: 8),
                  const Text(
                    'Đầu ra âm thanh',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ..._androidDevices.map((dev) {
                final id = (dev['id'] as num?)?.toInt() ?? 0;
                final name = (dev['name'] ?? 'Thiết bị âm thanh').toString();
                final port = (dev['portType'] ?? 'builtInSpeaker').toString();
                final selected = dev['isSelected'] == true ||
                    (dev['isExternal'] == _isExternal &&
                        name == _deviceName);
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                  leading: Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: selected
                          ? accent.withValues(alpha: 0.2)
                          : Colors.white.withValues(alpha: 0.07),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      _iconForPort(port),
                      size: 19,
                      color: selected ? accent : Colors.white70,
                    ),
                  ),
                  title: Text(
                    name,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: Colors.white,
                    ),
                  ),
                  subtitle: Text(
                    port == 'bluetooth'
                        ? 'Bluetooth Audio'
                        : port == 'headphone'
                            ? 'Tai nghe có dây'
                            : port == 'usb'
                                ? 'USB Audio'
                                : 'Loa ngoài mặc định',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Colors.white.withValues(alpha: 0.52),
                    ),
                  ),
                  trailing: selected
                      ? Icon(Icons.check_circle_rounded, color: accent, size: 20)
                      : null,
                  onTap: () async {
                    HapticFeedback.selectionClick();
                    await _routeChannel.invokeMethod<dynamic>(
                      'selectOutputDevice',
                      {'deviceId': id},
                    );
                    await _fetchCurrentRoute();
                    if (ctx.mounted) Navigator.pop(ctx);
                  },
                );
              }),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () async {
                    Navigator.pop(ctx);
                    await _routeChannel.invokeMethod<dynamic>(
                      'openSystemOutputSwitcher',
                    );
                  },
                  icon: const Icon(Icons.tune_rounded, size: 18),
                  label: const Text(
                    'Bảng điều khiển âm thanh Android',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.accentColor;
    final iconData = Platform.isAndroid
        ? _iconForPort(_portType)
        : (_isExternal && _isHeadphonePort
            ? CupertinoIcons.headphones
            : Icons.airplay_rounded);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _openAudioRoutePicker,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            padding: EdgeInsets.symmetric(
              horizontal: _isExternal ? 12 : 11,
              vertical: 8,
            ),
            decoration: BoxDecoration(
              color: _isExternal
                  ? accent.withValues(alpha: 0.22)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: _isExternal
                    ? accent.withValues(alpha: 0.65)
                    : Colors.white.withValues(alpha: 0.14),
                width: _isExternal ? 0.9 : 0.6,
              ),
              boxShadow: (_isExternal && !KhangPerformanceScope.of(context))
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.22),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_isExternal) ...[
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: accent,
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Icon(
                  iconData,
                  size: 16,
                  color: _isExternal ? accent : Colors.white70,
                ),
                if (_isExternal) ...[
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 108),
                    child: Text(
                      _deviceName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class SyncedLyricsActiveLine extends StatelessWidget {
  final LyricLine line;
  final String? romanized;
  final String? translated;
  final bool isActive;
  final bool isPast;
  final VoidCallback onTap;

  const SyncedLyricsActiveLine({
    super.key,
    required this.line,
    this.romanized,
    this.translated,
    required this.isActive,
    required this.isPast,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final showRom = romanized != null && romanized!.trim().isNotEmpty;
    final showTr = translated != null &&
        translated!.trim().isNotEmpty &&
        translated!.trim().toLowerCase() != line.text.trim().toLowerCase();
    return GestureDetector(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AnimatedDefaultTextStyle(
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
            if (showRom)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  romanized!,
                  style: TextStyle(
                    fontSize: isActive ? 13.5 : 12,
                    fontStyle: FontStyle.italic,
                    color: Colors.white.withValues(
                      alpha: isActive ? 0.65 : (isPast ? 0.25 : 0.38),
                    ),
                  ),
                ),
              ),
            if (showTr)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  translated!,
                  style: TextStyle(
                    fontSize: isActive ? 16 : 13.5,
                    fontWeight: FontWeight.w500,
                    color: Colors.white.withValues(
                      alpha: isActive ? 0.80 : (isPast ? 0.28 : 0.42),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PressScaleIconButton extends StatefulWidget {
  final IconData icon;
  final double size;
  final Color color;
  final VoidCallback onTap;
  final bool animateIconChange;

  const _PressScaleIconButton({
    required this.icon,
    required this.size,
    required this.color,
    required this.onTap,
    this.animateIconChange = false,
  });

  @override
  State<_PressScaleIconButton> createState() => _PressScaleIconButtonState();
}

class _PressScaleIconButtonState extends State<_PressScaleIconButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final extent = widget.size + 16;
    final iconWidget = Icon(
      widget.icon,
      key: widget.animateIconChange ? ValueKey<IconData>(widget.icon) : null,
      size: widget.size,
      color: widget.color,
    );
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
              child: widget.animateIconChange
                  ? AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      transitionBuilder: (child, anim) => ScaleTransition(
                        scale: Tween<double>(begin: 0.70, end: 1.0).animate(
                          CurvedAnimation(
                            parent: anim,
                            curve: Curves.easeOutBack,
                          ),
                        ),
                        child: FadeTransition(opacity: anim, child: child),
                      ),
                      child: iconWidget,
                    )
                  : iconWidget,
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

class _ArtistInfoCard extends ConsumerStatefulWidget {
  final Track track;
  final Color accentColor;

  const _ArtistInfoCard({
    required this.track,
    required this.accentColor,
  });

  @override
  ConsumerState<_ArtistInfoCard> createState() => _ArtistInfoCardState();
}

class _ArtistInfoCardState extends ConsumerState<_ArtistInfoCard> {
  TrackArtistDetails? _details;
  bool _loading = true;
  bool _descExpanded = false;
  String? _loadedTrackId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _ArtistInfoCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.track.id != widget.track.id) {
      _descExpanded = false;
      _load();
    }
  }

  Future<void> _load() async {
    final tid = widget.track.id;
    _loadedTrackId = tid;
    setState(() => _loading = true);
    final res = await ArtistInfoService.getTrackDetails(widget.track);
    if (!mounted || _loadedTrackId != tid) return;
    setState(() {
      _details = res;
      _loading = false;
    });
  }

  String _formatViews(int views) {
    if (views >= 1000000) {
      return '${(views / 1000000).toStringAsFixed(1)}M lượt xem';
    }
    if (views >= 1000) {
      return '${(views / 1000).toStringAsFixed(1)}K lượt xem';
    }
    return views > 0 ? '$views lượt xem' : '';
  }

  String _sanitizeDescription(String raw) {
    final lines = raw.split(RegExp(r'\r?\n'));
    final kept = <String>[];
    for (final line in lines) {
      final t = line.trim();
      if (t.isEmpty) continue;
      final lower = t.toLowerCase();
      if (lower.startsWith('provided to youtube by') ||
          lower.startsWith('auto-generated by youtube') ||
          lower.startsWith('released on:') ||
          lower.startsWith('℗ ') ||
          lower.startsWith('© ')) {
        continue;
      }
      kept.add(t);
    }
    return kept.join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final lowEndMode = ref.watch(
      appStateProvider.select((s) => s.lowEndMode),
    );
    final artistName = _details?.artistName ?? widget.track.artist;
    final avatarUrl = (_details?.artistBanner.isNotEmpty == true)
        ? _details!.artistBanner
        : widget.track.artworkUrl;
    final isFollowed = ref.watch(
      appStateProvider.select((s) => s.isArtistFollowed(artistName)),
    );
    final viewsText = _formatViews(_details?.viewCount ?? 0);
    final cleanDesc = _details?.description != null
        ? _sanitizeDescription(_details!.description)
        : '';

    final statChips = <String>[
      if (viewsText.isNotEmpty) viewsText,
      if (_details?.subscriberCount.isNotEmpty == true)
        _details!.subscriberCount,
      if (_details?.publishDate.isNotEmpty == true)
        'Phát hành ${_details!.publishDate}',
    ];

    void openProfile() {
      HapticFeedback.selectionClick();
      openArtistProfileScreen(
        context,
        artistName: artistName,
        fallbackTrackTitle: widget.track.title,
        initialArtworkUrl: avatarUrl,
      );
    }

    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: const Color(0xFF0E1015).withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.14),
              width: 0.8,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: openProfile,
                child: SizedBox(
                  height: 175,
                  width: double.infinity,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ArtworkImage(
                        url: avatarUrl,
                        size: 420,
                        borderRadius: 0,
                        highQuality: !lowEndMode,
                      ),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Color(0x33000000),
                              Color(0x44000000),
                              Color(0xEE0E1015),
                            ],
                            stops: [0.0, 0.45, 1.0],
                          ),
                        ),
                      ),
                      Positioned(
                        top: 12,
                        left: 14,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.55),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.18),
                              width: 0.6,
                            ),
                          ),
                          child: const Text(
                            'VỀ NGHỆ SĨ',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.0,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 16,
                        right: 16,
                        bottom: 12,
                        child: Row(
                          children: [
                            Expanded(
                              child: Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      artistName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: -0.3,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Icon(
                                    Icons.verified_rounded,
                                    size: 18,
                                    color: widget.accentColor,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            GestureDetector(
                              onTap: () {
                                HapticFeedback.lightImpact();
                                ref
                                    .read(appStateProvider)
                                    .toggleFollowArtist(
                                      id:
                                          'artist-${artistName.toLowerCase().hashCode.abs()}',
                                      name: artistName,
                                      avatar: avatarUrl,
                                      subscribers: _details?.subscriberCount,
                                    );
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: isFollowed
                                      ? Colors.white.withValues(alpha: 0.16)
                                      : widget.accentColor,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  isFollowed ? 'Đang theo dõi' : 'Theo dõi',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: isFollowed
                                        ? Colors.white
                                        : Colors.black,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_loading && statChips.isEmpty)
                      Text(
                        'Đang tải thông tin nghệ sĩ...',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.white.withValues(alpha: 0.55),
                        ),
                      )
                    else if (statChips.isNotEmpty)
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: statChips
                            .map(
                              (c) => Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.07),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.08),
                                    width: 0.6,
                                  ),
                                ),
                                child: Text(
                                  c,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white.withValues(alpha: 0.80),
                                  ),
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    if (cleanDesc.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      GestureDetector(
                        onTap: () =>
                            setState(() => _descExpanded = !_descExpanded),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              cleanDesc,
                              maxLines: _descExpanded ? null : 3,
                              overflow: _descExpanded
                                  ? TextOverflow.visible
                                  : TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.48,
                                color: Colors.white.withValues(alpha: 0.74),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _descExpanded ? 'Thu gọn' : 'Xem thêm',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: widget.accentColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    GestureDetector(
                      onTap: openProfile,
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.10),
                            width: 0.6,
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              'Xem hồ sơ nghệ sĩ',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: widget.accentColor,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              CupertinoIcons.chevron_right,
                              size: 13,
                              color: widget.accentColor,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

