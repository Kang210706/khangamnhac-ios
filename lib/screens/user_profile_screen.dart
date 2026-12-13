import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/privacy_legal_texts.dart';
import '../widgets/genre_multi_ring_chart.dart';
import '../widgets/glass_components.dart';
import '../widgets/privacy_policy_sheet.dart';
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
  bool _withdrawingConsent = false;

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
        ref.read(appStateProvider).showNotice(
              tr(
                'Không thể mở thư viện ảnh trên thiết bị này.',
                'Unable to open photo library on this device.',
              ),
            );
      }
    } finally {
      if (mounted) setState(() => _pickingAvatar = false);
    }
  }

  Future<void> _openSupportEmail() async {
    HapticFeedback.selectionClick();
    final uri = Uri(
      scheme: 'mailto',
      path: kPrivacySupportEmail,
      queryParameters: const {
        'subject': '[Khang Music] Hỗ trợ & Quyền dữ liệu cá nhân',
      },
    );
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (ok) return;
    } catch (_) {}
    await Clipboard.setData(const ClipboardData(text: kPrivacySupportEmail));
    if (!mounted) return;
    ref.read(appStateProvider).showNotice(
          tr(
            'Đã sao chép email hỗ trợ: $kPrivacySupportEmail',
            'Copied support email: $kPrivacySupportEmail',
          ),
        );
  }

  Future<void> _confirmWithdrawAndDelete(AppState state) async {
    if (_withdrawingConsent) return;
    HapticFeedback.mediumImpact();
    final p = context.palette;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: p.border),
        ),
        title: Text(
          tr(
            'Rút lại đồng ý & Xóa dữ liệu đám mây?',
            'Withdraw Consent & Delete Cloud Data?',
          ),
          style: TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w700,
            color: p.textPrimary,
          ),
        ),
        content: Text(
          tr(
            'Thao tác này sẽ xóa toàn bộ dữ liệu của bạn trong bảng user_library và play_history trên Supabase, hủy trạng thái đồng ý cục bộ và đăng xuất.\n\nLưu ý theo Điều 5 Nghị định 356/2025/NĐ-CP: rút lại đồng ý không có hiệu lực hồi tố.',
            'This deletes your records in user_library and play_history on Supabase, clears local consent, and signs out.\n\nNote under Art. 5 Decree 356/2025/NĐ-CP: withdrawal is not retroactive.',
          ),
          style: TextStyle(fontSize: 13, height: 1.45, color: p.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              tr('Hủy', 'Cancel'),
              style: TextStyle(color: p.textSecondary),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              tr('Xóa & Rút đồng ý', 'Delete & Withdraw'),
              style: const TextStyle(
                color: Color(0xFFFF453A),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _withdrawingConsent = true);
    try {
      await state.withdrawConsentAndDeleteCloudData();
    } finally {
      if (mounted) setState(() => _withdrawingConsent = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);
    final user = state.authUser;
    final avatarPath = state.userAvatarPath;
    final hasLocalAvatar = avatarPath != null &&
        avatarPath.isNotEmpty &&
        File(avatarPath).existsSync();
    final displayName = user?.displayName ?? 'Khang Music';
    final recentGrid = state.history.take(8).toList();

    return Scaffold(
      backgroundColor: p.canvas,
      body: SafeArea(
        bottom: false,
        child: ResponsiveCenter(
          maxWidth: 820,
          child: CustomScrollView(
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              SliverAppBar(
                pinned: true,
                backgroundColor: p.canvas,
                elevation: 0,
                scrolledUnderElevation: 0,
                leading: IconButton(
                  icon: Icon(
                    CupertinoIcons.chevron_back,
                    color: p.accent,
                    size: 24,
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                title: Text(
                  tr('Tài khoản', 'Account'),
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
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
                  child: GlassContainer(
                    borderRadius: 22,
                    gradient: p.cardGradient,
                    borderColor: p.border,
                    borderWidth: 0.9,
                    padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
                    child: Column(
                      children: [
                        GestureDetector(
                          onTap: _pickAvatar,
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Container(
                                width: 92,
                                height: 92,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: p.panel,
                                  border: Border.all(
                                    color: user != null
                                        ? p.accent.withValues(alpha: 0.5)
                                        : p.border,
                                    width: 1.2,
                                  ),
                                ),
                                child: ClipOval(
                                  child: hasLocalAvatar
                                      ? Image.file(
                                          File(avatarPath),
                                          fit: BoxFit.cover,
                                          width: 92,
                                          height: 92,
                                          cacheWidth: 256,
                                          cacheHeight: 256,
                                        )
                                      : Center(
                                          child: Text(
                                            displayName.isNotEmpty
                                                ? displayName[0].toUpperCase()
                                                : 'K',
                                            style: TextStyle(
                                              fontFamily:
                                                  AppleTypography.displayFont,
                                              fontSize: 34,
                                              fontWeight: FontWeight.w800,
                                              color: p.accent,
                                            ),
                                          ),
                                        ),
                                ),
                              ),
                              Positioned(
                                right: -2,
                                bottom: -2,
                                child: Container(
                                  width: 28,
                                  height: 28,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: p.accent,
                                    border:
                                        Border.all(color: p.panel, width: 2),
                                  ),
                                  child: _pickingAvatar
                                      ? CupertinoActivityIndicator(
                                          radius: 7,
                                          color: p.accentContrast,
                                        )
                                      : Icon(
                                          CupertinoIcons.camera_fill,
                                          size: 13,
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
                          textAlign: TextAlign.center,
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
                              ? '${user.email} • ${tr('Đã đồng bộ Cloud', 'Cloud Synced')}'
                              : tr(
                                  'Chạm ảnh đại diện để thay đổi',
                                  'Tap avatar to change photo',
                                ),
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
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: GlassContainer(
                    borderRadius: 18,
                    gradient: p.cardGradient,
                    borderColor: p.border,
                    borderWidth: 0.9,
                    child: Column(
                      children: [
                        _ProfileRow(
                          icon: CupertinoIcons.heart_fill,
                          iconColor: p.accent,
                          title: tr('Bài hát đã thích', 'Liked Songs'),
                          count: '${state.likedSongs.length}',
                          dividerColor: p.border,
                          onTap: () => _openTracksSheet(
                            context,
                            title: tr('Bài hát đã thích', 'Liked Songs'),
                            tracks: state.likedSongs,
                          ),
                        ),
                        _ProfileRow(
                          icon: CupertinoIcons.music_note_list,
                          iconColor: p.accent,
                          title: tr('Playlist của tôi', 'My Playlists'),
                          count: '${state.customPlaylists.length}',
                          dividerColor: p.border,
                          onTap: () => _openPlaylistsSheet(
                            context,
                            playlists: state.customPlaylists,
                          ),
                        ),
                        _ProfileRow(
                          icon: CupertinoIcons.person_2_fill,
                          iconColor: p.accent,
                          title: tr(
                            'Nghệ sĩ đang theo dõi',
                            'Followed Artists',
                          ),
                          count: '${state.followedArtists.length}',
                          dividerColor: p.border,
                          onTap: () => _openArtistsSheet(
                            context,
                            artists: state.followedArtists,
                          ),
                        ),
                        _ProfileRow(
                          icon: CupertinoIcons.arrow_down_circle_fill,
                          iconColor: p.accent,
                          title: tr('Album đã tải xuống', 'Offline Albums'),
                          count: '${state.offlineAlbums.length}',
                          dividerColor: p.border,
                          onTap: () => _openOfflineAlbumsSheet(
                            context,
                            albums: state.offlineAlbums,
                          ),
                        ),
                        _ProfileRow(
                          icon: CupertinoIcons.sparkles,
                          iconColor: p.accent,
                          title: tr(
                            'Wrapped • Tổng kết gu âm nhạc',
                            'Wrapped • Listening Summary',
                          ),
                          count: tr('Xem', 'View'),
                          dividerColor: p.border,
                          onTap: () => openWrappedStoryScreen(context),
                        ),
                        _ProfileRow(
                          icon: CupertinoIcons.chart_pie_fill,
                          iconColor: p.accent,
                          title: tr(
                            'Thống kê gu âm nhạc',
                            'Listening Taste Stats',
                          ),
                          count: '${state.playRecords.length}',
                          dividerColor: p.border,
                          showDivider: false,
                          onTap: () => _openStatsSheet(
                            context,
                            records: state.playRecords,
                            fallbackTracks: state.history,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 4),
                  child: GlassContainer(
                    borderRadius: 18,
                    gradient: p.cardGradient,
                    borderColor: p.border,
                    borderWidth: 0.9,
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              CupertinoIcons.shield_lefthalf_fill,
                              size: 18,
                              color: p.accent,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                tr(
                                  'Quyền riêng tư & Dữ liệu cá nhân',
                                  'Privacy & Personal Data',
                                ),
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                  color: p.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          tr(
                            'Tuân thủ Luật 91/2025/QH15 & Nghị định 356/2025/NĐ-CP. Ảnh đại diện & bộ nhớ đệm lưu cục bộ trên thiết bị.',
                            'Compliant with Law 91/2025/QH15 & Decree 356/2025/NĐ-CP. Avatar & cache remain on-device.',
                          ),
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.4,
                            color: p.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: p.textPrimary,
                                side: BorderSide(color: p.border),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              onPressed: () => showPrivacyPolicySheet(
                                context,
                                initialDoc: LegalDocType.privacy,
                              ),
                              child: Text(
                                tr('Chính sách bảo mật', 'Privacy Policy'),
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: p.textPrimary,
                                side: BorderSide(color: p.border),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              onPressed: () => showPrivacyPolicySheet(
                                context,
                                initialDoc: LegalDocType.terms,
                              ),
                              child: Text(
                                tr('Điều khoản sử dụng', 'Terms of Use'),
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: p.accent,
                                side: BorderSide(
                                  color: p.accent.withValues(alpha: 0.4),
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              onPressed: _openSupportEmail,
                              child: const Text(
                                kPrivacySupportEmail,
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                        if (state.authUser != null ||
                            state.hasAcceptedLegalConsent) ...[
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFFFF453A),
                                backgroundColor: const Color(0xFFFF453A)
                                    .withValues(alpha: 0.10),
                                side: BorderSide(
                                  color: const Color(0xFFFF453A)
                                      .withValues(alpha: 0.35),
                                ),
                                padding:
                                    const EdgeInsets.symmetric(vertical: 11),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: _withdrawingConsent
                                  ? null
                                  : () => _confirmWithdrawAndDelete(state),
                              icon: _withdrawingConsent
                                  ? const CupertinoActivityIndicator(radius: 8)
                                  : const Icon(
                                      CupertinoIcons.trash_circle_fill,
                                      size: 16,
                                    ),
                              label: Text(
                                tr(
                                  'Rút lại đồng ý & Xóa dữ liệu đám mây',
                                  'Withdraw Consent & Delete Cloud Data',
                                ),
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              if (recentGrid.isNotEmpty) ...[
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
                  sliver: SliverToBoxAdapter(
                    child: Text(
                      tr('Nghe gần đây', 'Recently Played'),
                      style: AppleTypography.sectionTitle(p.textPrimary),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 48),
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
                                    borderRadius: 12,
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
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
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
                        tr('Chưa có bài hát nào.', 'No tracks yet.'),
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
              '${tr('Playlist của tôi', 'My Playlists')} (${playlists.length})',
              style: AppleTypography.sectionTitle(p.textPrimary),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: playlists.isEmpty
                  ? Center(
                      child: Text(
                        tr(
                          'Bạn chưa tạo playlist nào.',
                          'You have not created any playlists.',
                        ),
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
                            '${pl.tracks.length} ${tr('bài hát', 'tracks')}',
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
              '${tr('Nghệ sĩ đang theo dõi', 'Followed Artists')} (${artists.length})',
              style: AppleTypography.sectionTitle(p.textPrimary),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: artists.isEmpty
                  ? Center(
                      child: Text(
                        tr(
                          'Bạn chưa theo dõi nghệ sĩ nào.',
                          'You are not following any artists yet.',
                        ),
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
              '${tr('Album đã tải', 'Downloaded Albums')} (${albums.length})',
              style: AppleTypography.sectionTitle(p.textPrimary),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: albums.isEmpty
                  ? Center(
                      child: Text(
                        tr(
                          'Chưa có album nào được tải về.',
                          'No offline albums downloaded.',
                        ),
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
                            '${rec.artist} • ${rec.trackIds.length} ${tr('bài', 'tracks')}',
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

class _ProfileRow extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String count;
  final Color dividerColor;
  final bool showDivider;
  final VoidCallback onTap;

  const _ProfileRow({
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
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Column(
          children: [
            SizedBox(
              height: 54,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Icon(icon, size: 20, color: iconColor),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        title,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w500,
                          color: p.textPrimary,
                        ),
                      ),
                    ),
                    Text(
                      count,
                      style: TextStyle(
                        fontSize: 14.5,
                        color: p.textSecondary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      CupertinoIcons.chevron_forward,
                      size: 15,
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
                indent: 50,
                color: dividerColor,
              ),
          ],
        ),
      ),
    );
  }
}
