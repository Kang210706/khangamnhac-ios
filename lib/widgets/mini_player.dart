import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_state.dart';
import '../screens/now_playing_screen.dart';
import '../theme/app_theme.dart';
import 'glass_components.dart';
import 'track_widgets.dart';

class MiniPlayer extends StatefulWidget {
  const MiniPlayer({super.key});

  @override
  State<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends State<MiniPlayer> {
  bool _hovered = false;
  bool _pressed = false;

  void _openNowPlaying(BuildContext context) {
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: false,
        transitionDuration: const Duration(milliseconds: 340),
        reverseTransitionDuration: const Duration(milliseconds: 280),
        pageBuilder: (_, __, ___) => const NowPlayingScreen(),
        transitionsBuilder: (_, animation, __, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          return SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.14),
              end: Offset.zero,
            ).animate(curved),
            child: FadeTransition(opacity: curved, child: child),
          );
        },
      ),
    );
  }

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
                                Hero(
                                  tag: 'now-playing-artwork-${track.id}',
                                  child: Container(
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(8),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(
                                            alpha: 0.35,
                                          ),
                                          blurRadius: 8,
                                          offset: const Offset(0, 3),
                                        ),
                                      ],
                                    ),
                                    child: ArtworkImage(
                                      url: track.artworkUrl,
                                      size: 44,
                                      borderRadius: 8,
                                    ),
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
                                            child: Text(
                                              track.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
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
                                IconButton(
                                  onPressed: () => state.toggleLike(track),
                                  iconSize: 19,
                                  visualDensity: VisualDensity.compact,
                                  icon: Icon(
                                    isLiked
                                        ? CupertinoIcons.heart_fill
                                        : CupertinoIcons.heart,
                                    color:
                                        isLiked ? p.accent : p.textSecondary,
                                  ),
                                ),
                                const SizedBox(width: 2),
                                state.isLoadingStream
                                    ? SizedBox(
                                        width: 36,
                                        height: 36,
                                        child: Center(
                                          child: SizedBox(
                                            width: 17,
                                            height: 17,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: p.accent,
                                            ),
                                          ),
                                        ),
                                      )
                                    : GlowPlayCircle(
                                        isPlaying: state.isPlaying,
                                        size: 36,
                                        onTap: state.togglePlayPause,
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
