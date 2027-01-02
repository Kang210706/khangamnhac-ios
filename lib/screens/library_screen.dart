import 'dart:io';
import 'dart:math';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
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
import 'listening_history_screen.dart';
import 'now_playing_screen.dart';
import '../services/khang_jam_service.dart';
import 'jam_room_screen.dart';
import 'wrapped_story_screen.dart';

Future<void> openOfflineDownloadsScreen(BuildContext context) {
  return Navigator.of(context).push(
    CupertinoPageRoute<void>(
      builder: (_) => const _DownloadsPage(),
    ),
  );
}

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
                        Expanded(
                          child: Text(
                            tr('Thư viện', 'Library'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppleTypography.largeTitle(p.textPrimary),
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TactileScaleButton(
                              onTap: () => showPlaylistImportSheet(context, state),
                              child: Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: p.card,
                                  shape: BoxShape.circle,
                                  border: Border.all(color: p.border, width: 0.7),
                                ),
                                child: Icon(
                                  CupertinoIcons.link,
                                  size: 16,
                                  color: p.accent,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            TactileScaleButton(
                              onTap: () => showCreatePlaylistDialog(context, state),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 9,
                                ),
                                decoration: BoxDecoration(
                                  color: p.accent,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      CupertinoIcons.add,
                                      size: 15,
                                      color: p.accentContrast,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      tr('Tạo mới', 'New'),
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: p.accentContrast,
                                      ),
                                    ),
                                  ],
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
                    child: SizedBox(
                      width: double.infinity,
                      child: CupertinoSlidingSegmentedControl<int>(
                        groupValue: _segment,
                        backgroundColor: p.panel,
                        thumbColor: p.cardHover,
                        children: {
                          0: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Text(
                              tr('Thư viện của bạn', 'Your Library'),
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: _segment == 0
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: p.textPrimary,
                              ),
                            ),
                          ),
                          1: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Text(
                              tr('Thống kê nghe nhạc', 'Listening Stats'),
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: _segment == 1
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: p.textPrimary,
                              ),
                            ),
                          ),
                        },
                        onValueChanged: (v) {
                          if (v != null) setState(() => _segment = v);
                        },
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
      gradientColors: const [Color(0xFFFA2D48), Color(0xFFFF6B81)],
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
      gradientColors: const [Color(0xFF2C2C2E), Color(0xFF34C759)],
      title: tr('Tải ngoại tuyến', 'Offline Downloads'),
      subtitle: downloadsSubtitle,
      onTap: () => _openDownloadsDetail(context),
    );

    final importPlatformCard = TactileScaleButton(
      pressedScale: 0.985,
      onTap: () => showPlaylistImportSheet(context, state),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: p.panel,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: p.cardHover,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(
                CupertinoIcons.link,
                color: p.textSecondary,
                size: 19,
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
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      _PlatformDotBadge(
                        label: 'Spotify',
                        dotColor: Color(0xFF1DB954),
                      ),
                      _PlatformDotBadge(
                        label: 'YouTube',
                        dotColor: Color(0xFFFF2D55),
                      ),
                      _PlatformDotBadge(
                        label: 'SoundCloud',
                        dotColor: Color(0xFFFF5500),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              CupertinoIcons.chevron_forward,
              size: 16,
              color: p.textSecondary,
            ),
          ],
        ),
      ),
    );

    final historyCount =
        state.history.isNotEmpty ? state.history.length : state.playRecords.length;
    final historySubtitle = state.history.isNotEmpty
        ? '$historyCount ${tr('bài', 'tracks')} · ${state.history.first.title}'
        : (state.playRecords.isNotEmpty
            ? '$historyCount ${tr('bài', 'tracks')} · ${state.playRecords.first.title}'
            : tr('Xem lại bài hát bạn đã nghe gần đây', 'Browse recently played songs'));

    final historyCard = TactileScaleButton(
      pressedScale: 0.985,
      onTap: () => openListeningHistoryScreen(context),
      child: Container(
        key: const Key('library_history_card'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          color: p.panel,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: p.cardHover,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(
                CupertinoIcons.clock,
                color: p.accent,
                size: 20,
              ),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('Lịch sử nghe', 'Listening History'),
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.2,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    historySubtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: p.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              CupertinoIcons.chevron_forward,
              size: 15,
              color: p.textSecondary.withValues(alpha: 0.6),
            ),
          ],
        ),
      ),
    );

    final jamSnap = ref.watch(jamProvider).snapshot;
    final jamConnected = jamSnap.isConnected && jamSnap.roomCode != null;
    final jamCard = TactileScaleButton(
      pressedScale: 0.985,
      onTap: () => openJamRoomScreen(context),
      child: Container(
        key: const Key('library_jam_card'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          color: p.panel,
          borderRadius: BorderRadius.circular(16),
          border: jamConnected
              ? Border.all(
                  color: const Color(0xFF34C759).withValues(alpha: 0.45),
                  width: 0.8,
                )
              : null,
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: jamConnected
                    ? const Color(0xFF34C759).withValues(alpha: 0.16)
                    : p.cardHover,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(
                CupertinoIcons.person_2_fill,
                color: jamConnected ? const Color(0xFF34C759) : p.accent,
                size: 20,
              ),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'Khang Jam',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                          color: p.textPrimary,
                        ),
                      ),
                      if (jamConnected) ...[
                        const SizedBox(width: 7),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF34C759).withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '${jamSnap.roomCode} · ${jamSnap.members.length}',
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF34C759),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    jamConnected
                        ? tr('Đang phát chung cùng phòng', 'Listening together live')
                        : tr(
                            'Nghe nhạc chung đồng bộ với Desktop',
                            'Listen together synced with Desktop',
                          ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: p.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              CupertinoIcons.chevron_forward,
              size: 15,
              color: p.textSecondary.withValues(alpha: 0.6),
            ),
          ],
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
        const SizedBox(height: 10),
        jamCard,
        const SizedBox(height: 10),
        historyCard,
        const SizedBox(height: 10),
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
    openOfflineDownloadsScreen(context);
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
    final secondary = gradientColors.last;
    return TactileScaleButton(
      pressedScale: 0.975,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: p.panel,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: p.border,
            width: 0.7,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(11),
                    color: secondary.withValues(alpha: 0.14),
                    border: Border.all(
                      color: secondary.withValues(alpha: 0.30),
                      width: 0.7,
                    ),
                  ),
                  child: Icon(icon, color: secondary, size: 18),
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
                fontWeight: FontWeight.w700,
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
                fontWeight: FontWeight.w500,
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

