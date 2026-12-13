import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/providers/app_state.dart';
import 'package:khangamnhac_mobile/screens/wrapped_story_screen.dart';
import 'package:khangamnhac_mobile/services/audio_handler.dart';
import 'package:khangamnhac_mobile/services/supabase_sync_service.dart';
import 'package:khangamnhac_mobile/theme/app_theme.dart';
import 'package:khangamnhac_mobile/widgets/scifi_cover_transition.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAudioHandler implements KhangAudioHandler {
  @override
  Stream<bool> get playingStream => const Stream<bool>.empty();

  @override
  Stream<bool> get bufferingStream => const Stream<bool>.empty();

  @override
  Stream<Duration> get positionStream => const Stream<Duration>.empty();

  @override
  Stream<Duration> get durationStream => const Stream<Duration>.empty();

  @override
  bool get isPlaying => false;

  @override
  Duration get currentDuration => Duration.zero;

  @override
  Future<void> setNormalizedVolume(bool enabled) async {}

  @override
  Future<void> setNativeLoopMode(RepeatMode mode) async {}

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('mergePlayHistoryRecords deduplicates 15s buckets, takes max duration, sorts desc, and caps at 500', () {
    const baseMs = 1770000000000; // inside 15000ms bucket
    final bucketStart = (baseMs ~/ 15000) * 15000;

    final local = <PlayHistoryRecord>[
      PlayHistoryRecord(
        trackId: 'yt-a',
        title: 'Track A',
        artist: 'Artist A',
        album: 'Single',
        artworkUrl: kFallbackArtwork,
        playedAt: bucketStart + 2000,
        durationListened: 95,
      ),
      for (var i = 0; i < 420; i++)
        PlayHistoryRecord(
          trackId: 'yt-local-$i',
          title: 'Local $i',
          artist: 'Artist $i',
          album: 'Album $i',
          artworkUrl: 'https://example.com/$i.jpg',
          playedAt: bucketStart - (i + 1) * 30000,
          durationListened: 180,
        ),
    ];

    final cloud = <PlayHistoryRecord>[
      // Same track & same 15s bucket -> should merge with max duration (210) & richer artwork
      PlayHistoryRecord(
        trackId: 'yt-a',
        title: 'Track A',
        artist: 'Artist A',
        album: 'Album A',
        artworkUrl: 'https://example.com/a.jpg',
        playedAt: bucketStart + 9000,
        durationListened: 210,
      ),
      for (var i = 0; i < 150; i++)
        PlayHistoryRecord(
          trackId: 'yt-cloud-$i',
          title: 'Cloud $i',
          artist: 'Cloud Artist $i',
          album: 'Single',
          artworkUrl: 'https://example.com/c$i.jpg',
          playedAt: bucketStart + 60000 + i * 30000,
          durationListened: 160,
        ),
    ];

    final merged = SupabaseSyncService.mergePlayHistoryRecords(local, cloud);
    expect(merged.length, AppState.maxPlayRecords);
    expect(AppState.maxPlayRecords, 500);

    // Sorted descending by playedAt
    for (var i = 1; i < merged.length; i++) {
      expect(merged[i - 1].playedAt >= merged[i].playedAt, isTrue);
    }

    final mergedA = merged.firstWhere((r) => r.trackId == 'yt-a');
    expect(mergedA.durationListened, 210);
    expect(mergedA.playedAt, bucketStart + 9000);
    expect(mergedA.artworkUrl, 'https://example.com/a.jpg');
    expect(mergedA.album, 'Album A');
  });

  test('computeWrappedSummary filters to currentYear, uses real durationListened, and matches Desktop math', () {
    final now = DateTime(2026, 7, 15, 23, 30);
    final prevYearMs = DateTime(2025, 12, 20, 14, 0).millisecondsSinceEpoch;
    final julyNight1 = DateTime(2026, 7, 10, 23, 15).millisecondsSinceEpoch;
    final julyNight2 = DateTime(2026, 7, 11, 23, 45).millisecondsSinceEpoch;
    final marchDay = DateTime(2026, 3, 5, 10, 0).millisecondsSinceEpoch;

    final records = [
      // Should be ignored (2025)
      PlayHistoryRecord(
        trackId: 'old-1',
        title: 'Old Song',
        artist: 'Old Artist',
        album: 'Single',
        artworkUrl: kFallbackArtwork,
        playedAt: prevYearMs,
        durationListened: 6000,
      ),
      PlayHistoryRecord(
        trackId: 't1',
        title: 'Chắc Ai Đó Sẽ Về',
        artist: 'Sơn Tùng M-TP, Feature',
        album: 'Single',
        artworkUrl: 'https://example.com/1.jpg',
        playedAt: julyNight1,
        durationListened: 240,
      ),
      PlayHistoryRecord(
        trackId: 't1',
        title: 'Chắc Ai Đó Sẽ Về',
        artist: 'Sơn Tùng M-TP',
        album: 'Single',
        artworkUrl: 'https://example.com/1.jpg',
        playedAt: julyNight2,
        durationListened: 240,
      ),
      PlayHistoryRecord(
        trackId: 't2',
        title: 'Midnight Drift',
        artist: 'MCK',
        album: 'Single',
        artworkUrl: 'https://example.com/2.jpg',
        playedAt: marchDay,
        durationListened: 0, // Zero real duration -> no fake 180s inflation
      ),
    ];

    final summary = computeWrappedSummary(
      records: records,
      history: const [],
      likedSongs: const [],
      isEn: false,
      now: now,
    );

    expect(summary.year, 2026);
    expect(summary.totalPlays, 3);
    expect(summary.totalMinutes, 8); // (240 + 240 + 0) / 60 = 8
    expect(summary.activeDays, 3);
    expect(summary.uniqueTracks, 2);
    expect(summary.uniqueArtists, 2);
    expect(summary.topTrack?.trackId, 't1');
    expect(summary.topTrack?.plays, 2);
    expect(summary.topArtist?.artist, 'Sơn Tùng M-TP');
    expect(summary.topArtistSharePct, 67);
    expect(summary.monthSeconds[6], 480); // July (0-based 6)
    expect(summary.monthSeconds[2], 0); // March (0-based 2)
    expect(summary.peakMonthIdx, 6);
    expect(summary.rhythmLabel, 'Đêm khuya (22:00 – 05:00)');
    expect(summary.personaTitle, 'Tâm hồn đồng điệu đêm khuya');
    expect(summary.topGenre, 'V-Pop');

    // Empty currentYear records falls back cleanly to history + liked
    final fallbackSummary = computeWrappedSummary(
      records: [records.first], // only 2025 record
      history: const [
        Track(id: 'fb-1', title: 'Track FB', artist: 'MCK', duration: 120),
      ],
      likedSongs: const [
        Track(id: 'fb-2', title: 'Track FB 2', artist: 'MCK', duration: 0),
      ],
      isEn: true,
      now: now,
    );
    expect(fallbackSummary.totalPlays, 2);
    expect(fallbackSummary.totalMinutes, 2); // 120s + 0s = 2 min (no fake 180s)
    expect(fallbackSummary.topGenre, 'Rap / Hip-hop');
  });

  testWidgets('SciFiCoverTransition animates cleanly in full, compact, and lowEndMode', (tester) async {
    Future<void> pumpStage(String key, String url, {bool compact = false, bool lowEnd = false}) {
      return tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SciFiCoverTransition(
                url: url,
                trackKey: key,
                size: compact ? 42 : 180,
                compact: compact,
                lowEndMode: lowEnd,
              ),
            ),
          ),
        ),
      );
    }

    await pumpStage('t1', 'https://example.com/a.jpg');
    await pumpStage('t2', 'https://example.com/b.jpg');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();

    await pumpStage('t2', 'https://example.com/b.jpg', compact: true);
    await pumpStage('t3', 'https://example.com/c.jpg', compact: true);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();

    await pumpStage('t3', 'https://example.com/c.jpg', lowEnd: true);
    await pumpStage('t4', 'https://example.com/d.jpg', lowEnd: true);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
  });

  testWidgets('WrappedStoryScreen renders all 5 slides without overflow on 1080x2400 (360x800)', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = AppState(audioHandler: _FakeAudioHandler());
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    state.setPlayRecordsForTest([
      for (var i = 0; i < 6; i++)
        PlayHistoryRecord(
          trackId: 't-$i',
          title: 'Bài Hát Tuyệt Đỉnh Số $i Với Tiêu Đề Hơi Dài',
          artist: 'Nghệ Sĩ Đỉnh Cao $i',
          album: 'Album $i',
          artworkUrl: kFallbackArtwork,
          playedAt: nowMs - i * 3600000,
          durationListened: 210 + i * 10,
        ),
    ]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appStateProvider.overrideWith((ref) => state),
        ],
        child: MaterialApp(
          theme: AppTheme.buildTheme(false),
          home: const WrappedStoryScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));

    expect(find.textContaining('KHANG MUSIC WRAPPED'), findsOneWidget);

    for (var i = 0; i < 4; i++) {
      await tester.drag(find.byType(PageView), const Offset(-320, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
    }

    expect(find.textContaining('TOP 5'), findsWidgets);
  });

  test('computeWrappedSummary preserves deterministic tie-breaking order across >32 tied tracks and artists matching Desktop', () {
    final now = DateTime(2026, 5, 10, 18, 0);
    final records = List<PlayHistoryRecord>.generate(
      35,
      (i) => PlayHistoryRecord(
        trackId: 'tie-${i.toString().padLeft(2, '0')}',
        title: i % 2 == 0 ? 'Lạc Trôi $i' : 'Night Sky $i',
        artist: 'Artist ${i.toString().padLeft(2, '0')}',
        album: 'Single',
        artworkUrl: '',
        playedAt: DateTime(2026, 5, 1, 18, i).millisecondsSinceEpoch,
        durationListened: 120,
      ),
    );

    final summary = computeWrappedSummary(
      records: records,
      history: const [],
      likedSongs: const [],
      now: now,
    );

    expect(summary.topTrack?.trackId, 'tie-00');
    expect(
      summary.top5Tracks.map((t) => t.trackId).toList(),
      ['tie-00', 'tie-01', 'tie-02', 'tie-03', 'tie-04'],
    );
    expect(summary.topArtist?.artist, 'Artist 00');
  });

  test('cleanWrappedTrackTitle and cleanWrappedTrackArtist strip noisy tags while preserving standalone titles', () {
    expect(
      cleanWrappedTrackTitle(
        'Sơn Tùng M-TP - Chạy Ngay Đi (Official Music Video) [4K Vietsub] 🎵🔥',
        artist: 'Sơn Tùng M-TP - Topic',
      ),
      'Chạy Ngay Đi',
    );
    expect(
      cleanWrappedTrackTitle(
        'Glimpse of Us | Video Lyrics • Official Audio',
        artist: 'Joji',
      ),
      'Glimpse of Us',
    );
    expect(
      cleanWrappedTrackTitle(
        'Tìm Lại Bầu Trời (M/V) 【Official MV】 ♪',
        artist: 'Tuấn Hưng ★',
      ),
      'Tìm Lại Bầu Trời',
    );
    expect(
      cleanWrappedTrackTitle(
        'Lạc Trôi / M/V - Karaoke',
        artist: 'Sơn Tùng M-TP',
      ),
      'Lạc Trôi',
    );
    expect(cleanWrappedTrackArtist('Sơn Tùng M-TP - Topic ♫'), 'Sơn Tùng M-TP');

    // Standalone valid titles must NEVER be stripped
    expect(cleanWrappedTrackTitle('Audio'), 'Audio');
    expect(cleanWrappedTrackTitle('Acoustic'), 'Acoustic');
    expect(cleanWrappedTrackTitle('Official'), 'Official');
    expect(cleanWrappedTrackTitle('Audio (Official Audio)'), 'Audio');

    // computeWrappedSummary stores clean title & artist on topTrack & top5Tracks
    final now = DateTime(2026, 8, 1, 20, 0);
    final summary = computeWrappedSummary(
      records: [
        PlayHistoryRecord(
          trackId: 'clean-1',
          title: 'Joji - Glimpse of Us (Video Lyrics) [Official Audio] 🎶',
          artist: 'Joji - Topic',
          album: 'Smithereens',
          artworkUrl: '',
          playedAt: DateTime(2026, 8, 1, 19, 0).millisecondsSinceEpoch,
          durationListened: 230,
        ),
        PlayHistoryRecord(
          trackId: 'clean-2',
          title: 'Audio',
          artist: 'LSD',
          album: 'LSD',
          artworkUrl: '',
          playedAt: DateTime(2026, 8, 1, 19, 10).millisecondsSinceEpoch,
          durationListened: 200,
        ),
      ],
      history: const [],
      likedSongs: const [],
      now: now,
    );

    expect(summary.topTrack?.title, 'Glimpse of Us');
    expect(summary.topTrack?.artist, 'Joji');
    expect(summary.top5Tracks[1].title, 'Audio');
    expect(summary.topArtist?.artist, 'Joji');
  });
}
