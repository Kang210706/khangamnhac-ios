import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/services/app_update_service.dart';
import 'package:khangamnhac_mobile/services/encrypted_smart_cache_service.dart';
import 'package:khangamnhac_mobile/utils/app_strings.dart';
import 'package:khangamnhac_mobile/services/lyrics_service.dart';
import 'package:khangamnhac_mobile/services/supabase_sync_service.dart';
import 'package:khangamnhac_mobile/services/youtube_stream_service.dart';

void main() {
  test('Track JSON matches Desktop schema', () {
    const track = Track(
      id: 'itunes-123',
      title: 'Test Song',
      artist: 'Test Artist',
      album: 'Test Album',
      artworkUrl: 'https://example.com/art.jpg',
      duration: 215,
      genre: 'V-Pop',
    );
    final json = track.toJson();
    expect(json['id'], 'itunes-123');
    expect(json['title'], 'Test Song');
    expect(json['artist'], 'Test Artist');
    expect(json['album'], 'Test Album');
    expect(json['artworkUrl'], 'https://example.com/art.jpg');
    expect(json['duration'], 215);

    final parsed = Track.fromJson(json);
    expect(parsed.id, track.id);
    expect(parsed.artworkUrl, track.artworkUrl);
  });

  test('mergeLibraryPayloads merges likes, custom playlists, and settings', () {
    const t1 = Track(id: '1', title: 'A', artist: 'X');
    const t2 = Track(id: '2', title: 'B', artist: 'Y');

    const local = CloudLibraryPayload(
      likedSongs: [t1],
      playlists: [
        Playlist(id: 'pl-custom-1', name: 'Local PL', tracks: [t1]),
      ],
      history: [t1],
      settings: CloudSettingsPayload(
        theme: 'dark',
        crossfadeEnabled: true,
        crossfadeDuration: 5,
        normalizeVolume: true,
        followedArtists: [
          FollowedArtist(
            id: 'a1',
            name: 'Artist One',
            avatar: kFallbackArtwork,
            followedAt: 100,
          ),
        ],
        updatedAt: 200,
      ),
    );

    const cloud = CloudLibraryPayload(
      likedSongs: [t2, t1],
      playlists: [
        Playlist(id: 'pl-custom-1', name: 'Local PL', tracks: [t2]),
        Playlist(id: 'pl-custom-2', name: 'Cloud PL', tracks: [t2]),
      ],
      history: [t2],
      settings: CloudSettingsPayload(
        theme: 'light',
        crossfadeEnabled: false,
        crossfadeDuration: 8,
        normalizeVolume: false,
        followedArtists: [
          FollowedArtist(
            id: 'a2',
            name: 'Artist Two',
            avatar: kFallbackArtwork,
            followedAt: 300,
          ),
        ],
        updatedAt: 500,
      ),
    );

    final merged = SupabaseSyncService.mergeLibraryPayloads(local, cloud);
    expect(merged.likedSongs.map((t) => t.id).toList(), ['1', '2']);
    expect(merged.playlists.length, 2);
    expect(merged.settings.theme, 'light');
    expect(merged.settings.crossfadeDuration, 8);
    expect(merged.settings.followedArtists.length, 2);
    expect(merged.settings.followedArtists.first.name, 'Artist Two');
  });

  test('LyricsService parses LRC timestamps accurately and sorts multi-tags', () {
    const lrc =
        '[00:12.45]First line\n[01:10.500][00:15.20]Chorus line\n[00:18.00]';
    final lines = LyricsService.parseLrc(lrc);
    expect(lines.length, 4);
    expect(lines[0].timestamp, const Duration(seconds: 12, milliseconds: 450));
    expect(lines[0].text, 'First line');
    expect(lines[1].timestamp, const Duration(seconds: 15, milliseconds: 200));
    expect(lines[1].text, 'Chorus line');
    expect(lines[2].timestamp, const Duration(seconds: 18));
    expect(lines[2].text, '•••');
    expect(
      lines[3].timestamp,
      const Duration(minutes: 1, seconds: 10, milliseconds: 500),
    );
    expect(lines[3].text, 'Chorus line');

    expect(
      LyricsService.findActiveLineIndex(lines, lines[1].timestamp),
      1,
    );
    expect(
      LyricsService.findActiveLineIndex(
        lines,
        lines[1].timestamp - const Duration(milliseconds: 50),
      ),
      1,
    );
  });

  test('EncryptedSmartCacheService encrypts and supports O(1) range decrypt', () async {
    final plain = Uint8List.fromList(List<int>.generate(1024, (i) => (i * 31 + 7) & 0xFF));
    final enc = EncryptedSmartCacheService.encryptPayload(plain);
    expect(enc.length, EncryptedSmartCacheService.headerSize + plain.length);
    // Ciphertext must differ from plaintext
    expect(enc.sublist(EncryptedSmartCacheService.headerSize, EncryptedSmartCacheService.headerSize + 64), isNot(equals(plain.sublist(0, 64))));

    final tmpDir = await Directory.systemTemp.createTemp('kenc_test_');
    try {
      final f = File('${tmpDir.path}/sample.kenc');
      await f.writeAsBytes(enc, flush: true);

      final fullDec = await EncryptedSmartCacheService.readDecryptedRange(f, 0, plain.length - 1);
      expect(fullDec, equals(plain));

      // Random-access slice across 64-byte block boundaries
      final sliceDec = await EncryptedSmartCacheService.readDecryptedRange(f, 70, 319);
      expect(sliceDec, equals(plain.sublist(70, 320)));
    } finally {
      await tmpDir.delete(recursive: true);
    }
  });

  test('AppUpdateService compares semantic versions and build numbers', () {
    expect(
      AppUpdateService.isNewerVersion(
        '3.0.0',
        3,
        localVersion: '1.0.5',
        localBuild: 2,
      ),
      isTrue,
    );
    expect(
      AppUpdateService.isNewerVersion(
        '3.0.0',
        4,
        localVersion: '3.0.0',
        localBuild: 3,
      ),
      isTrue,
    );
    expect(
      AppUpdateService.isNewerVersion(
        '3.0.0',
        3,
        localVersion: '3.0.0',
        localBuild: 3,
      ),
      isFalse,
    );
    expect(
      AppUpdateService.isNewerVersion(
        '1.0.5',
        9,
        localVersion: '3.0.0',
        localBuild: 3,
      ),
      isFalse,
    );
  });

  test('AppStrings switches between Vietnamese and English', () {
    AppStrings.lang = 'vi';
    expect(tr('Cài đặt', 'Settings'), 'Cài đặt');
    AppStrings.lang = 'en';
    expect(tr('Cài đặt', 'Settings'), 'Settings');
    AppStrings.lang = 'vi';
  });

  test('YoutubeStreamService.isAdaptiveCutoffUrl allows VISIONOS and rejects legacy mobile adaptive URLs', () {
    expect(
      YoutubeStreamService.isAdaptiveCutoffUrl(
        'https://rr3.googlevideo.com/videoplayback?itag=140&c=VISIONOS&clen=4952943',
      ),
      isFalse,
    );
    expect(
      YoutubeStreamService.isAdaptiveCutoffUrl(
        'https://rr3.googlevideo.com/videoplayback?itag=140&c=ANDROID&clen=4952943',
      ),
      isTrue,
    );
    expect(
      YoutubeStreamService.isAdaptiveCutoffUrl(
        'https://rr3.googlevideo.com/videoplayback?itag=251&c=IOS&clen=5194656',
      ),
      isTrue,
    );
  });
}
