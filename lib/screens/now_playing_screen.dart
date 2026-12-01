import 'package:flutter/cupertino.dart' hide RepeatMode;
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:provider/provider.dart';
import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/track_widgets.dart';

class NowPlayingScreen extends StatefulWidget {
  const NowPlayingScreen({super.key});

  @override
  State<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends State<NowPlayingScreen> {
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
    final target = (activeIdx * 52.0 - 110.0)
        .clamp(0.0, _lyricsScroll.position.maxScrollExtent);
    _lyricsScroll.animateTo(
      target,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = context.watch<AppState>();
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

    return Container(
      height: MediaQuery.of(context).size.height,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: p.isLight
              ? [const Color(0xFFF8FAFC), const Color(0xFFEAECEF)]
              : [const Color(0xFF101923), const Color(0xFF09090B)],
        ),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: Column(
            children: [
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(
                      CupertinoIcons.chevron_down,
                      color: p.textPrimary,
                      size: 24,
                    ),
                  ),
                  Column(
                    children: [
                      Text(
                        'ĐANG PHÁT',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.4,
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
                          color: p.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  IconButton(
                    onPressed: () => showTrackOptionsSheet(context, track),
                    icon: Icon(
                      CupertinoIcons.ellipsis,
                      color: p.textPrimary,
                      size: 22,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
                  child: _showLyrics
                      ? _buildLyricsPanel(context, state, currentSec)
                      : Center(
                          key: const ValueKey('artwork'),
                          child: Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(22),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black
                                      .withValues(alpha: p.isLight ? 0.16 : 0.55),
                                  blurRadius: 34,
                                  offset: const Offset(0, 16),
                                ),
                              ],
                            ),
                            child: ArtworkImage(
                              url: track.artworkUrl,
                              size: MediaQuery.of(context).size.width - 68,
                              borderRadius: 22,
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
                        Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                            color: p.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          track.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            color: p.textSecondary,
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
                        color: isDownloaded ? p.accent : p.textSecondary,
                        size: 24,
                      ),
                    ),
                  IconButton(
                    onPressed: () => state.toggleLike(track),
                    icon: Icon(
                      isLiked
                          ? CupertinoIcons.heart_fill
                          : CupertinoIcons.heart,
                      color: isLiked ? p.accent : p.textSecondary,
                      size: 24,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3.5,
                  activeTrackColor: p.accent,
                  inactiveTrackColor: p.textSecondary.withValues(alpha: 0.25),
                  thumbColor: p.accent,
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 6),
                  overlayShape:
                      const RoundSliderOverlayShape(overlayRadius: 14),
                ),
                child: Slider(
                  min: 0,
                  max: totalSec,
                  value: currentSec,
                  onChanged: (v) => setState(() => _dragValue = v),
                  onChangeEnd: (v) {
                    state.seekTo(Duration(milliseconds: (v * 1000).round()));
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
                        color: p.textSecondary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    Text(
                      formatDurationSeconds(totalSec.round()),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: p.textSecondary,
                        fontFeatures: const [FontFeature.tabularFigures()],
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
                      color: state.isShuffle ? p.accent : p.textSecondary,
                    ),
                  ),
                  IconButton(
                    onPressed: state.skipPrevious,
                    icon: Icon(
                      CupertinoIcons.backward_end_fill,
                      size: 28,
                      color: p.textPrimary,
                    ),
                  ),
                  GestureDetector(
                    onTap: state.isLoadingStream ? null : state.togglePlayPause,
                    child: Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: p.accent,
                        boxShadow: [
                          BoxShadow(
                            color: p.accent.withValues(alpha: 0.35),
                            blurRadius: 20,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Center(
                        child: state.isLoadingStream
                            ? SizedBox(
                                width: 24,
                                height: 24,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                  color: p.accentContrast,
                                ),
                              )
                            : Icon(
                                state.isPlaying
                                    ? CupertinoIcons.pause_fill
                                    : CupertinoIcons.play_fill,
                                size: 30,
                                color: p.accentContrast,
                              ),
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: state.skipNext,
                    icon: Icon(
                      CupertinoIcons.forward_end_fill,
                      size: 28,
                      color: p.textPrimary,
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
                          : p.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _bottomActionPill(
                    context,
                    icon: CupertinoIcons.quote_bubble_fill,
                    label: 'Lời bài hát',
                    active: _showLyrics,
                    onTap: () => setState(() => _showLyrics = !_showLyrics),
                  ),
                  _bottomActionPill(
                    context,
                    icon: CupertinoIcons.list_bullet,
                    label: 'Danh sách chờ (${state.queue.length})',
                    active: false,
                    onTap: () => _showQueueSheet(context),
                  ),
                ],
              ),
              const SizedBox(height: 14),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bottomActionPill(
    BuildContext context, {
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    final p = context.palette;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        decoration: BoxDecoration(
          color: active ? p.accent.withValues(alpha: 0.18) : p.panel,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: active ? p.accent : p.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: active ? p.accent : p.textSecondary,
            ),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: active ? p.accent : p.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLyricsPanel(
    BuildContext context,
    AppState state,
    double currentSec,
  ) {
    final p = context.palette;
    final lyrics = state.currentLyrics;

    return Container(
      key: const ValueKey('lyrics'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: p.panel.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: p.border),
      ),
      child: state.isLoadingLyrics
          ? Center(child: CircularProgressIndicator(color: p.accent))
          : lyrics.synced.isNotEmpty
              ? ListView.builder(
                  controller: _lyricsScroll,
                  itemCount: lyrics.synced.length,
                  itemBuilder: (_, idx) {
                    final line = lyrics.synced[idx];
                    final activeIdx =
                        _findActiveLyricIndex(lyrics.synced, currentSec);
                    final isActive = idx == activeIdx;
                    final isPast = idx < activeIdx;

                    return GestureDetector(
                      onTap: () => state.seekTo(
                        Duration(milliseconds: (line.time * 1000).round()),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 200),
                          style: TextStyle(
                            fontSize: isActive ? 20 : 16,
                            fontWeight:
                                isActive ? FontWeight.w800 : FontWeight.w600,
                            height: 1.35,
                            color: isActive
                                ? p.accent
                                : isPast
                                    ? p.textSecondary.withValues(alpha: 0.45)
                                    : p.textSecondary.withValues(alpha: 0.8),
                          ),
                          child: Text(line.text),
                        ),
                      ),
                    );
                  },
                )
              : lyrics.plain != null
                  ? SingleChildScrollView(
                      child: Text(
                        lyrics.plain!,
                        style: TextStyle(
                          fontSize: 15.5,
                          height: 1.65,
                          color: p.textPrimary.withValues(alpha: 0.9),
                        ),
                      ),
                    )
                  : Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            CupertinoIcons.music_note,
                            size: 36,
                            color: p.textSecondary,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Chưa có lời bài hát trên lrclib.net',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: p.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
    );
  }

  void _showQueueSheet(BuildContext context) {
    final p = context.palette;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: p.panel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        final state = ctx.watch<AppState>();
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.of(context).size.height * 0.58,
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
        );
      },
    );
  }
}
