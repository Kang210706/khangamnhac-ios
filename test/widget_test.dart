import 'package:flutter_test/flutter_test.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/services/app_update_service.dart';
import 'package:khangamnhac_mobile/services/lyrics_service.dart';
import 'package:khangamnhac_mobile/services/supabase_sync_service.dart';
import 'package:khangamnhac_mobile/utils/app_strings.dart';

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

    expect(LyricsService.findActiveLineIndex(lines, lines[1].timestamp), 1);
    expect(
      LyricsService.findActiveLineIndex(
        lines,
        lines[1].timestamp - const Duration(milliseconds: 50),
      ),
      1,
    );
  });

  test('LyricsService exposes all 7 Desktop-parity sources', () {
    expect(LyricsService.defaultSources.length, 7);
    expect(
      LyricsService.defaultSources.map((s) => s.id).toList(),
      [
        'lrclib',
        'kugou',
        'netease',
        'qqmusic',
        'youtube-timedtext',
        'youtube-music',
        'lyrics-ovh',
      ],
    );
  });

  test('AppUpdateService compares semantic versions and build numbers', () {
    expect(
      AppUpdateService.isNewerVersion(
        '6.0.0',
        19,
        localVersion: '5.0.9',
        localBuild: 18,
      ),
      isTrue,
    );
    expect(
      AppUpdateService.isNewerVersion(
        '6.0.0',
        20,
        localVersion: '6.0.0',
        localBuild: 19,
      ),
      isTrue,
    );
    expect(
      AppUpdateService.isNewerVersion(
        '6.0.0',
        19,
        localVersion: '6.0.0',
        localBuild: 19,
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
}
