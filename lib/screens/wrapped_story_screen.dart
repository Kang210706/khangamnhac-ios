import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/khang_logo.dart';
import '../widgets/track_widgets.dart';

Future<void> openWrappedStoryScreen(BuildContext context) {
  HapticFeedback.lightImpact();
  return Navigator.of(context).push(
    PageRouteBuilder<void>(
      pageBuilder: (_, __, ___) => const WrappedStoryScreen(),
      transitionsBuilder: (_, anim, __, child) {
        return FadeTransition(opacity: anim, child: child);
      },
      transitionDuration: const Duration(milliseconds: 260),
    ),
  );
}

class WrappedStoryScreen extends ConsumerStatefulWidget {
  const WrappedStoryScreen({super.key});

  @override
  ConsumerState<WrappedStoryScreen> createState() => _WrappedStoryScreenState();
}

class _WrappedStoryScreenState extends ConsumerState<WrappedStoryScreen> {
  static const MethodChannel _photoChannel =
      MethodChannel('khang_music/photo_saver');

  final PageController _pageController = PageController();
  final List<GlobalKey> _cardKeys = List.generate(5, (_) => GlobalKey());
  int _currentPage = 0;
  bool _saving = false;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _goToPage(int index) {
    final target = index.clamp(0, 4);
    if (target == _currentPage) return;
    HapticFeedback.selectionClick();
    _pageController.animateToPage(
      target,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _saveCurrentCardHd() async {
    if (_saving) return;
    HapticFeedback.mediumImpact();
    setState(() => _saving = true);

    try {
      final ctx = _cardKeys[_currentPage].currentContext;
      final boundary =
          ctx?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) {
        throw Exception('Không thể chụp khung hình.');
      }

      final ui.Image image = await boundary.toImage(pixelRatio: 3.0);
      final byteData =
          await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (byteData == null) {
        throw Exception('Không thể mã hóa ảnh PNG.');
      }
      final pngBytes = byteData.buffer.asUint8List();

      if (Platform.isIOS) {
        await _photoChannel.invokeMethod<dynamic>('saveImageBytes', pngBytes);
      } else {
        final docs = await getApplicationDocumentsDirectory();
        final file = File(
          '${docs.path}/wrapped_${DateTime.now().millisecondsSinceEpoch}.png',
        );
        await file.writeAsBytes(pngBytes, flush: true);
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
            'Đã lưu ảnh Wrapped HD vào Thư viện Ảnh.',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF1C1C1E),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
            'Chưa thể lưu ảnh. Hãy kiểm tra quyền Thư viện Ảnh trong Cài đặt.',
          ),
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFFFF453A),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  _WrappedStats _computeStats(AppState state) {
    final records = state.playRecords;
    final history = state.history;
    final liked = state.likedSongs;

    int totalSeconds = 0;
    final trackCounts = <String, ({Track track, int plays, int seconds})>{};
    final artistCounts = <String, ({String name, String avatar, int plays, int seconds})>{};
    final genreCounts = <String, int>{};
    final hourBuckets = [0, 0, 0, 0];
    final monthSeconds = List<int>.filled(12, 0);
    final activeDaySet = <String>{};

    void recordGenre(String title, String artist, int dur) {
      final hay = '$title $artist'.toLowerCase();
      String g = 'V-Pop';
      if (dur >= 780 || hay.contains('podcast') || hay.contains('vietcetera')) {
        g = 'Podcast';
      } else if (['mck', 'hieuthuhai', 'low g', 'obito', 'tlinh', 'rhyder', 'rap']
          .any((k) => hay.contains(k))) {
        g = 'Rap / Hip-hop';
      } else if (['vũ.', 'ngọt', 'chillies', 'ballad', 'indie', 'buitruonglinh']
          .any((k) => hay.contains(k))) {
        g = 'Ballad / Indie';
      } else if (!RegExp(
        r'[àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ]',
        caseSensitive: false,
      ).hasMatch(hay)) {
        g = 'US-UK';
      }
      genreCounts[g] = (genreCounts[g] ?? 0) + 1;
    }

    if (records.isNotEmpty) {
      for (final r in records) {
        final dur = r.durationListened > 0 ? r.durationListened : 180;
        totalSeconds += dur;
        final prevT = trackCounts[r.trackId];
        trackCounts[r.trackId] = (
          track: prevT?.track ??
              Track(
                id: r.trackId,
                title: r.title,
                artist: r.artist,
                album: r.album,
                artworkUrl: r.artworkUrl,
                duration: dur,
              ),
          plays: (prevT?.plays ?? 0) + 1,
          seconds: (prevT?.seconds ?? 0) + dur,
        );

        final artistKey = r.artist.split(',').first.trim();
        if (artistKey.isNotEmpty) {
          final prevA = artistCounts[artistKey.toLowerCase()];
          artistCounts[artistKey.toLowerCase()] = (
            name: prevA?.name ?? artistKey,
            avatar: prevA?.avatar ?? r.artworkUrl,
            plays: (prevA?.plays ?? 0) + 1,
            seconds: (prevA?.seconds ?? 0) + dur,
          );
        }
        final dt = DateTime.fromMillisecondsSinceEpoch(r.playedAt);
        final hr = dt.hour;
        if (hr >= 5 && hr < 12) {
          hourBuckets[0]++;
        } else if (hr >= 12 && hr < 17) {
          hourBuckets[1]++;
        } else if (hr >= 17 && hr < 22) {
          hourBuckets[2]++;
        } else {
          hourBuckets[3]++;
        }
        monthSeconds[(dt.month - 1).clamp(0, 11)] += dur;
        activeDaySet.add('${dt.year}-${dt.month}-${dt.day}');
        recordGenre(r.title, r.artist, r.durationListened);
      }
    } else {
      final fallback = [...history, ...liked];
      for (final t in fallback) {
        final dur = t.duration > 0 ? t.duration : 210;
        totalSeconds += dur;
        final prevT = trackCounts[t.id];
        trackCounts[t.id] = (
          track: t,
          plays: (prevT?.plays ?? 0) + 1,
          seconds: (prevT?.seconds ?? 0) + dur,
        );
        final artistKey = t.artist.split(',').first.trim();
        if (artistKey.isNotEmpty) {
          final prevA = artistCounts[artistKey.toLowerCase()];
          artistCounts[artistKey.toLowerCase()] = (
            name: prevA?.name ?? artistKey,
            avatar: prevA?.avatar ?? t.artworkUrl,
            plays: (prevA?.plays ?? 0) + 1,
            seconds: (prevA?.seconds ?? 0) + dur,
          );
        }
        recordGenre(t.title, t.artist, t.duration);
      }
    }

    final sortedTracks = trackCounts.values.toList()
      ..sort((a, b) => b.plays != a.plays
          ? b.plays.compareTo(a.plays)
          : b.seconds.compareTo(a.seconds));
    final sortedArtists = artistCounts.values.toList()
      ..sort((a, b) => b.plays != a.plays
          ? b.plays.compareTo(a.plays)
          : b.seconds.compareTo(a.seconds));
    final sortedGenres = genreCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    var peakBucket = 2;
    var maxBucketVal = -1;
    for (var i = 0; i < 4; i++) {
      if (hourBuckets[i] > maxBucketVal) {
        maxBucketVal = hourBuckets[i];
        peakBucket = i;
      }
    }

    var peakMonthIdx = DateTime.now().month - 1;
    var maxMonthVal = -1;
    for (var m = 0; m < 12; m++) {
      if (monthSeconds[m] > maxMonthVal) {
        maxMonthVal = monthSeconds[m];
        peakMonthIdx = m;
      }
    }

    const rhythmLabels = [
      'Buổi sáng (05:00 – 12:00)',
      'Buổi chiều (12:00 – 17:00)',
      'Buổi tối (17:00 – 22:00)',
      'Đêm khuya (22:00 – 05:00)',
    ];

    final totalPlays = records.isNotEmpty
        ? records.length
        : (history.isNotEmpty ? history.length : liked.length);

    var personaTitle = 'Nhà thám hiểm âm thanh';
    var personaDesc =
        'Bạn cân bằng giữa những giai điệu mới mẻ và các bản hit quen thuộc theo từng khoảnh khắc.';
    if (peakBucket == 3 && maxBucketVal > 0) {
      personaTitle = 'Tâm hồn đồng điệu đêm khuya';
      personaDesc =
          'Những giờ nghe nhạc sâu lắng nhất của bạn luôn diễn ra khi màn đêm buông xuống.';
    } else if (artistCounts.length >= 15) {
      personaTitle = 'Người sưu tầm đa sắc';
      personaDesc =
          'Bạn đã đi qua ${artistCounts.length} nghệ sĩ khác nhau với gu thưởng thức rộng mở.';
    } else if (sortedArtists.isNotEmpty &&
        totalPlays > 0 &&
        sortedArtists.first.plays / totalPlays >= 0.35) {
      personaTitle = 'Tín đồ trung thành';
      personaDesc =
          '${sortedArtists.first.name} là thanh âm định hình nên năm ${DateTime.now().year} của bạn.';
    }

    final topArtistSharePct = (sortedArtists.isNotEmpty && totalPlays > 0)
        ? ((sortedArtists.first.plays / totalPlays) * 100).round().clamp(1, 100)
        : 0;

    return _WrappedStats(
      year: DateTime.now().year,
      totalMinutes: (totalSeconds / 60).round(),
      totalPlays: totalPlays,
      activeDays: activeDaySet.isNotEmpty ? activeDaySet.length : (totalPlays > 0 ? 1 : 0),
      uniqueSongs: trackCounts.length,
      uniqueArtists: artistCounts.length,
      topTrack: sortedTracks.isNotEmpty ? sortedTracks.first.track : null,
      topTrackPlays: sortedTracks.isNotEmpty ? sortedTracks.first.plays : 0,
      top5Tracks: sortedTracks.take(5).toList(),
      topArtists: sortedArtists.take(5).toList(),
      topArtistSharePct: topArtistSharePct,
      topGenre: sortedGenres.isNotEmpty ? sortedGenres.first.key : 'V-Pop',
      monthSeconds: monthSeconds,
      peakMonthIdx: peakMonthIdx,
      rhythmLabel: rhythmLabels[peakBucket],
      personaTitle: personaTitle,
      personaDesc: personaDesc,
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appStateProvider);
    final stats = _computeStats(state);
    final mesh = state.meshColors;
    final c1 = mesh.isNotEmpty ? mesh[0] : const Color(0xFF0A84FF);
    final c2 = mesh.length > 1 ? mesh[1] : const Color(0xFF5E5CE6);
    final c3 = mesh.length > 2 ? mesh[2] : const Color(0xFF1C1C1E);

    return Scaffold(
      backgroundColor: const Color(0xFF060608),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Column(
                children: [
                  Row(
                    children: List.generate(5, (i) {
                      final active = i <= _currentPage;
                      return Expanded(
                        child: Container(
                          height: 3.2,
                          margin: EdgeInsets.only(right: i < 4 ? 6 : 0),
                          decoration: BoxDecoration(
                            color: active
                                ? Colors.white
                                : Colors.white.withValues(alpha: 0.24),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'WRAPPED',
                        style: TextStyle(
                          fontFamily: AppleTypography.displayFont,
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.8,
                          color: Colors.white70,
                        ),
                      ),
                      GestureDetector(
                        onTap: () => Navigator.of(context).pop(),
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white.withValues(alpha: 0.12),
                          ),
                          child: const Icon(
                            CupertinoIcons.xmark,
                            size: 16,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: GestureDetector(
                onTapUp: (details) {
                  final w = MediaQuery.of(context).size.width;
                  if (details.localPosition.dx < w * 0.3) {
                    _goToPage(_currentPage - 1);
                  } else if (details.localPosition.dx > w * 0.7) {
                    _goToPage(_currentPage + 1);
                  }
                },
                child: PageView(
                  controller: _pageController,
                  physics: const BouncingScrollPhysics(),
                  onPageChanged: (idx) {
                    HapticFeedback.selectionClick();
                    setState(() => _currentPage = idx);
                  },
                  children: [
                    _buildCardFrame(
                      key: _cardKeys[0],
                      gradientColors: [
                        Color.lerp(const Color(0xFF0A84FF), c1, 0.45)!,
                        const Color(0xFF0F172A),
                        const Color(0xFF050507),
                      ],
                      child: _OverviewCard(stats: stats),
                    ),
                    _buildCardFrame(
                      key: _cardKeys[1],
                      gradientColors: [
                        Color.lerp(const Color(0xFFFF375F), c2, 0.4)!,
                        const Color(0xFF1A1025),
                        const Color(0xFF08070B),
                      ],
                      child: _TopSongCard(stats: stats),
                    ),
                    _buildCardFrame(
                      key: _cardKeys[2],
                      gradientColors: [
                        Color.lerp(const Color(0xFFAF52DE), c3, 0.35)!,
                        const Color(0xFF131324),
                        const Color(0xFF07070A),
                      ],
                      child: _TopArtistsCard(stats: stats),
                    ),
                    _buildCardFrame(
                      key: _cardKeys[3],
                      gradientColors: [
                        Color.lerp(const Color(0xFF38BDF8), c2, 0.4)!,
                        const Color(0xFF0E1726),
                        const Color(0xFF07080D),
                      ],
                      child: _RhythmPersonaCard(stats: stats),
                    ),
                    _buildCardFrame(
                      key: _cardKeys[4],
                      gradientColors: [
                        Color.lerp(const Color(0xFF0A84FF), c1, 0.5)!,
                        Color.lerp(const Color(0xFF5E5CE6), c2, 0.5)!,
                        const Color(0xFF08080C),
                      ],
                      child: _ShareSummaryCard(stats: stats),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFF0A0A0D),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  onPressed: _saving ? null : _saveCurrentCardHd,
                  icon: _saving
                      ? const CupertinoActivityIndicator(
                          color: Color(0xFF0A0A0D),
                        )
                      : const Icon(
                          CupertinoIcons.arrow_down_to_line_alt,
                          size: 20,
                        ),
                  label: Text(
                    _saving
                        ? 'Đang xuất ảnh HD...'
                        : 'Tải ảnh chất lượng cao',
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCardFrame({
    required GlobalKey key,
    required List<Color> gradientColors,
    required Widget child,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
        child: AspectRatio(
          aspectRatio: 9 / 16,
          child: RepaintBoundary(
            key: key,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: gradientColors,
                  ),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.14),
                    width: 0.8,
                  ),
                ),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
                        child: child,
                      ),
                    ),
                    const Positioned(
                      right: 18,
                      bottom: 18,
                      child: KhangLogo(
                        size: 32,
                        borderRadius: 9,
                        showBorder: false,
                      ),
                    ),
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

class _WrappedStats {
  final int year;
  final int totalMinutes;
  final int totalPlays;
  final int activeDays;
  final int uniqueSongs;
  final int uniqueArtists;
  final Track? topTrack;
  final int topTrackPlays;
  final List<({Track track, int plays, int seconds})> top5Tracks;
  final List<({String name, String avatar, int plays, int seconds})> topArtists;
  final int topArtistSharePct;
  final String topGenre;
  final List<int> monthSeconds;
  final int peakMonthIdx;
  final String rhythmLabel;
  final String personaTitle;
  final String personaDesc;

  const _WrappedStats({
    required this.year,
    required this.totalMinutes,
    required this.totalPlays,
    required this.activeDays,
    required this.uniqueSongs,
    required this.uniqueArtists,
    required this.topTrack,
    required this.topTrackPlays,
    required this.top5Tracks,
    required this.topArtists,
    required this.topArtistSharePct,
    required this.topGenre,
    required this.monthSeconds,
    required this.peakMonthIdx,
    required this.rhythmLabel,
    required this.personaTitle,
    required this.personaDesc,
  });
}

class _OverviewCard extends StatelessWidget {
  final _WrappedStats stats;

  const _OverviewCard({required this.stats});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          'HÀNH TRÌNH ÂM NHẠC',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.6,
            color: Colors.white.withValues(alpha: 0.72),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          '${stats.totalMinutes}',
          style: const TextStyle(
            fontFamily: AppleTypography.displayFont,
            fontSize: 64,
            fontWeight: FontWeight.w800,
            letterSpacing: -2.0,
            height: 1.0,
            color: Colors.white,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'phút đắm chìm trong giai điệu',
          style: TextStyle(
            fontFamily: AppleTypography.displayFont,
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: Colors.white.withValues(alpha: 0.92),
          ),
        ),
        const SizedBox(height: 36),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${stats.totalPlays}',
                      style: const TextStyle(
                        fontFamily: AppleTypography.displayFont,
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    Text(
                      'Lượt phát',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Colors.white.withValues(alpha: 0.72),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${stats.uniqueSongs}',
                      style: const TextStyle(
                        fontFamily: AppleTypography.displayFont,
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    Text(
                      'Bài hát khác nhau',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Colors.white.withValues(alpha: 0.72),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TopSongCard extends StatelessWidget {
  final _WrappedStats stats;

  const _TopSongCard({required this.stats});

  @override
  Widget build(BuildContext context) {
    final track = stats.topTrack;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          'CA KHÚC CHÂN ÁI',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.6,
            color: Colors.white.withValues(alpha: 0.75),
          ),
        ),
        const SizedBox(height: 22),
        if (track != null) ...[
          Center(
            child: ArtworkImage(
              url: track.artworkUrl,
              size: 210,
              borderRadius: 20,
              highQuality: true,
            ),
          ),
          const SizedBox(height: 24),
          Text(
            track.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: AppleTypography.displayFont,
              fontSize: 26,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
              height: 1.15,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            track.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: Colors.white.withValues(alpha: 0.78),
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              'Nghe lại ${stats.topTrackPlays} lần',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
        ] else
          const Text(
            'Hãy nghe thêm nhạc để mở khóa ca khúc yêu thích nhất của bạn.',
            style: TextStyle(fontSize: 16, color: Colors.white70),
          ),
      ],
    );
  }
}

class _TopArtistsCard extends StatelessWidget {
  final _WrappedStats stats;

  const _TopArtistsCard({required this.stats});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          'NGHỆ SĨ HÀNG ĐẦU',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.6,
            color: Colors.white.withValues(alpha: 0.75),
          ),
        ),
        const SizedBox(height: 10),
        const Text(
          'Những giọng ca đồng hành cùng bạn',
          style: TextStyle(
            fontFamily: AppleTypography.displayFont,
            fontSize: 24,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.4,
            height: 1.2,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 26),
        if (stats.topArtists.isEmpty)
          const Text(
            'Chưa có đủ dữ liệu nghệ sĩ.',
            style: TextStyle(fontSize: 15, color: Colors.white70),
          )
        else
          ...List.generate(stats.topArtists.length, (i) {
            final a = stats.topArtists[i];
            return Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Row(
                  children: [
                    Text(
                      '0${i + 1}',
                      style: const TextStyle(
                        fontFamily: AppleTypography.displayFont,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: Colors.white70,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 12),
                    ArtworkImage(
                      url: a.avatar,
                      size: 52,
                      isCircle: true,
                      memCacheSize: 160,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            a.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            '${a.plays} lượt nghe',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: Colors.white.withValues(alpha: 0.72),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }
}

class _RhythmPersonaCard extends StatelessWidget {
  final _WrappedStats stats;
  const _RhythmPersonaCard({required this.stats});

  @override
  Widget build(BuildContext context) {
    const monthLabels = [
      'T1', 'T2', 'T3', 'T4', 'T5', 'T6',
      'T7', 'T8', 'T9', 'T10', 'T11', 'T12',
    ];
    final maxMonth = stats.monthSeconds.fold<int>(1, (a, b) => a > b ? a : b);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'NHỊP ĐIỆU & CÁ TÍNH ${stats.year}',
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.5,
            color: Colors.white.withValues(alpha: 0.72),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          stats.personaTitle,
          style: const TextStyle(
            fontFamily: AppleTypography.displayFont,
            fontSize: 28,
            fontWeight: FontWeight.w800,
            height: 1.15,
            letterSpacing: -0.6,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          stats.personaDesc,
          style: TextStyle(
            fontSize: 14,
            height: 1.45,
            color: Colors.white.withValues(alpha: 0.8),
          ),
        ),
        const SizedBox(height: 22),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'KHUNG GIỜ VÀNG',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                  color: Colors.white.withValues(alpha: 0.65),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                stats.rhythmLabel,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Text(
          'BIỂU ĐỒ 12 THÁNG (ĐỈNH: ${monthLabels[stats.peakMonthIdx]})',
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.1,
            color: Colors.white.withValues(alpha: 0.68),
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 110,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: List.generate(12, (i) {
              final ratio = stats.monthSeconds[i] / maxMonth;
              final barH = (12.0 + ratio * 74.0).clamp(12.0, 86.0);
              final isPeak = i == stats.peakMonthIdx;
              return Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Container(
                      height: barH,
                      margin: const EdgeInsets.symmetric(horizontal: 2.5),
                      decoration: BoxDecoration(
                        color: isPeak
                            ? const Color(0xFF38BDF8)
                            : Colors.white.withValues(alpha: 0.28),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      monthLabels[i],
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: isPeak ? FontWeight.w800 : FontWeight.w600,
                        color: isPeak
                            ? const Color(0xFF38BDF8)
                            : Colors.white.withValues(alpha: 0.6),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ),
        ),
        const Spacer(),
        Row(
          children: [
            Expanded(
              child: Text(
                '${stats.activeDays} ngày hoạt động',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Colors.white.withValues(alpha: 0.8),
                ),
              ),
            ),
            Text(
              '${stats.uniqueArtists} nghệ sĩ',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: Colors.white.withValues(alpha: 0.8),
              ),
            ),
          ],
        ),
        const SizedBox(height: 30),
      ],
    );
  }
}

class _ShareSummaryCard extends StatelessWidget {
  final _WrappedStats stats;

  const _ShareSummaryCard({required this.stats});

  @override
  Widget build(BuildContext context) {
    final top = stats.topTrack;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'TỔNG KẾT GU ÂM NHẠC',
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.6,
            color: Colors.white.withValues(alpha: 0.75),
          ),
        ),
        const SizedBox(height: 16),
        if (top != null)
          Center(
            child: ArtworkImage(
              url: top.artworkUrl,
              size: 164,
              borderRadius: 18,
              highQuality: true,
            ),
          ),
        const SizedBox(height: 20),
        _summaryBlock(
          'CA KHÚC HÀNG ĐẦU',
          top != null ? '${top.title} — ${top.artist}' : 'Đang cập nhật',
        ),
        const SizedBox(height: 14),
        _summaryBlock(
          'TOP NGHỆ SĨ',
          stats.topArtists.isNotEmpty
              ? stats.topArtists.map((a) => a.name).join(' • ')
              : 'Đang cập nhật',
        ),
        const Spacer(),
        Row(
          children: [
            Expanded(
              child: _metricPill('THỂ LOẠI CHỦ ĐẠO', stats.topGenre),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _metricPill('TỔNG PHÚT NGHE', '${stats.totalMinutes} phút'),
            ),
          ],
        ),
        const SizedBox(height: 36),
      ],
    );
  }

  Widget _summaryBlock(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.2,
            color: Colors.white.withValues(alpha: 0.65),
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontFamily: AppleTypography.displayFont,
            fontSize: 17,
            fontWeight: FontWeight.w700,
            height: 1.2,
            color: Colors.white,
          ),
        ),
      ],
    );
  }

  Widget _metricPill(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.9,
              color: Colors.white.withValues(alpha: 0.65),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: AppleTypography.displayFont,
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}
