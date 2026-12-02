import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_components.dart';
import '../widgets/khang_logo.dart';
import '../widgets/track_widgets.dart';

class HomeScreen extends ConsumerStatefulWidget {
  final VoidCallback? onOpenStats;
  final VoidCallback? onOpenSettings;

  const HomeScreen({
    super.key,
    this.onOpenStats,
    this.onOpenSettings,
  });

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  String _selectedFilter = 'Tất cả';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(appStateProvider).refreshHomeFeed(silent: true));
    });
  }

  String _greetingVi() {
    final hour = DateTime.now().hour;
    if (hour >= 5 && hour <= 10) return 'Chào buổi sáng';
    if (hour >= 11 && hour <= 13) return 'Chào buổi trưa';
    if (hour >= 14 && hour <= 17) return 'Chào buổi chiều';
    return 'Chào buổi tối';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);

    final vnShelf = state.homeShelves
        .where((s) => s.id == 'rss-vn-songs')
        .firstOrNull;
    final globalShelf = state.homeShelves
        .where((s) => s.id == 'rss-us-songs')
        .firstOrNull;

    final trendingTracks = vnShelf?.tracks ?? const <Track>[];
    final globalTracks = globalShelf?.tracks ?? const <Track>[];
    final recommendedTracks = state.recommendedTracks;

    final quickSix = <Track>[];
    final seenQuick = <String>{};
    for (final t in [
      ...state.history,
      ...state.likedSongs,
      ...recommendedTracks,
      ...trendingTracks,
    ]) {
      if (seenQuick.add(t.id)) {
        quickSix.add(t);
        if (quickSix.length == 6) break;
      }
    }

    final featuredTrack = _selectedFilter == 'Podcast / Chill' &&
            globalTracks.isNotEmpty
        ? globalTracks.first
        : (recommendedTracks.isNotEmpty
            ? recommendedTracks.first
            : (state.history.isNotEmpty
                ? state.history.first
                : (trendingTracks.isNotEmpty ? trendingTracks.first : null)));

    final showInitialSkeleton =
        state.homeShelves.isEmpty && recommendedTracks.isEmpty;

    return AmbientStudioBackdrop(
      child: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 760;
            final hPad = isWide ? 28.0 : 16.0;

            return RefreshIndicator(
              color: p.accent,
              backgroundColor: p.panel,
              onRefresh: () => state.refreshHomeFeed(silent: false),
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: ResponsiveCenter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 152),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const KhangLogo(size: 38, borderRadius: 10),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _greetingVi(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.4,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                  Text(
                                    'KHANG MUSIC',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 1.5,
                                      color: p.accent,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            _HeaderQuickAction(
                              icon: CupertinoIcons.chart_bar_alt_fill,
                              tooltip: 'Thống kê',
                              onTap: widget.onOpenStats,
                            ),
                            const SizedBox(width: 8),
                            _HeaderQuickAction(
                              icon: CupertinoIcons.settings,
                              tooltip: 'Cài đặt',
                              onTap: widget.onOpenSettings,
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          clipBehavior: Clip.none,
                          child: Row(
                            children: ['Tất cả', 'Âm nhạc', 'Podcast / Chill']
                                .map((chip) {
                              return Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: InteractiveFilterChip(
                                  label: chip,
                                  selected: _selectedFilter == chip,
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    setState(() => _selectedFilter = chip);
                                  },
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                        const SizedBox(height: 18),
                        if (showInitialSkeleton)
                          _HomeShimmerSkeleton(isWide: isWide)
                        else ...[
                          if (quickSix.isNotEmpty) ...[
                            GridView.builder(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: isWide ? 3 : 2,
                                mainAxisSpacing: 8,
                                crossAxisSpacing: 8,
                                mainAxisExtent: 58,
                              ),
                              itemCount: quickSix.length,
                              itemBuilder: (_, idx) => _SpotifyQuickTile(
                                track: quickSix[idx],
                                contextQueue: quickSix,
                              ),
                            ),
                            const SizedBox(height: 22),
                          ],
                          if (featuredTrack != null) ...[
                            _ForYouSpotlightBanner(
                              featuredTrack: featuredTrack,
                              contextTracks: recommendedTracks.isNotEmpty
                                  ? recommendedTracks
                                  : (trendingTracks.isNotEmpty
                                      ? trendingTracks
                                      : [featuredTrack]),
                              isWide: isWide,
                            ),
                            const SizedBox(height: 26),
                          ],
                          if (recommendedTracks.length > 1) ...[
                            _ShelfSection(
                              title: 'Gợi ý theo gu của bạn',
                              tracks: recommendedTracks.take(10).toList(),
                              isWide: isWide,
                            ),
                            const SizedBox(height: 26),
                          ],
                          if (trendingTracks.isNotEmpty) ...[
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'BẢNG XẾP HẠNG',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 1.4,
                                        color: p.accent,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Trending V-Pop',
                                      style: TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -0.4,
                                        color: p.textPrimary,
                                      ),
                                    ),
                                  ],
                                ),
                                InteractiveFilterChip(
                                  label: 'Phát tất cả',
                                  selected: false,
                                  onTap: () {
                                    HapticFeedback.lightImpact();
                                    state.playTrack(
                                      trendingTracks.first,
                                      contextQueue: trendingTracks,
                                    );
                                  },
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            GlassContainer(
                              borderRadius: 18,
                              padding: const EdgeInsets.symmetric(
                                vertical: 6,
                                horizontal: 4,
                              ),
                              child: isWide
                                  ? Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          child: Column(
                                            children: List.generate(
                                              trendingTracks.length >= 5
                                                  ? 5
                                                  : trendingTracks.length,
                                              (idx) => TrackTile(
                                                track: trendingTracks[idx],
                                                contextQueue: trendingTracks,
                                                rankIndex: idx,
                                                appleMusicStyle: true,
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Column(
                                            children: List.generate(
                                              trendingTracks.length > 5
                                                  ? (trendingTracks.length >= 10
                                                      ? 5
                                                      : trendingTracks.length -
                                                          5)
                                                  : 0,
                                              (i) {
                                                final idx = i + 5;
                                                return TrackTile(
                                                  track: trendingTracks[idx],
                                                  contextQueue: trendingTracks,
                                                  rankIndex: idx,
                                                  appleMusicStyle: true,
                                                );
                                              },
                                            ),
                                          ),
                                        ),
                                      ],
                                    )
                                  : Column(
                                      children: List.generate(
                                        trendingTracks.length > 10
                                            ? 10
                                            : trendingTracks.length,
                                        (idx) => TrackTile(
                                          track: trendingTracks[idx],
                                          contextQueue: trendingTracks,
                                          rankIndex: idx,
                                          appleMusicStyle: true,
                                        ),
                                      ),
                                    ),
                            ),
                          ],
                          if (globalTracks.isNotEmpty) ...[
                            const SizedBox(height: 26),
                            _ShelfSection(
                              title: _selectedFilter == 'Podcast / Chill'
                                  ? 'Tuyển chọn Chill & Quốc tế'
                                  : 'Nhạc Quốc Tế Thịnh Hành',
                              tracks: globalTracks.take(10).toList(),
                              isWide: isWide,
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _HomeShimmerSkeleton extends StatefulWidget {
  final bool isWide;

  const _HomeShimmerSkeleton({required this.isWide});

  @override
  State<_HomeShimmerSkeleton> createState() => _HomeShimmerSkeletonState();
}

class _HomeShimmerSkeletonState extends State<_HomeShimmerSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AnimatedBuilder(
      animation: _controller,
      builder: (_, __) {
        final alpha = 0.05 + (_controller.value * 0.06);
        final color = p.isLight
            ? Colors.black.withValues(alpha: alpha)
            : Colors.white.withValues(alpha: alpha);
        return Column(
          children: [
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: widget.isWide ? 3 : 2,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                mainAxisExtent: 58,
              ),
              itemCount: 6,
              itemBuilder: (_, __) => Container(
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Container(
              height: 150,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            const SizedBox(height: 20),
            ...List.generate(
              5,
              (_) => Container(
                height: 60,
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _HeaderQuickAction extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  const _HeaderQuickAction({
    required this.icon,
    required this.tooltip,
    this.onTap,
  });

  @override
  State<_HeaderQuickAction> createState() => _HeaderQuickActionState();
}

class _HeaderQuickActionState extends State<_HeaderQuickAction> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final active = _hovered || _pressed;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Tooltip(
        message: widget.tooltip,
        child: GestureDetector(
          onTap: () {
            HapticFeedback.lightImpact();
            widget.onTap?.call();
          },
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          child: AnimatedScale(
            scale: _pressed ? 0.94 : (_hovered ? 1.06 : 1.0),
            duration: kMicroDuration,
            curve: kMicroCurve,
            child: AnimatedContainer(
              duration: kMicroDuration,
              curve: kMicroCurve,
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: active ? p.accent.withValues(alpha: 0.16) : p.card,
                border: Border.all(color: active ? p.borderGlow : p.border),
              ),
              child: Icon(
                widget.icon,
                size: 18,
                color: active ? p.accent : p.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SpotifyQuickTile extends ConsumerWidget {
  final Track track;
  final List<Track> contextQueue;

  const _SpotifyQuickTile({
    required this.track,
    required this.contextQueue,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);
    final isCurrent = state.currentTrack?.id == track.id;
    final isPlaying = isCurrent && state.isPlaying;

    return InteractiveHoverCard(
      borderRadius: 10,
      hoverScale: 1.02,
      isSelected: isCurrent,
      padding: EdgeInsets.zero,
      onTap: () {
        HapticFeedback.lightImpact();
        if (isCurrent) {
          state.togglePlayPause();
        } else {
          state.playTrack(track, contextQueue: contextQueue);
        }
      },
      builder: (_, isHovered) => ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Row(
          children: [
            ArtworkImage(
              url: track.artworkUrl,
              size: 58,
              borderRadius: 0,
              memCacheSize: 240,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Row(
                  children: [
                    if (isPlaying) ...[
                      MiniEqualizer(color: p.accent, height: 11),
                      const SizedBox(width: 6),
                    ],
                    Expanded(
                      child: Text(
                        track.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.2,
                          letterSpacing: -0.15,
                          fontWeight: FontWeight.w700,
                          color: isCurrent || isHovered
                              ? p.accent
                              : p.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ForYouSpotlightBanner extends ConsumerWidget {
  final Track featuredTrack;
  final List<Track> contextTracks;
  final bool isWide;

  const _ForYouSpotlightBanner({
    required this.featuredTrack,
    required this.contextTracks,
    required this.isWide,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);
    final isCurrent = state.currentTrack?.id == featuredTrack.id;
    final isPlaying = isCurrent && state.isPlaying;

    final bannerGradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: p.isLight
          ? [
              const Color(0xFFFFFFFF),
              const Color(0xFFE0F2FE),
            ]
          : [
              const Color(0xFF141822),
              const Color(0xFF0A2236),
            ],
    );

    final hoverGradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: p.isLight
          ? [
              const Color(0xFFFFFFFF),
              const Color(0xFFBAE6FD).withValues(alpha: 0.72),
            ]
          : [
              const Color(0xFF1A202E),
              const Color(0xFF0D2E47),
            ],
    );

    return InteractiveHoverCard(
      borderRadius: 16,
      enableGlass: true,
      hoverScale: 1.012,
      padding: EdgeInsets.all(isWide ? 22 : 16),
      normalGradient: bannerGradient,
      hoverGradient: hoverGradient,
      onTap: () {
        HapticFeedback.lightImpact();
        if (isCurrent) {
          state.togglePlayPause();
        } else {
          state.playTrack(featuredTrack, contextQueue: contextTracks);
        }
      },
      builder: (ctx, isHovered) {
        final artSize = isWide ? 136.0 : 96.0;
        return Row(
          children: [
            AnimatedScale(
              scale: isHovered ? 1.03 : 1.0,
              duration: kMicroDuration,
              curve: kMicroCurve,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black
                          .withValues(alpha: p.isLight ? 0.16 : 0.55),
                      blurRadius: 22,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: ArtworkImage(
                  url: featuredTrack.artworkUrl,
                  size: artSize,
                  borderRadius: 12,
                  memCacheSize: 240,
                ),
              ),
            ),
            SizedBox(width: isWide ? 20 : 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'DÀNH RIÊNG CHO BẠN',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                      color: p.accent,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      if (isPlaying) ...[
                        MiniEqualizer(color: p.accent, height: 13),
                        const SizedBox(width: 7),
                      ],
                      Expanded(
                        child: Text(
                          featuredTrack.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: isWide ? 22 : 17,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.4,
                            height: 1.2,
                            color: p.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    featuredTrack.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: p.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      GlowPlayCircle(
                        isPlaying: isPlaying,
                        size: 40,
                        onTap: () {
                          HapticFeedback.lightImpact();
                          if (isCurrent) {
                            state.togglePlayPause();
                          } else {
                            state.playTrack(
                              featuredTrack,
                              contextQueue: contextTracks,
                            );
                          }
                        },
                      ),
                      const SizedBox(width: 10),
                      Text(
                        isPlaying ? 'Đang phát' : 'Phát ngay',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: p.accent,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ShelfSection extends StatelessWidget {
  final String title;
  final List<Track> tracks;
  final bool isWide;

  const _ShelfSection({
    required this.title,
    required this.tracks,
    required this.isWide,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.35,
            color: p.textPrimary,
          ),
        ),
        const SizedBox(height: 12),
        if (isWide)
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 190,
              mainAxisSpacing: 14,
              crossAxisSpacing: 14,
              childAspectRatio: 0.78,
            ),
            itemCount: tracks.length > 5 ? 5 : tracks.length,
            itemBuilder: (_, idx) => AlbumMediaCard(
              track: tracks[idx],
              contextQueue: tracks,
            ),
          )
        else
          SizedBox(
            height: 204,
            child: ListView.separated(
              clipBehavior: Clip.none,
              scrollDirection: Axis.horizontal,
              itemCount: tracks.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (_, idx) => AlbumMediaCard(
                track: tracks[idx],
                contextQueue: tracks,
                width: 148,
              ),
            ),
          ),
      ],
    );
  }
}
