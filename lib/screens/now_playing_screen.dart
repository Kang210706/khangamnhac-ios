import 'dart:math';
import 'dart:ui';
import 'package:flutter/cupertino.dart' hide RepeatMode;
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_components.dart';
import '../widgets/track_widgets.dart';

class NowPlayingDraggableSheet extends StatelessWidget {
  const NowPlayingDraggableSheet({super.key});

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 1.0,
      minChildSize: 0.45,
      maxChildSize: 1.0,
      snap: true,
      snapSizes: const [1.0],
      builder: (ctx, scrollController) =>
          NowPlayingScreen(sheetScrollController: scrollController),
    );
  }
}

class NowPlayingScreen extends ConsumerStatefulWidget {
  final ScrollController? sheetScrollController;

  const NowPlayingScreen({super.key, this.sheetScrollController});

  @override
  ConsumerState<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends ConsumerState<NowPlayingScreen> {
  bool _showLyrics = false;
  final ScrollController _lyricsScroll = ScrollController();
  int _lastActiveLyricIndex = -1;
  double? _dragValue;

  @override
  void dispose() {
    _lyricsScroll.dispose();
    super.dispose();
  }

  int _findActiveLyricIndex(List<LyricLine> lines, double sec) {
    int idx = -1;
    for (int i = 0; i < lines.length; i++) {
      if (sec >= lines[i].time) {
        idx = i;
      } else {
        break;
      }
    }
    return idx;
  }

  void _syncLyricsScroll(int activeIdx) {
    if (activeIdx < 0 || activeIdx == _lastActiveLyricIndex) return;
    _lastActiveLyricIndex = activeIdx;
    if (!_lyricsScroll.hasClients) return;
    final target = (activeIdx * 62.0 - 120.0)
        .clamp(0.0, _lyricsScroll.position.maxScrollExtent);
    _lyricsScroll.animateTo(
      target,
      duration: const Duration(milliseconds: 380),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);
    final track = state.currentTrack;

    if (track == null) {
      return const SizedBox.shrink();
    }

    final isLiked = state.likedTrackIds.contains(track.id);
    final isDownloaded = state.downloadedTrackIds.contains(track.id);
    final dlProgress = state.downloadProgress[track.id];

    final totalSec = state.duration.inSeconds > 0
        ? state.duration.inSeconds.toDouble()
        : (track.duration > 0 ? track.duration.toDouble() : 1.0);
    final currentSec =
        (_dragValue ?? state.position.inMilliseconds / 1000.0)
            .clamp(0.0, totalSec);

    final lyrics = state.currentLyrics;
    if (_showLyrics && lyrics.synced.isNotEmpty) {
      final activeIdx = _findActiveLyricIndex(lyrics.synced, currentSec);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _syncLyricsScroll(activeIdx);
      });
    }

    final mesh = state.meshColors;
    final dominant = mesh[0];
    final vibrant = mesh[1];
    final darkMuted = mesh[2];

