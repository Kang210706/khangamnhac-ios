import 'package:flutter_test/flutter_test.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/providers/app_state.dart';
import 'package:khangamnhac_mobile/screens/listening_history_screen.dart';

void main() {
  final fixedNow = DateTime(2027, 1, 10, 14, 0);

  test('groupListeningHistory buckets Today / Yesterday / Past 7 Days / Earlier and filters diacritics', () {
    final records = [
      PlayHistoryRecord(
        trackId: 't1',
        title: 'Chúng Ta Của Tương Lai',
        artist: 'Sơn Tùng M-TP',
        album: 'Single',
        artworkUrl: kFallbackArtwork,
        playedAt: DateTime(2027, 1, 10, 12, 0).millisecondsSinceEpoch,
        durationListened: 240,
      ),
      PlayHistoryRecord(
        trackId: 't1',
        title: 'Chúng Ta Của Tương Lai',
        artist: 'Sơn Tùng M-TP',
        album: 'Single',
        artworkUrl: kFallbackArtwork,
        playedAt: DateTime(2027, 1, 10, 9, 0).millisecondsSinceEpoch,
        durationListened: 240,
      ),
      PlayHistoryRecord(
        trackId: 't2',
        title: 'Từng Quen',
        artist: 'Wren Evans',
        album: 'Loi Choi',
        artworkUrl: kFallbackArtwork,
        playedAt: DateTime(2027, 1, 9, 18, 0).millisecondsSinceEpoch,
        durationListened: 180,
      ),
      PlayHistoryRecord(
        trackId: 't3',
        title: 'Nếu Lúc Đó',
        artist: 'tlinh',
        album: 'Ái',
        artworkUrl: kFallbackArtwork,
        playedAt: DateTime(2027, 1, 6, 15, 0).millisecondsSinceEpoch,
        durationListened: 220,
      ),
      PlayHistoryRecord(
        trackId: 't4',
        title: 'Die With A Smile',
        artist: 'Lady Gaga & Bruno Mars',
        album: 'Single',
        artworkUrl: kFallbackArtwork,
        playedAt: DateTime(2026, 12, 20, 10, 0).millisecondsSinceEpoch,
        durationListened: 250,
      ),
    ];

    final all = groupListeningHistory(
      records: records,
      fallbackHistory: const [],
      now: fixedNow,
    );
    expect(all.map((g) => g.key).toList(), ['today', 'yesterday', 'week', 'earlier']);
    expect(all.first.tracks.length, 1); // deduped within today bucket

    final filtered = groupListeningHistory(
      records: records,
      fallbackHistory: const [],
      query: 'son tung',
      now: fixedNow,
    );
    expect(filtered.length, 1);
    expect(filtered.first.tracks.single.id, 't1');
  });

  test('AppState resume snapshot encodes and decodes track, queue, and position', () {
    const track = Track(
      id: 'PnGk00MuNM4',
      title: 'Tìm Em',
      artist: 'Hngle',
      duration: 215,
    );
    final raw = AppState.encodeResumeSnapshot(
      track: track,
      queue: const [track],
      position: const Duration(seconds: 73),
    );
    final decoded = AppState.decodeResumeSnapshot(raw);
    expect(decoded, isNotNull);
    expect(decoded!.track.id, 'PnGk00MuNM4');
    expect(decoded.queue.length, 1);
    expect(decoded.position, const Duration(seconds: 73));
  });
}
