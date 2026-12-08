import 'dart:async';
import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:palette_generator/palette_generator.dart';
import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../services/hive_cache_service.dart';
import '../services/music_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_components.dart';
import '../widgets/track_widgets.dart';
import 'now_playing_screen.dart';

Future<void> openAlbumDetailScreen(
  BuildContext context, {
  AlbumSummary? album,
  OfflineAlbumRecord? offlineAlbum,
}) {
  return Navigator.of(context).push(
    CupertinoPageRoute<void>(
      builder: (_) => AlbumDetailScreen(
        album: album,
        offlineAlbum: offlineAlbum,
      ),
    ),
  );
}

class AlbumDetailScreen extends ConsumerStatefulWidget {
  final AlbumSummary? album;
  final OfflineAlbumRecord? offlineAlbum;

  const AlbumDetailScreen({
    super.key,
    this.album,
    this.offlineAlbum,
  });

  @override
  ConsumerState<AlbumDetailScreen> createState() => _AlbumDetailScreenState();
}

class _AlbumDetailScreenState extends ConsumerState<AlbumDetailScreen> {
  AlbumSummary? _loadedAlbum;
  bool _isLoading = false;
  Color _dominantColor = const Color(0xFF1D4E6B);
  Color _vibrantColor = const Color(0xFF38BDF8);

  String get _albumId =>
      widget.album?.id ?? widget.offlineAlbum?.albumId ?? '';

  @override
  void initState() {
    super.initState();
    if (widget.album != null) {
      final cached = HiveCacheService.getAlbumDetailSync(widget.album!.id);
      _loadedAlbum = cached ?? widget.album;
      if (_loadedAlbum!.tracks.isEmpty) {
        _fetchOnlineDetail(widget.album!);
      }
      _extractPalette(_loadedAlbum!.artworkUrl, null);
    } else if (widget.offlineAlbum != null) {
      _extractPalette(
        widget.offlineAlbum!.artworkUrl,
        widget.offlineAlbum!.artworkLocalPath,
      );
    }
  }

