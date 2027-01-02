import 'dart:async';
import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/app_state.dart';
import '../screens/now_playing_screen.dart';
import '../services/khang_jam_service.dart';
import '../theme/app_theme.dart';
import '../utils/high_res_artwork.dart';
import 'glass_components.dart';
import 'track_widgets.dart';

class MiniPlayer extends ConsumerStatefulWidget {
  final bool compact;
  final bool embedded;

  const MiniPlayer({
    super.key,
    this.compact = false,
    this.embedded = false,
  });

  @override
  ConsumerState<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends ConsumerState<MiniPlayer>
    with SingleTickerProviderStateMixin {
  bool _pressed = false;
  final ValueNotifier<Offset> _dragOffset =
      ValueNotifier<Offset>(Offset.zero);
  String? _lastPrecachedNextId;
  late final AnimationController _snapCtrl;
  Offset _snapStart = Offset.zero;

  @override
  void initState() {
    super.initState();
    _snapCtrl = AnimationController.unbounded(vsync: this)
      ..addListener(() {
        if (!mounted) return;
        final t = _snapCtrl.value.clamp(0.0, 1.0);
        _dragOffset.value = Offset.lerp(_snapStart, Offset.zero, t)!;
      });
  }

  @override
  void dispose() {
    _snapCtrl.dispose();
    _dragOffset.dispose();
    super.dispose();
  }

  void _animateSnapBack() {
    _snapStart = _dragOffset.value;
    if (_snapStart.distance < 0.5) {
      _dragOffset.value = Offset.zero;
      return;
    }
    _snapCtrl.value = 0.0;
    const spring = SpringDescription(mass: 1, stiffness: 380, damping: 28);
    _snapCtrl.animateWith(SpringSimulation(spring, 0.0, 1.0, 0.0));
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details) {
    if (KhangJamService.instance.isGuest) return;
    if (_snapCtrl.isAnimating) _snapCtrl.stop();
    final cur = _dragOffset.value;
    _dragOffset.value = Offset(
      (cur.dx + (details.primaryDelta ?? 0)).clamp(-64.0, 64.0),
      cur.dy,
    );
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    if (KhangJamService.instance.isGuest) {
      ref.read(appStateProvider).showNotice(
            'Chỉ Host mới có quyền phát nhạc & tua trong Phòng Jam',
          );
      _animateSnapBack();
      return;
    }
    final velocity = details.primaryVelocity ?? 0;
    final dx = _dragOffset.value.dx;
    if (velocity < -260 || dx < -36) {
      HapticFeedback.lightImpact();
      ref.read(appStateProvider).skipNext();
    } else if (velocity > 260 || dx > 36) {
      HapticFeedback.lightImpact();
      ref.read(appStateProvider).skipPrevious();
    }
    _animateSnapBack();
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    if (_snapCtrl.isAnimating) _snapCtrl.stop();
    final delta = details.primaryDelta ?? 0;
    final cur = _dragOffset.value;
    if (delta < 0 || cur.dy < 0) {
      _dragOffset.value = Offset(cur.dx, (cur.dy + delta).clamp(-48.0, 0.0));
    }
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final dy = _dragOffset.value.dy;
    if (velocity < -260 || dy < -24) {
      HapticFeedback.lightImpact();
      openNowPlayingSheet(context);
    }
    _animateSnapBack();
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
    final isJamGuest = ref.watch(jamProvider.select((j) => j.isGuest));
    final showSpinner = isLoading || (isBuffering && !isPlaying);
    final upcoming = ref.watch(
      appStateProvider.select((s) => s.nextTrack),
    );
    final lowEndMode = ref.watch(
      appStateProvider.select((s) => s.lowEndMode),
    );
    final transitionDir = ref.watch(
      appStateProvider.select((s) => s.trackTransitionDirection),
    );

    if (!lowEndMode &&
        upcoming != null &&
        upcoming.id != _lastPrecachedNextId) {
      _lastPrecachedNextId = upcoming.id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final upgraded = HighResArtworkHelper.upgrade(
          upcoming.artworkUrl,
          size: 1000,
        );
        unawaited(
          precacheImage(
            CachedNetworkImageProvider(
              upgraded,
              maxWidth: 720,
              maxHeight: 720,
            ),
            context,
          ).catchError((_) {}),
        );
      });
    }

