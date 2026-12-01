import 'dart:math';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/track_widgets.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  int _segment = 0;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = context.watch<AppState>();

    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Thư viện',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                    color: p.textPrimary,
                  ),
                ),
                GestureDetector(
                  onTap: () => showCreatePlaylistDialog(context),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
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
                          size: 14,
                          color: p.accentContrast,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Tạo playlist',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: p.accentContrast,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: p.panel,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.border),
              ),
              child: Row(
                children: [
                  _segBtn(context, 0, 'Thư viện của bạn'),
                  _segBtn(context, 1, 'Thống kê nghe nhạc'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _segment == 0
                ? _buildLibraryTab(context, state)
                : _StatsSubView(records: state.playRecords),
          ),
        ],
      ),
    );
  }

  Widget _segBtn(BuildContext context, int index, String label) {
    final p = context.palette;
    final active = _segment == index;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _segment = index),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: active ? p.accent.withValues(alpha: 0.18) : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: active ? p.accent.withValues(alpha: 0.4) : Colors.transparent,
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
    );
  }

  Widget _buildLibraryTab(BuildContext context, AppState state) {
    final p = context.palette;
    final totalBytes =
        state.downloads.fold<int>(0, (sum, d) => sum + d.fileSize);
    final totalMb = (totalBytes / (1024 * 1024)).toStringAsFixed(1);

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 140),
      children: [
        _LibraryCollectionTile(
          icon: CupertinoIcons.heart_fill,
          iconColors: const [Color(0xFF4F46E5), Color(0xFF38BDF8)],
          title: 'Bài hát đã thích',
          subtitle: '${state.likedSongs.length} bài hát',
          onTap: () => _openCollectionDetail(
            context,
            title: 'Bài hát đã thích',
            subtitle: '${state.likedSongs.length} bài hát đã lưu',
            tracks: state.likedSongs,
          ),
        ),
        const SizedBox(height: 10),
        _LibraryCollectionTile(
          icon: CupertinoIcons.arrow_down_circle_fill,
          iconColors: const [Color(0xFF0284C7), Color(0xFF0EA5E9)],
          title: 'Downloads (Ngoại tuyến)',
          subtitle: '${state.downloads.length} bài hát • $totalMb MB',
          onTap: () => _openDownloadsDetail(context),
        ),
        const SizedBox(height: 20),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Playlist cá nhân',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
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
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: p.panel,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: p.border),
            ),
            child: Column(
              children: [
                Icon(
                  CupertinoIcons.music_albums,
                  size: 32,
                  color: p.textSecondary,
                ),
                const SizedBox(height: 8),
                Text(
                  'Chưa có playlist cá nhân nào',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Tạo playlist để đồng bộ hai chiều với bản Desktop.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: p.textSecondary),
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
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: p.panel,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: p.border),
              ),
              child: ListTile(
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                leading: ArtworkImage(url: art, size: 50, borderRadius: 10),
                title: Text(
                  pl.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
                subtitle: Text(
                  '${pl.tracks.length} bài hát • ${pl.owner}',
                  style: TextStyle(fontSize: 12, color: p.textSecondary),
                ),
                trailing: IconButton(
                  icon: Icon(
                    CupertinoIcons.trash,
                    size: 18,
                    color: p.textSecondary,
                  ),
                  onPressed: () => state.deletePlaylist(pl.id),
                ),
                onTap: () => _openCollectionDetail(
                  context,
                  title: pl.name,
                  subtitle: '${pl.tracks.length} bài hát',
                  tracks: pl.tracks,
                  playlistId: pl.id,
                ),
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
      MaterialPageRoute(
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
      MaterialPageRoute(
        builder: (_) => const _DownloadsPage(),
      ),
    );
  }
}

