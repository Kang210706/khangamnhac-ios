import '../models/music_models.dart';
import '../utils/queue_cycle.dart';
import 'music_api_service.dart';
import 'rust_music_engine.dart';
import 'supabase_sync_service.dart';

class RecommendationService {
  static final RegExp _vnRegex = RegExp(
    r'[àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ]',
    caseSensitive: false,
  );
  static final RegExp _koRegex = RegExp(r'[\uAC00-\uD7AF\u1100-\u11FF]');
  static final RegExp _jaRegex = RegExp(r'[\u3040-\u309F\u30A0-\u30FF]');
  static final RegExp _zhRegex = RegExp(r'[\u4E00-\u9FFF]');

  static String detectTrackLanguage(Track t) {
    final text = '${t.title} ${t.artist} ${t.genre ?? ''}';
    if (_koRegex.hasMatch(text)) return 'ko';
    if (_jaRegex.hasMatch(text)) return 'ja';
    if (_zhRegex.hasMatch(text)) return 'zh';
    if (_vnRegex.hasMatch(text) ||
        RegExp(r'v-?pop|nhạc việt|rap việt|indie việt', caseSensitive: false)
            .hasMatch(t.genre ?? '')) {
      return 'vi';
    }
    return 'en';
  }
  static String _normalizeTitle(String title) {
    return title
        .toLowerCase()
        .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), '')
        .replaceAll(RegExp(r'[^a-z0-9\u00C0-\u024F\u1E00-\u1EFF\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static Future<void> recordPlayToSupabase({
    required String? userId,
    required Track track,
  }) async {
    final sb = SupabaseSyncService.client;
    if (sb == null || userId == null || userId.isEmpty) return;
    try {
      await sb.from('play_history').insert({
        'user_id': userId,
        'video_id': track.id,
        'title': track.title,
        'artist': track.artist,
        'thumbnail_url': track.artworkUrl,
        'duration_seconds': track.duration,
        'played_at': DateTime.now().toIso8601String(),
      });
    } catch (_) {}
  }

  static Future<List<PlayHistoryRecord>> _fetchRemotePlayHistory14d(
    String? userId,
  ) async {
    final sb = SupabaseSyncService.client;
    if (sb == null || userId == null || userId.isEmpty) return const [];
    try {
      final since = DateTime.now()
          .subtract(const Duration(days: 14))
          .toIso8601String();
      final rows = await sb
          .from('play_history')
          .select(
            'video_id, title, artist, thumbnail_url, duration_seconds, played_at',
          )
          .eq('user_id', userId)
          .gte('played_at', since)
          .order('played_at', ascending: false)
          .limit(120);

      return (rows as List)
          .whereType<Map>()
          .map((m) {
            final playedAtRaw = m['played_at']?.toString();
            final playedMs = playedAtRaw != null
                ? (DateTime.tryParse(playedAtRaw)?.millisecondsSinceEpoch ?? 0)
                : 0;
            return PlayHistoryRecord(
              trackId: (m['video_id'] ?? '').toString(),
              title: (m['title'] ?? '').toString(),
              artist: (m['artist'] ?? '').toString(),
              album: 'Single',
              artworkUrl: (m['thumbnail_url'] ?? kFallbackArtwork).toString(),
              playedAt: playedMs,
              durationListened: m['duration_seconds'] is num
                  ? (m['duration_seconds'] as num).toInt()
                  : 180,
            );
          })
          .where((r) => r.trackId.isNotEmpty && r.title.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<List<Track>> buildRecommendations({
    required String? userId,
    required List<PlayHistoryRecord> localRecords,
    required List<Track> recentHistory,
    required List<Track> likedSongs,
    required List<Track> fallbackPool,
  }) async {
    final remoteRecords = await _fetchRemotePlayHistory14d(userId);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final cutoff14d = nowMs - 14 * 86400000;
    final cutoff6h = nowMs - 6 * 3600000;

    final combinedRecords = [
      ...remoteRecords,
      ...localRecords,
    ].where((r) => r.playedAt >= cutoff14d).toList();

    final likedIds = likedSongs.map((t) => t.id).toSet();
    final recent6hIds = combinedRecords
        .where((r) => r.playedAt >= cutoff6h)
        .map((r) => r.trackId)
        .toSet();

    final artistFreq = <String, int>{};
    final trackFreq = <String, ({Track track, int count})>{};

    for (final rec in combinedRecords) {
      final primaryArtist = rec.artist.split(',').first.trim().toLowerCase();
      if (primaryArtist.isNotEmpty) {
        artistFreq[primaryArtist] = (artistFreq[primaryArtist] ?? 0) + 1;
      }
      final existing = trackFreq[rec.trackId];
      trackFreq[rec.trackId] = (
        track: existing?.track ??
            Track(
              id: rec.trackId,
              title: rec.title,
              artist: rec.artist,
              album: rec.album,
              artworkUrl: rec.artworkUrl,
              duration: rec.durationListened,
            ),
        count: (existing?.count ?? 0) + 1,
      );
    }

    final top5Artists = (artistFreq.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value)))
        .take(5)
        .map((e) => e.key)
        .toSet();

    final top10Tracks = (trackFreq.values.toList()
          ..sort((a, b) => b.count.compareTo(a.count)))
        .take(10)
        .map((e) => e.track)
        .toList();

    final recent3 = recentHistory.take(3).toList();

    final seedTracks = <Track>[];
    final seenSeedIds = <String>{};
    for (final t in [...recent3, ...top10Tracks, ...likedSongs.take(3)]) {
      if (seenSeedIds.add(t.id)) {
        seedTracks.add(t);
        if (seedTracks.length >= 4) break;
      }
    }

    if (seedTracks.isEmpty && fallbackPool.isNotEmpty) {
      seedTracks.addAll(fallbackPool.take(2));
    }

    final relatedBatches = await Future.wait(
      seedTracks.map(
        (seed) => RustMusicEngine.instance
            .getRelatedQueue(seed, targetSize: 8)
            .catchError((_) => const <Track>[]),
      ),
    );

    final familiar = <Track>[];
    final discovery = <Track>[];
    final seenIds = <String>{};
    final seenTitles = <String>{};

    bool acceptTrack(Track t) {
      if (t.id.isEmpty || seenIds.contains(t.id)) return false;
      final normTitle = _normalizeTitle(t.title);
      if (normTitle.isNotEmpty && seenTitles.contains(normTitle)) return false;
      if (recent6hIds.contains(t.id) && !likedIds.contains(t.id)) return false;
      seenIds.add(t.id);
      if (normTitle.isNotEmpty) seenTitles.add(normTitle);
      return true;
    }

    for (final t in [...likedSongs.take(8), ...top10Tracks]) {
      if (acceptTrack(t)) {
        familiar.add(t);
      }
    }

    for (final batch in relatedBatches) {
      for (final t in batch) {
        if (!acceptTrack(t)) continue;
        final artistKey = t.artist.split(',').first.trim().toLowerCase();
        final seedLang =
            seedTracks.isNotEmpty ? detectTrackLanguage(seedTracks.first) : 'vi';
        final candLang = detectTrackLanguage(t);
        if (top5Artists.contains(artistKey) || candLang == seedLang) {
          familiar.add(t);
        } else {
          discovery.add(t);
        }
      }
    }

    for (final t in fallbackPool) {
      if (acceptTrack(t)) {
        discovery.add(t);
      }
    }

    const totalTarget = 20;
    const familiarQuota = 12;
    final mixed = <Track>[];

    int fi = 0;
    int di = 0;
    while (mixed.length < totalTarget &&
        (fi < familiar.length || di < discovery.length)) {
      for (int k = 0;
          k < 3 && fi < familiar.length && mixed.length < totalTarget && fi < familiarQuota;
          k++) {
        mixed.add(familiar[fi++]);
      }
      for (int k = 0;
          k < 2 && di < discovery.length && mixed.length < totalTarget;
          k++) {
        mixed.add(discovery[di++]);
      }
      if (fi >= familiarQuota && di >= discovery.length && fi < familiar.length) {
        mixed.add(familiar[fi++]);
      } else if (fi >= familiar.length && di < discovery.length) {
        mixed.add(discovery[di++]);
      } else if (di >= discovery.length && fi < familiar.length) {
        mixed.add(familiar[fi++]);
      }
    }

    return mixed;
  }

  static Future<List<Playlist>> buildMadeForYouShelves({
    required List<PlayHistoryRecord> localRecords,
    required List<Track> recentHistory,
    required List<Track> likedSongs,
    required List<Track> fallbackPool,
  }) async {
    final artistScore = <String, ({String name, int count})>{};
    final trackScore = <String, ({Track track, int count})>{};

    for (final h in localRecords.take(80)) {
      final primaryArtist = h.artist.split(',').first.trim();
      if (primaryArtist.isNotEmpty) {
        final aKey = primaryArtist.toLowerCase();
        final prevA = artistScore[aKey];
        artistScore[aKey] = (
          name: primaryArtist,
          count: (prevA?.count ?? 0) + 1,
        );
      }
      final prevT = trackScore[h.trackId];
      trackScore[h.trackId] = (
        track: prevT?.track ??
            Track(
              id: h.trackId,
              title: h.title,
              artist: h.artist,
              album: h.album,
              artworkUrl: h.artworkUrl,
              duration: h.durationListened > 0 ? h.durationListened : 210,
            ),
        count: (prevT?.count ?? 0) + 1,
      );
    }

    for (final t in recentHistory.take(20)) {
      final primaryArtist = t.artist.split(',').first.trim();
      if (primaryArtist.isNotEmpty) {
        final aKey = primaryArtist.toLowerCase();
        final prevA = artistScore[aKey];
        artistScore[aKey] = (
          name: primaryArtist,
          count: (prevA?.count ?? 0) + 1,
        );
      }
      trackScore.putIfAbsent(t.id, () => (track: t, count: 1));
    }

    for (final l in likedSongs) {
      final primaryArtist = l.artist.split(',').first.trim();
      if (primaryArtist.isNotEmpty) {
        final aKey = primaryArtist.toLowerCase();
        final prevA = artistScore[aKey];
        artistScore[aKey] = (
          name: primaryArtist,
          count: (prevA?.count ?? 0) + 2,
        );
      }
      final prevT = trackScore[l.id];
      trackScore[l.id] = (track: l, count: (prevT?.count ?? 0) + 2);
    }

    final topArtists = (artistScore.values.toList()
          ..sort((a, b) => b.count.compareTo(a.count)))
        .take(3)
        .toList();
    final topTrack = (trackScore.values.toList()
          ..sort((a, b) => b.count.compareTo(a.count)))
        .firstOrNull
        ?.track;

    final shelves = <Playlist>[];

    if (topArtists.isNotEmpty) {
      final artistBatches = await Future.wait(
        topArtists.map(
          (a) => MusicApiService.searchMusic(a.name)
              .then((r) => r.tracks)
              .catchError((_) => const <Track>[]),
        ),
      );

      final mixed = <Track>[];
      final seen = <String>{};
      for (var i = 0; i < 6; i++) {
        for (final batch in artistBatches) {
          if (i < batch.length && seen.add(batch[i].id)) {
            mixed.add(batch[i]);
          }
        }
      }
      if (mixed.isNotEmpty) {
        shelves.add(
          Playlist(
            id: 'mfy-personal',
            name: 'Dành riêng cho bạn',
            description:
                'Tổng hợp từ ${topArtists.map((a) => a.name).join(', ')}.',
            owner: 'Khang Music',
            artworkUrl: mixed.first.artworkUrl,
            type: 'playlist',
            tracks: mixed.take(15).toList(),
          ),
        );
      }

      final topArtistTracks = artistBatches.first;
      if (topArtistTracks.isNotEmpty) {
        shelves.add(
          Playlist(
            id: 'mfy-artist-${topArtists.first.name}',
            name: 'Vì bạn đã nghe ${topArtists.first.name}',
            description:
                'Những ca khúc nổi bật của ${topArtists.first.name}.',
            owner: 'Khang Music',
            artworkUrl: topArtistTracks.first.artworkUrl,
            type: 'playlist',
            tracks: topArtistTracks.take(15).toList(),
          ),
        );
      }
    }

    if (topTrack != null) {
      final similar = await RustMusicEngine.instance
          .getRelatedQueue(
            topTrack,
            excludeIds: likedSongs.map((t) => t.id).toList(),
            excludeTitles: likedSongs.map((t) => normalizeQueueTitle(t.title)).toList(),
            targetSize: 15,
          )
          .catchError((_) => const <Track>[]);
      if (similar.isNotEmpty) {
        shelves.add(
          Playlist(
            id: 'mfy-similar-${topTrack.id}',
            name: 'Giai điệu tương tự ${topTrack.title}',
            description:
                'Gợi ý cùng gu với ${topTrack.title} - ${topTrack.artist}.',
            owner: 'Khang Music',
            artworkUrl: similar.first.artworkUrl,
            type: 'playlist',
            tracks: similar.take(15).toList(),
          ),
        );
      }
    }

    if (shelves.length < 4 && (recentHistory.isNotEmpty || fallbackPool.isNotEmpty)) {
      final chillPool = await MusicApiService.searchMusic('V-Pop Chill Ballad Acoustic')
          .then((r) => r.tracks.take(12).toList())
          .catchError((_) => const <Track>[]);
      final tracks4 = chillPool.isNotEmpty
          ? chillPool
          : fallbackPool.take(12).toList();
      if (tracks4.isNotEmpty) {
        shelves.add(
          Playlist(
            id: 'mfy-energy-chill',
            name: 'Mix Năng Lượng & Chill',
            description: 'Nhịp điệu thư giãn cho ngày dài.',
            owner: 'Khang Music',
            artworkUrl: tracks4.first.artworkUrl,
            type: 'playlist',
            tracks: tracks4,
          ),
        );
      }
    }

    if (shelves.length < 5 && fallbackPool.length > 5) {
      final discoverPool = await MusicApiService.searchMusic('Indie Việt Mới')
          .then((r) => r.tracks.take(12).toList())
          .catchError((_) => const <Track>[]);
      final tracks5 = discoverPool.isNotEmpty
          ? discoverPool
          : fallbackPool.skip(5).take(12).toList();
      if (tracks5.isNotEmpty) {
        shelves.add(
          Playlist(
            id: 'mfy-discover-new',
            name: 'Khám phá Nghệ sĩ mới',
            description: 'Những gương mặt mới nổi bật.',
            owner: 'Khang Music',
            artworkUrl: tracks5.first.artworkUrl,
            type: 'playlist',
            tracks: tracks5,
          ),
        );
      }
    }

    return shelves.take(5).toList();
  }
}
