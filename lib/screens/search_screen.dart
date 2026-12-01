import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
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

    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Tìm kiếm',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  height: 44,
                  decoration: BoxDecoration(
                    color: p.panel,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: p.border),
                  ),
                  child: TextField(
                    controller: _controller,
                    onChanged: state.onSearchQueryChanged,
                    onSubmitted: (v) =>
                        state.performSearch(v, saveToHistory: true),
                    style: TextStyle(color: p.textPrimary, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Bài hát, nghệ sĩ, album...',
                      hintStyle: TextStyle(color: p.textSecondary, fontSize: 14),
                      prefixIcon: Icon(
                        CupertinoIcons.search,
                        size: 19,
                        color: p.textSecondary,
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
                      contentPadding: const EdgeInsets.symmetric(vertical: 11),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _buildBody(context, state),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context, AppState state) {
    final p = context.palette;

    if (state.searchQuery.trim().isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(18, 6, 18, 140),
        children: [
          if (state.searchHistory.isNotEmpty) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Tìm kiếm gần đây',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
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
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: state.searchHistory.map((q) {
                return GestureDetector(
                  onTap: () {
                    _controller.text = q;
                    state.performSearch(q, saveToHistory: true);
                    setState(() {});
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: p.panel,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: p.border),
                    ),
                    child: Row(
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
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 22),
          ],
          if (state.followedArtists.isNotEmpty) ...[
            Text(
              'Nghệ sĩ đang theo dõi',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(height: 10),
            ...state.followedArtists.map((artist) {
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: p.panel,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: p.border),
                ),
                child: Row(
                  children: [
                    ArtworkImage(
                      url: artist.avatar,
                      size: 44,
                      isCircle: true,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: GestureDetector(
                        onTap: () {
                          _controller.text = artist.name;
                          state.performSearch(artist.name, saveToHistory: true);
                          setState(() {});
                        },
                        child: Text(
                          artist.name,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: p.textPrimary,
                          ),
                        ),
                      ),
                    ),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: p.accent),
                        foregroundColor: p.accent,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        minimumSize: const Size(0, 32),
                      ),
                      onPressed: () => state.toggleFollowArtist(
                        id: artist.id,
                        name: artist.name,
                        avatar: artist.avatar,
                        subscribers: artist.subscribers,
                      ),
                      child: const Text(
                        'Đang theo dõi',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ] else ...[
            Center(
              child: Padding(
                padding: const EdgeInsets.only(top: 48),
                child: Column(
                  children: [
                    Icon(
                      CupertinoIcons.music_note_2,
                      size: 42,
                      color: p.textSecondary.withValues(alpha: 0.5),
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
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 140),
      children: [
        if (state.searchArtists.isNotEmpty) ...[
          Text(
            'Nghệ sĩ',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          ...state.searchArtists.map((artist) {
            final followed = state.isArtistFollowed(artist.name);
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: p.panel,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: p.border),
              ),
              child: Row(
                children: [
                  ArtworkImage(
                    url: artist.avatar,
                    size: 46,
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
                      duration: const Duration(milliseconds: 160),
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
          const SizedBox(height: 16),
        ],
        Text(
          'Bài hát',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: p.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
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
          Container(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
            decoration: BoxDecoration(
              color: p.panel,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: p.border),
            ),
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