class _LibraryCollectionTile extends StatelessWidget {
  final IconData icon;
  final List<Color> iconColors;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _LibraryCollectionTile({
    required this.icon,
    required this.iconColors,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: p.panel,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: p.border),
        ),
        child: Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: iconColors,
                ),
              ),
              child: Icon(icon, color: Colors.white, size: 24),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 12.5, color: p.textSecondary),
                  ),
                ],
              ),
            ),
            Icon(
              CupertinoIcons.chevron_right,
              size: 16,
              color: p.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

class _TrackCollectionPage extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = context.watch<AppState>();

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
      body: tracks.isEmpty
          ? Center(
              child: Text(
                'Chưa có bài hát nào trong danh sách này.',
                style: TextStyle(color: p.textSecondary, fontSize: 14),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 120),
              itemCount: tracks.length,
              itemBuilder: (_, idx) {
                final t = tracks[idx];
                return TrackTile(
                  track: t,
                  contextQueue: tracks,
                  trailing: playlistId != null
                      ? IconButton(
                          icon: Icon(
                            CupertinoIcons.minus_circle,
                            size: 19,
                            color: p.textSecondary,
                          ),
                          onPressed: () =>
                              state.removeTrackFromPlaylist(playlistId!, t.id),
                        )
                      : null,
                );
              },
            ),
    );
  }
}

class _DownloadsPage extends StatelessWidget {
  const _DownloadsPage();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = context.watch<AppState>();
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
      body: state.downloads.isEmpty
          ? Center(
              child: Text(
                'Chưa có bài hát nào được tải xuống ngoại tuyến.',
                style: TextStyle(color: p.textSecondary, fontSize: 14),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 120),
              itemCount: state.downloads.length,
              itemBuilder: (_, idx) {
                final rec = state.downloads[idx];
                final mb = (rec.fileSize / (1024 * 1024)).toStringAsFixed(1);
                return TrackTile(
                  track: rec.track,
                  contextQueue: tracks,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$mb MB',
                        style: TextStyle(fontSize: 11, color: p.textSecondary),
                      ),
                      IconButton(
                        icon: const Icon(
                          CupertinoIcons.trash,
                          size: 18,
                          color: Colors.redAccent,
                        ),
                        onPressed: () => state.deleteDownload(rec.track.id),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

class _StatsSubView extends StatefulWidget {
  final List<PlayHistoryRecord> records;

  const _StatsSubView({required this.records});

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
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 140),
      children: [
        Row(
          children: [
            ('7d', '7 ngày'),
            ('30d', '30 ngày'),
            ('all', 'Tất cả'),
          ].map((item) {
            final active = _range == item.$1;
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: GestureDetector(
                onTap: () => setState(() => _range = item.$1),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                  decoration: BoxDecoration(
                    color: active ? p.chipActiveBg : p.panel,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: active ? Colors.transparent : p.border,
                    ),
                  ),
                  child: Text(
                    item.$2,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active ? p.chipActiveFg : p.textSecondary,
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 14),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.9,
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
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: p.panel,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: p.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Đồng hồ thói quen nghe nhạc',
                    style: TextStyle(
                      fontSize: 14.5,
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
              const SizedBox(height: 12),
              Center(
                child: SizedBox(
                  width: 170,
                  height: 170,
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
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: p.textPrimary,
                            ),
                          ),
                          Text(
                            'cao điểm',
                            style: TextStyle(
                              fontSize: 10,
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
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: p.panel,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: p.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Khoảng thời gian trong tuần',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: p.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              ...List.generate(7, (idx) {
                final count = weekdayCounts[idx];
                final pct = count / maxWeekday;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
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
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: p.panel,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: p.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Bài hát nghe nhiều nhất',
                  style: TextStyle(
                    fontSize: 14.5,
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
                      size: 42,
                      borderRadius: 8,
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
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: p.panel,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: p.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Nghệ sĩ nghe nhiều nhất',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                ...topArtists.take(5).map((a) {
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: ArtworkImage(url: a.art, size: 40, isCircle: true),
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
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.panel,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: p.accent),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(fontSize: 11.5, color: p.textSecondary),
              ),
            ],
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w800,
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
