import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:flutter/cupertino.dart' hide RepeatMode;
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../services/artist_info_service.dart';
import '../services/lyrics_service.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_components.dart';
import '../widgets/lyrics_card_sheet.dart';
import '../widgets/scifi_cover_transition.dart';
import '../widgets/sleep_timer_sheet.dart';
import '../widgets/track_widgets.dart';
import 'artist_profile_screen.dart';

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
  final ValueNotifier<double> _dragOffsetNotifier = ValueNotifier<double>(1.0);
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      reverseDuration: const Duration(milliseconds: 240),
      value: 1.0,
    )..addListener(() {
        _dragOffsetNotifier.value = _controller.value;
      });
    _controller.animateTo(
      0.0,
      duration: const Duration(milliseconds: 260),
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
      _controller.value = _dragOffsetNotifier.value;
      _controller.animateTo(
        0.0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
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
        return Transform.translate(
          offset: Offset(0, offsetY),
          child: child,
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
  final ValueNotifier<double> _artSwipeDx = ValueNotifier<double>(0.0);

  @override
  void dispose() {
    _artSwipeDx.dispose();
    super.dispose();
  }

  void _onArtHorizontalDragUpdate(DragUpdateDetails details) {
    _artSwipeDx.value =
        (_artSwipeDx.value + (details.primaryDelta ?? 0)).clamp(-60.0, 60.0);
  }

  void _onArtHorizontalDragEnd(DragEndDetails details) {
    final v = details.primaryVelocity ?? 0;
    if (v < -300 || _artSwipeDx.value < -48) {
      HapticFeedback.lightImpact();
      ref.read(appStateProvider).skipNext();
    } else if (v > 300 || _artSwipeDx.value > 48) {
      HapticFeedback.lightImpact();
      ref.read(appStateProvider).skipPrevious();
    }
    _artSwipeDx.value = 0.0;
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
                            physics: const BouncingScrollPhysics(),
                            padding: const EdgeInsets.only(bottom: 36),
                            child: Column(
                              children: [
                                GestureDetector(
                                  key: const ValueKey('artwork'),
                                  onHorizontalDragUpdate:
                                      _onArtHorizontalDragUpdate,
                                  onHorizontalDragEnd:
                                      _onArtHorizontalDragEnd,
                                  onHorizontalDragCancel: () =>
                                      _artSwipeDx.value = 0.0,
                                  onVerticalDragUpdate: widget.onHeaderDragUpdate,
                                  onVerticalDragEnd: widget.onHeaderDragEnd,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 8),
                                    child: Center(
                                      child: ValueListenableBuilder<double>(
                                        valueListenable: _artSwipeDx,
                                        builder: (_, dx, child) =>
                                            Transform.translate(
                                          offset: Offset(dx * 0.55, 0),
                                          child: child,
                                        ),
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
                                                if (!lowEndMode)
                                                  Positioned.fill(
                                                    child: IgnorePointer(
                                                      child: Transform.scale(
                                                        scale: 1.24,
                                                        child: AnimatedOpacity(
                                                          opacity: isPlaying
                                                              ? 1.0
                                                              : 0.52,
                                                          duration:
                                                              disableAnimations
                                                                  ? Duration.zero
                                                                  : const Duration(
                                                                      milliseconds:
                                                                          380),
                                                          curve: Curves
                                                              .easeOutCubic,
                                                          child: DecoratedBox(
                                                            decoration:
                                                                BoxDecoration(
                                                              shape: BoxShape
                                                                  .circle,
                                                              gradient:
                                                                  RadialGradient(
                                                                colors: [
                                                                  vibrant
                                                                      .withValues(
                                                                          alpha:
                                                                              0.30),
                                                                  dominant
                                                                      .withValues(
                                                                          alpha:
                                                                              0.14),
                                                                  Colors
                                                                      .transparent,
                                                                ],
                                                                stops: const [
                                                                  0.0,
                                                                  0.48,
                                                                  1.0,
                                                                ],
                                                              ),
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                if (!lowEndMode)
                                                  Positioned.fill(
                                                    left: -7,
                                                    right: -7,
                                                    top: -7,
                                                    bottom: -7,
                                                    child: IgnorePointer(
                                                      child: AnimatedOpacity(
                                                        opacity: isPlaying
                                                            ? 0.90
                                                            : 0.35,
                                                        duration:
                                                            disableAnimations
                                                                ? Duration.zero
                                                                : const Duration(
                                                                    milliseconds:
                                                                        320),
                                                        curve:
                                                            Curves.easeOutCubic,
                                                        child: DecoratedBox(
                                                          decoration:
                                                              BoxDecoration(
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                                        31),
                                                            border: Border.all(
                                                              color: vibrant
                                                                  .withValues(
                                                                      alpha:
                                                                          0.28),
                                                              width: 1.0,
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                AnimatedContainer(
                                                  duration: disableAnimations
                                                      ? Duration.zero
                                                      : Duration(
                                                          milliseconds:
                                                              lowEndMode
                                                                  ? 140
                                                                  : 320,
                                                        ),
                                                  curve: Curves.easeOutCubic,
                                                  padding:
                                                      const EdgeInsets.all(5.5),
                                                  decoration: BoxDecoration(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            24.5),
                                                    gradient: LinearGradient(
                                                      begin: Alignment.topLeft,
                                                      end:
                                                          Alignment.bottomRight,
                                                      colors: [
                                                        Colors.white.withValues(
                                                          alpha: isPlaying
                                                              ? 0.14
                                                              : 0.07,
                                                        ),
                                                        dominant.withValues(
                                                          alpha: isPlaying
                                                              ? 0.16
                                                              : 0.06,
                                                        ),
                                                      ],
                                                    ),
                                                    border: Border.all(
                                                      color: (isPlaying
                                                              ? Color.lerp(
                                                                  Colors.white,
                                                                  vibrant,
                                                                  0.35)!
                                                              : Colors.white)
                                                          .withValues(
                                                        alpha: isPlaying
                                                            ? 0.24
                                                            : 0.11,
                                                      ),
                                                      width: 1.0,
                                                    ),
                                                  ),
                                                  child: DecoratedBox(
                                                    decoration: BoxDecoration(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              20.0),
                                                      border: Border.all(
                                                        color: Colors.white
                                                            .withValues(
                                                          alpha: isPlaying
                                                              ? 0.22
                                                              : 0.14,
                                                        ),
                                                        width: 0.9,
                                                      ),
                                                      boxShadow: lowEndMode
                                                          ? null
                                                          : [
                                                              BoxShadow(
                                                                color: Colors
                                                                    .black
                                                                    .withValues(
                                                                        alpha:
                                                                            0.42),
                                                                blurRadius: 20,
                                                                offset:
                                                                    const Offset(
                                                                        0, 10),
                                                              ),
                                                            ],
                                                    ),
                                                    child: SciFiCoverTransition(
                                                      url: bannerTrack
                                                          .artworkUrl,
                                                      trackKey: bannerTrack.id,
                                                      size: maxArtSize,
                                                      borderRadius: 19.0,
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
                                Row(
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
                                      onTap: () => ref
                                          .read(appStateProvider)
                                          .toggleLike(track),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 18),
                                const RepaintBoundary(
                                    child: TrackScrubberWidget()),
                                const SizedBox(height: 16),
                                Row(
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
                                      onTap: () => ref
                                          .read(appStateProvider)
                                          .toggleShuffle(),
                                    ),
                                    _PressScaleIconButton(
                                      icon: CupertinoIcons.backward_fill,
                                      size: 34,
                                      color: Colors.white,
                                      onTap: () => ref
                                          .read(appStateProvider)
                                          .skipPrevious(),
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
                                            onTap: () => ref
                                                .read(appStateProvider)
                                                .togglePlayPause(),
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
                                              child: Icon(
                                                isPlaying
                                                    ? CupertinoIcons.pause_fill
                                                    : CupertinoIcons.play_fill,
                                                size: 31,
                                                color: const Color(0xFF07080C),
                                              ),
                                            ),
                                          ),
                                    _PressScaleIconButton(
                                      icon: CupertinoIcons.forward_fill,
                                      size: 34,
                                      color: Colors.white,
                                      onTap: () => ref
                                          .read(appStateProvider)
                                          .skipNext(),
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
                                      onTap: () => ref
                                          .read(appStateProvider)
                                          .cycleRepeatMode(),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 18),
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceEvenly,
                                  children: [
                                    _AirPlayButtonPill(accentColor: p.accent),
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
                                    _nowPlayingActionPill(
                                      icon: Icons.queue_music_rounded,
                                      label: 'Chờ ($queueLength)',
                                      active: false,
                                      onTap: () {
                                        HapticFeedback.lightImpact();
                                        _showQueueSheet(context);
                                      },
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 24),
                                RepaintBoundary(
                                  child: _InlineSyncedLyricsCard(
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

  void _showQueueSheet(BuildContext context) {
    final p = context.palette;
    final topInset = MediaQuery.viewPaddingOf(context).top;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => Consumer(
        builder: (ctx, ref, __) {
          final queue = ref.watch(appStateProvider.select((s) => s.queue));
          final autoplayRadio = ref.watch(
            appStateProvider.select((s) => s.autoplayRadioEnabled),
          );
          final isLoadingRadio = ref.watch(
            appStateProvider.select((s) => s.isLoadingRadioQueue),
          );
          return Padding(
            padding: EdgeInsets.only(top: topInset > 0 ? 16 : 24),
            child: ResponsiveCenter(
              maxWidth: 640,
              child: Container(
                height: MediaQuery.of(context).size.height * 0.72,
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
                  top: true,
                  bottom: true,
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
                        padding: const EdgeInsets.fromLTRB(18, 12, 12, 6),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Danh sách chờ (${queue.length})',
                                style: TextStyle(
                                  fontSize: 16.5,
                                  fontWeight: FontWeight.w800,
                                  color: p.textPrimary,
                                ),
                              ),
                            ),
                            if (queue.length > 1)
                              TextButton(
                                onPressed: () => ref
                                    .read(appStateProvider)
                                    .clearUpcomingQueue(),
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: Text(
                                  'Xóa',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: p.textSecondary,
                                  ),
                                ),
                              ),
                            IconButton(
                              icon: Icon(
                                CupertinoIcons.xmark_circle_fill,
                                size: 22,
                                color: p.textSecondary.withValues(alpha: 0.75),
                              ),
                              onPressed: () => Navigator.of(ctx).pop(),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 0, 14, 10),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Tự động gợi ý vô tận',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: p.textSecondary,
                              ),
                            ),
                            Transform.scale(
                              scale: 0.85,
                              child: CupertinoSwitch(
                                value: autoplayRadio,
                                activeTrackColor: p.accent,
                                onChanged: (v) => ref
                                    .read(appStateProvider)
                                    .setAutoplayRadioEnabled(v),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Divider(color: p.border, height: 0.5),
                      Expanded(
                        child: NotificationListener<ScrollNotification>(
                          onNotification: (n) {
                            if (autoplayRadio &&
                                !isLoadingRadio &&
                                n.metrics.pixels >=
                                    n.metrics.maxScrollExtent - 220) {
                              ref.read(appStateProvider).loadMoreRadioTracks();
                            }
                            return false;
                          },
                          child: ListView.builder(
                            physics: const BouncingScrollPhysics(
                              parent: AlwaysScrollableScrollPhysics(),
                            ),
                            padding: const EdgeInsets.all(10),
                            itemCount: queue.length + 1,
                            itemBuilder: (_, idx) {
                              if (idx == queue.length) {
                                return Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 14,
                                  ),
                                  child: Center(
                                    child: isLoadingRadio
                                        ? SizedBox(
                                            width: 22,
                                            height: 22,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: p.accent,
                                            ),
                                          )
                                        : TextButton.icon(
                                            onPressed: () => ref
                                                .read(appStateProvider)
                                                .loadMoreRadioTracks(),
                                            icon: Icon(
                                              CupertinoIcons.sparkles,
                                              size: 15,
                                              color: p.accent,
                                            ),
                                            label: Text(
                                              'Gợi ý thêm bài tương tự',
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w700,
                                                color: p.accent,
                                              ),
                                            ),
                                          ),
                                  ),
                                );
                              }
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
                      ),
                    ],
                  ),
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
                height: 28,
                child: Stack(
                  alignment: Alignment.centerLeft,
                  clipBehavior: Clip.none,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOutCubic,
                      height: _dragging ? 7.0 : 4.5,
                      width: width,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.28),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: ratio,
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: (width * ratio - (_dragging ? 7.5 : 6.0))
                          .clamp(0.0, (width - 12.0).clamp(0.0, width)),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 140),
                        width: _dragging ? 15.0 : 12.0,
                        height: _dragging ? 15.0 : 12.0,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.35),
                              blurRadius: 6,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              formatDurationSeconds(currentSec.round()),
              style: AppleTypography.tabularTime(
                Colors.white.withValues(alpha: 0.82),
              ),
            ),
            Text(
              formatDurationSeconds(totalSec.round()),
              style: AppleTypography.tabularTime(
                Colors.white.withValues(alpha: 0.72),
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

      return Stack(
        children: [
          NotificationListener<UserScrollNotification>(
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
  final Color color;
  final VoidCallback onTap;

  const _PressScaleIconButton({
    required this.icon,
    required this.size,
    required this.color,
    required this.onTap,
  });

  @override
  State<_PressScaleIconButton> createState() => _PressScaleIconButtonState();
}

class _PressScaleIconButtonState extends State<_PressScaleIconButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final extent = widget.size + 16;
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

class _InlineSyncedLyricsCard extends ConsumerStatefulWidget {
  final Color accentColor;
  final VoidCallback onExpand;

  const _InlineSyncedLyricsCard({
    required this.accentColor,
    required this.onExpand,
  });

  @override
  ConsumerState<_InlineSyncedLyricsCard> createState() =>
      _InlineSyncedLyricsCardState();
}

class _InlineSyncedLyricsCardState
    extends ConsumerState<_InlineSyncedLyricsCard> {
  final ScrollController _scrollController = ScrollController();
  bool _userScrolling = false;
  Timer? _resumeTimer;
  int _lastActiveIdx = -1;
  int _lyricOffsetMs = 0;

  @override
  void dispose() {
    _resumeTimer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToActive(int idx) {
    if (_userScrolling || !_scrollController.hasClients || idx < 0) return;
    final target = (idx * 40.0 - 96.0).clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );
    _scrollController.animateTo(
      target,
      duration: const Duration(milliseconds: 340),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final lowEndMode = ref.watch(
      appStateProvider.select((s) => s.lowEndMode),
    );
    final isLoading = ref.watch(
      appStateProvider.select((s) => s.isLoadingLyrics),
    );
    final lyrics = ref.watch(
      appStateProvider.select((s) => s.currentLyrics),
    );
    final track = ref.watch(currentTrackProvider);
    final cardLines = extractLyricCardLines(lyrics);
    final pos = ref.watch(positionProvider).valueOrNull ?? Duration.zero;
    final activeIdx = lyrics.synced.isNotEmpty
        ? LyricsService.findActiveLineIndex(
            lyrics.synced,
            pos,
            offsetMs: _lyricOffsetMs,
          )
        : -1;

    if (activeIdx != _lastActiveIdx && activeIdx >= 0) {
      _lastActiveIdx = activeIdx;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToActive(activeIdx);
      });
    }

    final tintedBg = Color.lerp(
      const Color(0xFF0E1015),
      widget.accentColor,
      0.16,
    )!;

    Widget buildLyricsList() {
      return SizedBox(
        height: 268,
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n is ScrollStartNotification && n.dragDetails != null) {
              _userScrolling = true;
              _resumeTimer?.cancel();
            } else if (n is ScrollEndNotification && _userScrolling) {
              _resumeTimer?.cancel();
              _resumeTimer = Timer(const Duration(seconds: 3), () {
                _userScrolling = false;
              });
            }
            return false;
          },
          child: ListView.builder(
            controller: _scrollController,
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(vertical: 12),
            itemCount: lyrics.synced.length,
            itemBuilder: (_, idx) {
              final line = lyrics.synced[idx];
              final isCurrent = idx == activeIdx;
              final isPast = idx < activeIdx;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.selectionClick();
                  ref.read(appStateProvider).seekTo(line.timestamp);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      AnimatedContainer(
                        duration: Duration(milliseconds: lowEndMode ? 80 : 200),
                        width: isCurrent ? 3.5 : 0,
                        height: isCurrent ? 20 : 0,
                        margin: EdgeInsets.only(right: isCurrent ? 10 : 0),
                        decoration: BoxDecoration(
                          color: widget.accentColor,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      Expanded(
                        child: AnimatedDefaultTextStyle(
                          duration: Duration(milliseconds: lowEndMode ? 80 : 220),
                          style: TextStyle(
                            fontSize: isCurrent ? 20 : 15,
                            height: 1.38,
                            letterSpacing: isCurrent ? -0.2 : 0.0,
                            fontWeight:
                                isCurrent ? FontWeight.w800 : FontWeight.w600,
                            color: isCurrent
                                ? Colors.white
                                : (isPast
                                    ? Colors.white.withValues(alpha: 0.36)
                                    : Colors.white.withValues(alpha: 0.66)),
                          ),
                          child: Text(line.text),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      );
    }

    return RepaintBoundary(
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              tintedBg.withValues(alpha: 0.94),
              const Color(0xFF0C0E13).withValues(alpha: 0.94),
            ],
          ),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.16),
            width: 0.8,
          ),
          boxShadow: lowEndMode
              ? null
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.26),
                    blurRadius: 14,
                    offset: const Offset(0, 6),
                  ),
                ],
        ),
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InlineLyricsCardHeader(
              accentColor: widget.accentColor,
              isSynced: lyrics.synced.isNotEmpty,
              onOpenLyricsCard: (!isLoading && track != null && cardLines.isNotEmpty)
                  ? () => showLyricsCardSheet(
                        context,
                        lines: cardLines,
                        initialActiveIndex: activeIdx,
                        title: track.title,
                        artist: track.artist,
                        artworkUrl: track.artworkUrl,
                        accentColor: widget.accentColor,
                      )
                  : null,
              onExpand: widget.onExpand,
            ),
            if (lyrics.synced.isNotEmpty) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Text(
                    'Đồng bộ lời:',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Colors.white.withValues(alpha: 0.56),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _LyricOffsetChip(
                    label: '-0.5s',
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _lyricOffsetMs -= 500);
                    },
                  ),
                  const SizedBox(width: 5),
                  _LyricOffsetChip(
                    label: _lyricOffsetMs == 0
                        ? '0.0s'
                        : '${_lyricOffsetMs > 0 ? '+' : ''}${(_lyricOffsetMs / 1000).toStringAsFixed(1)}s',
                    highlighted: _lyricOffsetMs != 0,
                    accent: widget.accentColor,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _lyricOffsetMs = 0);
                    },
                  ),
                  const SizedBox(width: 5),
                  _LyricOffsetChip(
                    label: '+0.5s',
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _lyricOffsetMs += 500);
                    },
                  ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            if (isLoading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white70,
                    ),
                  ),
                ),
              )
            else if (lyrics.synced.isNotEmpty)
              lowEndMode
                  ? buildLyricsList()
                  : ShaderMask(
                      shaderCallback: (bounds) => const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.transparent,
                          Colors.white,
                          Colors.white,
                          Colors.transparent,
                        ],
                        stops: [0.0, 0.08, 0.88, 1.0],
                      ).createShader(bounds),
                      blendMode: BlendMode.dstIn,
                      child: buildLyricsList(),
                    )
            else if (lyrics.plain != null && lyrics.plain!.trim().isNotEmpty)
              SizedBox(
                height: 220,
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  child: Text(
                    lyrics.plain!,
                    style: TextStyle(
                      fontSize: 15.5,
                      height: 1.6,
                      fontWeight: FontWeight.w500,
                      color: Colors.white.withValues(alpha: 0.88),
                    ),
                  ),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: Text(
                  'Chưa có lời bài hát cho ca khúc này.',
                  style: TextStyle(
                    fontSize: 13,
                    color: Colors.white.withValues(alpha: 0.55),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class InlineLyricsCardHeader extends StatelessWidget {
  final Color accentColor;
  final bool isSynced;
  final VoidCallback? onOpenLyricsCard;
  final VoidCallback onExpand;

  const InlineLyricsCardHeader({
    super.key,
    required this.accentColor,
    required this.isSynced,
    this.onOpenLyricsCard,
    required this.onExpand,
  });

  @override
  Widget build(BuildContext context) {
    final leftGroup = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.lyrics_rounded,
          key: const Key('lyrics_section_icon'),
          size: 16,
          color: accentColor,
        ),
        const SizedBox(width: 7),
        const Text(
          'LỜI BÀI HÁT',
          style: TextStyle(
            fontSize: 12.5,
            letterSpacing: 1.0,
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        if (isSynced) ...[
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              'ĐỒNG BỘ',
              style: TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.5,
                color: accentColor,
              ),
            ),
          ),
        ],
      ],
    );

    final expandButton = GestureDetector(
      onTap: onExpand,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.11),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.14),
            width: 0.6,
          ),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              CupertinoIcons.arrow_up_left_arrow_down_right,
              size: 12,
              color: Colors.white,
            ),
            SizedBox(width: 4),
            Text(
              'Mở rộng',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );

    if (onOpenLyricsCard == null) {
      return Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: leftGroup,
              ),
            ),
          ),
          const SizedBox(width: 8),
          expandButton,
        ],
      );
    }

    return Row(
      children: [
        Expanded(
          flex: 46,
          child: Align(
            alignment: Alignment.centerLeft,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: leftGroup,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          flex: 54,
          child: Align(
            alignment: Alignment.centerRight,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GestureDetector(
                    key: const Key('inline_lyrics_card_button'),
                    onTap: onOpenLyricsCard,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.11),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.14),
                          width: 0.6,
                        ),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            CupertinoIcons.photo_on_rectangle,
                            size: 12,
                            color: Colors.white,
                          ),
                          SizedBox(width: 4),
                          Text(
                            'Thẻ lyrics',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 5),
                  expandButton,
                ],
              ),
            ),
          ),
        ),
      ],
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

class _LyricOffsetChip extends StatelessWidget {
  final String label;
  final bool highlighted;
  final Color? accent;
  final VoidCallback onTap;

  const _LyricOffsetChip({
    required this.label,
    this.highlighted = false,
    this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = accent ?? const Color(0xFF38BDF8);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        decoration: BoxDecoration(
          color: highlighted
              ? c.withValues(alpha: 0.22)
              : Colors.white.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: highlighted
                ? c.withValues(alpha: 0.5)
                : Colors.white.withValues(alpha: 0.12),
            width: 0.6,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: highlighted ? c : Colors.white70,
          ),
        ),
      ),
    );
  }
}
