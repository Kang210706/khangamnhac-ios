import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/app_state.dart';
import '../services/music_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_components.dart';
import '../widgets/track_widgets.dart';
import 'now_playing_screen.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  String _activeTab = 'Tất cả';

  static const List<String> _tabs = [
    'Tất cả',
    'Bài hát',
    'Nghệ sĩ',
    'Playlist',
  ];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);

    return AmbientStudioBackdrop(
      child: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 760;
            final hPad = isWide ? 28.0 : 18.0;

            return ResponsiveCenter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(hPad, 14, hPad, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Tìm kiếm',
                          style: AppleTypography.largeTitle(p.textPrimary),
                        ),
                        const SizedBox(height: 12),
                        GlassContainer(
                          borderRadius: 16,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: SizedBox(
                            height: 46,
                            child: TextField(
                              controller: _controller,
                              onChanged: (v) {
                                state.onSearchQueryChanged(v);
                                setState(() {});
                              },
                              onSubmitted: (v) =>
                                  state.performSearch(v, saveToHistory: true),
                              style: TextStyle(
                                color: p.textPrimary,
                                fontSize: 14,
                              ),
                              decoration: InputDecoration(
                                hintText: 'Bài hát, nghệ sĩ, playlist...',
                                hintStyle: TextStyle(
                                  color: p.textSecondary,
                                  fontSize: 14,
                                ),
                                prefixIcon: Icon(
                                  CupertinoIcons.search,
                                  size: 19,
                                  color: p.accent,
                                ),
                                suffixIcon: _controller.text.isNotEmpty
                                    ? IconButton(
                                        icon: Icon(
                                          CupertinoIcons.clear_circled_solid,
                                          size: 18,
                                          color: p.textSecondary,
                                        ),
                                        onPressed: () {
                                          _controller.clear();
                                          state.onSearchQueryChanged('');
                                          setState(() {});
                                        },
                                      )
                                    : null,
                                border: InputBorder.none,
                                contentPadding:
                                    const EdgeInsets.symmetric(vertical: 12),
                              ),
                            ),
                          ),
                        ),
                        if (state.searchQuery.trim().isNotEmpty) ...[
                          const SizedBox(height: 12),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            clipBehavior: Clip.none,
                            child: Row(
                              children: _tabs.map((tab) {
                                return Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: InteractiveFilterChip(
                                    label: tab,
                                    selected: _activeTab == tab,
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      setState(() => _activeTab = tab);
                                    },
                                  ),
                                );
                              }).toList(),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Expanded(
                    child: _buildBody(context, state, hPad),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, AppState state, double hPad) {
    final p = context.palette;

    if (state.searchQuery.trim().isEmpty) {
      return ListView(
        padding: EdgeInsets.fromLTRB(hPad, 6, hPad, 150),
        children: [
          if (state.searchHistory.isNotEmpty) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Tìm kiếm gần đây',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                    color: p.textPrimary,
                  ),
                ),
                TextButton(
                  onPressed: state.clearSearchHistory,
                  child: Text(
                    'Xóa tất cả',
                    style: TextStyle(fontSize: 12, color: p.textSecondary),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: state.searchHistory.map((q) {
                return InteractiveHoverCard(
                  borderRadius: 999,
                  hoverScale: 1.03,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  onTap: () {
                    _controller.text = q;
                    state.performSearch(q, saveToHistory: true);
                    setState(() {});
                  },
                  builder: (_, __) => Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        CupertinoIcons.clock,
                        size: 13,
                        color: p.textSecondary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        q,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: p.textPrimary,
                        ),
                      ),
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: () => state.removeSearchHistoryItem(q),
                        child: Icon(
                          CupertinoIcons.xmark,
                          size: 12,
                          color: p.textSecondary,
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 24),
          ],
          if (state.followedArtists.isNotEmpty) ...[
            Text(
              'Nghệ sĩ đang theo dõi',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(height: 10),
            ...state.followedArtists.map((artist) {
              return InteractiveHoverCard(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                onTap: () {
                  _controller.text = artist.name;
                  state.performSearch(artist.name, saveToHistory: true);
                  setState(() {});
                },
                builder: (_, __) => Row(
                  children: [
                    ArtworkImage(
                      url: artist.avatar,
                      size: 46,
                      isCircle: true,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        artist.name,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                    InteractiveFilterChip(
                      label: 'Đang theo dõi',
                      selected: false,
                      onTap: () => state.toggleFollowArtist(
                        id: artist.id,
                        name: artist.name,
                        avatar: artist.avatar,
                        subscribers: artist.subscribers,
                      ),
                    ),
                  ],
                ),
              );
            }),
          ] else ...[
            Center(
              child: Padding(
                padding: const EdgeInsets.only(top: 56),
                child: Column(
                  children: [
                    Icon(
                      CupertinoIcons.music_note_2,
                      size: 44,
                      color: p.accent.withValues(alpha: 0.45),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Nhập tên bài hát hoặc nghệ sĩ để tìm kiếm tức thì',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: p.textSecondary,
                        fontSize: 13.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      );
    }

    if (state.isSearching && state.searchTracks.isEmpty) {
      return Center(
        child: CircularProgressIndicator(color: p.accent),
      );
    }

    final suggestions = MusicApiService.getSearchSuggestions(state.searchQuery);
    final showSongs = _activeTab == 'Tất cả' || _activeTab == 'Bài hát';
    final showArtists = _activeTab == 'Tất cả' || _activeTab == 'Nghệ sĩ';
    final showPlaylists = _activeTab == 'Tất cả' || _activeTab == 'Playlist';

    return ListView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 150),
      children: [
        if (suggestions.length > 1) ...[
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            child: Row(
              children: suggestions.skip(1).map((kw) {
                return Padding(
                  padding: const EdgeInsets.only(right: 8, bottom: 12),
                  child: InteractiveFilterChip(
                    label: kw,
                    selected: false,
                    onTap: () {
                      _controller.text = kw;
                      state.performSearch(kw, saveToHistory: true);
                      setState(() {});
                    },
                  ),
                );
              }).toList(),
            ),
          ),
        ],
        if (showSongs) ...[
          Text(
            'Bài hát',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          if (state.searchTracks.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: Text(
                  'Không tìm thấy bài hát phù hợp.',
                  style: TextStyle(color: p.textSecondary, fontSize: 13.5),
                ),
              ),
            )
          else
            GlassContainer(
              borderRadius: 20,
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
              child: Column(
                children: state.searchTracks
                    .map(
                      (t) => TrackTile(
                        track: t,
                        appleMusicStyle: true,
                        onTapOverride: () {
                          state.playFromSearch(t);
                          openNowPlayingSheet(context);
                        },
                      ),
                    )
                    .toList(),
              ),
            ),
          const SizedBox(height: 20),
        ],
        if (showArtists && state.searchArtists.isNotEmpty) ...[
          Text(
            'Nghệ sĩ',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          ...state.searchArtists.map((artist) {
            final followed = state.isArtistFollowed(artist.name);
            return InteractiveHoverCard(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              onTap: () {
                _controller.text = artist.name;
                state.performSearch(artist.name, saveToHistory: true);
                setState(() {});
              },
              builder: (_, __) => Row(
                children: [
                  ArtworkImage(
                    url: artist.avatar,
                    size: 48,
                    isCircle: true,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          artist.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary,
                          ),
                        ),
                        Text(
                          'Nghệ sĩ',
                          style: TextStyle(
                            fontSize: 12,
                            color: p.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  GestureDetector(
                    onTap: () => state.toggleFollowArtist(
                      id: artist.id,
                      name: artist.name,
                      avatar: artist.avatar,
                      subscribers: artist.subscribers,
                    ),
                    child: AnimatedContainer(
                      duration: kMicroDuration,
                      curve: kMicroCurve,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: followed
                            ? p.accent.withValues(alpha: 0.16)
                            : p.accent,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: followed ? p.accent : Colors.transparent,
                        ),
                        boxShadow: followed ? null : p.accentGlowShadows,
                      ),
                      child: Text(
                        followed ? 'Đang theo dõi' : 'Theo dõi',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: followed ? p.accent : p.accentContrast,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 18),
        ],
        if (showPlaylists && state.searchPlaylists.isNotEmpty) ...[
          Text(
            'Album & Playlist',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          ...state.searchPlaylists.map((pl) {
            return InteractiveHoverCard(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              onTap: () {
                if (pl.tracks.isNotEmpty) {
                  HapticFeedback.lightImpact();
                  state.playTrack(pl.tracks.first, contextQueue: pl.tracks);
                }
              },
              builder: (_, __) => Row(
                children: [
                  ArtworkImage(
                    url: pl.artworkUrl ?? '',
                    size: 50,
                    borderRadius: 10,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          pl.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary,
                          ),
                        ),
                        Text(
                          '${pl.owner} • ${pl.tracks.length} bài hát',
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
                  Icon(
                    CupertinoIcons.play_circle_fill,
                    color: p.accent,
                    size: 28,
                  ),
                ],
              ),
            );
          }),
        ],
      ],
    );
  }
}
