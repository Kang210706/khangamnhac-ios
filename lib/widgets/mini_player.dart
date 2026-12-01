import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_state.dart';
import '../screens/now_playing_screen.dart';
import '../theme/app_theme.dart';
import 'track_widgets.dart';

class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = context.watch<AppState>();
    final track = state.currentTrack;
    if (track == null) return const SizedBox.shrink();

    final isLiked = state.likedTrackIds.contains(track.id);
    final totalMs = state.duration.inMilliseconds;
    final progress = totalMs > 0
        ? (state.position.inMilliseconds / totalMs).clamp(0.0, 1.0)
        : 0.0;

    return GestureDetector(
      onTap: () {
        showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          useSafeArea: false,
          backgroundColor: Colors.transparent,
          builder: (_) => const NowPlayingScreen(),
        );
      },
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        decoration: BoxDecoration(
          color: p.panel.withValues(alpha: 0.96),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: p.border),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: p.isLight ? 0.12 : 0.45),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                child: Row(
                  children: [
                    ArtworkImage(
                      url: track.artworkUrl,
                      size: 44,
                      borderRadius: 10,
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: p.textPrimary,
                            ),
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
                    IconButton(
                      onPressed: () => state.toggleLike(track),
                      iconSize: 20,
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        isLiked
                            ? CupertinoIcons.heart_fill
                            : CupertinoIcons.heart,
                        color: isLiked ? p.accent : p.textSecondary,
                      ),
                    ),
                    state.isLoadingStream
                        ? SizedBox(
                            width: 38,
                            height: 38,
                            child: Center(
                              child: SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: p.accent,
                                ),
                              ),
                            ),
                          )
                        : IconButton(
                            onPressed: state.togglePlayPause,
                            iconSize: 24,
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              state.isPlaying
                                  ? CupertinoIcons.pause_fill
                                  : CupertinoIcons.play_fill,
                              color: p.textPrimary,
                            ),
                          ),
                  ],
                ),
              ),
              LinearProgressIndicator(
                value: progress,
                minHeight: 2.5,
                backgroundColor: p.border,
                valueColor: AlwaysStoppedAnimation<Color>(p.accent),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
