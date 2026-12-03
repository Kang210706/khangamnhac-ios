import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../services/music_api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_components.dart';
import '../widgets/track_widgets.dart';
import 'album_detail_screen.dart';

Future<void> openArtistProfileScreen(
  BuildContext context, {
  required String artistName,
  String? browseId,
  String? fallbackTrackTitle,
  String? initialArtworkUrl,
}) {
  return Navigator.of(context).push(
    CupertinoPageRoute<void>(
      builder: (_) => ArtistProfileScreen(
        artistName: artistName,
        browseId: browseId,
        fallbackTrackTitle: fallbackTrackTitle,
        initialArtworkUrl: initialArtworkUrl,
      ),
    ),
  );
}

class ArtistProfileScreen extends ConsumerStatefulWidget {
  final String artistName;
  final String? browseId;
  final String? fallbackTrackTitle;
  final String? initialArtworkUrl;

  const ArtistProfileScreen({
    super.key,
    required this.artistName,
    this.browseId,
    this.fallbackTrackTitle,
    this.initialArtworkUrl,
  });

  @override
  ConsumerState<ArtistProfileScreen> createState() =>
      _ArtistProfileScreenState();
}

class _ArtistProfileScreenState extends ConsumerState<ArtistProfileScreen> {
  ArtistProfileData? _data;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadRealTime();
  }

  Future<void> _loadRealTime() async {
    setState(() => _loading = true);
    final res = await MusicApiService.fetchArtistProfileRealTime(
      widget.artistName,
      browseId: widget.browseId,
      fallbackTrackTitle: widget.fallbackTrackTitle,
    );
    if (!mounted) return;
    setState(() {
      _data = res;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);
    final displayName = _data?.name ??
        MusicApiService.extractRealArtistQuery(
          widget.artistName,
          fallbackTitle: widget.fallbackTrackTitle,
        );
    final avatarUrl = _data?.artworkUrl ??
        widget.initialArtworkUrl ??
        kFallbackArtwork;
    final artistId = _data?.id ?? widget.browseId ?? '';
    final isFollowed = state.isArtistFollowed(displayName);
    final songs = _data?.songs ?? const [];
    final albums = _data?.albums ?? const [];

    return Scaffold(
      backgroundColor: p.canvas,
      body: AmbientStudioBackdrop(
        child: RefreshIndicator(
          color: p.accent,
          backgroundColor: p.panel,
          onRefresh: _loadRealTime,
          child: CustomScrollView(
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              SliverAppBar(
                pinned: true,
                expandedHeight: 280,
                backgroundColor: p.canvas.withValues(alpha: 0.92),
                leading: IconButton(
                  icon: Icon(
                    CupertinoIcons.chevron_back,
                    color: p.textPrimary,
                    size: 24,
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                flexibleSpace: FlexibleSpaceBar(
                  centerTitle: true,
                  titlePadding: const EdgeInsets.only(bottom: 14),
                  title: Text(
                    displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AppleTypography.displayFont,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: p.textPrimary,
                    ),
                  ),
                  background: Stack(
                    fit: StackFit.expand,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              p.accent.withValues(alpha: 0.25),
                              p.canvas,
                            ],
                          ),
                        ),
                      ),
                      SafeArea(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.all(3),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: p.accent.withValues(alpha: 0.45),
                                  width: 2,
                                ),
                              ),
                              child: ArtworkImage(
                                url: avatarUrl,
                                size: 132,
                                isCircle: true,
                                memCacheSize: 420,
                              ),
                            ),
                            if ((_data?.subscribers ?? '').isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Text(
                                _data!.subscribers,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: p.textSecondary,
                                ),
                              ),
                            ],
                            const SizedBox(height: 36),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 20),
                  child: Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: p.accent,
                            foregroundColor: p.accentContrast,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: songs.isEmpty
                              ? null
                              : () {
                                  HapticFeedback.lightImpact();
                                  state.playTrack(
                                    songs.first,
                                    contextQueue: songs,
                                  );
                                },
                          icon: const Icon(Icons.play_arrow_rounded, size: 22),
                          label: const Text(
                            'Phát tất cả',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor:
                              isFollowed ? p.accent : p.textPrimary,
                          backgroundColor: isFollowed
                              ? p.accent.withValues(alpha: 0.14)
                              : p.card,
                          side: BorderSide(
                            color: isFollowed ? p.accent : p.border,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 13,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          state.toggleFollowArtist(
                            id: artistId,
                            name: displayName,
                            avatar: avatarUrl,
                          );
                        },
                        icon: Icon(
                          isFollowed
                              ? CupertinoIcons.checkmark_alt
                              : CupertinoIcons.person_badge_plus_fill,
                          size: 18,
                        ),
                        label: Text(
                          isFollowed ? 'Đang theo dõi' : 'Theo dõi',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_loading)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 48),
                    child: Center(child: CupertinoActivityIndicator(radius: 13)),
                  ),
                )
              else ...[
                if (songs.isNotEmpty) ...[
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
                    sliver: SliverToBoxAdapter(
                      child: Text(
                        'Bài hát (${songs.length})',
                        style: AppleTypography.sectionTitle(p.textPrimary),
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
                    sliver: SliverList.separated(
                      itemCount: songs.length,
                      separatorBuilder: (_, __) => Divider(
                        height: 0.5,
                        thickness: 0.5,
                        indent: 74,
                        color: p.border,
                      ),
                      itemBuilder: (_, idx) => TrackTile(
                        track: songs[idx],
                        contextQueue: songs,
                        appleMusicStyle: true,
                      ),
                    ),
                  ),
                ],
                if (albums.isNotEmpty) ...[
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
                    sliver: SliverToBoxAdapter(
                      child: Text(
                        'Album & EP (${albums.length})',
                        style: AppleTypography.sectionTitle(p.textPrimary),
                      ),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 32),
                    sliver: SliverToBoxAdapter(
                      child: SizedBox(
                        height: 210,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          physics: const BouncingScrollPhysics(),
                          itemCount: albums.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(width: 14),
                          itemBuilder: (_, idx) {
                            final album = albums[idx];
                            return GestureDetector(
                              onTap: () {
                                HapticFeedback.lightImpact();
                                openAlbumDetailScreen(context, album: album);
                              },
                              child: SizedBox(
                                width: 142,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    ArtworkImage(
                                      url: album.artworkUrl,
                                      size: 142,
                                      borderRadius: 12,
                                      memCacheSize: 420,
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      album.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                        height: 1.2,
                                        color: p.textPrimary,
                                      ),
                                    ),
                                    if ((album.year ?? '').isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        album.year!,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: p.textSecondary,
                                        ),
                                      ),
                                    ],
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
                if (songs.isEmpty && albums.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Center(
                        child: Text(
                          'Không tìm thấy danh mục bài hát của nghệ sĩ này.',
                          style: TextStyle(color: p.textSecondary),
                        ),
                      ),
                    ),
                  ),
              ],
              const SliverToBoxAdapter(child: SizedBox(height: 100)),
            ],
          ),
        ),
      ),
    );
  }
}
