import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/track_widgets.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String _selectedFilter = 'Tất cả';

  String _greeting() {
    final hour = DateTime.now().hour;
    if (hour >= 5 && hour <= 10) return 'Good morning';
    if (hour >= 11 && hour <= 12) return 'Good noon';
    if (hour >= 13 && hour <= 17) return 'Good afternoon';
    if (hour >= 18 && hour <= 22) return 'Good evening';
    return 'Good night';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = context.watch<AppState>();

    final vnShelf = state.homeShelves
        .where((s) => s.id == 'rss-vn-songs')
        .firstOrNull;
    final globalShelf = state.homeShelves
        .where((s) => s.id == 'rss-us-songs')
        .firstOrNull;

    final trendingTracks = vnShelf?.tracks ?? const <Track>[];
    final globalTracks = globalShelf?.tracks ?? const <Track>[];
    final featuredTrack = state.history.isNotEmpty
        ? state.history.first
        : (trendingTracks.isNotEmpty ? trendingTracks.first : null);

    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        color: p.accent,
        backgroundColor: p.panel,
        onRefresh: state.refreshHome,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _greeting(),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: p.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Khang Music',
                              style: TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.5,
                                color: p.textPrimary,
                              ),
                            ),
                          ],
                        ),
                        if (state.authUser != null)
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: p.accent.withValues(alpha: 0.16),
                              border: Border.all(
                                color: p.accent.withValues(alpha: 0.45),
                              ),
                            ),
                            child: Center(
                              child: Text(
                                state.authUser!.displayName
                                    .substring(0, 1)
                                    .toUpperCase(),
                                style: TextStyle(
                                  color: p.accent,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: ['Tất cả', 'Âm nhạc'].map((chip) {
                        final active = _selectedFilter == chip;
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: GestureDetector(
                            onTap: () => setState(() => _selectedFilter = chip),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: active ? p.chipActiveBg : p.chipInactiveBg,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: active ? Colors.transparent : p.border,
                                ),
                              ),
                              child: Text(
                                chip,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight:
                                      active ? FontWeight.w700 : FontWeight.w500,
                                  color: active ? p.chipActiveFg : p.textPrimary,
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
            ),
            if (state.isLoadingHome && state.homeShelves.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: CircularProgressIndicator(color: p.accent),
                  ),
                ),
              )
            else ...[
              if (featuredTrack != null)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
                    child: _ForYouBanner(
                      featuredTrack: featuredTrack,
                      contextTracks:
                          trendingTracks.isNotEmpty ? trendingTracks : [featuredTrack],
                    ),
                  ),
                ),
              if (state.history.isNotEmpty && _selectedFilter == 'Tất cả')
                SliverToBoxAdapter(
                  child: _RecentSection(
                    title: 'Nghe gần đây',
                    tracks: state.history.take(10).toList(),
                  ),
                ),
              if (trendingTracks.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'BẢNG XẾP HẠNG',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.2,
                                color: p.accent,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Trending V-Pop',
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                                color: p.textPrimary,
                              ),
                            ),
                          ],
                        ),
                        TextButton(
                          onPressed: () => state.playTrack(
                            trendingTracks.first,
                            contextQueue: trendingTracks,
                          ),
                          child: Text(
                            'Phát tất cả',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: p.accent,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 18),
                    padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                    decoration: BoxDecoration(
                      color: p.panel,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: p.border),
                    ),
                    child: Column(
                      children: List.generate(
                        trendingTracks.length > 10 ? 10 : trendingTracks.length,
                        (idx) => TrackTile(
                          track: trendingTracks[idx],
                          contextQueue: trendingTracks,
                          rankIndex: idx,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              if (globalTracks.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 22),
                    child: _RecentSection(
                      title: 'Nhạc Quốc Tế Thịnh Hành',
                      tracks: globalTracks.take(10).toList(),
                    ),
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 140)),
            ],
          ],
        ),
      ),
    );
  }
}

class _ForYouBanner extends StatelessWidget {
  final Track featuredTrack;
  final List<Track> contextTracks;

  const _ForYouBanner({
    required this.featuredTrack,
    required this.contextTracks,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = context.read<AppState>();

    return GestureDetector(
      onTap: () => state.playTrack(featuredTrack, contextQueue: contextTracks),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: p.border),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: p.isLight
                ? [
                    const Color(0xFFFFFFFF),
                    const Color(0xFFE0F2FE),
                  ]
                : [
                    const Color(0xFF121215),
                    const Color(0xFF0C2233),
                  ],
          ),
        ),
        child: Row(
          children: [
            ArtworkImage(
              url: featuredTrack.artworkUrl,
              size: 92,
              borderRadius: 14,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: p.accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: p.accent.withValues(alpha: 0.35)),
                    ),
                    child: Text(
                      'DÀNH RIÊNG CHO BẠN',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.8,
                        color: p.accent,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    featuredTrack.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    featuredTrack.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: p.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: p.accent,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              CupertinoIcons.play_fill,
                              size: 12,
                              color: p.accentContrast,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              'Phát ngay',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: p.accentContrast,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RecentSection extends StatelessWidget {
  final String title;
  final List<Track> tracks;

  const _RecentSection({
    required this.title,
    required this.tracks,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = context.read<AppState>();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
          child: Text(
            title,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
              color: p.textPrimary,
            ),
          ),
        ),
        SizedBox(
          height: 182,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            scrollDirection: Axis.horizontal,
            itemCount: tracks.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (_, idx) {
              final track = tracks[idx];
              return GestureDetector(
                onTap: () => state.playTrack(track, contextQueue: tracks),
                child: Container(
                  width: 132,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: p.panel,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: p.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ArtworkImage(
                        url: track.artworkUrl,
                        size: 112,
                        borderRadius: 10,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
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
              );
            },
          ),
        ),
      ],
    );
  }
}
