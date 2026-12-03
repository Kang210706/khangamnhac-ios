import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/genre_multi_ring_chart.dart';
import '../widgets/track_widgets.dart';
import 'album_detail_screen.dart';
import 'artist_profile_screen.dart';
import 'wrapped_story_screen.dart';

Future<void> openUserProfileScreen(BuildContext context) {
  return Navigator.of(context).push(
    CupertinoPageRoute<void>(builder: (_) => const UserProfileScreen()),
  );
}

class UserProfileScreen extends ConsumerStatefulWidget {
  const UserProfileScreen({super.key});

  @override
  ConsumerState<UserProfileScreen> createState() => _UserProfileScreenState();
}

class _UserProfileScreenState extends ConsumerState<UserProfileScreen> {
  final ImagePicker _picker = ImagePicker();
  bool _pickingAvatar = false;

  Future<void> _pickAvatar() async {
    if (_pickingAvatar) return;
    HapticFeedback.lightImpact();
    setState(() => _pickingAvatar = true);
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 720,
        maxHeight: 720,
        imageQuality: 88,
      );
      if (picked != null) {
        final docs = await getApplicationDocumentsDirectory();
        final ext = picked.path.contains('.')
            ? picked.path.split('.').last
            : 'jpg';
        final targetPath =
            '${docs.path}/user_avatar_${DateTime.now().millisecondsSinceEpoch}.$ext';
        final saved = await File(picked.path).copy(targetPath);
        final oldPath = ref.read(appStateProvider).userAvatarPath;
        await ref.read(appStateProvider).setUserAvatarPath(saved.path);
        if (oldPath != null && oldPath != saved.path) {
          final oldFile = File(oldPath);
          if (await oldFile.exists()) {
            try {
              await oldFile.delete();
            } catch (_) {}
          }
        }
      }
    } catch (_) {
      if (mounted) {
        ref
            .read(appStateProvider)
            .showNotice('Không thể mở thư viện ảnh trên thiết bị này.');
      }
    } finally {
      if (mounted) setState(() => _pickingAvatar = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isLight = p.isLight;
    final state = ref.watch(appStateProvider);
    final user = state.authUser;
    final avatarPath = state.userAvatarPath;
    final hasLocalAvatar =
        avatarPath != null && avatarPath.isNotEmpty && File(avatarPath).existsSync();
    final displayName = user?.displayName ?? 'Khang Music';
    final bgColor = isLight ? const Color(0xFFF2F2F7) : const Color(0xFF000000);
    final dividerColor = isLight
        ? const Color(0xFFC6C6C8).withValues(alpha: 0.65)
        : const Color(0xFF2C2C2E);
    const appleBlue = Color(0xFF0A84FF);
    final recentGrid = state.history.take(8).toList();

    return Scaffold(
      backgroundColor: bgColor,
      body: SafeArea(
        bottom: false,
        child: CustomScrollView(
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          slivers: [
            SliverAppBar(
              pinned: true,
              backgroundColor: bgColor.withValues(alpha: 0.94),
              elevation: 0,
              scrolledUnderElevation: 0,
              leading: IconButton(
                icon: Icon(
                  CupertinoIcons.chevron_back,
                  color: appleBlue,
                  size: 24,
                ),
                onPressed: () => Navigator.of(context).pop(),
              ),
              title: Text(
                'Tài khoản',
                style: TextStyle(
                  fontFamily: AppleTypography.displayFont,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary,
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 26),
                child: Column(
                  children: [
                    GestureDetector(
                      onTap: _pickAvatar,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Container(
                            width: 96,
                            height: 96,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: isLight
                                  ? Colors.black.withValues(alpha: 0.06)
                                  : const Color(0xFF1C1C1E),
                              border: Border.all(
                                color: isLight
                                    ? Colors.black.withValues(alpha: 0.10)
                                    : Colors.white.withValues(alpha: 0.16),
                                width: 1.0,
                              ),
                            ),
                            child: ClipOval(
                              child: hasLocalAvatar
                                  ? Image.file(
                                      File(avatarPath),
                                      fit: BoxFit.cover,
                                      width: 96,
                                      height: 96,
                                    )
                                  : Center(
                                      child: Text(
                                        displayName.isNotEmpty
                                            ? displayName[0].toUpperCase()
                                            : 'K',
                                        style: TextStyle(
                                          fontFamily:
                                              AppleTypography.displayFont,
                                          fontSize: 36,
                                          fontWeight: FontWeight.w700,
                                          color: appleBlue,
                                        ),
                                      ),
                                    ),
                            ),
                          ),
                          Positioned(
                            right: -2,
                            bottom: -2,
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: appleBlue,
                                border: Border.all(color: bgColor, width: 2.2),
                              ),
                              child: _pickingAvatar
                                  ? const CupertinoActivityIndicator(
                                      radius: 7,
                                      color: Colors.white,
                                    )
                                  : const Icon(
                                      CupertinoIcons.camera_fill,
                                      size: 14,
                                      color: Colors.white,
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      displayName,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: AppleTypography.displayFont,
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      user != null
                          ? '${user.email} • Đã đồng bộ Cloud'
                          : 'Chạm ảnh đại diện để thay đổi',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: p.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Column(
                children: [
                  Divider(height: 0.5, thickness: 0.5, color: dividerColor),
                  _AppleLibraryRow(
                    icon: CupertinoIcons.heart_fill,
                    iconColor: appleBlue,
                    title: 'Bài hát đã thích',
                    count: '${state.likedSongs.length}',
                    dividerColor: dividerColor,
                    onTap: () => _openTracksSheet(
                      context,
                      title: 'Bài hát đã thích',
                      tracks: state.likedSongs,
                    ),
                  ),
                  _AppleLibraryRow(
                    icon: CupertinoIcons.music_note_list,
                    iconColor: appleBlue,
                    title: 'Playlist của tôi',
                    count: '${state.customPlaylists.length}',
                    dividerColor: dividerColor,
                    onTap: () => _openPlaylistsSheet(
                      context,
                      playlists: state.customPlaylists,
                    ),
                  ),
                  _AppleLibraryRow(
                    icon: CupertinoIcons.person_2_fill,
                    iconColor: appleBlue,
                    title: 'Nghệ sĩ đang theo dõi',
                    count: '${state.followedArtists.length}',
                    dividerColor: dividerColor,
                    onTap: () => _openArtistsSheet(
                      context,
                      artists: state.followedArtists,
                    ),
                  ),
                  _AppleLibraryRow(
                    icon: CupertinoIcons.arrow_down_circle_fill,
                    iconColor: appleBlue,
                    title: 'Album đã tải xuống',
                    count: '${state.offlineAlbums.length}',
                    dividerColor: dividerColor,
                    onTap: () => _openOfflineAlbumsSheet(
                      context,
                      albums: state.offlineAlbums,
                    ),
                  ),
                  _AppleLibraryRow(
                    icon: CupertinoIcons.sparkles,
                    iconColor: appleBlue,
                    title: 'Wrapped • Tổng kết gu âm nhạc',
                    count: 'Xem',
                    dividerColor: dividerColor,
                    onTap: () => openWrappedStoryScreen(context),
                  ),
                  _AppleLibraryRow(
                    icon: CupertinoIcons.chart_pie_fill,
                    iconColor: appleBlue,
                    title: 'Thống kê gu âm nhạc',
                    count: '${state.playRecords.length}',
                    dividerColor: dividerColor,
                    showDivider: false,
                    onTap: () => _openStatsSheet(
                      context,
                      records: state.playRecords,
                      fallbackTracks: state.history,
                    ),
                  ),
                  Divider(height: 0.5, thickness: 0.5, color: dividerColor),
                ],
              ),
            ),
            if (recentGrid.isNotEmpty) ...[
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 28, 20, 14),
                sliver: SliverToBoxAdapter(
                  child: Text(
                    'Nghe gần đây',
                    style: TextStyle(
                      fontFamily: AppleTypography.displayFont,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.4,
                      color: p.textPrimary,
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 48),
                sliver: SliverGrid(
                  delegate: SliverChildBuilderDelegate(
                    (_, idx) {
                      final track = recentGrid[idx];
                      return GestureDetector(
                        onTap: () {
                          HapticFeedback.lightImpact();
                          ref.read(appStateProvider).playTrack(
                                track,
                                contextQueue: state.history,
                              );
                        },
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AspectRatio(
                              aspectRatio: 1,
                              child: LayoutBuilder(
                                builder: (_, box) => ArtworkImage(
                                  url: track.artworkUrl,
                                  size: box.maxWidth,
                                  borderRadius: 10,
                                  memCacheSize: 420,
                                ),
                              ),
                            ),
                            const SizedBox(height: 7),
                            Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: p.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 1),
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
                      );
                    },
                    childCount: recentGrid.length,
                  ),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: 16,
                    crossAxisSpacing: 14,
                    childAspectRatio: 0.78,
                  ),
                ),
              ),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 48)),
          ],
        ),
      ),
    );
  }

  void _openStatsSheet(
    BuildContext context, {
    required List<PlayHistoryRecord> records,
    required List<Track> fallbackTracks,
  }) {
    final p = context.palette;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: p.panel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 4.5,
              decoration: BoxDecoration(
                color: p.textSecondary.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            const SizedBox(height: 16),
            GenreMultiRingChart(
              records: records,
              fallbackTracks: fallbackTracks,
            ),
          ],
        ),
      ),
    );
  }

  void _openTracksSheet(
    BuildContext context, {
    required String title,
    required List<Track> tracks,
  }) {
    final p = context.palette;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: p.panel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        maxChildSize: 0.92,
        builder: (_, ctrl) => Column(
          children: [
            const SizedBox(height: 12),
            Text(
              '$title (${tracks.length})',
              style: AppleTypography.sectionTitle(p.textPrimary),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: tracks.isEmpty
                  ? Center(
                      child: Text(
                        'Chưa có bài hát nào.',
                        style: TextStyle(color: p.textSecondary),
                      ),
                    )
                  : ListView.builder(
                      controller: ctrl,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: tracks.length,
                      itemBuilder: (_, i) => TrackTile(
                        track: tracks[i],
                        contextQueue: tracks,
                        appleMusicStyle: true,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  void _openPlaylistsSheet(
    BuildContext context, {
    required List<Playlist> playlists,
  }) {
    final p = context.palette;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: p.panel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => SizedBox(
        height: 420,
        child: Column(
          children: [
            const SizedBox(height: 14),
            Text(
              'Playlist của tôi (${playlists.length})',
              style: AppleTypography.sectionTitle(p.textPrimary),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: playlists.isEmpty
                  ? Center(
                      child: Text(
                        'Bạn chưa tạo playlist nào.',
                        style: TextStyle(color: p.textSecondary),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: playlists.length,
                      itemBuilder: (_, i) {
                        final pl = playlists[i];
                        return ListTile(
                          leading: ArtworkImage(
                            url: pl.artworkUrl ?? kFallbackArtwork,
                            size: 46,
                            borderRadius: 8,
                            memCacheSize: 160,
                          ),
                          title: Text(
                            pl.name,
                            style: TextStyle(
                              color: p.textPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            '${pl.tracks.length} bài hát',
                            style: TextStyle(color: p.textSecondary),
                          ),
                          onTap: () {
                            Navigator.pop(context);
                            if (pl.tracks.isNotEmpty) {
                              ref.read(appStateProvider).playTrack(
                                    pl.tracks.first,
                                    contextQueue: pl.tracks,
                                  );
                            }
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  void _openArtistsSheet(
    BuildContext context, {
    required List<FollowedArtist> artists,
  }) {
    final p = context.palette;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: p.panel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => SizedBox(
        height: 440,
        child: Column(
          children: [
            const SizedBox(height: 14),
            Text(
              'Nghệ sĩ đang theo dõi (${artists.length})',
              style: AppleTypography.sectionTitle(p.textPrimary),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: artists.isEmpty
                  ? Center(
                      child: Text(
                        'Bạn chưa theo dõi nghệ sĩ nào.',
                        style: TextStyle(color: p.textSecondary),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: artists.length,
                      itemBuilder: (_, i) {
                        final a = artists[i];
                        return ListTile(
                          leading: ArtworkImage(
                            url: a.avatar,
                            size: 46,
                            isCircle: true,
                            memCacheSize: 160,
                          ),
                          title: Text(
                            a.name,
                            style: TextStyle(
                              color: p.textPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          trailing: Icon(
                            CupertinoIcons.chevron_forward,
                            size: 16,
                            color: p.textSecondary,
                          ),
                          onTap: () {
                            Navigator.pop(context);
                            openArtistProfileScreen(
                              context,
                              artistName: a.name,
                              browseId: a.id.startsWith('UC') ? a.id : null,
                              initialArtworkUrl: a.avatar,
                            );
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  void _openOfflineAlbumsSheet(
    BuildContext context, {
    required List<OfflineAlbumRecord> albums,
  }) {
    final p = context.palette;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: p.panel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => SizedBox(
        height: 420,
        child: Column(
          children: [
            const SizedBox(height: 14),
            Text(
              'Album đã tải (${albums.length})',
              style: AppleTypography.sectionTitle(p.textPrimary),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: albums.isEmpty
                  ? Center(
                      child: Text(
                        'Chưa có album nào được tải về.',
                        style: TextStyle(color: p.textSecondary),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: albums.length,
                      itemBuilder: (_, i) {
                        final rec = albums[i];
                        return ListTile(
                          leading: ArtworkImage(
                            url: rec.artworkUrl,
                            size: 46,
                            borderRadius: 8,
                            memCacheSize: 160,
                          ),
                          title: Text(
                            rec.title,
                            style: TextStyle(
                              color: p.textPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            '${rec.artist} • ${rec.trackIds.length} bài',
                            style: TextStyle(color: p.textSecondary),
                          ),
                          onTap: () {
                            Navigator.pop(context);
                            openAlbumDetailScreen(
                              context,
                              album: AlbumSummary(
                                id: rec.albumId,
                                title: rec.title,
                                artist: rec.artist,
                                artworkUrl: rec.artworkUrl,
                              ),
                            );
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AppleLibraryRow extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String count;
  final Color dividerColor;
  final bool showDivider;
  final VoidCallback onTap;

  const _AppleLibraryRow({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.count,
    required this.dividerColor,
    this.showDivider = true,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Column(
          children: [
            SizedBox(
              height: 54,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    Icon(icon, size: 22, color: iconColor),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        title,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                    Text(
                      count,
                      style: TextStyle(
                        fontSize: 15,
                        color: p.textSecondary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      CupertinoIcons.chevron_forward,
                      size: 16,
                      color: p.textSecondary.withValues(alpha: 0.55),
                    ),
                  ],
                ),
              ),
            ),
            if (showDivider)
              Divider(
                height: 0.5,
                thickness: 0.5,
                indent: 56,
                color: dividerColor,
              ),
          ],
        ),
      ),
    );
  }
}
