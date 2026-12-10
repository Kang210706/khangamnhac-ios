import 'dart:io';
import 'dart:math';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../widgets/genre_multi_ring_chart.dart';
import '../widgets/glass_components.dart';
import '../widgets/playlist_import_sheet.dart';
import '../widgets/track_widgets.dart';
import 'album_detail_screen.dart';
import 'artist_profile_screen.dart';
import 'now_playing_screen.dart';
import 'wrapped_story_screen.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  final ValueNotifier<int>? segmentNotifier;

  const LibraryScreen({super.key, this.segmentNotifier});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  int _segment = 0;

  @override
  void initState() {
    super.initState();
    widget.segmentNotifier?.addListener(_onExternalSegment);
  }

  @override
  void dispose() {
    widget.segmentNotifier?.removeListener(_onExternalSegment);
    super.dispose();
  }

  void _onExternalSegment() {
    final next = widget.segmentNotifier?.value ?? 0;
    if (next != _segment && mounted) {
      setState(() => _segment = next);
    }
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
                    padding: EdgeInsets.fromLTRB(hPad, 14, hPad, 12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          tr('Thư viện', 'Library'),
                          style: AppleTypography.largeTitle(p.textPrimary),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                onTap: () => showPlaylistImportSheet(context, state),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: p.card,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(color: p.border),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        CupertinoIcons.link,
                                        size: 13,
                                        color: p.accent,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        tr('Nhập liên kết', 'Import link'),
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: p.textPrimary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                onTap: () => showCreatePlaylistDialog(context, state),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: p.accent,
                                    borderRadius: BorderRadius.circular(999),
                                    boxShadow: p.accentGlowShadows,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        CupertinoIcons.add,
                                        size: 14,
                                        color: p.accentContrast,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        tr('Tạo danh sách', 'New playlist'),
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w800,
                                          color: p.accentContrast,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: hPad),
                    child: GlassContainer(
                      borderRadius: 14,
                      padding: const EdgeInsets.all(4),
                      child: Row(
                        children: [
                          _segBtn(context, 0, tr('Thư viện của bạn', 'Your Library')),
                          _segBtn(context, 1, tr('Thống kê nghe nhạc', 'Listening Stats')),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Expanded(
                    child: _segment == 0
                        ? _buildLibraryTab(context, state, hPad, isWide)
                        : _StatsSubView(
                            records: state.playRecords,
                            hPad: hPad,
                            isWide: isWide,
                          ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _segBtn(BuildContext context, int index, String label) {
    final p = context.palette;
    final active = _segment == index;
    return Expanded(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () => setState(() => _segment = index),
          child: AnimatedContainer(
            duration: kMicroDuration,
            curve: kMicroCurve,
            padding: const EdgeInsets.symmetric(vertical: 9),
            decoration: BoxDecoration(
              color:
                  active ? p.accent.withValues(alpha: 0.2) : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: active
                    ? p.accent.withValues(alpha: 0.45)
                    : Colors.transparent,
              ),
            ),
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active ? p.accent : p.textSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLibraryTab(
    BuildContext context,
    AppState state,
    double hPad,
    bool isWide,
  ) {
    final p = context.palette;
    final totalBytes =
        state.downloads.fold<int>(0, (sum, d) => sum + d.fileSize);
    final totalMb = (totalBytes / (1024 * 1024)).toStringAsFixed(1);

    final likedCard = _BentoHeroCard(
      icon: CupertinoIcons.heart_fill,
      gradientColors: const [Color(0xFF4F46E5), Color(0xFF0EA5E9)],
      title: tr('Bài hát đã thích', 'Liked Songs'),
      subtitle: '${state.likedSongs.length} ${tr('bài hát', 'tracks')}',
      onTap: () => _openCollectionDetail(
        context,
        title: tr('Bài hát đã thích', 'Liked Songs'),
        subtitle:
            '${state.likedSongs.length} ${tr('bài hát đã lưu', 'saved tracks')}',
        tracks: state.likedSongs,
      ),
    );

    final downloadsSubtitle = state.offlineAlbums.isNotEmpty
        ? '${state.offlineAlbums.length} album · ${state.downloads.length} ${tr('bài', 'tracks')} · $totalMb MB'
        : '${state.downloads.length} ${tr('bài hát', 'tracks')} · $totalMb MB';

    final downloadsCard = _BentoHeroCard(
      icon: CupertinoIcons.arrow_down_circle_fill,
      gradientColors: const [Color(0xFF0284C7), Color(0xFF10B981)],
      title: tr('Tải ngoại tuyến', 'Offline Downloads'),
      subtitle: downloadsSubtitle,
      onTap: () => _openDownloadsDetail(context),
    );

    final importPlatformCard = GestureDetector(
      onTap: () => showPlaylistImportSheet(context, state),
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: p.isLight
                ? [const Color(0xFFF8FAFC), const Color(0xFFEEF6FF)]
                : [const Color(0xFF161D2B), const Color(0xFF0E131D)],
          ),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: p.accent.withValues(alpha: 0.38),
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: p.accent.withValues(alpha: p.isLight ? 0.10 : 0.16),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: 2.2,
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Color(0xFF1DB954),
                      Color(0xFFFF2D55),
                      Color(0xFFFF5500),
                    ],
                  ),
                ),
              ),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF1DB954), Color(0xFF0EA5E9)],
                        ),
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFF0EA5E9)
                                .withValues(alpha: 0.35),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: const Icon(
                        CupertinoIcons.link,
                        color: Colors.white,
                        size: 21,
                      ),
                    ),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tr(
                              'Nhập Playlist từ liên kết',
                              'Import Playlist by Link',
                            ),
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.2,
                              color: p.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              _PlatformDotBadge(
                                label: 'Spotify',
                                dotColor: const Color(0xFF1DB954),
                              ),
                              _PlatformDotBadge(
                                label: 'YouTube',
                                dotColor: const Color(0xFFFF2D55),
                              ),
                              _PlatformDotBadge(
                                label: 'SoundCloud',
                                dotColor: const Color(0xFFFF5500),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: p.accent,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        tr('Nhập', 'Import'),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: p.accentContrast,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return ListView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 150),
      children: [
        Row(
          children: [
            Expanded(child: likedCard),
            const SizedBox(width: 10),
            Expanded(child: downloadsCard),
          ],
        ),
        const SizedBox(height: 12),
        importPlatformCard,
        if (state.followedArtists.isNotEmpty) ...[
          const SizedBox(height: 22),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Nghệ sĩ đang theo dõi',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                  color: p.textPrimary,
                ),
              ),
              Text(
                '${state.followedArtists.length} nghệ sĩ',
                style: TextStyle(fontSize: 12, color: p.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 108,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: state.followedArtists.length,
              separatorBuilder: (_, __) => const SizedBox(width: 14),
              itemBuilder: (_, idx) {
                final artist = state.followedArtists[idx];
                return GestureDetector(
                  onTap: () => openArtistProfileScreen(
                    context,
                    artistName: artist.name,
                    browseId: artist.id.startsWith('UC') ? artist.id : null,
                    initialArtworkUrl: artist.avatar,
                  ),
                  child: SizedBox(
                    width: 76,
                    child: Column(
                      children: [
                        ArtworkImage(
                          url: artist.avatar,
                          size: 70,
                          isCircle: true,
                          memCacheSize: 160,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          artist.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: p.textPrimary,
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
        const SizedBox(height: 24),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Playlist cá nhân',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
                color: p.textPrimary,
              ),
            ),
            Text(
              '${state.customPlaylists.length} playlist',
              style: TextStyle(fontSize: 12, color: p.textSecondary),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (state.customPlaylists.isEmpty)
          GlassContainer(
            borderRadius: 18,
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                Icon(
                  CupertinoIcons.music_albums,
                  size: 34,
                  color: p.accent.withValues(alpha: 0.7),
                ),
                const SizedBox(height: 10),
                Text(
                  'Chưa có playlist cá nhân nào',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Tạo playlist để đồng bộ hai chiều với bản Desktop.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, color: p.textSecondary),
                ),
              ],
            ),
          )
        else
          ...state.customPlaylists.map((pl) {
            final art = pl.artworkUrl ??
                (pl.tracks.isNotEmpty
                    ? pl.tracks.first.artworkUrl
                    : kFallbackArtwork);
            return InteractiveHoverCard(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              onTap: () => _openCollectionDetail(
                context,
                title: pl.name,
                subtitle: '${pl.tracks.length} bài hát',
                tracks: pl.tracks,
                playlistId: pl.id,
              ),
              builder: (_, isHovered) => Row(
                children: [
                  ArtworkImage(url: art, size: 52, borderRadius: 12),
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
                            color: isHovered ? p.accent : p.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${pl.tracks.length} bài hát • ${pl.owner}',
                          style: TextStyle(
                            fontSize: 12,
                            color: p.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                      CupertinoIcons.trash,
                      size: 18,
                      color: p.textSecondary,
                    ),
                    onPressed: () => state.deletePlaylist(pl.id),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  void _openCollectionDetail(
    BuildContext context, {
    required String title,
    required String subtitle,
    required List<Track> tracks,
    String? playlistId,
  }) {
    Navigator.of(context).push(
      CupertinoPageRoute<void>(
        builder: (_) => _TrackCollectionPage(
          title: title,
          subtitle: subtitle,
          playlistId: playlistId,
          initialTracks: tracks,
        ),
      ),
    );
  }

  void _openDownloadsDetail(BuildContext context) {
    Navigator.of(context).push(
      CupertinoPageRoute<void>(
        builder: (_) => const _DownloadsPage(),
      ),
    );
  }
}

class _BentoHeroCard extends StatelessWidget {
  final IconData icon;
  final List<Color> gradientColors;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _BentoHeroCard({
    required this.icon,
    required this.gradientColors,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final primary = gradientColors.first;
    final secondary = gradientColors.last;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              primary.withValues(alpha: p.isLight ? 0.14 : 0.22),
              secondary.withValues(alpha: p.isLight ? 0.06 : 0.10),
            ],
          ),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: secondary.withValues(alpha: 0.30),
            width: 0.9,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: gradientColors,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: secondary.withValues(alpha: 0.32),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Icon(icon, color: Colors.white, size: 19),
                ),
                Icon(
                  CupertinoIcons.chevron_right,
                  size: 14,
                  color: p.textSecondary,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.2,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: p.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlatformDotBadge extends StatelessWidget {
  final String label;
  final Color dotColor;

  const _PlatformDotBadge({
    required this.label,
    required this.dotColor,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: dotColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: dotColor.withValues(alpha: 0.35),
          width: 0.7,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(
              color: dotColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: p.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _TrackCollectionPage extends ConsumerWidget {
  final String title;
  final String subtitle;
  final String? playlistId;
  final List<Track> initialTracks;

  const _TrackCollectionPage({
    required this.title,
    required this.subtitle,
    required this.initialTracks,
    this.playlistId,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);

    final List<Track> tracks;
    if (playlistId != null) {
      final pl = state.customPlaylists
          .where((e) => e.id == playlistId)
          .firstOrNull;
      tracks = pl?.tracks ?? const [];
    } else {
      tracks = state.likedSongs;
    }

    return Scaffold(
      backgroundColor: p.canvas,
      appBar: AppBar(
        title: Text(
          title,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 17,
            color: p.textPrimary,
          ),
        ),
        actions: [
          if (tracks.isNotEmpty) ...[
            IconButton(
              tooltip: 'Tải toàn bộ offline',
              onPressed: () {
                final id = playlistId ?? 'col-${title.hashCode.abs()}';
                state.downloadFullAlbum(
                  albumId: id,
                  albumTitle: title,
                  coverUrl: tracks.first.artworkUrl,
                  artist: 'Playlist',
                  tracks: tracks,
                );
              },
              icon: Icon(
                CupertinoIcons.arrow_down_circle,
                size: 20,
                color: p.accent,
              ),
            ),
            TextButton.icon(
              onPressed: () =>
                  state.playTrack(tracks.first, contextQueue: tracks),
              icon: Icon(CupertinoIcons.play_fill, size: 14, color: p.accent),
              label: Text(
                'Phát tất cả',
                style: TextStyle(color: p.accent, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ],
      ),
      body: AmbientStudioBackdrop(
        child: ResponsiveCenter(
          child: tracks.isEmpty
              ? Center(
                  child: Text(
                    'Chưa có bài hát nào trong danh sách này.',
                    style: TextStyle(color: p.textSecondary, fontSize: 14),
                  ),
                )
              : ListView.builder(
                  itemExtent: 68.0,
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
                  itemCount: tracks.length,
                  itemBuilder: (_, idx) {
                    final t = tracks[idx];
                    return TrackTile(
                      track: t,
                      contextQueue: tracks,
                      onTapOverride: () {
                        state.playTrack(t, contextQueue: tracks);
                        openNowPlayingSheet(context);
                      },
                      trailing: playlistId != null
                          ? IconButton(
                              icon: Icon(
                                CupertinoIcons.minus_circle,
                                size: 19,
                                color: p.textSecondary,
                              ),
                              onPressed: () => state.removeTrackFromPlaylist(
                                playlistId!,
                                t.id,
                              ),
                            )
                          : null,
                    );
                  },
                ),
        ),
      ),
    );
  }
}

class _DownloadsPage extends ConsumerWidget {
  const _DownloadsPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);
    final tracks = state.downloads.map((d) => d.track).toList();

    return Scaffold(
      backgroundColor: p.canvas,
      appBar: AppBar(
        title: Text(
          'Downloads (Ngoại tuyến)',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 17,
            color: p.textPrimary,
          ),
        ),
        actions: [
          if (tracks.isNotEmpty)
            TextButton.icon(
              onPressed: () =>
                  state.playTrack(tracks.first, contextQueue: tracks),
              icon: Icon(CupertinoIcons.play_fill, size: 14, color: p.accent),
              label: Text(
                'Phát tất cả',
                style: TextStyle(color: p.accent, fontWeight: FontWeight.w700),
              ),
            ),
        ],
      ),
      body: AmbientStudioBackdrop(
        child: ResponsiveCenter(
          child: state.downloads.isEmpty && state.offlineAlbums.isEmpty
              ? Center(
                  child: Text(
                    'Chưa có bài hát hoặc album nào được tải xuống ngoại tuyến.',
                    style: TextStyle(color: p.textSecondary, fontSize: 14),
                  ),
                )
              : ListView(
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
                  children: [
                    if (state.offlineAlbums.isNotEmpty) ...[
                      Text(
                        'Album đã tải (${state.offlineAlbums.length})',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                          color: p.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      ...state.offlineAlbums.map((album) {
                        final availableTracks =
                            state.getOfflineAlbumTracks(album);
                        final localArt = album.artworkLocalPath;
                        final hasLocalArt =
                            localArt != null && File(localArt).existsSync();
                        return InteractiveHoverCard(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          onTap: () => openAlbumDetailScreen(
                            context,
                            offlineAlbum: album,
                          ),
                          builder: (_, __) => Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: hasLocalArt
                                    ? Image.file(
                                        File(localArt),
                                        width: 54,
                                        height: 54,
                                        fit: BoxFit.cover,
                                      )
                                    : ArtworkImage(
                                        url: album.artworkUrl,
                                        size: 54,
                                        borderRadius: 10,
                                        memCacheSize: 140,
                                      ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      album.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w700,
                                        color: p.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${album.artist} • ${availableTracks.length} bài ngoại tuyến',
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
                              IconButton(
                                icon: const Icon(
                                  CupertinoIcons.trash,
                                  size: 18,
                                  color: Colors.redAccent,
                                ),
                                onPressed: () =>
                                    state.deleteOfflineAlbum(album.albumId),
                              ),
                            ],
                          ),
                        );
                      }),
                      const SizedBox(height: 18),
                    ],
                    if (state.downloads.isNotEmpty) ...[
                      Text(
                        'Bài hát đã tải (${state.downloads.length})',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                          color: p.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      ...state.downloads.map((rec) {
                        final mb =
                            (rec.fileSize / (1024 * 1024)).toStringAsFixed(1);
                        return TrackTile(
                          track: rec.track,
                          contextQueue: tracks,
                          onTapOverride: () {
                            state.playTrack(rec.track, contextQueue: tracks);
                            openNowPlayingSheet(context);
                          },
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '$mb MB',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: p.textSecondary,
                                ),
                              ),
                              IconButton(
                                icon: const Icon(
                                  CupertinoIcons.trash,
                                  size: 18,
                                  color: Colors.redAccent,
                                ),
                                onPressed: () =>
                                    state.deleteDownload(rec.track.id),
                              ),
                            ],
                          ),
                        );
                      }),
                    ],
                  ],
                ),
        ),
      ),
    );
  }
}

class _StatsSubView extends StatefulWidget {
  final List<PlayHistoryRecord> records;
  final double hPad;
  final bool isWide;

  const _StatsSubView({
    required this.records,
    required this.hPad,
    required this.isWide,
  });

  @override
  State<_StatsSubView> createState() => _StatsSubViewState();
}

class _StatsSubViewState extends State<_StatsSubView> {
  String _range = '7d';

  String _formatMinutes(int totalSeconds) {
    final mins = (totalSeconds / 60).round();
    if (mins < 60) return '$mins phút';
    final hrs = mins ~/ 60;
    final rem = mins % 60;
    return '${hrs}g ${rem}p';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final now = DateTime.now().millisecondsSinceEpoch;
    final cutoff = _range == '7d'
        ? now - 7 * 86400000
        : (_range == '30d' ? now - 30 * 86400000 : 0);

    final filtered =
        widget.records.where((r) => r.playedAt >= cutoff).toList();

    final totalSeconds =
        filtered.fold<int>(0, (acc, r) => acc + r.durationListened);
    final trackCounts = <String, ({PlayHistoryRecord rec, int plays})>{};
    final artistCounts = <String, ({String name, String art, int plays})>{};
    final albumSet = <String>{};
    final hourCounts = List<int>.filled(24, 0);
    final weekdayCounts = List<int>.filled(7, 0);

    for (final r in filtered) {
      final exT = trackCounts[r.trackId];
      trackCounts[r.trackId] = (rec: r, plays: (exT?.plays ?? 0) + 1);

      final primaryArtist = r.artist.split(',').first.trim();
      final aKey = primaryArtist.toLowerCase();
      final exA = artistCounts[aKey];
      artistCounts[aKey] = (
        name: primaryArtist,
        art: exA?.art ?? r.artworkUrl,
        plays: (exA?.plays ?? 0) + 1,
      );

      if (r.album.isNotEmpty) albumSet.add(r.album.toLowerCase());
      final dt = DateTime.fromMillisecondsSinceEpoch(r.playedAt);
      hourCounts[dt.hour]++;
      final vnIdx = dt.weekday - 1;
      if (vnIdx >= 0 && vnIdx < 7) weekdayCounts[vnIdx]++;
    }

    final topTracks = trackCounts.values.toList()
      ..sort((a, b) => b.plays.compareTo(a.plays));
    final topArtists = artistCounts.values.toList()
      ..sort((a, b) => b.plays.compareTo(a.plays));

    int busiestHour = 0;
    int maxHourCount = 1;
    for (int h = 0; h < 24; h++) {
      if (hourCounts[h] > hourCounts[busiestHour]) busiestHour = h;
      if (hourCounts[h] > maxHourCount) maxHourCount = hourCounts[h];
    }
    final maxWeekday = weekdayCounts.fold<int>(1, max);
    const weekdayLabels = ['T2', 'T3', 'T4', 'T5', 'T6', 'T7', 'CN'];

    return ListView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.fromLTRB(widget.hPad, 4, widget.hPad, 150),
      children: [
        GestureDetector(
          onTap: () => openWrappedStoryScreen(context),
          child: Container(
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF0A84FF), Color(0xFF5E5CE6)],
              ),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              children: [
                const Icon(
                  CupertinoIcons.sparkles,
                  size: 22,
                  color: Colors.white,
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Wrapped của bạn đã sẵn sàng',
                        style: TextStyle(
                          fontFamily: AppleTypography.displayFont,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                      Text(
                        'Xem tổng kết gu âm nhạc & lưu ảnh HD',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  CupertinoIcons.chevron_forward,
                  size: 16,
                  color: Colors.white.withValues(alpha: 0.85),
                ),
              ],
            ),
          ),
        ),
        Wrap(
          spacing: 8,
          children: [
            ('7d', '7 ngày'),
            ('30d', '30 ngày'),
            ('all', 'Tất cả'),
          ].map((item) {
            return InteractiveFilterChip(
              label: item.$2,
              selected: _range == item.$1,
              onTap: () => setState(() => _range = item.$1),
            );
          }).toList(),
        ),
        const SizedBox(height: 16),
        GridView.count(
          crossAxisCount: widget.isWide ? 4 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: widget.isWide ? 1.8 : 1.85,
          children: [
            _statCard(context, 'Thời gian nghe', _formatMinutes(totalSeconds),
                CupertinoIcons.clock_fill),
            _statCard(context, 'Lượt phát', '${filtered.length}',
                CupertinoIcons.play_circle_fill),
            _statCard(context, 'Nghệ sĩ', '${artistCounts.length}',
                CupertinoIcons.person_2_fill),
            _statCard(context, 'Album', '${albumSet.length}',
                CupertinoIcons.music_albums_fill),
          ],
        ),
        const SizedBox(height: 16),
        GenreMultiRingChart(records: filtered),
        const SizedBox(height: 16),
        GlassContainer(
          borderRadius: 20,
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Đồng hồ thói quen nghe nhạc',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                    ),
                  ),
                  Text(
                    'Cao điểm: ${busiestHour}h',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: p.accent,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Center(
                child: SizedBox(
                  width: 176,
                  height: 176,
                  child: CustomPaint(
                    painter: _HabitClockPainter(
                      hourCounts: hourCounts,
                      maxCount: maxHourCount,
                      busiestHour: busiestHour,
                      accent: p.accent,
                      baseColor: p.textPrimary,
                    ),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${busiestHour}h',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: p.textPrimary,
                            ),
                          ),
                          Text(
                            'cao điểm',
                            style: TextStyle(
                              fontSize: 10.5,
                              color: p.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        GlassContainer(
          borderRadius: 20,
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Khoảng thời gian trong tuần',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 14),
              ...List.generate(7, (idx) {
                final count = weekdayCounts[idx];
                final pct = count / maxWeekday;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 9),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 28,
                        child: Text(
                          weekdayLabels[idx],
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: p.textSecondary,
                          ),
                        ),
                      ),
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: Container(
                            height: 9,
                            color: p.card,
                            alignment: Alignment.centerLeft,
                            child: FractionallySizedBox(
                              widthFactor: count > 0 ? max(0.08, pct) : 0,
                              child: Container(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [p.textPrimary, p.accent],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 24,
                        child: Text(
                          '$count',
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ),
        ),
        if (topTracks.isNotEmpty) ...[
          const SizedBox(height: 14),
          GlassContainer(
            borderRadius: 20,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Bài hát nghe nhiều nhất',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                ...topTracks.take(5).map((item) {
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: ArtworkImage(
                      url: item.rec.artworkUrl,
                      size: 44,
                      borderRadius: 10,
                    ),
                    title: Text(
                      item.rec.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: p.textPrimary,
                      ),
                    ),
                    subtitle: Text(
                      item.rec.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: p.textSecondary),
                    ),
                    trailing: Text(
                      '${item.plays} lượt',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: p.accent,
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        ],
        if (topArtists.isNotEmpty) ...[
          const SizedBox(height: 14),
          GlassContainer(
            borderRadius: 20,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Nghệ sĩ nghe nhiều nhất',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                ...topArtists.take(5).map((a) {
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: ArtworkImage(url: a.art, size: 42, isCircle: true),
                    title: Text(
                      a.name,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: p.textPrimary,
                      ),
                    ),
                    trailing: Text(
                      '${a.plays} lượt',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: p.accent,
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _statCard(
    BuildContext context,
    String label,
    String value,
    IconData icon,
  ) {
    final p = context.palette;
    return GlassContainer(
      borderRadius: 16,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: p.accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: p.textSecondary),
                ),
              ),
            ],
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
              color: p.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _HabitClockPainter extends CustomPainter {
  final List<int> hourCounts;
  final int maxCount;
  final int busiestHour;
  final Color accent;
  final Color baseColor;

  _HabitClockPainter({
    required this.hourCounts,
    required this.maxCount,
    required this.busiestHour,
    required this.accent,
    required this.baseColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    const innerR = 28.0;
    final maxOuter = size.width / 2 - 4;

    for (int hour = 0; hour < 24; hour++) {
      final count = hourCounts[hour];
      final intensity = maxCount > 0 ? count / maxCount : 0.0;
      final outerR = innerR + 8 + intensity * (maxOuter - innerR - 8);
      final startRad = ((hour * 15) - 90) * pi / 180;
      final sweepRad = 12.5 * pi / 180;

      final paint = Paint()
        ..style = PaintingStyle.fill
        ..color = hour == busiestHour && count > 0
            ? accent
            : count > 0
                ? baseColor.withValues(alpha: 0.25 + intensity * 0.55)
                : baseColor.withValues(alpha: 0.07);

      final path = Path()
        ..moveTo(
          center.dx + outerR * cos(startRad),
          center.dy + outerR * sin(startRad),
        )
        ..arcTo(
          Rect.fromCircle(center: center, radius: outerR),
          startRad,
          sweepRad,
          false,
        )
        ..lineTo(
          center.dx + innerR * cos(startRad + sweepRad),
          center.dy + innerR * sin(startRad + sweepRad),
        )
        ..arcTo(
          Rect.fromCircle(center: center, radius: innerR),
          startRad + sweepRad,
          -sweepRad,
          false,
        )
        ..close();

      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _HabitClockPainter oldDelegate) => true;
}
