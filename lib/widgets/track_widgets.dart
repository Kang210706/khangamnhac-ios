import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';

String formatDurationSeconds(int seconds) {
  if (seconds <= 0) return '0:00';
  final m = seconds ~/ 60;
  final s = seconds % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

class ArtworkImage extends StatelessWidget {
  final String url;
  final double size;
  final double borderRadius;
  final bool isCircle;

  const ArtworkImage({
    super.key,
    required this.url,
    required this.size,
    this.borderRadius = 10,
    this.isCircle = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final resolved = url.trim().isNotEmpty ? url : kFallbackArtwork;
    final img = CachedNetworkImage(
      imageUrl: resolved,
      width: size,
      height: size,
      fit: BoxFit.cover,
      placeholder: (_, __) => Container(
        width: size,
        height: size,
        color: p.card,
        child: Icon(
          CupertinoIcons.music_note,
          size: size * 0.4,
          color: p.textSecondary,
        ),
      ),
      errorWidget: (_, __, ___) => Container(
        width: size,
        height: size,
        color: p.card,
        child: Icon(
          CupertinoIcons.music_note,
          size: size * 0.4,
          color: p.textSecondary,
        ),
      ),
    );

    if (isCircle) {
      return ClipOval(child: img);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: img,
    );
  }
}

class MiniEqualizer extends StatefulWidget {
  final Color color;
  final double height;

  const MiniEqualizer({
    super.key,
    this.color = const Color(0xFF38BDF8),
    this.height = 14,
  });

  @override
  State<MiniEqualizer> createState() => _MiniEqualizerState();
}

class _MiniEqualizerState extends State<MiniEqualizer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (_, __) {
        final v = _controller.value;
        final h1 = widget.height * (0.25 + 0.75 * v);
        final h2 = widget.height * (0.95 - 0.65 * v);
        final h3 = widget.height * (0.4 + 0.6 * (1 - (v - 0.5).abs() * 2));
        return SizedBox(
          height: widget.height,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _bar(h1),
              const SizedBox(width: 2),
              _bar(h2),
              const SizedBox(width: 2),
              _bar(h3),
            ],
          ),
        );
      },
    );
  }

  Widget _bar(double h) {
    return Container(
      width: 3,
      height: h.clamp(3.0, widget.height),
      decoration: BoxDecoration(
        color: widget.color,
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}

class TrackTile extends StatelessWidget {
  final Track track;
  final List<Track>? contextQueue;
  final int? rankIndex;
  final Widget? trailing;

  const TrackTile({
    super.key,
    required this.track,
    this.contextQueue,
    this.rankIndex,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = context.watch<AppState>();
    final isCurrent = state.currentTrack?.id == track.id;
    final isPlaying = isCurrent && state.isPlaying;
    final isLiked = state.likedTrackIds.contains(track.id);
    final isDownloaded = state.downloadedTrackIds.contains(track.id);

    return InkWell(
      onTap: () {
        if (isCurrent) {
          state.togglePlayPause();
        } else {
          state.playTrack(track, contextQueue: contextQueue);
        }
      },
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: isCurrent
              ? p.accent.withValues(alpha: 0.12)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: isCurrent
              ? Border.all(color: p.accent.withValues(alpha: 0.25))
              : null,
        ),
        child: Row(
          children: [
            if (rankIndex != null) ...[
              SizedBox(
                width: 28,
                child: Center(
                  child: isPlaying
                      ? MiniEqualizer(color: p.accent)
                      : Text(
                          (rankIndex! + 1).toString().padLeft(2, '0'),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: isCurrent ? p.accent : p.textSecondary,
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Stack(
              alignment: Alignment.center,
              children: [
                ArtworkImage(url: track.artworkUrl, size: 48, borderRadius: 8),
                if (rankIndex == null && isPlaying)
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Center(child: MiniEqualizer(color: p.accent)),
                  ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: isCurrent ? p.accent : p.textPrimary,
                          ),
                        ),
                      ),
                      if (isDownloaded) ...[
                        const SizedBox(width: 6),
                        Icon(
                          CupertinoIcons.arrow_down_circle_fill,
                          size: 13,
                          color: p.accent,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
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
            if (trailing != null)
              trailing!
            else ...[
              if (track.duration > 0 && rankIndex != null)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Text(
                    formatDurationSeconds(track.duration),
                    style: TextStyle(
                      fontSize: 11,
                      color: p.textSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              IconButton(
                onPressed: () => state.toggleLike(track),
                iconSize: 19,
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  isLiked ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
                  color: isLiked ? p.accent : p.textSecondary,
                ),
              ),
              IconButton(
                onPressed: () => showTrackOptionsSheet(context, track),
                iconSize: 19,
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  CupertinoIcons.ellipsis,
                  color: p.textSecondary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

Future<void> showTrackOptionsSheet(BuildContext context, Track track) async {
  final p = context.palette;
  final state = context.read<AppState>();
  final isLiked = state.likedTrackIds.contains(track.id);
  final isDownloaded = state.downloadedTrackIds.contains(track.id);

  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: p.panel,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: p.textSecondary.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  ArtworkImage(url: track.artworkUrl, size: 50, borderRadius: 10),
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
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          track.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: p.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Divider(color: p.border, height: 1),
              ListTile(
                leading: Icon(
                  isLiked ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
                  color: isLiked ? p.accent : p.textPrimary,
                ),
                title: Text(
                  isLiked ? 'Xóa khỏi Bài hát đã thích' : 'Thêm vào Bài hát đã thích',
                  style: TextStyle(color: p.textPrimary, fontSize: 14),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  state.toggleLike(track);
                },
              ),
              ListTile(
                leading: Icon(
                  CupertinoIcons.text_badge_plus,
                  color: p.textPrimary,
                ),
                title: Text(
                  'Thêm vào Playlist',
                  style: TextStyle(color: p.textPrimary, fontSize: 14),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  showAddToPlaylistSheet(context, track);
                },
              ),
              ListTile(
                leading: Icon(
                  CupertinoIcons.list_bullet,
                  color: p.textPrimary,
                ),
                title: Text(
                  'Thêm vào danh sách chờ',
                  style: TextStyle(color: p.textPrimary, fontSize: 14),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  state.addToQueue(track);
                },
              ),
              ListTile(
                leading: Icon(
                  isDownloaded
                      ? CupertinoIcons.trash
                      : CupertinoIcons.arrow_down_circle,
                  color: isDownloaded ? Colors.redAccent : p.accent,
                ),
                title: Text(
                  isDownloaded ? 'Xóa bản tải xuống' : 'Tải xuống nghe ngoại tuyến',
                  style: TextStyle(
                    color: isDownloaded ? Colors.redAccent : p.textPrimary,
                    fontSize: 14,
                  ),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  if (isDownloaded) {
                    state.deleteDownload(track.id);
                  } else {
                    state.downloadTrack(track);
                  }
                },
              ),
            ],
          ),
        ),
      );
    },
  );
}

Future<void> showAddToPlaylistSheet(BuildContext context, Track track) async {
  final p = context.palette;
  final state = context.read<AppState>();

  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: p.panel,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) {
      final playlists = state.customPlaylists;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Thêm vào Playlist',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      showCreatePlaylistDialog(context, initialTrack: track);
                    },
                    icon: Icon(CupertinoIcons.add, size: 16, color: p.accent),
                    label: Text(
                      'Tạo mới',
                      style: TextStyle(color: p.accent, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (playlists.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Center(
                    child: Text(
                      'Chưa có playlist cá nhân nào.',
                      style: TextStyle(color: p.textSecondary, fontSize: 13),
                    ),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: playlists.length,
                    itemBuilder: (_, idx) {
                      final pl = playlists[idx];
                      return ListTile(
                        leading: ArtworkImage(
                          url: pl.artworkUrl ??
                              (pl.tracks.isNotEmpty
                                  ? pl.tracks.first.artworkUrl
                                  : kFallbackArtwork),
                          size: 42,
                          borderRadius: 8,
                        ),
                        title: Text(
                          pl.name,
                          style: TextStyle(
                            color: p.textPrimary,
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                          ),
                        ),
                        subtitle: Text(
                          '${pl.tracks.length} bài hát',
                          style: TextStyle(color: p.textSecondary, fontSize: 12),
                        ),
                        onTap: () {
                          state.addTrackToPlaylist(pl.id, track);
                          Navigator.pop(ctx);
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

Future<void> showCreatePlaylistDialog(
  BuildContext context, {
  Track? initialTrack,
}) async {
  final p = context.palette;
  final controller = TextEditingController();
  final state = context.read<AppState>();

  await showDialog<void>(
    context: context,
    builder: (ctx) {
      return AlertDialog(
        backgroundColor: p.panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: p.border),
        ),
        title: Text(
          'Tạo Playlist mới',
          style: TextStyle(
            color: p.textPrimary,
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: TextStyle(color: p.textPrimary),
          decoration: InputDecoration(
            hintText: 'Tên playlist của bạn...',
            hintStyle: TextStyle(color: p.textSecondary),
            filled: true,
            fillColor: p.card,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: p.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: p.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: p.accent),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Hủy', style: TextStyle(color: p.textSecondary)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: p.accent,
              foregroundColor: p.accentContrast,
            ),
            onPressed: () {
              state.createPlaylist(controller.text, initialTrack: initialTrack);
              Navigator.pop(ctx);
            },
            child: const Text('Tạo', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      );
    },
  );
}