  Future<void> _fetchOnlineDetail(AlbumSummary seed) async {
    setState(() => _isLoading = true);
    try {
      final full = await MusicApiService.fetchAlbumDetail(seed);
      if (mounted) {
        setState(() {
          _loadedAlbum = full;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _extractPalette(String artUrl, String? localPath) async {
    final cacheKey = 'album:$_albumId';
    final cached = HiveCacheService.getPaletteColors(cacheKey);
    if (cached != null && cached.length >= 2) {
      if (mounted) {
        setState(() {
          _dominantColor = Color(cached[0]);
          _vibrantColor = Color(cached[1]);
        });
      }
      return;
    }

    try {
      final ImageProvider provider =
          (localPath != null && File(localPath).existsSync())
              ? FileImage(File(localPath))
              : CachedNetworkImageProvider(artUrl);
      final gen = await PaletteGenerator.fromImageProvider(
        provider,
        size: const Size(112, 112),
        maximumColorCount: 10,
      ).timeout(const Duration(seconds: 4));

      final dom = gen.dominantColor?.color ?? _dominantColor;
      final vib = gen.vibrantColor?.color ??
          gen.lightVibrantColor?.color ??
          dom;
      unawaited(
        HiveCacheService.savePaletteColors(
          cacheKey,
          [dom.toARGB32(), vib.toARGB32(), const Color(0xFF09090B).toARGB32()],
        ),
      );
      if (mounted) {
        setState(() {
          _dominantColor = dom;
          _vibrantColor = vib;
        });
      }
    } catch (_) {}
  }

  String _formatTotalDuration(List<Track> tracks) {
    final totalSec = tracks.fold<int>(0, (sum, t) => sum + t.duration);
    if (totalSec <= 0) return '';
    final mins = (totalSec / 60).round();
    if (mins < 60) return '$mins phút';
    final h = mins ~/ 60;
    final m = mins % 60;
    return m > 0 ? '$h giờ $m phút' : '$h giờ';
  }

  String _formatTrackDuration(int sec) {
    if (sec <= 0) return '--:--';
    final m = sec ~/ 60;
    final s = sec % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);
    final currentTrack = ref.watch(currentTrackProvider);
    final isPlaying = ref.watch(isPlayingProvider);

    final isOfflineMode = widget.offlineAlbum != null && widget.album == null;
    final List<Track> tracks = isOfflineMode
        ? state.getOfflineAlbumTracks(widget.offlineAlbum!)
        : (_loadedAlbum?.tracks ?? const []);

    final String title =
        _loadedAlbum?.title ?? widget.offlineAlbum?.title ?? 'Album';
    final String artist =
        _loadedAlbum?.artist ?? widget.offlineAlbum?.artist ?? '';
    final String artworkUrl =
        _loadedAlbum?.artworkUrl ?? widget.offlineAlbum?.artworkUrl ?? '';
    final String? artworkLocalPath = widget.offlineAlbum?.artworkLocalPath;
    final String? year = _loadedAlbum?.year;

    final dlProgress = state.albumDownloadProgress(_albumId);
    final isDownloadingAlbum = dlProgress != null;
    final downloadedIds = state.downloadedTrackIds;
    final downloadedCount =
        tracks.where((t) => downloadedIds.contains(t.id)).length;
    final isFullyDownloaded =
        tracks.isNotEmpty && downloadedCount >= tracks.length;

    final durationLabel = _formatTotalDuration(tracks);
    final metaParts = <String>[
      if (year != null && year.isNotEmpty) year,
      if (tracks.isNotEmpty) '${tracks.length} bài hát',
      if (durationLabel.isNotEmpty) durationLabel,
    ];

    return Scaffold(
      backgroundColor: p.canvas,
      body: Stack(
        children: [
          Positioned.fill(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 550),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0.0, 0.42, 0.85, 1.0],
                  colors: [
                    Color.lerp(p.canvas, _dominantColor, p.isLight ? 0.28 : 0.52)!,
                    Color.lerp(p.canvas, _vibrantColor, p.isLight ? 0.12 : 0.22)!,
                    p.canvas,
                    p.canvas,
                  ],
                ),
              ),
            ),
          ),
          SafeArea(
            bottom: false,
            child: CustomScrollView(
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              slivers: [
                SliverAppBar(
                  backgroundColor: Colors.transparent,
                  surfaceTintColor: Colors.transparent,
                  elevation: 0,
                  pinned: true,
                  leading: IconButton(
                    icon: Icon(
                      CupertinoIcons.chevron_back,
                      color: p.textPrimary,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ),
                SliverToBoxAdapter(
                  child: ResponsiveCenter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                      child: Column(
                        children: [
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 500),
                            width: 220,
                            height: 220,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.14),
                                width: 1,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.30),
                                  blurRadius: 12,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(15),
                              child: (artworkLocalPath != null &&
                                      File(artworkLocalPath).existsSync())
                                  ? Image.file(
                                      File(artworkLocalPath),
                                      width: 220,
                                      height: 220,
                                      fit: BoxFit.cover,
                                    )
                                  : ArtworkImage(
                                      url: artworkUrl,
                                      size: 220,
                                      borderRadius: 15,
                                      memCacheSize: 500,
                                    ),
                            ),
                          ),
                          const SizedBox(height: 18),
                          Text(
                            title,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: AppleTypography.displayFont,
                              fontSize: 24,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.5,
                              height: 1.15,
                              color: p.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            artist,
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: AppleTypography.textFont,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: p.accent,
                            ),
                          ),
                          if (metaParts.isNotEmpty) ...[
                            const SizedBox(height: 5),
                            Text(
                              metaParts.join(' • '),
                              style: TextStyle(
                                fontFamily: AppleTypography.textFont,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: p.textSecondary,
                              ),
                            ),
                          ],
                          const SizedBox(height: 18),
                          Row(
                            children: [
                              Expanded(
                                child: _AlbumActionPill(
                                  icon: CupertinoIcons.play_fill,
                                  label: 'Phát tất cả',
                                  filled: true,
                                  accent: p.accent,
                                  foreground: p.accentContrast,
                                  onTap: tracks.isEmpty
                                      ? null
                                      : () {
                                          HapticFeedback.lightImpact();
                                          state.playTrack(
                                            tracks.first,
                                            contextQueue: tracks,
                                          );
                                          openNowPlayingSheet(context);
                                        },
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _AlbumActionPill(
                                  icon: CupertinoIcons.shuffle,
                                  label: 'Ngẫu nhiên',
                                  filled: false,
                                  accent: p.accent,
                                  foreground: p.textPrimary,
                                  onTap: tracks.isEmpty
                                      ? null
                                      : () {
                                          HapticFeedback.lightImpact();
                                          final shuffled =
                                              List<Track>.from(tracks)
                                                ..shuffle();
                                          state.playTrack(
                                            shuffled.first,
                                            contextQueue: shuffled,
                                          );
                                          openNowPlayingSheet(context);
                                        },
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: _AlbumActionPill(
                              icon: isDownloadingAlbum
                                  ? Icons.downloading_rounded
                                  : (isFullyDownloaded
                                      ? Icons.download_done_rounded
                                      : CupertinoIcons.arrow_down_circle_fill),
                              label: isDownloadingAlbum
                                  ? 'Đang tải ${dlProgress.completed}/${dlProgress.total} bài...'
                                  : (isFullyDownloaded
                                      ? 'Đã tải album & lưu Playlist'
                                      : 'Tải toàn bộ Album'),
                              filled: false,
                              accent: isFullyDownloaded
                                  ? const Color(0xFF34D399)
                                  : p.accent,
                              foreground: isFullyDownloaded
                                  ? const Color(0xFF34D399)
                                  : p.textPrimary,
                              onTap: isDownloadingAlbum
                                  ? null
                                  : () {
                                      if (!isFullyDownloaded) {
                                        state.downloadFullAlbum(
                                          albumId: _albumId,
                                          albumTitle: title,
                                          coverUrl: artworkUrl,
                                          artist: artist,
                                          tracks: tracks,
                                        );
                                      } else {
                                        state.showNotice(
                                          'Album "$title" đã được lưu sẵn trong Playlist ngoại tuyến',
                                        );
                                      }
                                    },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (_isLoading && tracks.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: CircularProgressIndicator(color: p.accent),
                    ),
                  )
                else if (tracks.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'Không tìm thấy danh sách bài hát trong album này.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: p.textSecondary, fontSize: 14),
                        ),
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 140),
                    sliver: SliverFixedExtentList.builder(
                      itemExtent: 68.0,
                      itemCount: tracks.length,
                      itemBuilder: (context, index) {
                        final track = tracks[index];
                        final isCurrent = currentTrack?.id == track.id;
                        final showArtist = track.artist.toLowerCase() !=
                            artist.toLowerCase();

                        return ResponsiveCenter(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () {
                              HapticFeedback.lightImpact();
                              state.playTrack(track, contextQueue: tracks);
                              openNowPlayingSheet(context);
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 11,
                              ),
                              decoration: BoxDecoration(
                                color: isCurrent
                                    ? p.accent.withValues(alpha: 0.12)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(12),
                                border: Border(
                                  bottom: BorderSide(
                                    color: p.isLight
                                        ? Colors.black.withValues(alpha: 0.06)
                                        : Colors.white.withValues(alpha: 0.06),
                                    width: 0.5,
                                  ),
                                ),
                              ),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 28,
                                    child: Center(
                                      child: isCurrent && isPlaying
                                          ? MiniEqualizer(
                                              color: p.accent,
                                              height: 13,
                                            )
                                          : Text(
                                              '${index + 1}',
                                              style: TextStyle(
                                                fontFamily:
                                                    AppleTypography.textFont,
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w600,
                                                color: isCurrent
                                                    ? p.accent
                                                    : p.textSecondary,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                            ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          track.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontFamily:
                                                AppleTypography.textFont,
                                            fontSize: 14.5,
                                            fontWeight: isCurrent
                                                ? FontWeight.w700
                                                : FontWeight.w600,
                                            color: isCurrent
                                                ? p.accent
                                                : p.textPrimary,
                                          ),
                                        ),
                                        if (showArtist) ...[
                                          const SizedBox(height: 2),
                                          Text(
                                            track.artist,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontFamily:
                                                  AppleTypography.textFont,
                                              fontSize: 12,
                                              color: p.textSecondary,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    _formatTrackDuration(track.duration),
                                    style: TextStyle(
                                      fontFamily: AppleTypography.textFont,
                                      fontSize: 12,
                                      color: p.textSecondary,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  RepaintBoundary(
                                    child: OfflineDownloadButton(
                                      track: track,
                                      size: 20,
                                      inactiveColor: p.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AlbumActionPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool filled;
  final Color accent;
  final Color foreground;
  final VoidCallback? onTap;

  const _AlbumActionPill({
    required this.icon,
    required this.label,
    required this.filled,
    required this.accent,
    required this.foreground,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 160),
        opacity: onTap == null ? 0.45 : 1.0,
        child: Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: filled
                ? accent
                : (p.isLight
                    ? Colors.black.withValues(alpha: 0.06)
                    : Colors.white.withValues(alpha: 0.11)),
            borderRadius: BorderRadius.circular(14),
            border: filled
                ? null
                : Border.all(
                    color: Colors.white.withValues(alpha: 0.12),
                    width: 0.8,
                  ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 17, color: filled ? foreground : accent),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AppleTypography.textFont,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: foreground,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
