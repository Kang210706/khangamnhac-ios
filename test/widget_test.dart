import 'package:flutter_test/flutter_test.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/services/lyrics_service.dart';
import 'package:khangamnhac_mobile/services/supabase_sync_service.dart';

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

  test('LyricsService parses LRC timestamps accurately', () {
    const lrc = '[00:12.50]First line\n[00:16.00]Second line';
    final lines = LyricsService.parseLrc(lrc);
    expect(lines.length, 2);
    expect(lines[0].time, closeTo(12.5, 0.01));
    expect(lines[0].text, 'First line');
    expect(lines[1].time, closeTo(16.0, 0.01));
  });
}