    final screenSize = MediaQuery.of(context).size;
    final maxArtSize = min(screenSize.width - 68, 340.0).clamp(190.0, 340.0);

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 800),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            stops: const [0.0, 0.42, 0.78, 1.0],
            colors: [
              Color.lerp(const Color(0xFF09090B), dominant, 0.62)!,
              Color.lerp(const Color(0xFF09090B), vibrant, 0.36)!,
              Color.lerp(const Color(0xFF09090B), darkMuted, 0.45)!,
              const Color(0xFF09090B),
            ],
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: SafeArea(
            child: ResponsiveCenter(
              maxWidth: 560,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onVerticalDragEnd: (details) {
                        if ((details.primaryVelocity ?? 0) > 280) {
                          Navigator.pop(context);
                        }
                      },
                      child: Column(
                        children: [
                          const SizedBox(height: 6),
                          Container(
                            width: 40,
                            height: 4.5,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.28),
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              IconButton(
                                onPressed: () => Navigator.pop(context),
                                icon: const Icon(
                                  CupertinoIcons.chevron_down,
                                  color: Colors.white,
                                  size: 24,
                                ),
                              ),
                              Expanded(
                                child: Column(
                                  children: [
                                    Text(
                                      'ĐANG PHÁT',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 1.5,
                                        color: p.accent,
                                      ),
                                    ),
                                    const SizedBox(height: 1),
                                    Text(
                                      track.album,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color:
                                            Colors.white.withValues(alpha: 0.65),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                onPressed: () {
                                  HapticFeedback.selectionClick();
                                  showTrackOptionsSheet(context, state, track);
                                },
                                icon: const Icon(
                                  CupertinoIcons.ellipsis,
                                  color: Colors.white,
                                  size: 22,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 300),
                        child: _showLyrics
                            ? _buildFullscreenLyrics(context, state, currentSec)
                            : Center(
                                key: const ValueKey('artwork'),
                                child: AnimatedScale(
                                  scale: state.isPlaying ? 1.0 : 0.85,
                                  duration: const Duration(milliseconds: 350),
                                  curve: Curves.easeOutCubic,
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 350),
                                    curve: Curves.easeOutCubic,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(
                                        state.isPlaying ? 20.0 : 16.0,
                                      ),
                                      boxShadow: state.isPlaying
                                          ? [
                                              BoxShadow(
                                                color: dominant
                                                    .withValues(alpha: 0.5),
                                                blurRadius: 48,
                                                spreadRadius: -6,
                                                offset: const Offset(0, 18),
                                              ),
                                              BoxShadow(
                                                color: Colors.black
                                                    .withValues(alpha: 0.65),
                                                blurRadius: 36,
                                                offset: const Offset(0, 20),
                                              ),
                                            ]
                                          : [
                                              BoxShadow(
                                                color: Colors.black
                                                    .withValues(alpha: 0.4),
                                                blurRadius: 18,
                                                offset: const Offset(0, 8),
                                              ),
                                            ],
                                    ),
                                    child: ArtworkImage(
                                      url: track.artworkUrl,
                                      size: maxArtSize,
                                      borderRadius:
                                          state.isPlaying ? 20.0 : 16.0,
                                      memCacheSize: 900,
                                    ),
                                  ),
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  if (state.isPlaying) ...[
                                    MiniEqualizer(color: p.accent, height: 14),
                                    const SizedBox(width: 8),
                                  ],
                                  Expanded(
                                    child: Text(
                                      track.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 21,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -0.4,
                                        color: Colors.white,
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
                                style: TextStyle(
                                  fontSize: 14.5,
                                  color: Colors.white.withValues(alpha: 0.7),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (dlProgress != null)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                value: dlProgress / 100.0,
                                strokeWidth: 2.4,
                                color: p.accent,
                              ),
                            ),
                          )
                        else
                          IconButton(
                            onPressed: () {
                              if (isDownloaded) {
                                state.deleteDownload(track.id);
                              } else {
                                state.downloadTrack(track);
                              }
                            },
                            icon: Icon(
                              isDownloaded
                                  ? CupertinoIcons.checkmark_circle_fill
                                  : CupertinoIcons.arrow_down_circle,
                              color: isDownloaded
                                  ? p.accent
                                  : Colors.white.withValues(alpha: 0.7),
                              size: 24,
                            ),
                          ),
                        IconButton(
                          onPressed: () => state.toggleLike(track),
                          icon: Icon(
                            isLiked
                                ? CupertinoIcons.heart_fill
                                : CupertinoIcons.heart,
                            color: isLiked
                                ? p.accent
                                : Colors.white.withValues(alpha: 0.7),
                            size: 24,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3.0,
                        activeTrackColor: Colors.white,
                        inactiveTrackColor:
                            Colors.white.withValues(alpha: 0.22),
                        thumbColor: Colors.white,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 5.5,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 13,
                        ),
                      ),
                      child: Slider(
                        min: 0,
                        max: totalSec,
                        value: currentSec,
                        onChangeStart: (_) => HapticFeedback.selectionClick(),
                        onChanged: (v) => setState(() => _dragValue = v),
                        onChangeEnd: (v) {
                          HapticFeedback.selectionClick();
                          state.seekTo(
                            Duration(milliseconds: (v * 1000).round()),
                          );
                          setState(() => _dragValue = null);
                        },
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            formatDurationSeconds(currentSec.round()),
                            style: TextStyle(
                              fontSize: 11.5,
                              color: Colors.white.withValues(alpha: 0.65),
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          Text(
                            formatDurationSeconds(totalSec.round()),
                            style: TextStyle(
                              fontSize: 11.5,
                              color: Colors.white.withValues(alpha: 0.65),
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        IconButton(
                          onPressed: state.toggleShuffle,
                          icon: Icon(
                            CupertinoIcons.shuffle,
                            size: 21,
                            color: state.isShuffle
                                ? p.accent
                                : Colors.white.withValues(alpha: 0.65),
                          ),
                        ),
                        IconButton(
                          onPressed: state.skipPrevious,
                          icon: const Icon(
                            CupertinoIcons.backward_end_fill,
                            size: 30,
                            color: Colors.white,
                          ),
                        ),
                        state.isLoadingStream
                            ? Container(
                                width: 66,
                                height: 66,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: p.accent,
                                  boxShadow: p.accentGlowShadows,
                                ),
                                child: Center(
                                  child: SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.5,
                                      color: p.accentContrast,
                                    ),
                                  ),
                                ),
                              )
                            : GlowPlayCircle(
                                isPlaying: state.isPlaying,
                                size: 66,
                                onTap: state.togglePlayPause,
                              ),
                        IconButton(
                          onPressed: state.skipNext,
                          icon: const Icon(
                            CupertinoIcons.forward_end_fill,
                            size: 30,
                            color: Colors.white,
                          ),
                        ),
                        IconButton(
                          onPressed: state.cycleRepeatMode,
                          icon: Icon(
                            state.repeatMode == RepeatMode.one
                                ? CupertinoIcons.repeat_1
                                : CupertinoIcons.repeat,
                            size: 21,
                            color: state.repeatMode != RepeatMode.off
                                ? p.accent
                                : Colors.white.withValues(alpha: 0.65),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _nowPlayingActionPill(
                          icon: CupertinoIcons.quote_bubble_fill,
                          label: 'Lời bài hát',
                          active: _showLyrics,
                          accent: p.accent,
                          onTap: () {
                            HapticFeedback.lightImpact();
                            setState(() => _showLyrics = !_showLyrics);
                          },
                        ),
                        _nowPlayingActionPill(
                          icon: CupertinoIcons.list_bullet,
                          label: 'Danh sách chờ (${state.queue.length})',
                          active: false,
                          accent: p.accent,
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
    );
  }

  Widget _nowPlayingActionPill({
    required IconData icon,
    required String label,
    required bool active,
    required Color accent,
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
                ? accent.withValues(alpha: 0.22)
                : Colors.white.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: active ? accent : Colors.white.withValues(alpha: 0.14),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 15,
                color: active ? accent : Colors.white.withValues(alpha: 0.85),
              ),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: active ? accent : Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFullscreenLyrics(
    BuildContext context,
    AppState state,
    double currentSec,
  ) {
    final p = context.palette;
    final lyrics = state.currentLyrics;

    if (state.isLoadingLyrics) {
      return Center(
        key: const ValueKey('lyrics-loading'),
        child: CircularProgressIndicator(color: p.accent),
      );
    }

    if (lyrics.synced.isNotEmpty) {
      final activeIdx = _findActiveLyricIndex(lyrics.synced, currentSec);
      return ShaderMask(
        key: const ValueKey('lyrics-synced'),
        shaderCallback: (bounds) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [0.0, 0.12, 0.88, 1.0],
          colors: [
            Colors.transparent,
            Colors.white,
            Colors.white,
            Colors.transparent,
          ],
        ).createShader(bounds),
        blendMode: BlendMode.dstIn,
        child: ListView.builder(
          controller: _lyricsScroll,
          padding: const EdgeInsets.symmetric(vertical: 42),
          itemCount: lyrics.synced.length,
          itemBuilder: (_, idx) {
            final line = lyrics.synced[idx];
            final isActive = idx == activeIdx;
            final distance = (idx - activeIdx).abs();
            final blurSigma = isActive ? 0.0 : (distance > 2 ? 1.4 : 0.6);

            return GestureDetector(
              onTap: () {
                HapticFeedback.selectionClick();
                state.seekTo(
                  Duration(milliseconds: (line.time * 1000).round()),
                );
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(
                    sigmaX: blurSigma,
                    sigmaY: blurSigma,
                  ),
                  child: AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    style: TextStyle(
                      fontSize: isActive ? 25 : 20,
                      fontWeight: FontWeight.w800,
                      height: 1.32,
                      letterSpacing: -0.4,
                      color: isActive
                          ? Colors.white
                          : Colors.white.withValues(
                              alpha: idx < activeIdx ? 0.34 : 0.45,
                            ),
                    ),
                    child: Text(line.text),
                  ),
                ),
              ),
            );
          },
        ),
      );
    }

    if (lyrics.plain != null) {
      return SingleChildScrollView(
        key: const ValueKey('lyrics-plain'),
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
      key: const ValueKey('lyrics-empty'),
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

  void _showQueueSheet(BuildContext context) {
    final p = context.palette;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Consumer(
        builder: (ctx, ref, __) {
          final state = ref.watch(appStateProvider);
          return ResponsiveCenter(
            maxWidth: 640,
            child: ClipRRect(
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(24)),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                child: Container(
                  height: MediaQuery.of(context).size.height * 0.58,
                  decoration: BoxDecoration(
                    color: p.glassSurface,
                    borderRadius:
                        const BorderRadius.vertical(top: Radius.circular(24)),
                    border: Border.all(color: p.border),
                  ),
                  child: SafeArea(
                    child: Column(
                      children: [
                        const SizedBox(height: 12),
                        Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: p.textSecondary.withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Danh sách chờ (${state.queue.length})',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: p.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Divider(color: p.border, height: 1),
                        Expanded(
                          child: ListView.builder(
                            padding: const EdgeInsets.all(10),
                            itemCount: state.queue.length,
                            itemBuilder: (_, idx) {
                              final t = state.queue[idx];
                              return TrackTile(
                                track: t,
                                contextQueue: state.queue,
                                trailing: IconButton(
                                  icon: Icon(
                                    CupertinoIcons.xmark,
                                    size: 16,
                                    color: p.textSecondary,
                                  ),
                                  onPressed: () => state.removeFromQueue(t.id),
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
          );
        },
      ),
    );
  }
}
