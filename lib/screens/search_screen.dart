import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../widgets/glass_components.dart';
import '../widgets/track_widgets.dart';
import 'album_detail_screen.dart';
import 'artist_profile_screen.dart';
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
    'SoundCloud',
    'Album',
    'Nghệ sĩ',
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
                          tr('Tìm kiếm', 'Search'),
                          style: AppleTypography.largeTitle(p.textPrimary),
                        ),
                        const SizedBox(height: 12),
                        GlassContainer(
                          borderRadius: 16,
                          color: p.panel,
                          borderColor: _controller.text.isNotEmpty
                              ? p.borderGlow
                              : p.border,
                          borderWidth: 0.8,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: SizedBox(
                            height: 48,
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
                                fontSize: 14.5,
                              ),
                              decoration: InputDecoration(
                                hintText: state.searchCategory == 'podcast'
                                    ? tr('Tìm tập hoặc kênh Podcast...', 'Search podcasts...')
                                    : tr('Bài hát, nghệ sĩ, album...', 'Songs, artists, albums...'),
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
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: p.panel,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: p.border, width: 0.8),
                          ),
                          child: Row(
                            children: [
                              for (final entry in [
                                ('music', tr('Âm nhạc', 'Music')),
                                ('podcast', 'Podcast'),
                              ])
                                Expanded(
                                  child: GestureDetector(
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      state.setSearchCategory(entry.$1);
                                    },
                                    child: AnimatedContainer(
                                      duration: kMicroDuration,
                                      curve: kMicroCurve,
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 8,
                                      ),
                                      decoration: BoxDecoration(
                                        color: state.searchCategory == entry.$1
                                            ? p.accent.withValues(alpha: 0.16)
                                            : Colors.transparent,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: state.searchCategory == entry.$1
                                              ? p.accent.withValues(alpha: 0.42)
                                              : Colors.transparent,
                                          width: 0.8,
                                        ),
                                      ),
                                      child: Center(
                                        child: Text(
                                          entry.$2,
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight:
                                                state.searchCategory == entry.$1
                                                    ? FontWeight.w700
                                                    : FontWeight.w500,
                                            color: state.searchCategory == entry.$1
                                                ? p.accent
                                                : p.textSecondary,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (state.searchCategory == 'music' &&
                            state.searchQuery.trim().isNotEmpty) ...[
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
      final recentTracks = state.searchedPlayedTracks;
      return ListView(
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        padding: EdgeInsets.fromLTRB(hPad, 6, hPad, 150),
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Đã tìm & nghe gần đây',
                style: TextStyle(
                  fontFamily: AppleTypography.displayFont,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.35,
                  color: p.textPrimary,
                ),
              ),
              if (recentTracks.isNotEmpty)
                GestureDetector(
                  onTap: () {
                    HapticFeedback.lightImpact();
                    state.clearSearchedPlayedTracks();
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 4,
                    ),
                    child: Text(
                      'Xóa',
                      style: TextStyle(
                        fontFamily: AppleTypography.textFont,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: p.accent,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (recentTracks.isEmpty)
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
                      'Các bài hát bạn tìm và bấm nghe sẽ xuất hiện tại đây',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: p.textSecondary,
                        fontSize: 13.5,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            GlassContainer(
              borderRadius: 20,
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
              child: Column(
                children: recentTracks.map((track) {
                  return Dismissible(
                    key: ValueKey<String>('recent_search_${track.id}'),
                    direction: DismissDirection.endToStart,
                    onDismissed: (_) {
                      HapticFeedback.lightImpact();
                      state.removeSearchedPlayedTrack(track.id);
                    },
                    background: Container(
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 18),
                      decoration: BoxDecoration(
                        color: Colors.redAccent.withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Icon(
                        CupertinoIcons.trash,
                        color: Colors.white,
                        size: 20,
                      ),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () {
                        HapticFeedback.lightImpact();
                        state.playFromSearch(track);
                        openNowPlayingSheet(context);
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            ArtworkImage(
                              url: track.artworkUrl,
                              size: 50,
                              borderRadius: 8,
                              memCacheSize: 120,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    track.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontFamily: AppleTypography.textFont,
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w600,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    track.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontFamily: AppleTypography.textFont,
                                      fontSize: 12.5,
                                      color: p.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: Icon(
                                CupertinoIcons.ellipsis,
                                size: 18,
                                color: p.textSecondary,
                              ),
                              onPressed: () {
                                HapticFeedback.selectionClick();
                                showTrackOptionsSheet(context, state, track);
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
        ],
      );
    }

    if (state.searchCategory == 'podcast') {
      if (state.isSearching && state.searchPodcasts.isEmpty) {
        return Center(child: CircularProgressIndicator(color: p.accent));
      }
      if (state.searchPodcasts.isEmpty) {
        return Center(
          child: Text(
            'Không tìm thấy tập Podcast phù hợp.',
            style: TextStyle(color: p.textSecondary, fontSize: 14),
          ),
        );
      }
      return ListView.separated(
        cacheExtent: 700,
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 150),
        itemCount: state.searchPodcasts.length,
        separatorBuilder: (_, __) => Divider(
          height: 0.5,
          thickness: 0.5,
          indent: 74,
          color: p.border,
        ),
        itemBuilder: (_, i) => TrackTile(
          track: state.searchPodcasts[i],
          contextQueue: state.searchPodcasts,
          appleMusicStyle: true,
        ),
      );
    }

    if (state.isSearching && state.searchTracks.isEmpty) {
      return Center(
        child: CircularProgressIndicator(color: p.accent),
      );
    }

    final suggestions = state.autocompleteSuggestions;
    final showSongs = _activeTab == 'Tất cả' || _activeTab == 'Bài hát';
    final showSoundCloud =
        _activeTab == 'Tất cả' || _activeTab == 'SoundCloud';
    final showAlbums = _activeTab == 'Tất cả' || _activeTab == 'Album';
    final showArtists = _activeTab == 'Tất cả' || _activeTab == 'Nghệ sĩ';

    return ListView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 150),
      children: [
        if (suggestions.isNotEmpty) ...[
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            child: Row(
              children: suggestions.map((kw) {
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
                children: (_activeTab == 'Tất cả'
                        ? state.searchTracks.take(6)
                        : state.searchTracks)
                    .map(
                      (t) => TrackTile(
                        track: t,
                        appleMusicStyle: true,
                        onTapOverride: () {
                          state.playTrackFromSearch(t);
                          openNowPlayingSheet(context);
                        },
                      ),
                    )
                    .toList(),
              ),
            ),
          const SizedBox(height: 22),
        ],
        if (showSoundCloud &&
            (state.soundCloudResults.isNotEmpty ||
                _activeTab == 'SoundCloud')) ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFF5500).withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: const Color(0xFFFF5500).withValues(alpha: 0.45),
                      ),
                    ),
                    child: const Text(
                      'SC',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFFFF6A00),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'SoundCloud',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                      color: p.textPrimary,
                    ),
                  ),
                ],
              ),
              if (_activeTab == 'Tất cả' && state.soundCloudResults.length > 4)
                GestureDetector(
                  onTap: () => setState(() => _activeTab = 'SoundCloud'),
                  child: Text(
                    'Xem tất cả',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: p.accent,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (state.soundCloudResults.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: Text(
                  'Không tìm thấy bài hát SoundCloud phù hợp.',
                  style: TextStyle(color: p.textSecondary, fontSize: 13.5),
                ),
              ),
            )
          else
            GlassContainer(
              borderRadius: 20,
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
              child: Column(
                children: (_activeTab == 'Tất cả'
                        ? state.soundCloudResults.take(4)
                        : state.soundCloudResults)
                    .map(
                      (t) => TrackTile(
                        track: t,
                        appleMusicStyle: true,
                        onTapOverride: () {
                          state.playTrack(
                            t,
                            contextQueue: state.soundCloudResults,
                          );
                          openNowPlayingSheet(context);
                        },
                      ),
                    )
                    .toList(),
              ),
            ),
          const SizedBox(height: 22),
        ],
        if (showAlbums) ...[
          if (state.searchAlbums.isNotEmpty) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Album',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                    color: p.textPrimary,
                  ),
                ),
                if (_activeTab == 'Tất cả' && state.searchAlbums.length > 3)
                  GestureDetector(
                    onTap: () => setState(() => _activeTab = 'Album'),
                    child: Text(
                      'Xem tất cả',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: p.accent,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (_activeTab == 'Album')
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: state.searchAlbums.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 16,
                  crossAxisSpacing: 14,
                  childAspectRatio: 0.74,
                ),
                itemBuilder: (context, idx) => _AlbumSearchCard(
                  album: state.searchAlbums[idx],
                  fullWidth: true,
                ),
              )
            else
              SizedBox(
                height: 208,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  itemCount: state.searchAlbums.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 14),
                  itemBuilder: (context, idx) => _AlbumSearchCard(
                    album: state.searchAlbums[idx],
                  ),
                ),
              ),
            const SizedBox(height: 22),
          ] else if (_activeTab == 'Album') ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text(
                  'Không tìm thấy album phù hợp.',
                  style: TextStyle(color: p.textSecondary, fontSize: 13.5),
                ),
              ),
            ),
          ],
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
                HapticFeedback.lightImpact();
                openArtistProfileScreen(
                  context,
                  artistName: artist.name,
                  browseId: artist.id.startsWith('UC') ? artist.id : null,
                  initialArtworkUrl: artist.avatar,
                );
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
                            ? p.accent.withValues(alpha: 0.14)
                            : p.accent,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: followed ? p.accent : Colors.transparent,
                          width: 0.8,
                        ),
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
      ],
    );
  }
}

class _AlbumSearchCard extends StatelessWidget {
  final AlbumSummary album;
  final bool fullWidth;

  const _AlbumSearchCard({
    required this.album,
    this.fullWidth = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final subParts = <String>[
      album.artist,
      if (album.year != null && album.year!.isNotEmpty)
        album.year!
      else if (album.trackCount > 0)
        '${album.trackCount} bài',
    ];

    return GestureDetector(
      onTap: () {
        HapticFeedback.lightImpact();
        openAlbumDetailScreen(context, album: album);
      },
      child: SizedBox(
        width: fullWidth ? double.infinity : 140,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: p.border,
                    width: 0.8,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: ArtworkImage(
                    url: album.artworkUrl,
                    size: fullWidth ? 180 : 140,
                    borderRadius: 12,
                    memCacheSize: 280,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              album.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: AppleTypography.displayFont,
                fontSize: 14,
                fontWeight: FontWeight.w600,
                height: 1.2,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              subParts.join(' • '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: AppleTypography.textFont,
                fontSize: 12,
                color: p.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
