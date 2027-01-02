import 'package:flutter_test/flutter_test.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/services/lyrics_service.dart';
import 'package:khangamnhac_mobile/services/taste_discovery_service.dart';

void main() {
  group('Desktop Parity Features', () {
    test('parseLrc applies [offset:+/-ms] and strips enhanced word tags', () {
      const lrc = '''
[offset:1000]
[00:10.00]<00:10.00>Xin <00:10.50>chào <00:11.00>bạn
[00:15.50]<00:15.50>Thế <00:16.00>giới
''';
      final lines = LyricsService.parseLrc(lrc);
      expect(lines.length, 2);
      expect(lines[0].text, 'Xin chào bạn');
      expect(lines[0].timestamp.inMilliseconds, 9000);
      expect(lines[1].text, 'Thế giới');
      expect(lines[1].timestamp.inMilliseconds, 14500);
    });

    test('isLikelyVietnameseLyrics differentiates VI vs foreign lyrics', () {
      expect(
        LyricsService.isLikelyVietnameseLyrics([
          'Một chiều mưa anh đứng chờ em',
          'Giọt nước mắt rơi trên đôi mi buồn',
        ]),
        isTrue,
      );
      expect(
        LyricsService.isLikelyVietnameseLyrics([
          'Standing in the hall of fame',
          'And the world is gonna know your name',
        ]),
        isFalse,
      );
    });

    test('TasteDiscoveryService exposes 10 genres and accurate time vibes', () {
      expect(TasteDiscoveryService.genres.length, 10);
      expect(
        TasteDiscoveryService.getTimeVibe(DateTime(2027, 1, 2, 8)).labelVi,
        'Sáng năng lượng',
      );
      expect(
        TasteDiscoveryService.getTimeVibe(DateTime(2027, 1, 2, 14)).labelVi,
        'Chiều tập trung',
      );
      expect(
        TasteDiscoveryService.getTimeVibe(DateTime(2027, 1, 2, 19)).labelVi,
        'Tối thư giãn',
      );
      expect(
        TasteDiscoveryService.getTimeVibe(DateTime(2027, 1, 2, 23)).labelVi,
        'Đêm muộn tâm trạng',
      );

      final seeds = TasteDiscoveryService.extractTasteSeedArtists(
        history: const [
          Track(id: '1', title: 'A', artist: 'Sơn Tùng M-TP feat. X'),
        ],
        likedSongs: const [
          Track(id: '2', title: 'B', artist: 'Wren Evans'),
          Track(id: '3', title: 'C', artist: 'Wren Evans, itsnk'),
        ],
        followedArtists: const [
          FollowedArtist(id: 'f1', name: 'tlinh', avatar: '', followedAt: 1),
        ],
      );
      expect(seeds.first, 'Wren Evans');
      expect(seeds.contains('tlinh'), isTrue);
    });

    test('PodcastContinueEntry serializes and computes progress/remaining minutes', () {
      const entry = PodcastContinueEntry(
        track: Track(
          id: 'pod-1',
          title: 'Tri kỷ cảm xúc',
          artist: 'Web5ngay',
          duration: 1800,
          genre: 'Podcast',
        ),
        positionSeconds: 600,
        durationSeconds: 1800,
        updatedAt: 1700000000000,
      );
      expect(entry.progress, closeTo(1 / 3, 0.001));
      expect(entry.remainingMinutes, 20);

      final decoded = PodcastContinueEntry.fromJson(entry.toJson());
      expect(decoded.track.id, 'pod-1');
      expect(decoded.positionSeconds, 600);
      expect(decoded.durationSeconds, 1800);
    });
  });
}
