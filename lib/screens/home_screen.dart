import 'dart:async';
import 'dart:io';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../services/khang_jam_service.dart';
import '../services/taste_discovery_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../widgets/glass_components.dart';
import '../widgets/khang_logo.dart';
import '../widgets/scifi_cover_transition.dart';
import '../widgets/track_widgets.dart';
import 'album_detail_screen.dart';
import 'jam_room_screen.dart';
import 'listening_history_screen.dart';
import 'user_profile_screen.dart';

class HomeScreen extends ConsumerStatefulWidget {
  final VoidCallback? onOpenStats;
  final VoidCallback? onOpenSettings;
  final Key? brandLogoKey;
  final ValueListenable<bool>? hideBrandLogoNotifier;

  const HomeScreen({
    super.key,
    this.onOpenStats,
    this.onOpenSettings,
    this.brandLogoKey,
    this.hideBrandLogoNotifier,
  });

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  String _selectedFilter = 'Tất cả';

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(const Duration(milliseconds: 520), () {
      if (!mounted) return;
      unawaited(ref.read(appStateProvider).refreshHomeFeed(silent: true));
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    ref.watch(appStateProvider.select((s) => s.languageCode));
    final homeShelves = ref.watch(
      appStateProvider.select((s) => s.homeShelves),
    );
    final recommendedTracks = ref.watch(
      appStateProvider.select((s) => s.recommendedTracks),
    );
    final madeForYouShelves = ref.watch(
      appStateProvider.select((s) => s.madeForYouShelves),
    );
    final homeAlbums = ref.watch(
      appStateProvider.select((s) => s.homeAlbums),
    );
    final history = ref.watch(
      appStateProvider.select((s) => s.history),
    );
    final likedSongs = ref.watch(
      appStateProvider.select((s) => s.likedSongs),
    );
    final podcastContinueEntries = ref.watch(
      appStateProvider.select((s) => s.podcastContinueEntries),
    );
    final followedArtists = ref.watch(
      appStateProvider.select((s) => s.followedArtists),
    );
    final isJamConnected = ref.watch(
      jamProvider.select((j) => j.isConnected),
    );
    final avatarPath = ref.watch(
      appStateProvider.select((s) => s.userAvatarPath),
    );
    final hasLocalAvatar =
        avatarPath != null && avatarPath.isNotEmpty && File(avatarPath).existsSync();

    final vnShelf = homeShelves
        .where((s) => s.id == 'rss-vn-songs')
        .firstOrNull;
    final globalShelf = homeShelves
        .where((s) => s.id == 'rss-us-songs')
        .firstOrNull;
    final podcastShelf = homeShelves
        .where((s) => s.id == 'vn-podcasts')
        .firstOrNull;

    final trendingTracks = vnShelf?.tracks ?? const <Track>[];
    final globalTracks = globalShelf?.tracks ?? const <Track>[];
    final podcastTracks = podcastShelf?.tracks ?? const <Track>[];

    final quickSix = <Track>[];
    final seenQuick = <String>{};
    for (final t in [
      ...history,
      ...likedSongs,
      ...recommendedTracks,
      ...trendingTracks,
    ]) {
      if (seenQuick.add(t.id)) {
        quickSix.add(t);
        if (quickSix.length == 6) break;
      }
    }

    final isPodcastOnly = _selectedFilter == 'Podcast / Chill';
    final isMusicOnly = _selectedFilter == 'Âm nhạc';

    final featuredTrack = recommendedTracks.isNotEmpty
        ? recommendedTracks.first
        : (history.isNotEmpty
            ? history.first
            : (trendingTracks.isNotEmpty ? trendingTracks.first : null));

    final healingKeywords = const [
      'tri kỷ',
      'chữa lành',
      'tâm lý',
      'tâm sự',
      'tun',
      'sunhuyn',
      'mây',
      'present writer',
      'giang ơi',
      'cảm xúc',
      'ngủ',
    ];
    final healingPodcasts = podcastTracks.where((t) {
      final haystack = '${t.title} ${t.artist}'.toLowerCase();
      return healingKeywords.any((k) => haystack.contains(k));
    }).toList();
    final podcastFeatured = podcastTracks.take(8).toList();
    final podcastLatest = podcastTracks.length > 4
        ? podcastTracks.skip(2).take(10).toList()
        : podcastTracks;
    final podcastHealing = healingPodcasts.length >= 3
        ? healingPodcasts.take(10).toList()
        : podcastTracks.reversed.take(8).toList();

    final showInitialSkeleton =
        homeShelves.isEmpty && recommendedTracks.isEmpty;
    final trendingCount =
        trendingTracks.length > 10 ? 10 : trendingTracks.length;
    final dividerColor =
        p.isLight ? Colors.black.withValues(alpha: 0.06) : Colors.white10;

    return AmbientStudioBackdrop(
      child: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 760;
            final hPad = isWide
                ? ((constraints.maxWidth - 1100) / 2).clamp(28.0, 260.0)
                : 16.0;

            return RefreshIndicator(
              color: p.accent,
              backgroundColor: p.panel,
              onRefresh: () => ref
                  .read(appStateProvider)
                  .refreshHomeFeed(silent: false),
              child: CustomScrollView(
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(hPad, 14, hPad, 16),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: widget.hideBrandLogoNotifier != null
                                      ? ValueListenableBuilder<bool>(
                                          valueListenable:
                                              widget.hideBrandLogoNotifier!,
                                          builder: (_, hide, __) =>
                                              KhangBrandWordmark(
                                            logoSize: 32,
                                            fontSize: 20,
                                            logoKey: widget.brandLogoKey,
                                            hideLogoIcon: hide,
                                          ),
                                        )
                                      : KhangBrandWordmark(
                                          logoSize: 32,
                                          fontSize: 20,
                                          logoKey: widget.brandLogoKey,
                                        ),
                                ),
                              ),
                              GestureDetector(
                                onTap: () {
                                  HapticFeedback.lightImpact();
                                  openUserProfileScreen(context);
                                },
                                child: Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: p.panel,
                                  ),
                                  child: ClipOval(
                                    child: hasLocalAvatar
                                        ? Image.file(
                                            File(avatarPath),
                                            fit: BoxFit.cover,
                                            width: 36,
                                            height: 36,
                                          )
                                        : Center(
                                            child: Icon(
                                              Icons.person_outline_rounded,
                                              size: 19,
                                              color: p.textPrimary,
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              _HeaderQuickAction(
                                key: const Key('home_jam_button'),
                                icon: CupertinoIcons.person_2_fill,
                                tooltip: tr('Khang Jam', 'Khang Jam'),
                                showLiveDot: isJamConnected,
                                onTap: () => openJamRoomScreen(context),
                              ),
                              const SizedBox(width: 8),
                              _HeaderQuickAction(
                                icon: CupertinoIcons.clock,
                                tooltip: tr('Lịch sử nghe', 'Listening History'),
                                onTap: () => openListeningHistoryScreen(context),
                              ),
                              const SizedBox(width: 8),
                              _HeaderQuickAction(
                                icon: CupertinoIcons.chart_bar_alt_fill,
                                tooltip: tr('Thống kê', 'Stats'),
                                onTap: widget.onOpenStats,
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          SizedBox(
                            height: 36,
                            child: ListView(
                              scrollDirection: Axis.horizontal,
                              clipBehavior: Clip.none,
                              children: ['Tất cả', 'Âm nhạc', 'Podcast / Chill']
                                  .map((chip) {
                                final chipLabel = switch (chip) {
                                  'Tất cả' => tr('Tất cả', 'All'),
                                  'Âm nhạc' => tr('Âm nhạc', 'Music'),
                                  _ => tr('Podcast / Thư giãn', 'Podcast / Chill'),
                                };
                                return Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: InteractiveFilterChip(
                                    label: chipLabel,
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
                        ],
                      ),
                    ),
                  ),
                  if (showInitialSkeleton)
                    SliverPadding(
                      padding: EdgeInsets.symmetric(horizontal: hPad),
                      sliver: SliverToBoxAdapter(
                        child: _HomeShimmerSkeleton(isWide: isWide),
                      ),
                    )
                  else if (isPodcastOnly) ...[
                    if (podcastTracks.isEmpty)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(hPad, 16, hPad, 24),
                        sliver: SliverToBoxAdapter(
                          child: Container(
                            padding: const EdgeInsets.all(24),
                            decoration: BoxDecoration(
                              color: p.card,
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: Column(
                              children: [
                                Icon(
                                  CupertinoIcons.mic_fill,
                                  size: 32,
                                  color: p.accent,
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  'Đang tải danh sách Podcast...',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: p.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                InteractiveFilterChip(
                                  label: 'Tải lại Podcast',
                                  selected: true,
                                  onTap: () => ref
                                      .read(appStateProvider)
                                      .refreshHomeFeed(silent: false),
                                ),
                              ],
                            ),
                          ),
                        ),
                      )
                    else ...[
                      if (podcastContinueEntries.isNotEmpty)
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 24),
                          sliver: SliverToBoxAdapter(
                            child: _ContinueListeningPodcastsShelf(
                              entries: podcastContinueEntries,
                            ),
                          ),
                        ),
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 24),
                        sliver: SliverToBoxAdapter(
                          child: _ShelfSection(
                            title: 'Podcast Nổi Bật',
                            tracks: podcastFeatured,
                            isWide: isWide,
                          ),
                        ),
                      ),
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 10),
                        sliver: SliverToBoxAdapter(
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'PODCAST VIỆT NAM',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 1.4,
                                      color: p.accent,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Tập Mới Nhất',
                                    style: AppleTypography.sectionTitle(
                                      p.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                              InteractiveFilterChip(
                                label: 'Phát tất cả',
                                selected: false,
                                onTap: () {
                                  HapticFeedback.lightImpact();
                                  ref.read(appStateProvider).playTrack(
                                        podcastLatest.first,
                                        contextQueue: podcastLatest,
                                      );
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 24),
                        sliver: SliverList.separated(
                          itemCount: podcastLatest.length,
                          separatorBuilder: (_, __) => Divider(
                            height: 0.5,
                            thickness: 0.5,
                            indent: 74,
                            endIndent: 12,
                            color: dividerColor,
                          ),
                          itemBuilder: (_, idx) => TrackTile(
                            track: podcastLatest[idx],
                            contextQueue: podcastLatest,
                            appleMusicStyle: true,
                          ),
                        ),
                      ),
                      if (podcastHealing.isNotEmpty)
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 24),
                          sliver: SliverToBoxAdapter(
                            child: _ShelfSection(
                              title: 'Tâm Lý & Chữa Lành',
                              tracks: podcastHealing,
                              isWide: isWide,
                            ),
                          ),
                        ),
                    ],
                  ] else ...[
                    if (quickSix.isNotEmpty)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 24),
                        sliver: SliverGrid(
                          delegate: SliverChildBuilderDelegate(
                            (_, idx) => _SpotifyQuickTile(
                              track: quickSix[idx],
                              contextQueue: quickSix,
                            ),
                            childCount: quickSix.length,
                          ),
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: isWide ? 3 : 2,
                            mainAxisSpacing: 8,
                            crossAxisSpacing: 8,
                            mainAxisExtent: 56,
                          ),
                        ),
                      ),
                    if (featuredTrack != null)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 24),
                        sliver: SliverToBoxAdapter(
                          child: _ForYouSpotlightBanner(
                            featuredTrack: featuredTrack,
                            contextTracks: recommendedTracks.isNotEmpty
                                ? recommendedTracks
                                : (trendingTracks.isNotEmpty
                                    ? trendingTracks
                                    : [featuredTrack]),
                            isWide: isWide,
                          ),
                        ),
                      ),
                    if (recommendedTracks.length > 1)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 24),
                        sliver: SliverToBoxAdapter(
                          child: _ShelfSection(
                            title: 'Gợi ý theo gu của bạn',
                            tracks: recommendedTracks.take(10).toList(),
                            isWide: isWide,
                          ),
                        ),
                      ),
                    if (!isMusicOnly && podcastContinueEntries.isNotEmpty)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 24),
                        sliver: SliverToBoxAdapter(
                          child: _ContinueListeningPodcastsShelf(
                            entries: podcastContinueEntries,
                          ),
                        ),
                      ),
                    if (!isPodcastOnly)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 24),
                        sliver: SliverToBoxAdapter(
                          child: _TasteDiscoverySection(
                            history: history,
                            likedSongs: likedSongs,
                            followedArtists: followedArtists,
                          ),
                        ),
                      ),
                    for (final mfy in madeForYouShelves.take(3))
                      if (mfy.tracks.isNotEmpty)
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 24),
                          sliver: SliverToBoxAdapter(
                            child: _ShelfSection(
                              title: mfy.name,
                              tracks: mfy.tracks.take(10).toList(),
                              isWide: isWide,
                            ),
                          ),
                        ),
                    if (trendingCount > 0)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 24),
                        sliver: SliverToBoxAdapter(
                          child: _DesktopTrendingVPopCard(
                            tracks: trendingTracks,
                          ),
                        ),
                      ),
                    if (homeAlbums.isNotEmpty)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 24),
                        sliver: SliverToBoxAdapter(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Album & EP Mới Phát Hành',
                                style: TextStyle(
                                  fontFamily: AppleTypography.displayFont,
                                  fontSize: 19,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.4,
                                  color: p.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 12),
                              SizedBox(
                                height: 204,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  physics: const BouncingScrollPhysics(),
                                  itemCount: homeAlbums.length,
                                  separatorBuilder: (_, __) =>
                                      const SizedBox(width: 14),
                                  itemBuilder: (context, idx) {
                                    final album = homeAlbums[idx];
                                    return GestureDetector(
                                      onTap: () {
                                        HapticFeedback.lightImpact();
                                        openAlbumDetailScreen(
                                          context,
                                          album: album,
                                        );
                                      },
                                      child: SizedBox(
                                        width: 140,
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            ArtworkImage(
                                              url: album.artworkUrl,
                                              size: 140,
                                              borderRadius: 12,
                                              memCacheSize: 280,
                                            ),
                                            const SizedBox(height: 8),
                                            Text(
                                              album.title,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontFamily:
                                                    AppleTypography.displayFont,
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w600,
                                                height: 1.2,
                                                color: p.textPrimary,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              album.artist,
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
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (!isMusicOnly && podcastTracks.isNotEmpty)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 24),
                        sliver: SliverToBoxAdapter(
                          child: _ShelfSection(
                            title: 'Podcast & Tâm Sự',
                            tracks: podcastTracks.take(10).toList(),
                            isWide: isWide,
                          ),
                        ),
                      ),
                    if (globalTracks.isNotEmpty)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 24),
                        sliver: SliverToBoxAdapter(
                          child: _ShelfSection(
                            title: 'Nhạc Quốc Tế Thịnh Hành',
                            tracks: globalTracks.take(10).toList(),
                            isWide: isWide,
                          ),
                        ),
                      ),
                  ],
                  const SliverToBoxAdapter(child: SizedBox(height: 152)),
                ],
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
      value: 0.4,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isLowEnd = KhangPerformanceScope.of(context);
    if (isLowEnd) {
      if (_controller.isAnimating) _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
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
  final bool showLiveDot;

  const _HeaderQuickAction({
    super.key,
    required this.icon,
    required this.tooltip,
    this.onTap,
    this.showLiveDot = false,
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
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                AnimatedContainer(
                  duration: kMicroDuration,
                  curve: kMicroCurve,
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.showLiveDot
                        ? const Color(0xFF34C759).withValues(alpha: 0.16)
                        : (active ? p.accent.withValues(alpha: 0.14) : p.panel),
                  ),
                  child: Icon(
                    widget.icon,
                    size: 17,
                    color: widget.showLiveDot
                        ? const Color(0xFF34C759)
                        : (active ? p.accent : p.textPrimary),
                  ),
                ),
                if (widget.showLiveDot)
                  Positioned(
                    top: 1,
                    right: 1,
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xFF34C759),
                        border: Border.all(color: p.canvas, width: 1.5),
                      ),
                    ),
                  ),
              ],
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
    final isCurrent = ref.watch(
      currentTrackProvider.select((t) => t?.id == track.id),
    );
    final isPlaying = isCurrent && ref.watch(isPlayingProvider);

    return InteractiveHoverCard(
      borderRadius: 12,
      hoverScale: 1.015,
      isSelected: isCurrent,
      padding: EdgeInsets.zero,
      onTap: () {
        HapticFeedback.lightImpact();
        final ctrl = ref.read(appStateProvider);
        if (isCurrent) {
          ctrl.togglePlayPause();
        } else {
          ctrl.playTrack(track, contextQueue: contextQueue);
        }
      },
      builder: (_, isHovered) => ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Row(
          children: [
            ArtworkImage(
              url: track.artworkUrl,
              size: 56,
              borderRadius: 0,
              memCacheSize: 140,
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
    final isCurrent = ref.watch(
      currentTrackProvider.select((t) => t?.id == featuredTrack.id),
    );
    final isPlaying = isCurrent && ref.watch(isPlayingProvider);
    final lowEndMode = ref.watch(
      appStateProvider.select((s) => s.lowEndMode),
    );

    final bannerGradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: p.isLight
          ? [const Color(0xFFF2F2F7), const Color(0xFFFA2D48).withValues(alpha: 0.08)]
          : [const Color(0xFF1C1C1E), const Color(0xFFFA2D48).withValues(alpha: 0.14)],
    );

    final hoverGradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: p.isLight
          ? [const Color(0xFFE5E5EA), const Color(0xFFFA2D48).withValues(alpha: 0.12)]
          : [const Color(0xFF2C2C2E), const Color(0xFFFA2D48).withValues(alpha: 0.18)],
    );

    return InteractiveHoverCard(
      borderRadius: 20,
      hoverScale: 1.01,
      padding: EdgeInsets.all(isWide ? 22 : 16),
      normalGradient: bannerGradient,
      hoverGradient: hoverGradient,
      onTap: () {
        HapticFeedback.lightImpact();
        final ctrl = ref.read(appStateProvider);
        if (isCurrent) {
          ctrl.togglePlayPause();
        } else {
          ctrl.playTrack(featuredTrack, contextQueue: contextTracks);
        }
      },
      builder: (ctx, isHovered) {
        final artSize = isWide ? 144.0 : 104.0;
        return Row(
          children: [
            AnimatedScale(
              scale: isHovered ? 1.02 : 1.0,
              duration: kMicroDuration,
              curve: kMicroCurve,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: p.border, width: 0.8),
                ),
                child: SciFiCoverTransition(
                  url: featuredTrack.artworkUrl,
                  trackKey: featuredTrack.id,
                  size: artSize,
                  borderRadius: 13.2,
                  highQuality: true,
                  lowEndMode: lowEndMode,
                  accentColor: p.accent,
                  transitionDuration: Duration(
                    milliseconds: lowEndMode ? 550 : 1300,
                  ),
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
                            fontFamily: AppleTypography.displayFont,
                            fontSize: isWide ? 22 : 17,
                            fontWeight: FontWeight.w700,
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
                          final ctrl = ref.read(appStateProvider);
                          if (isCurrent) {
                            ctrl.togglePlayPause();
                          } else {
                            ctrl.playTrack(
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
          style: AppleTypography.sectionTitle(p.textPrimary),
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

class _DesktopTrendingVPopCard extends ConsumerStatefulWidget {
  final List<Track> tracks;

  const _DesktopTrendingVPopCard({required this.tracks});

  @override
  ConsumerState<_DesktopTrendingVPopCard> createState() =>
      _DesktopTrendingVPopCardState();
}

class _DesktopTrendingVPopCardState
    extends ConsumerState<_DesktopTrendingVPopCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isLight = p.isLight;
    final currentId = ref.watch(currentTrackProvider.select((t) => t?.id));
    final count = _expanded
        ? widget.tracks.length.clamp(0, 10)
        : widget.tracks.length.clamp(0, 5);
    final visible = widget.tracks.take(count).toList();

    return RepaintBoundary(
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
        decoration: BoxDecoration(
          color: p.panel,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Trending V-Pop',
                  style: TextStyle(
                    fontFamily: AppleTypography.displayFont,
                    fontSize: 18.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.35,
                    color: p.textPrimary,
                  ),
                ),
                GestureDetector(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _expanded = !_expanded);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: p.accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      _expanded ? 'TOP 10 • Thu gọn' : 'TOP 05 • Xem thêm',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.5,
                        color: p.accent,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ...List.generate(visible.length, (idx) {
              final track = visible[idx];
              final active = currentId == track.id;
              final rankStr = (idx + 1).toString().padLeft(2, '0');
              return Column(
                children: [
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () {
                        HapticFeedback.lightImpact();
                        ref.read(appStateProvider).playTrack(
                              track,
                              contextQueue: widget.tracks,
                            );
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 7),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 28,
                              child: Text(
                                rankStr,
                                style: TextStyle(
                                  fontFamily: AppleTypography.displayFont,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                  color: idx < 3 ? p.accent : p.textSecondary,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                            ArtworkImage(
                              url: track.artworkUrl,
                              size: 44,
                              borderRadius: 8,
                              memCacheSize: 160,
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
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: active ? p.accent : p.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 1.5),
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
                            const SizedBox(width: 8),
                            Text(
                              formatDurationSeconds(
                                track.duration > 0 ? track.duration : 210,
                              ),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: p.textSecondary,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (idx < visible.length - 1)
                    Divider(
                      height: 0.5,
                      thickness: 0.5,
                      indent: 83,
                      color: isLight
                          ? Colors.black.withValues(alpha: 0.06)
                          : Colors.white.withValues(alpha: 0.06),
                    ),
                ],
              );
            }),
          ],
        ),
      ),
    );
  }
}

class _ContinueListeningPodcastsShelf extends ConsumerWidget {
  final List<PodcastContinueEntry> entries;

  const _ContinueListeningPodcastsShelf({required this.entries});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr('Tiếp tục nghe Podcast', 'Continue Listening'),
          style: AppleTypography.sectionTitle(p.textPrimary),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 102,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            itemCount: entries.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (_, idx) {
              final entry = entries[idx];
              final remMin = entry.remainingMinutes;
              return GestureDetector(
                onTap: () {
                  HapticFeedback.lightImpact();
                  unawaited(
                    ref.read(appStateProvider).playTrack(
                          entry.track,
                          initialPosition:
                              Duration(seconds: entry.positionSeconds),
                        ),
                  );
                },
                child: Container(
                  width: 268,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: p.panel,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: p.border, width: 0.6),
                  ),
                  child: Row(
                    children: [
                      ArtworkImage(
                        url: entry.track.artworkUrl,
                        size: 76,
                        borderRadius: 11,
                        memCacheSize: 180,
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Text(
                                    entry.track.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      height: 1.2,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                ),
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    unawaited(
                                      ref
                                          .read(appStateProvider)
                                          .removePodcastContinue(entry.track.id),
                                    );
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.only(left: 4),
                                    child: Icon(
                                      CupertinoIcons.xmark,
                                      size: 14,
                                      color: p.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const Spacer(),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: entry.progress,
                                minHeight: 3.5,
                                backgroundColor: p.border,
                                valueColor:
                                    AlwaysStoppedAnimation<Color>(p.accent),
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              remMin > 0
                                  ? tr('Còn $remMin phút', '$remMin min left')
                                  : tr('Sắp hết tập', 'Almost done'),
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: p.textSecondary,
                              ),
                            ),
                          ],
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

class _TasteDiscoverySection extends ConsumerStatefulWidget {
  final List<Track> history;
  final List<Track> likedSongs;
  final List<FollowedArtist> followedArtists;

  const _TasteDiscoverySection({
    required this.history,
    required this.likedSongs,
    required this.followedArtists,
  });

  @override
  ConsumerState<_TasteDiscoverySection> createState() =>
      _TasteDiscoverySectionState();
}

class _TasteDiscoverySectionState
    extends ConsumerState<_TasteDiscoverySection> {
  DiscoveryGenreId _selectedGenre = DiscoveryGenreId.forYou;
  List<Track> _tracks = const [];
  bool _loading = false;
  bool _didInit = false;
  Timer? _lazyTimer;

  @override
  void initState() {
    super.initState();
    // Lazy-load after Home paints so startup never slows down.
    _lazyTimer = Timer(const Duration(milliseconds: 1100), () {
      if (mounted && !_didInit) {
        _didInit = true;
        unawaited(_loadGenre(_selectedGenre, forceRefresh: false));
      }
    });
  }

  @override
  void dispose() {
    _lazyTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadGenre(
    DiscoveryGenreId genreId, {
    required bool forceRefresh,
  }) async {
    if (!mounted) return;
    setState(() {
      _selectedGenre = genreId;
      _loading = true;
    });
    final seeds = TasteDiscoveryService.extractTasteSeedArtists(
      history: widget.history,
      likedSongs: widget.likedSongs,
      followedArtists: widget.followedArtists,
    );
    final res = await TasteDiscoveryService.fetchDiscoveryGenreTracks(
      genreId,
      seeds,
      forceRefresh: forceRefresh,
    );
    if (!mounted || _selectedGenre != genreId) return;
    setState(() {
      _tracks = res;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isEn = ref.watch(appStateProvider.select((s) => s.languageCode)) == 'en';
    final vibe = TasteDiscoveryService.getTimeVibe();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    (isEn ? vibe.labelEn : vibe.labelVi).toUpperCase(),
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                      color: p.accent,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    isEn ? 'Discover by Mood' : 'Khám phá theo gu',
                    style: AppleTypography.sectionTitle(p.textPrimary),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: _loading
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: p.accent,
                      ),
                    )
                  : Icon(
                      CupertinoIcons.refresh,
                      size: 18,
                      color: p.textSecondary,
                    ),
              onPressed: _loading
                  ? null
                  : () {
                      HapticFeedback.selectionClick();
                      unawaited(
                        _loadGenre(_selectedGenre, forceRefresh: true),
                      );
                    },
            ),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 36,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            itemCount: TasteDiscoveryService.genres.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, idx) {
              final g = TasteDiscoveryService.genres[idx];
              return InteractiveFilterChip(
                label: isEn ? g.labelEn : g.labelVi,
                selected: _selectedGenre == g.id,
                onTap: () {
                  HapticFeedback.selectionClick();
                  _didInit = true;
                  unawaited(_loadGenre(g.id, forceRefresh: false));
                },
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        if (_loading && _tracks.isEmpty)
          SizedBox(
            height: 72,
            child: Center(
              child: CircularProgressIndicator(strokeWidth: 2, color: p.accent),
            ),
          )
        else if (_tracks.isNotEmpty)
          SizedBox(
            height: 196,
            child: ListView.separated(
              clipBehavior: Clip.none,
              scrollDirection: Axis.horizontal,
              itemCount: _tracks.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (_, idx) => AlbumMediaCard(
                track: _tracks[idx],
                contextQueue: _tracks,
                width: 144,
              ),
            ),
          ),
      ],
    );
  }
}