    const radius = BorderRadius.all(Radius.circular(14));
    final content = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.lightImpact();
        openNowPlayingSheet(context);
      },
      onHorizontalDragUpdate: _onHorizontalDragUpdate,
      onHorizontalDragEnd: _onHorizontalDragEnd,
      onHorizontalDragCancel: _animateSnapBack,
      onVerticalDragUpdate: _onVerticalDragUpdate,
      onVerticalDragEnd: _onVerticalDragEnd,
      onVerticalDragCancel: _animateSnapBack,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: _pressed ? 0.98 : 1.0,
        duration: kMicroDuration,
        curve: kMicroCurve,
        child: ValueListenableBuilder<Offset>(
          valueListenable: _dragOffset,
          builder: (_, off, child) => Transform.translate(
            offset: Offset(off.dx * 0.42, off.dy * 0.35),
            child: child,
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: _MiniGlassWrapper(
              blur: !lowEndMode,
              color: p.isLight
                  ? const Color(0xECF9F9FB)
                  : const Color(0xE81C1C1E),
              child: Container(
                height: 58,
                decoration: BoxDecoration(
                  borderRadius: radius,
                  border: Border.all(
                    color: p.border,
                    width: 0.5,
                  ),
                ),
                child: Column(
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Row(
                          children: [
                            ArtworkImage(
                              url: track.artworkUrl,
                              size: 42,
                              borderRadius: 8,
                              memCacheSize: 128,
                            ),
                            const SizedBox(width: 11),
                            Expanded(
                              child: AnimatedSwitcher(
                                duration: Duration(
                                  milliseconds: lowEndMode ? 100 : 220,
                                ),
                                layoutBuilder: (currentChild, previousChildren) =>
                                    Stack(
                                  alignment: Alignment.centerLeft,
                                  children: [
                                    ...previousChildren,
                                    if (currentChild != null) currentChild,
                                  ],
                                ),
                                transitionBuilder: (child, anim) {
                                  final slide = Tween<Offset>(
                                    begin: Offset(transitionDir * 0.14, 0),
                                    end: Offset.zero,
                                  ).animate(
                                    CurvedAnimation(
                                      parent: anim,
                                      curve: Curves.easeOutCubic,
                                    ),
                                  );
                                  return FadeTransition(
                                    opacity: anim,
                                    child: SlideTransition(
                                      position: slide,
                                      child: child,
                                    ),
                                  );
                                },
                                child: Column(
                                  key: ValueKey<String>(track.id),
                                  mainAxisAlignment: MainAxisAlignment.center,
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
                                          child: Text(
                                            track.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 14,
                                              letterSpacing: -0.2,
                                              fontWeight: FontWeight.w600,
                                              color: p.textPrimary,
                                            ),
                                          ),
                                        ),
                                        if (track.source == 'soundcloud' ||
                                            track.id.startsWith('sc-')) ...[
                                          const SizedBox(width: 6),
                                          const SoundCloudBadge(
                                            showLabel: false,
                                            iconSize: 12,
                                          ),
                                        ],
                                      ],
                                    ),
                                    const SizedBox(height: 1),
                                    Text(
                                      track.artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: p.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            if (showSpinner)
                              SizedBox(
                                width: 38,
                                height: 38,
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
                            else
                              Opacity(
                                opacity: isJamGuest ? 0.42 : 1.0,
                                child: IconButton(
                                  onPressed: () {
                                    HapticFeedback.lightImpact();
                                    ref.read(appStateProvider).togglePlayPause();
                                  },
                                  iconSize: 25,
                                  visualDensity: VisualDensity.compact,
                                  icon: Icon(
                                    isPlaying
                                        ? CupertinoIcons.pause_fill
                                        : CupertinoIcons.play_fill,
                                    color: p.textPrimary,
                                  ),
                                ),
                              ),
                            Opacity(
                              opacity: isJamGuest ? 0.42 : 1.0,
                              child: IconButton(
                                onPressed: () {
                                  HapticFeedback.lightImpact();
                                  ref.read(appStateProvider).skipNext();
                                },
                                iconSize: 22,
                                visualDensity: VisualDensity.compact,
                                icon: Icon(
                                  CupertinoIcons.forward_fill,
                                  color: p.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const _MiniPlayerProgressBar(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (widget.embedded) return content;

    return ResponsiveCenter(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: content,
      ),
    );
  }
}

class _MiniGlassWrapper extends StatelessWidget {
  final bool blur;
  final Color color;
  final Widget child;

  const _MiniGlassWrapper({
    required this.blur,
    required this.color,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (!blur) {
      return ColoredBox(color: color, child: child);
    }
    return BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
      child: ColoredBox(color: color, child: child),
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
      backgroundColor: p.isLight
          ? Colors.black.withValues(alpha: 0.06)
          : Colors.white.withValues(alpha: 0.08),
      valueColor: AlwaysStoppedAnimation<Color>(p.accent),
    );
  }
}
