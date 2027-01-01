import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/music_models.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../utils/search_matcher.dart';
import '../widgets/glass_components.dart';
import '../widgets/track_widgets.dart';
import 'now_playing_screen.dart';

class HistoryDateGroup {
  final String key;
  final String label;
  final List<Track> tracks;

  const HistoryDateGroup({
    required this.key,
    required this.label,
    required this.tracks,
  });
}

/// Groups listening history into Today / Yesterday / This Week / Earlier,
/// deduplicating per day bucket newest-first and supporting Vietnamese search filtering.
List<HistoryDateGroup> groupListeningHistory({
  required List<PlayHistoryRecord> records,
  required List<Track> fallbackHistory,
  String query = '',
  DateTime? now,
}) {
  final refNow = now ?? DateTime.now();
  final todayStart = DateTime(refNow.year, refNow.month, refNow.day);
  final yesterdayStart = todayStart.subtract(const Duration(days: 1));
  final weekStart = todayStart.subtract(const Duration(days: 6));

  final fallbackById = <String, Track>{
    for (final t in fallbackHistory)
      if (t.id.isNotEmpty) t.id: t,
  };

  final normQuery = SearchMatcher.normalizeQuery(query);
  bool matchesQuery(Track t) {
    if (normQuery.compact.isEmpty) return true;
    final haystack = '${t.title} ${t.artist} ${t.album}';
    final normHay = SearchMatcher.normalizeQuery(haystack);
    return normHay.ascii.contains(normQuery.ascii) ||
        normHay.compact.contains(normQuery.compact);
  }

  final buckets = <String, List<Track>>{
    'today': [],
    'yesterday': [],
    'week': [],
    'earlier': [],
  };
  final seenPerBucket = <String, Set<String>>{
    'today': {},
    'yesterday': {},
    'week': {},
    'earlier': {},
  };
  final seenAnywhere = <String>{};

  final sorted = List<PlayHistoryRecord>.from(records)
    ..sort((a, b) => b.playedAt.compareTo(a.playedAt));

  for (final rec in sorted) {
    if (rec.trackId.isEmpty) continue;
    final enriched = fallbackById[rec.trackId];
    final track = enriched ??
        Track(
          id: rec.trackId,
          title: rec.title,
          artist: rec.artist,
          album: rec.album,
          artworkUrl: rec.artworkUrl,
        );
    if (!matchesQuery(track)) continue;

    final playedAt = DateTime.fromMillisecondsSinceEpoch(rec.playedAt);
    final String bucketKey;
    if (!playedAt.isBefore(todayStart)) {
      bucketKey = 'today';
    } else if (!playedAt.isBefore(yesterdayStart)) {
      bucketKey = 'yesterday';
    } else if (!playedAt.isBefore(weekStart)) {
      bucketKey = 'week';
    } else {
      bucketKey = 'earlier';
    }

    if (seenPerBucket[bucketKey]!.add(track.id)) {
      buckets[bucketKey]!.add(track);
      seenAnywhere.add(track.id);
    }
  }

  for (final t in fallbackHistory) {
    if (t.id.isEmpty || seenAnywhere.contains(t.id)) continue;
    if (!matchesQuery(t)) continue;
    if (seenPerBucket['earlier']!.add(t.id)) {
      buckets['earlier']!.add(t);
    }
  }

  final labels = {
    'today': tr('Hôm nay', 'Today'),
    'yesterday': tr('Hôm qua', 'Yesterday'),
    'week': tr('7 ngày qua', 'Past 7 Days'),
    'earlier': tr('Trước đó', 'Earlier'),
  };

  return [
    for (final k in const ['today', 'yesterday', 'week', 'earlier'])
      if (buckets[k]!.isNotEmpty)
        HistoryDateGroup(key: k, label: labels[k]!, tracks: buckets[k]!),
  ];
}

Future<void> openListeningHistoryScreen(BuildContext context) {
  HapticFeedback.lightImpact();
  return Navigator.of(context).push(
    CupertinoPageRoute<void>(builder: (_) => const ListeningHistoryScreen()),
  );
}

class ListeningHistoryScreen extends ConsumerStatefulWidget {
  const ListeningHistoryScreen({super.key});

  @override
  ConsumerState<ListeningHistoryScreen> createState() =>
      _ListeningHistoryScreenState();
}