class _TrackCollectionPage extends ConsumerStatefulWidget {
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
  ConsumerState<_TrackCollectionPage> createState() =>
      _TrackCollectionPageState();
}

class _TrackCollectionPageState extends ConsumerState<_TrackCollectionPage> {
  final TextEditingController _filterCtrl = TextEditingController();
  String _filterQuery = '';
  bool _isReordering = false;

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickPlaylistCover(AppState state, String playlistId) async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 720,
        maxHeight: 720,
        imageQuality: 88,
      );
      if (picked == null) return;
      final docs = await getApplicationDocumentsDirectory();
      final ext =
          picked.path.contains('.') ? picked.path.split('.').last : 'jpg';
      final target =
          '${docs.path}/pl_cover_${playlistId}_${DateTime.now().millisecondsSinceEpoch}.$ext';
      final saved = await File(picked.path).copy(target);
      state.updatePlaylistArtwork(playlistId, saved.path);
    } catch (_) {
      state.showNotice(tr(
        'Không thể mở thư viện ảnh trên thiết bị này.',
        'Unable to open photo library.',
      ));
    }
  }

  Future<void> _showRenameDialog(
    BuildContext context,
    AppState state,
    String playlistId,
    String currentName,
  ) async {
    final ctrl = TextEditingController(text: currentName);
    await showAppleCenterDialog<void>(
      context: context,
      maxWidth: 330,
      builder: (ctx) {
        final p = ctx.palette;
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('Đổi tên playlist', 'Rename Playlist'),
                style: TextStyle(
                  fontSize: 17.5,
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              CupertinoTextField(
                controller: ctrl,
                autofocus: true,
                placeholder: tr('Tên playlist mới...', 'New playlist name...'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                style: TextStyle(color: p.textPrimary, fontSize: 15),
                decoration: BoxDecoration(
                  color: p.cardHover,
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: Text(
                        tr('Hủy', 'Cancel'),
                        style: TextStyle(color: p.textSecondary),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: p.accent,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(11),
                        ),
                      ),
                      onPressed: () {
                        state.renamePlaylist(playlistId, ctrl.text);
                        Navigator.of(ctx).pop();
                      },
                      child: Text(tr('Lưu', 'Save')),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
    ctrl.dispose();
  }

  Future<void> _showPlaylistEditMenu(
    BuildContext context,
    AppState state,
    String playlistId,
    String currentName,
  ) {
    return showAppleCenterDialog<void>(
      context: context,
      maxWidth: 330,
      builder: (ctx) {
        final p = ctx.palette;
        Widget item(IconData icon, String label, VoidCallback onTap) {
          return Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () {
                Navigator.of(ctx).pop();
                onTap();
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Icon(icon, size: 19, color: p.textSecondary),
                      const SizedBox(width: 14),
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: p.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('Chỉnh sửa playlist', 'Edit Playlist'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 17.5,
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: ColoredBox(
                  color: p.isLight
                      ? Colors.black.withValues(alpha: 0.04)
                      : Colors.white.withValues(alpha: 0.05),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      item(
                        CupertinoIcons.pencil,
                        tr('Đổi tên playlist', 'Rename playlist'),
                        () => _showRenameDialog(
                          context,
                          state,
                          playlistId,
                          currentName,
                        ),
                      ),
                      Divider(height: 0.5, thickness: 0.5, color: p.border),
                      item(
                        CupertinoIcons.photo,
                        tr('Đổi ảnh bìa', 'Change cover image'),
                        () => _pickPlaylistCover(state, playlistId),
                      ),
                      Divider(height: 0.5, thickness: 0.5, color: p.border),
                      item(
                        CupertinoIcons.line_horizontal_3,
                        tr('Sắp xếp thứ tự bài', 'Reorder tracks'),
                        () => setState(() {
                          _filterCtrl.clear();
                          _filterQuery = '';
                          _isReordering = true;
                        }),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);

    final Playlist? currentPlaylist = widget.playlistId != null
        ? state.customPlaylists
            .where((e) => e.id == widget.playlistId)
            .firstOrNull
        : null;
    final List<Track> allTracks =
        widget.playlistId != null ? (currentPlaylist?.tracks ?? const []) : state.likedSongs;
    final displayTitle = currentPlaylist?.name ?? widget.title;

    final q = _filterQuery.trim().toLowerCase();
    final tracks = q.isEmpty
        ? allTracks
        : allTracks
            .where((t) =>
                t.title.toLowerCase().contains(q) ||
                t.artist.toLowerCase().contains(q) ||
                t.album.toLowerCase().contains(q))
            .toList();

    return Scaffold(
      backgroundColor: p.canvas,
      appBar: AppBar(
        title: Text(
          displayTitle,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 17,
            color: p.textPrimary,
          ),
        ),
        actions: [
          if (_isReordering)
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              onPressed: () => setState(() => _isReordering = false),
              child: Text(
                tr('Xong', 'Done'),
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: p.accent,
                ),
              ),
            )
          else ...[
            if (widget.playlistId != null)
              IconButton(
                tooltip: tr('Chỉnh sửa playlist', 'Edit playlist'),
                onPressed: () => _showPlaylistEditMenu(
                  context,
                  state,
                  widget.playlistId!,
                  displayTitle,
                ),
                icon: Icon(
                  CupertinoIcons.ellipsis_circle,
                  size: 21,
                  color: p.textPrimary,
                ),
              ),
            if (allTracks.isNotEmpty) ...[
              IconButton(
                tooltip: 'Tải toàn bộ offline',
                onPressed: () {
                  final id =
                      widget.playlistId ?? 'col-${displayTitle.hashCode.abs()}';
                  state.downloadFullAlbum(
                    albumId: id,
                    albumTitle: displayTitle,
                    coverUrl: allTracks.first.artworkUrl,
                    artist: 'Playlist',
                    tracks: allTracks,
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
                    state.playTrack(allTracks.first, contextQueue: allTracks),
                icon: Icon(CupertinoIcons.play_fill, size: 14, color: p.accent),
                label: Text(
                  tr('Phát tất cả', 'Play All'),
                  style: TextStyle(
                    color: p.accent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
      body: AmbientStudioBackdrop(
        child: ResponsiveCenter(
          child: Column(
            children: [
              if (allTracks.isNotEmpty && !_isReordering)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: CupertinoSearchTextField(
                    key: const Key('collection_filter_field'),
                    controller: _filterCtrl,
                    placeholder:
                        tr('Tìm nhanh trong danh sách...', 'Filter tracks...'),
                    backgroundColor: p.panel,
                    style: TextStyle(color: p.textPrimary, fontSize: 14.5),
                    placeholderStyle:
                        TextStyle(color: p.textSecondary, fontSize: 14),
                    itemColor: p.textSecondary,
                    borderRadius: BorderRadius.circular(12),
                    onChanged: (v) => setState(() => _filterQuery = v),
                  ),
                ),
              Expanded(
                child: tracks.isEmpty
                    ? Center(
                        child: Text(
                          q.isNotEmpty
                              ? tr('Không có bài hát khớp từ khóa.',
                                  'No matching songs.')
                              : tr('Chưa có bài hát nào trong danh sách này.',
                                  'No songs in this list yet.'),
                          style: TextStyle(color: p.textSecondary, fontSize: 14),
                        ),
                      )
                    : (_isReordering && widget.playlistId != null
                        ? ReorderableListView.builder(
                            buildDefaultDragHandles: false,
                            physics: const BouncingScrollPhysics(
                              parent: AlwaysScrollableScrollPhysics(),
                            ),
                            padding: const EdgeInsets.fromLTRB(8, 4, 12, 120),
                            itemCount: allTracks.length,
                            onReorder: (oldIndex, newIndex) {
                              HapticFeedback.selectionClick();
                              state.reorderPlaylistTracks(
                                widget.playlistId!,
                                oldIndex,
                                newIndex,
                              );
                            },
                            itemBuilder: (_, idx) {
                              final t = allTracks[idx];
                              return Material(
                                key: ValueKey('pl_reorder_${t.id}_$idx'),
                                color: Colors.transparent,
                                child: Row(
                                  children: [
                                    ReorderableDragStartListener(
                                      index: idx,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 14,
                                        ),
                                        child: Icon(
                                          CupertinoIcons.line_horizontal_3,
                                          size: 18,
                                          color: p.textSecondary,
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: TrackTile(
                                        track: t,
                                        contextQueue: allTracks,
                                        appleMusicStyle: true,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          )
                        : ListView.builder(
                            itemExtent: 68.0,
                            physics: const BouncingScrollPhysics(
                              parent: AlwaysScrollableScrollPhysics(),
                            ),
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 120),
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
                                trailing: widget.playlistId != null
                                    ? IconButton(
                                        icon: Icon(
                                          CupertinoIcons.minus_circle,
                                          size: 19,
                                          color: p.textSecondary,
                                        ),
                                        onPressed: () =>
                                            state.removeTrackFromPlaylist(
                                          widget.playlistId!,
                                          t.id,
                                        ),
                                      )
                                    : null,
                              );
                            },
                          )),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DownloadsPage extends ConsumerStatefulWidget {
  const _DownloadsPage();

  @override
  ConsumerState<_DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends ConsumerState<_DownloadsPage> {
  final TextEditingController _filterCtrl = TextEditingController();
  String _filterQuery = '';

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);
    final q = _filterQuery.trim().toLowerCase();
    final filteredDownloads = q.isEmpty
        ? state.downloads
        : state.downloads
            .where((d) =>
                d.track.title.toLowerCase().contains(q) ||
                d.track.artist.toLowerCase().contains(q) ||
                d.track.album.toLowerCase().contains(q))
            .toList();
    final filteredAlbums = q.isEmpty
        ? state.offlineAlbums
        : state.offlineAlbums
            .where((a) =>
                a.title.toLowerCase().contains(q) ||
                a.artist.toLowerCase().contains(q))
            .toList();
    final tracks = filteredDownloads.map((d) => d.track).toList();
    final hasAny = state.downloads.isNotEmpty || state.offlineAlbums.isNotEmpty;

    return Scaffold(
      backgroundColor: p.canvas,
      appBar: AppBar(
        title: Text(
          tr('Tải ngoại tuyến', 'Offline Downloads'),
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
                tr('Phát tất cả', 'Play All'),
                style: TextStyle(color: p.accent, fontWeight: FontWeight.w700),
              ),
            ),
        ],
      ),
      body: AmbientStudioBackdrop(
        child: ResponsiveCenter(
          child: !hasAny
              ? Center(
                  child: Text(
                    tr('Chưa có bài hát hoặc album nào được tải xuống ngoại tuyến.',
                        'No offline tracks or albums yet.'),
                    style: TextStyle(color: p.textSecondary, fontSize: 14),
                  ),
                )
              : Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: CupertinoSearchTextField(
                        key: const Key('downloads_filter_field'),
                        controller: _filterCtrl,
                        placeholder: tr(
                            'Tìm nhanh bản tải xuống...', 'Filter downloads...'),
                        backgroundColor: p.panel,
                        style: TextStyle(color: p.textPrimary, fontSize: 14.5),
                        placeholderStyle:
                            TextStyle(color: p.textSecondary, fontSize: 14),
                        itemColor: p.textSecondary,
                        borderRadius: BorderRadius.circular(12),
                        onChanged: (v) => setState(() => _filterQuery = v),
                      ),
                    ),
                    Expanded(
                      child: filteredAlbums.isEmpty && filteredDownloads.isEmpty
                          ? Center(
                              child: Text(
                                tr('Không có bản tải khớp từ khóa.',
                                    'No matching downloads.'),
                                style: TextStyle(
                                    color: p.textSecondary, fontSize: 14),
                              ),
                            )
                          : ListView(
                              physics: const BouncingScrollPhysics(
                                parent: AlwaysScrollableScrollPhysics(),
                              ),
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 120),
                              children: [
                                if (filteredAlbums.isNotEmpty) ...[
                                  Text(
                                    'Album đã tải (${filteredAlbums.length})',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.3,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  ...filteredAlbums.map((album) {
                                    final availableTracks =
                                        state.getOfflineAlbumTracks(album);
                                    final localArt = album.artworkLocalPath;
                                    final hasLocalArt = localArt != null &&
                                        File(localArt).existsSync();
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
                                            borderRadius:
                                                BorderRadius.circular(10),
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
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  album.title,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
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
                                                  overflow:
                                                      TextOverflow.ellipsis,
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
                                                state.deleteOfflineAlbum(
                                              album.albumId,
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  }),
                                  const SizedBox(height: 18),
                                ],
                                if (filteredDownloads.isNotEmpty) ...[
                                  Text(
                                    'Bài hát đã tải (${filteredDownloads.length})',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.3,
                                      color: p.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  ...filteredDownloads.map((rec) {
                                    final mb = (rec.fileSize / (1024 * 1024))
                                        .toStringAsFixed(1);
                                    return TrackTile(
                                      track: rec.track,
                                      contextQueue: tracks,
                                      onTapOverride: () {
                                        state.playTrack(
                                          rec.track,
                                          contextQueue: tracks,
                                        );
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
                                            onPressed: () => state
                                                .deleteDownload(rec.track.id),
                                          ),
                                        ],
                                      ),
                                    );
                                  }),
                                ],
                              ],
                            ),
                    ),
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
  bool shouldRepaint(covariant _HabitClockPainter oldDelegate) {
    if (oldDelegate.maxCount != maxCount ||
        oldDelegate.busiestHour != busiestHour ||
        oldDelegate.accent != accent ||
        oldDelegate.baseColor != baseColor ||
        oldDelegate.hourCounts.length != hourCounts.length) {
      return true;
    }
    for (int i = 0; i < hourCounts.length; i++) {
      if (oldDelegate.hourCounts[i] != hourCounts[i]) return true;
    }
    return false;
  }
}
