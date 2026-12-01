import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_components.dart';
import '../widgets/track_widgets.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = context.watch<AppState>();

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
                    padding: EdgeInsets.fromLTRB(hPad, 14, hPad, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Tìm kiếm',
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.6,
                            color: p.textPrimary,
                          ),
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
                                hintText: 'Bài hát, nghệ sĩ, album...',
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
                      ],
                    ),
                  ),
                  Expanded(
                    child: _buildBody(context, state, hPad, isWide),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    AppState state,
    double hPad,
    bool isWide,
  ) {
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

    return ListView(
      padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 150),
      children: [
        if (state.searchArtists.isNotEmpty) ...[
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
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: Center(
              child: Text(
                'Không tìm thấy kết quả phù hợp.',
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
                      contextQueue: state.searchTracks,
                    ),
                  )
                  .toList(),
            ),
          ),
      ],
    );
  }
}
