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
import '../widgets/glass_components.dart';
import '../widgets/track_widgets.dart';
import 'album_detail_screen.dart';
import 'artist_profile_screen.dart';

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
    final state = ref.watch(appStateProvider);
    final user = state.authUser;
    final avatarPath = state.userAvatarPath;
    final hasLocalAvatar =
        avatarPath != null && avatarPath.isNotEmpty && File(avatarPath).existsSync();
    final displayName = user?.displayName ?? 'Người nghe Khang Music';

    return Scaffold(
      backgroundColor: p.canvas,
      body: AmbientStudioBackdrop(
        child: SafeArea(
          bottom: false,
          child: CustomScrollView(
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              SliverAppBar(
                pinned: true,
                backgroundColor: p.canvas.withValues(alpha: 0.9),
                leading: IconButton(
                  icon: Icon(
                    CupertinoIcons.chevron_back,
                    color: p.textPrimary,
                    size: 24,
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                title: Text(
                  'Hồ sơ cá nhân',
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
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 22),
                  child: Column(
                    children: [
                      GestureDetector(
                        onTap: _pickAvatar,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Container(
                              width: 108,
                              height: 108,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: p.accent.withValues(alpha: 0.16),
                                border: Border.all(
                                  color: p.accent.withValues(alpha: 0.55),
                                  width: 2.2,
                                ),
                              ),
                              child: ClipOval(
                                child: hasLocalAvatar
                                    ? Image.file(
                                        File(avatarPath),
                                        fit: BoxFit.cover,
                                        width: 108,
                                        height: 108,
                                      )
                                    : Center(
                                        child: Text(
                                          displayName.isNotEmpty
                                              ? displayName[0].toUpperCase()
                                              : 'K',
                                          style: TextStyle(
                                            fontFamily:
                                                AppleTypography.displayFont,
                                            fontSize: 40,
                                            fontWeight: FontWeight.w800,
                                            color: p.accent,
                                          ),
                                        ),
                                      ),
                              ),
                            ),
                            Positioned(
                              right: -2,
                              bottom: 0,
                              child: Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: p.accent,
                                  border: Border.all(
                                    color: p.canvas,
                                    width: 2.5,
                                  ),
                                ),
                                child: _pickingAvatar
                                    ? CupertinoActivityIndicator(
                                        radius: 8,
                                        color: p.accentContrast,
                                      )
                                    : Icon(
                                        CupertinoIcons.camera_fill,
                                        size: 16,
                                        color: p.accentContrast,
                                      ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        displayName,
                        style: TextStyle(
                          fontFamily: AppleTypography.displayFont,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                          color: p.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        user != null
                            ? '${user.email} • Đã kết nối Khang Cloud'
                            : 'Chế độ cục bộ • Chạm ảnh để đổi Avatar',
                        style: TextStyle(
                          fontSize: 13,
                          color: p.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: p.textPrimary,
                          side: BorderSide(color: p.border),
                          backgroundColor: p.card,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 9,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                        onPressed: _pickAvatar,
                        icon: Icon(
                          CupertinoIcons.photo_fill,
                          size: 15,
                          color: p.accent,
                        ),
                        label: const Text(
                          'Đổi ảnh đại diện',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                sliver: SliverGrid.count(
                  crossAxisCount: 2,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 2.35,
                  children: [
                    _QuickStatCard(
                      icon: CupertinoIcons.heart_fill,
                      color: const Color(0xFFFF375F),
                      label: 'Bài hát đã thích',
                      count: '${state.likedSongs.length} bài',
                      onTap: () => _openTracksSheet(
                        context,
                        title: 'Bài hát đã thích',
                        tracks: state.likedSongs,
                      ),
                    ),
                    _QuickStatCard(
                      icon: CupertinoIcons.music_note_list,
                      color: const Color(0xFF38BDF8),
                      label: 'Playlist của tôi',
                      count: '${state.customPlaylists.length} playlist',
                      onTap: () => _openPlaylistsSheet(
                        context,
                        playlists: state.customPlaylists,
                      ),
                    ),
                    _QuickStatCard(
                      icon: CupertinoIcons.person_2_fill,
                      color: const Color(0xFFAF52DE),
                      label: 'Đang theo dõi',
                      count: '${state.followedArtists.length} nghệ sĩ',
                      onTap: () => _openArtistsSheet(
                        context,
                        artists: state.followedArtists,
                      ),
                    ),
                    _QuickStatCard(
                      icon: CupertinoIcons.arrow_down_circle_fill,
                      color: const Color(0xFF30D158),
                      label: 'Album đã tải',
                      count: '${state.offlineAlbums.length} album',
                      onTap: () => _openOfflineAlbumsSheet(
                        context,
                        albums: state.offlineAlbums,
                      ),
                    ),
                  ],
                ),
              ),
              if (state.followedArtists.isNotEmpty) ...[
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(18, 24, 18, 12),
                  sliver: SliverToBoxAdapter(
                    child: Text(
                      'Nghệ sĩ đang theo dõi',
                      style: AppleTypography.sectionTitle(p.textPrimary),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  sliver: SliverToBoxAdapter(
                    child: SizedBox(
                      height: 112,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        physics: const BouncingScrollPhysics(),
                        itemCount: state.followedArtists.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 14),
                        itemBuilder: (_, idx) {
                          final artist = state.followedArtists[idx];
                          return GestureDetector(
                            onTap: () {
                              HapticFeedback.lightImpact();
                              openArtistProfileScreen(
                                context,
                                artistName: artist.name,
                                browseId: artist.id.startsWith('UC')
                                    ? artist.id
                                    : null,
                                initialArtworkUrl: artist.avatar,
                              );
                            },
                            child: SizedBox(
                              width: 78,
                              child: Column(
                                children: [
                                  ArtworkImage(
                                    url: artist.avatar,
                                    size: 72,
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
                  ),
                ),
              ],
              if (state.history.isNotEmpty) ...[
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(18, 20, 18, 10),
                  sliver: SliverToBoxAdapter(
                    child: Text(
                      'Lịch sử nghe gần đây',
                      style: AppleTypography.sectionTitle(p.textPrimary),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 32),
                  sliver: SliverList.separated(
                    itemCount: state.history.take(12).length,
                    separatorBuilder: (_, __) => Divider(
                      height: 0.5,
                      thickness: 0.5,
                      indent: 74,
                      color: p.border,
                    ),
                    itemBuilder: (_, idx) => TrackTile(
                      track: state.history[idx],
                      contextQueue: state.history,
                      appleMusicStyle: true,
                    ),
                  ),
                ),
              ],
              const SliverToBoxAdapter(child: SizedBox(height: 90)),
            ],
          ),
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

class _QuickStatCard extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String count;
  final VoidCallback onTap;

  const _QuickStatCard({
    required this.icon,
    required this.color,
    required this.label,
    required this.count,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
        decoration: BoxDecoration(
          color: p.card,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: p.border),
        ),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 18, color: color),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                    ),
                  ),
                  Text(
                    count,
                    style: TextStyle(fontSize: 11.5, color: p.textSecondary),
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