class _ListeningHistoryScreenState
    extends ConsumerState<ListeningHistoryScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _confirmClearAll(AppState state) async {
    final p = context.palette;
    final confirmed = await showAppleCenterDialog<bool>(
      context: context,
      maxWidth: 320,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('Xóa lịch sử nghe?', 'Clear listening history?'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 17.5,
                fontWeight: FontWeight.w700,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              tr(
                'Tất cả bài hát trong lịch sử nghe trên thiết bị sẽ được xóa.',
                'All tracks in your local listening history will be removed.',
              ),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.38,
                color: p.textSecondary,
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.of(ctx).pop(false),
                    child: Text(
                      tr('Hủy', 'Cancel'),
                      style: TextStyle(color: p.textSecondary, fontSize: 15),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFFF453A),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () => Navigator.of(ctx).pop(true),
                    child: Text(
                      tr('Xóa tất cả', 'Clear All'),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (confirmed == true) {
      HapticFeedback.mediumImpact();
      state.clearListeningHistory();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = ref.watch(appStateProvider);
    final groups = groupListeningHistory(
      records: state.playRecords,
      fallbackHistory: state.history,
      query: _query,
    );
    final hasAnyHistory =
        state.playRecords.isNotEmpty || state.history.isNotEmpty;
    final flatQueue = [for (final g in groups) ...g.tracks];

    return Scaffold(
      backgroundColor: p.canvas,
      appBar: AppBar(
        backgroundColor: p.canvas,
        foregroundColor: p.textPrimary,
        title: Text(
          tr('Lịch sử nghe', 'Listening History'),
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: p.textPrimary,
          ),
        ),
        centerTitle: true,
        actions: [
          if (hasAnyHistory)
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              onPressed: () => _confirmClearAll(state),
              child: Text(
                tr('Xóa', 'Clear'),
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: p.accent,
                ),
              ),
            ),
        ],
      ),
      body: ResponsiveCenter(
        maxWidth: 780,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: CupertinoSearchTextField(
                controller: _searchCtrl,
                placeholder: tr(
                  'Tìm bài hát hoặc nghệ sĩ đã nghe...',
                  'Filter songs or artists...',
                ),
                backgroundColor: p.panel,
                style: TextStyle(color: p.textPrimary, fontSize: 15),
                placeholderStyle: TextStyle(
                  color: p.textSecondary,
                  fontSize: 14.5,
                ),
                itemColor: p.textSecondary,
                borderRadius: BorderRadius.circular(12),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            Expanded(
              child: groups.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              CupertinoIcons.clock,
                              size: 46,
                              color: p.textSecondary.withValues(alpha: 0.45),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              _query.trim().isNotEmpty
                                  ? tr(
                                      'Không tìm thấy bài hát phù hợp.',
                                      'No matching tracks found.',
                                    )
                                  : tr(
                                      'Chưa có lịch sử nghe nào.',
                                      'No listening history yet.',
                                    ),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 15,
                                color: p.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : ListView.builder(
                      physics: const BouncingScrollPhysics(
                        parent: AlwaysScrollableScrollPhysics(),
                      ),
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 120),
                      itemCount: groups.length,
                      itemBuilder: (context, gIdx) {
                        final group = groups[gIdx];
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
                              child: Text(
                                group.label.toUpperCase(),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.45,
                                  color: p.textSecondary,
                                ),
                              ),
                            ),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: ColoredBox(
                                color: p.panel,
                                child: Column(
                                  children: [
                                    for (var i = 0;
                                        i < group.tracks.length;
                                        i++) ...[
                                      if (i > 0)
                                        Divider(
                                          height: 0.5,
                                          thickness: 0.5,
                                          indent: 72,
                                          color: p.border,
                                        ),
                                      Dismissible(
                                        key: ValueKey(
                                          'hist_${group.key}_${group.tracks[i].id}',
                                        ),
                                        direction: DismissDirection.endToStart,
                                        onDismissed: (_) {
                                          HapticFeedback.lightImpact();
                                          state.removeHistoryTrack(
                                            group.tracks[i].id,
                                          );
                                        },
                                        background: Container(
                                          alignment: Alignment.centerRight,
                                          padding:
                                              const EdgeInsets.only(right: 18),
                                          color: const Color(0xFFFF453A),
                                          child: const Icon(
                                            CupertinoIcons.trash,
                                            color: Colors.white,
                                            size: 19,
                                          ),
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 4,
                                          ),
                                          child: TrackTile(
                                            track: group.tracks[i],
                                            contextQueue: flatQueue,
                                            appleMusicStyle: true,
                                            onTapOverride: () {
                                              state.playTrack(
                                                group.tracks[i],
                                                contextQueue: flatQueue,
                                              );
                                              openNowPlayingSheet(context);
                                            },
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ],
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
