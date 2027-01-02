import 'dart:async';
import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../services/hive_cache_service.dart';
import '../services/khang_jam_service.dart';
import '../services/lyrics_service.dart';
import '../theme/app_theme.dart';
import '../utils/high_res_artwork.dart';
import 'glass_components.dart';

String formatDurationSeconds(int seconds) {
  if (seconds <= 0) return '0:00';
  final m = seconds ~/ 60;
  final s = seconds % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

class KhangPerformanceScope extends InheritedWidget {
  final bool lowEndMode;

  const KhangPerformanceScope({
    super.key,
    required this.lowEndMode,
    required super.child,
  });

  static bool of(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<KhangPerformanceScope>()
            ?.lowEndMode ??
        false;
  }

  @override
  bool updateShouldNotify(KhangPerformanceScope oldWidget) =>
      oldWidget.lowEndMode != lowEndMode;
}

class ArtworkImage extends StatelessWidget {
  final String url;
  final double size;
  final double borderRadius;
  final bool isCircle;
  final int? memCacheSize;
  final bool highQuality;
  final bool? lowEndMode;

  const ArtworkImage({
    super.key,
    required this.url,
    required this.size,
    this.borderRadius = 10,
    this.isCircle = false,
    this.memCacheSize,
    this.highQuality = false,
    this.lowEndMode,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isLowEnd = lowEndMode ?? KhangPerformanceScope.of(context);
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 3.0);
    final int targetPx = highQuality
        ? (isLowEnd ? 512 : (size * dpr).round().clamp(720, 1280))
        : (memCacheSize ?? (size * dpr).round())
            .clamp(96, isLowEnd ? 320 : 480);
    final upgradeSize = (highQuality || size >= 120) ? 1200 : 600;
    final resolved = HighResArtworkHelper.upgrade(url, size: upgradeSize);
    final chain = HighResArtworkHelper.fallbackChain(resolved);
    final fq =
        (highQuality || size > 48) ? FilterQuality.high : FilterQuality.medium;

    Widget buildPlaceholder() => Container(
          width: size,
          height: size,
          color: p.card,
          child: Icon(
            CupertinoIcons.music_note,
            size: size * 0.4,
            color: p.textSecondary,
          ),
        );

    Widget buildFallbackAt(int idx) {
      if (idx >= chain.length) return buildPlaceholder();
      return CachedNetworkImage(
        imageUrl: chain[idx],
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: fq,
        memCacheWidth: targetPx,
        memCacheHeight: targetPx,
        errorWidget: (_, __, ___) => buildFallbackAt(idx + 1),
      );
    }

    final trimmed = url.trim();
    if (trimmed.isNotEmpty &&
        !trimmed.startsWith('http://') &&
        !trimmed.startsWith('https://')) {
      final localPath = trimmed.startsWith('file://')
          ? Uri.tryParse(trimmed)?.toFilePath() ?? trimmed
          : trimmed;
      final file = File(localPath);
      if (file.existsSync()) {
        final localImg = Image.file(
          file,
          width: size,
          height: size,
          fit: BoxFit.cover,
          filterQuality: fq,
          cacheWidth: targetPx,
          cacheHeight: targetPx,
          errorBuilder: (_, __, ___) => buildPlaceholder(),
        );
        return RepaintBoundary(
          child: isCircle
              ? ClipOval(child: localImg)
              : ClipRRect(
                  borderRadius: BorderRadius.circular(borderRadius),
                  child: localImg,
                ),
        );
      }
    }

    final img = CachedNetworkImage(
      imageUrl: resolved,
      width: size,
      height: size,
      fit: BoxFit.cover,
      filterQuality: fq,
      memCacheWidth: targetPx,
      memCacheHeight: targetPx,
      fadeInDuration: const Duration(milliseconds: 160),
      placeholder: (_, __) => buildPlaceholder(),
      errorWidget: (_, __, ___) => buildFallbackAt(0),
    );

    return RepaintBoundary(
      child: isCircle
          ? ClipOval(child: img)
          : ClipRRect(
              borderRadius: BorderRadius.circular(borderRadius),
              child: img,
            ),
    );
  }
}

class SoundCloudBadge extends StatelessWidget {
  final bool showLabel;
  final double iconSize;

  const SoundCloudBadge({
    super.key,
    this.showLabel = false,
    this.iconSize = 14,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: showLabel ? 6 : 4,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFFFF5500).withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: const Color(0xFFFF5500).withValues(alpha: 0.45),
          width: 0.7,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.cloud_rounded,
            size: iconSize,
            color: const Color(0xFFFF5500),
          ),
          if (showLabel) ...[
            const SizedBox(width: 4),
            const Text(
              'SC',
              style: TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.4,
                color: Color(0xFFFF5500),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class MiniEqualizer extends StatefulWidget {
  final Color color;
  final double height;

  const MiniEqualizer({
    super.key,
    this.color = const Color(0xFFFA2D48),
    this.height = 13,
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
      duration: const Duration(milliseconds: 680),
      value: 0.45,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isLowEnd = KhangPerformanceScope.of(context);
    if (isLowEnd) {
      if (_controller.isAnimating) _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isLowEnd = KhangPerformanceScope.of(context);
    if (isLowEnd) {
      return SizedBox(
        height: widget.height,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            _bar(widget.height * 0.55),
            const SizedBox(width: 2),
            _bar(widget.height * 0.92),
            const SizedBox(width: 2),
            _bar(widget.height * 0.68),
          ],
        ),
      );
    }
    return AnimatedBuilder(
      animation: _controller,
      builder: (_, __) {
        final v = _controller.value;
        final h1 = widget.height * (0.24 + 0.76 * v);
        final h2 = widget.height * (0.96 - 0.68 * v);
        final h3 = widget.height * (0.36 + 0.64 * (1 - (v - 0.5).abs() * 2));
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
      width: 2.6,
      height: h.clamp(3.0, widget.height),
      decoration: BoxDecoration(
        color: widget.color,
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}

class OfflineDownloadButton extends ConsumerWidget {
  final Track track;
  final double size;
  final Color? inactiveColor;

  const OfflineDownloadButton({
    super.key,
    required this.track,
    this.size = 23,
    this.inactiveColor,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final progress = ref.watch(downloadProgressProvider(track.id)).valueOrNull;
    final isDownloaded = ref.watch(
      appStateProvider.select((s) => s.downloadedTrackIds.contains(track.id)),
    );

    if (progress != null) {
      return RepaintBoundary(
        child: TactileScaleButton(
          onTap: () => ref.read(appStateProvider).cancelDownload(track.id),
          child: SizedBox(
            width: size + 16,
            height: size + 16,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox(
                  width: size,
                  height: size,
                  child: CircularProgressIndicator(
                    value: (progress / 100.0).clamp(0.05, 1.0),
                    strokeWidth: 2.2,
                    color: p.accent,
                  ),
                ),
                Icon(
                  CupertinoIcons.xmark,
                  size: size * 0.45,
                  color: inactiveColor ?? p.textPrimary,
                ),
              ],
            ),
          ),
        ),
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.lightImpact();
        final ctrl = ref.read(appStateProvider);
        if (isDownloaded) {
          ctrl.deleteDownload(track.id);
        } else {
          ctrl.downloadTrack(track);
        }
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        child: Center(
          child: Icon(
            isDownloaded
                ? Icons.download_done_rounded
                : CupertinoIcons.arrow_down_circle,
            size: size,
            color: isDownloaded
                ? const Color(0xFF34D399)
                : (inactiveColor ?? p.textSecondary),
          ),
        ),
      ),
    );
  }
}

class TrackTile extends ConsumerStatefulWidget {
  final Track track;
  final List<Track>? contextQueue;
  final int? rankIndex;
  final Widget? trailing;
  final bool appleMusicStyle;
  final VoidCallback? onTapOverride;

  const TrackTile({
    super.key,
    required this.track,
    this.contextQueue,
    this.rankIndex,
    this.trailing,
    this.appleMusicStyle = false,
    this.onTapOverride,
  });

  @override
  ConsumerState<TrackTile> createState() => _TrackTileState();
}

class _TrackTileState extends ConsumerState<TrackTile> {
  bool _hovered = false;
  bool _pressed = false;

  bool get _active => _hovered || _pressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isCurrent = ref.watch(
      currentTrackProvider.select((t) => t?.id == widget.track.id),
    );
    final isPlaying = isCurrent && ref.watch(isPlayingProvider);
    final isLiked = ref.watch(
      appStateProvider.select((s) => s.likedTrackIds.contains(widget.track.id)),
    );
    final isDownloaded = ref.watch(
      appStateProvider.select((s) => s.downloadedTrackIds.contains(widget.track.id)),
    );

    return Dismissible(
      key: ValueKey('track_swipe_${widget.track.id}_${widget.rankIndex ?? -1}'),
      direction: DismissDirection.startToEnd,
      dismissThresholds: const {DismissDirection.startToEnd: 0.25},
      confirmDismiss: (_) async {
        HapticFeedback.lightImpact();
        ref.read(appStateProvider).addTrackToQueueNext(widget.track);
        return false;
      },
      background: Container(
        margin: const EdgeInsets.symmetric(vertical: 2),
        padding: const EdgeInsets.only(left: 18),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          color: p.accent,
          borderRadius: BorderRadius.circular(13),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              CupertinoIcons.text_insert,
              size: 18,
              color: Colors.white,
            ),
            SizedBox(width: 6),
            Text(
              'Phát tiếp theo',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
      child: RepaintBoundary(
        child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: () {
            HapticFeedback.lightImpact();
            final state = ref.read(appStateProvider);
            if (widget.onTapOverride != null) {
              widget.onTapOverride!();
            } else if (isCurrent) {
              state.togglePlayPause();
            } else {
              state.playTrack(widget.track, contextQueue: widget.contextQueue);
            }
          },
          onLongPress: () {
            HapticFeedback.selectionClick();
            showTrackOptionsSheet(context, ref.read(appStateProvider), widget.track);
          },
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          child: AnimatedScale(
            scale: _pressed ? 0.98 : (_hovered ? 1.008 : 1.0),
            duration: kMicroDuration,
            curve: kMicroCurve,
            child: AnimatedContainer(
            duration: kMicroDuration,
            curve: kMicroCurve,
            margin: const EdgeInsets.symmetric(vertical: 2),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: isCurrent
                  ? p.accent.withValues(alpha: p.isLight ? 0.10 : 0.12)
                  : (_active
                      ? (p.isLight
                          ? Colors.black.withValues(alpha: 0.04)
                          : Colors.white.withValues(alpha: 0.05))
                      : Colors.transparent),
              borderRadius: BorderRadius.circular(13),
              border: Border.all(
                color: _active
                    ? p.borderGlow
                    : (isCurrent
                        ? p.accent.withValues(alpha: 0.28)
                        : Colors.transparent),
                width: 0.7,
              ),
            ),
            child: Row(
              children: [
                if (widget.rankIndex != null) ...[
                  SizedBox(
                    width: 28,
                    child: Center(
                      child: Text(
                        (widget.rankIndex! + 1).toString().padLeft(2, '0'),
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.2,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: isCurrent || _active
                              ? p.accent
                              : p.textSecondary.withValues(alpha: 0.75),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Stack(
                  alignment: Alignment.center,
                  children: [
                    ArtworkImage(
                      url: widget.track.artworkUrl,
                      size: 48,
                      borderRadius: widget.appleMusicStyle ? 9 : 10,
                      memCacheSize: 144,
                    ),
                    AnimatedOpacity(
                      opacity: _active || isPlaying ? 1.0 : 0.0,
                      duration: kMicroDuration,
                      curve: kMicroCurve,
                      child: Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.48),
                          borderRadius: BorderRadius.circular(
                            widget.appleMusicStyle ? 9 : 10,
                          ),
                        ),
                        child: Center(
                          child: Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: p.accent,
                            ),
                            child: Icon(
                              isPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              size: 17,
                              color: p.accentContrast,
                            ),
                          ),
                        ),
                      ),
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
                          if (isPlaying) ...[
                            MiniEqualizer(color: p.accent, height: 12),
                            const SizedBox(width: 7),
                          ],
                          Flexible(
                            child: Text(
                              widget.track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.5,
                                letterSpacing: -0.2,
                                fontWeight:
                                    isCurrent ? FontWeight.w700 : FontWeight.w600,
                                color: isCurrent ? p.accent : p.textPrimary,
                              ),
                            ),
                          ),
                          if (widget.track.source == 'soundcloud' ||
                              widget.track.id.startsWith('sc-')) ...[
                            const SizedBox(width: 6),
                            const SoundCloudBadge(showLabel: true, iconSize: 12),
                          ],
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
                        widget.track.artist,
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
                if (widget.trailing != null)
                  widget.trailing!
                else if (widget.appleMusicStyle)
                  IconButton(
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      showTrackOptionsSheet(
                        context,
                        ref.read(appStateProvider),
                        widget.track,
                      );
                    },
                    iconSize: 20,
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      CupertinoIcons.ellipsis,
                      color: p.textSecondary,
                    ),
                  )
                else ...[
                  if (widget.track.duration > 0 && widget.rankIndex != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Text(
                        formatDurationSeconds(widget.track.duration),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: p.textSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  IconButton(
                    onPressed: () =>
                        ref.read(appStateProvider).toggleLike(widget.track),
                    iconSize: 19,
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      isLiked ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
                      color: isLiked ? p.accent : p.textSecondary,
                    ),
                  ),
                  IconButton(
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      showTrackOptionsSheet(
                        context,
                        ref.read(appStateProvider),
                        widget.track,
                      );
                    },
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
        ),
      ),
    ),
    ),
    );
  }
}

class AlbumMediaCard extends ConsumerWidget {
  final Track track;
  final List<Track> contextQueue;
  final double? width;

  const AlbumMediaCard({
    super.key,
    required this.track,
    required this.contextQueue,
    this.width,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final isCurrent = ref.watch(
      currentTrackProvider.select((t) => t?.id == track.id),
    );
    final isPlaying = isCurrent && ref.watch(isPlayingProvider);

    return SizedBox(
      width: width,
      child: TactileScaleButton(
        pressedScale: 0.97,
        onTap: () {
          HapticFeedback.lightImpact();
          final state = ref.read(appStateProvider);
          if (isCurrent) {
            state.togglePlayPause();
          } else {
            state.playTrack(track, contextQueue: contextQueue);
          }
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (_, box) {
                  final side = box.maxWidth;
                  return Stack(
                    children: [
                      Container(
                        width: side,
                        height: side,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isCurrent
                                ? p.accent.withValues(alpha: 0.55)
                                : p.border,
                            width: isCurrent ? 1.2 : 0.7,
                          ),
                        ),
                        child: ArtworkImage(
                          url: track.artworkUrl,
                          size: side,
                          borderRadius: 13.5,
                          memCacheSize: 320,
                        ),
                      ),
                      if (isPlaying)
                        Positioned(
                          right: 8,
                          bottom: 8,
                          child: Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: p.accent,
                              boxShadow: p.accentGlowShadows,
                            ),
                            child: Icon(
                              Icons.pause_rounded,
                              size: 19,
                              color: p.accentContrast,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                if (isPlaying) ...[
                  MiniEqualizer(color: p.accent, height: 11),
                  const SizedBox(width: 5),
                ],
                Expanded(
                  child: Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      letterSpacing: -0.2,
                      fontWeight: FontWeight.w700,
                      color: isCurrent ? p.accent : p.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              track.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                color: p.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showTrackOptionsSheet(
  BuildContext context,
  AppState state,
  Track track,
) async {
  final p = context.palette;
  final isLiked = state.likedTrackIds.contains(track.id);
  final isDownloaded = state.downloadedTrackIds.contains(track.id);

  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      return Container(
        decoration: BoxDecoration(
          color: p.panel,
          borderRadius:
              const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border.all(
            color: p.border,
            width: 0.8,
          ),
        ),
        child: SafeArea(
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
                        ArtworkImage(
                          url: track.artworkUrl,
                          size: 52,
                          borderRadius: 12,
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
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w700,
                                  color: p.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                track.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: p.textSecondary,
                                ),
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
                        isLiked
                            ? CupertinoIcons.heart_fill
                            : CupertinoIcons.heart,
                        color: isLiked ? p.accent : p.textPrimary,
                      ),
                      title: Text(
                        isLiked
                            ? 'Xóa khỏi Bài hát đã thích'
                            : 'Thêm vào Bài hát đã thích',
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
                        showAddToPlaylistSheet(context, state, track);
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
                    if (KhangJamService.instance.isConnected)
                      ListTile(
                        leading: const Icon(
                          CupertinoIcons.person_2_fill,
                          color: Color(0xFF34C759),
                        ),
                        title: Text(
                          'Thêm vào hàng đợi Jam',
                          style: TextStyle(color: p.textPrimary, fontSize: 14),
                        ),
                        onTap: () async {
                          Navigator.pop(ctx);
                          final ok = await KhangJamService.instance
                              .broadcastQueueAdd(track);
                          if (!ok) {
                            state.showNotice(
                              'Host đã khóa quyền thêm/xóa bài cho Khách',
                            );
                            return;
                          }
                          state.addToQueue(track, showDefaultNotice: false);
                          state.showNotice(
                            'Đã thêm "${track.title}" vào hàng đợi Jam',
                          );
                        },
                      ),
                    ListTile(
                      leading: Icon(
                        Icons.edit_note_rounded,
                        color: p.textPrimary,
                      ),
                      title: Text(
                        'Thêm / Sửa lời bài hát',
                        style: TextStyle(color: p.textPrimary, fontSize: 14),
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        showCustomLyricsDialog(context, state, track);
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
                        isDownloaded
                            ? 'Xóa bản tải xuống'
                            : 'Tải xuống nghe ngoại tuyến',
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
            ),
          );
    },
  );
}

Future<void> showCustomLyricsDialog(
  BuildContext context,
  AppState state,
  Track track,
) async {
  final existing = HiveCacheService.getCustomLyrics(track.id) ?? '';
  final ctrl = TextEditingController(text: existing);
  final hasCustom = existing.trim().isNotEmpty;

  await showAppleCenterDialog<void>(
    context: context,
    maxWidth: 420,
    builder: (ctx) {
      final p = ctx.palette;
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Thêm / Sửa lời bài hát',
              style: TextStyle(
                fontFamily: AppleTypography.displayFont,
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${track.title} · Hỗ trợ lời thường hoặc LRC [mm:ss.xx]',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.5, color: p.textSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              minLines: 6,
              maxLines: 11,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.45,
                color: p.textPrimary,
              ),
              decoration: InputDecoration(
                hintText: '[00:12.50] Dán lời bài hát tại đây...',
                hintStyle: TextStyle(
                  color: p.textSecondary.withValues(alpha: 0.55),
                ),
                filled: true,
                fillColor: p.cardHover,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: p.border, width: 0.6),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: p.border, width: 0.6),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: p.accent, width: 1.2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                if (hasCustom) ...[
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFFFF453A),
                    ),
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      unawaited(state.deleteCustomLyrics(track));
                    },
                    child: const Text(
                      'Khôi phục gốc',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
                const Spacer(),
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: Text(
                    'Hủy',
                    style: TextStyle(color: p.textSecondary),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: p.accent,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () {
                    final content = ctrl.text.trim();
                    Navigator.of(ctx).pop();
                    if (content.isEmpty) {
                      if (LyricsService.hasCustomLyrics(track.id)) {
                        unawaited(state.deleteCustomLyrics(track));
                      }
                    } else {
                      unawaited(state.saveCustomLyrics(track, content));
                    }
                  },
                  child: const Text(
                    'Lưu lời',
                    style: TextStyle(fontWeight: FontWeight.w700),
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

Future<void> showAddToPlaylistSheet(
  BuildContext context,
  AppState state,
  Track track,
) async {
  final p = context.palette;

  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      final playlists = state.customPlaylists;
      return Container(
        decoration: BoxDecoration(
          color: p.panel,
          borderRadius:
              const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border.all(
            color: p.border,
            width: 0.8,
          ),
        ),
        child: SafeArea(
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
                            showCreatePlaylistDialog(
                              context,
                              state,
                              initialTrack: track,
                            );
                          },
                          icon: Icon(
                            CupertinoIcons.add,
                            size: 16,
                            color: p.accent,
                          ),
                          label: Text(
                            'Tạo mới',
                            style: TextStyle(
                              color: p.accent,
                              fontWeight: FontWeight.w600,
                            ),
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
                            style: TextStyle(
                              color: p.textSecondary,
                              fontSize: 13,
                            ),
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
                                style: TextStyle(
                                  color: p.textSecondary,
                                  fontSize: 12,
                                ),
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
            ),
          );
    },
  );
}

Future<void> showCreatePlaylistDialog(
  BuildContext context,
  AppState state, {
  Track? initialTrack,
}) async {
  final p = context.palette;
  final controller = TextEditingController();

  await showDialog<void>(
    context: context,
    builder: (ctx) {
      return AlertDialog(
        backgroundColor: p.panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: p.border, width: 0.5),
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
              child: const Text(
                'Tạo',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        );
    },
  );
  controller.dispose();
}
