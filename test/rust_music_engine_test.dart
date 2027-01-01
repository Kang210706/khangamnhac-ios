import 'package:flutter_test/flutter_test.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/services/music_api_service.dart';
import 'package:khangamnhac_mobile/services/rust_music_engine.dart';

void main() {
  test('toRustTrackId normalizes YouTube 11-char IDs and preserves prefixes', () {
    expect(
      RustMusicEngine.toRustTrackId(
        const Track(id: 'PnGk00MuNM4', title: 'Tìm Em', artist: 'Hngle'),
      ),
      'yt-PnGk00MuNM4',
    );
    expect(
      RustMusicEngine.toRustTrackId(
        const Track(id: 'yt-PnGk00MuNM4', title: 'Tìm Em', artist: 'Hngle'),
      ),
      'yt-PnGk00MuNM4',
    );
    expect(
      RustMusicEngine.toRustTrackId(
        const Track(id: 'sc-123456', title: 'Track', artist: 'Artist'),
      ),
      'sc-123456',
    );
    expect(
      RustMusicEngine.toRustTrackId(
        const Track(id: 'itunes-999', title: 'Track', artist: 'Artist'),
      ),
      'itunes-999',
    );
  });

  test('trackFromRustJson strips yt- prefix and upgrades Google avatar thumbs', () {
    final t = RustMusicEngine.trackFromRustJson({
      'id': 'yt-UoXllQoqEBY',
      'title': 'Chúng Ta Của Tương Lai',
      'artist': 'Sơn Tùng M-TP',
      'album': 'Single',
      'artworkUrl': 'https://yt3.googleusercontent.com/abc=w120-h120-l90-rj',
      'duration': 249,
      'source': 'youtube',
    });
    expect(t.id, 'UoXllQoqEBY');
    expect(t.title, 'Chúng Ta Của Tương Lai');
    expect(t.artworkUrl, contains('w1000-h1000'));
    expect(t.duration, 249);
  });

  test('mergeDesktopSearchTracks keeps YouTube Official order and appends iTunes below', () {
    const yt1 = Track(id: 'aaa111bbb22', title: 'Tìm Em', artist: 'Hngle', source: 'youtube');
    const yt2 = Track(id: 'ccc333ddd44', title: 'Tìm Em Remix', artist: 'DJ X', source: 'youtube');
    const itDup = Track(id: 'itunes-1', title: 'Tìm Em', artist: 'Hngle', source: 'itunes');
    const itNew = Track(id: 'itunes-2', title: 'Tìm Em Acoustic', artist: 'Someone', source: 'itunes');

    final merged = MusicApiService.mergeDesktopSearchTracks(
      const [yt1, yt2],
      const [itDup, itNew],
      'tìm em hngle',
    );
    expect(merged.map((t) => t.id).toList(), ['aaa111bbb22', 'ccc333ddd44', 'itunes-2']);
  });
}
