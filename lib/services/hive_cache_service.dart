import 'dart:convert';
import 'package:hive_ce_flutter/hive_flutter.dart';
import '../models/music_models.dart';
import 'sponsorblock_service.dart';

class CachedStreamEntry {
  final String url;
  final int expireEpochSeconds;
  final int bitrate;
  final String container;
  final int contentLength;
  final int cachedAt;

  const CachedStreamEntry({
    required this.url,
    required this.expireEpochSeconds,
    required this.bitrate,
    required this.container,
    this.contentLength = 0,
    this.cachedAt = 0,
  });

  bool get isValid {
    if (url.isEmpty) return false;
    final nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final cachedSec = cachedAt > 0 ? cachedAt ~/ 1000 : nowSeconds;
    final fourHourLimit = cachedSec + 14400;
    final urlExpireLimit = expireEpochSeconds - 900;
    final effectiveLimit =
        expireEpochSeconds > 0 ? (urlExpireLimit < fourHourLimit ? urlExpireLimit : fourHourLimit) : fourHourLimit;
    return nowSeconds < effectiveLimit;
  }

  Map<String, dynamic> toMap() => {
        'url': url,
        'expireEpochSeconds': expireEpochSeconds,
        'bitrate': bitrate,
        'container': container,
        'contentLength': contentLength,
        'cachedAt': cachedAt > 0
            ? cachedAt
            : DateTime.now().millisecondsSinceEpoch,
      };

  factory CachedStreamEntry.fromMap(Map<dynamic, dynamic> map) {
    return CachedStreamEntry(
      url: (map['url'] ?? '').toString(),
      expireEpochSeconds: map['expireEpochSeconds'] is num
          ? (map['expireEpochSeconds'] as num).toInt()
          : 0,
      bitrate: map['bitrate'] is num ? (map['bitrate'] as num).toInt() : 0,
      container: (map['container'] ?? 'mp4').toString(),
      contentLength:
          map['contentLength'] is num ? (map['contentLength'] as num).toInt() : 0,
      cachedAt: map['cachedAt'] is num ? (map['cachedAt'] as num).toInt() : 0,
    );
  }
}

class HiveCacheService {
  static const String _streamUrlBoxName = 'stream_url_cache';
  static const String _homeFeedBoxName = 'home_feed_cache';
  static const String _paletteBoxName = 'palette_cache';
  static const String _lyricsBoxName = 'lyrics_cache';
  static const String _searchedPlayedTracksBoxName =
      'searched_played_tracks_box';
  static const String _offlineTracksBoxName = 'offline_tracks_box';
  static const String _sponsorBlockBoxName = 'sponsorblock_cache';
  static const String _searchCacheBoxName = 'search_cache';
  static const String _remoteConfigBoxName = 'remote_config_box';
  static const String _albumDetailBoxName = 'album_detail_cache';
  static const String _offlineAlbumsBoxName = 'offline_albums_box';

  static Box<dynamic>? _streamUrlBox;
  static Box<dynamic>? _homeFeedBox;
  static Box<dynamic>? _paletteBox;
  static Box<dynamic>? _lyricsBox;
  static Box<dynamic>? _searchedPlayedTracksBox;
  static Box<dynamic>? _offlineTracksBox;
  static Box<dynamic>? _sponsorBlockBox;
  static Box<dynamic>? _searchCacheBox;
  static Box<dynamic>? _remoteConfigBox;
  static Box<dynamic>? _albumDetailBox;
  static Box<dynamic>? _offlineAlbumsBox;
  static bool _initialized = false;

  static Future<Box<dynamic>> _openBoxSafe(String name) async {
    try {
      return await Hive.openBox<dynamic>(name);
    } catch (_) {
      try {
        await Hive.deleteBoxFromDisk(name);
      } catch (_) {}
      return Hive.openBox<dynamic>(name);
    }
  }

  static Future<void> init() async {
    if (_initialized) return;
    await Hive.initFlutter();
    try {
      await Hive.deleteBoxFromDisk('search_history_cache');
    } catch (_) {}
    final boxes = await Future.wait([
      _openBoxSafe(_streamUrlBoxName),
      _openBoxSafe(_homeFeedBoxName),
      _openBoxSafe(_paletteBoxName),
      _openBoxSafe(_lyricsBoxName),
      _openBoxSafe(_searchedPlayedTracksBoxName),
      _openBoxSafe(_offlineTracksBoxName),
      _openBoxSafe(_sponsorBlockBoxName),
      _openBoxSafe(_searchCacheBoxName),
      _openBoxSafe(_remoteConfigBoxName),
      _openBoxSafe(_albumDetailBoxName),
      _openBoxSafe(_offlineAlbumsBoxName),
    ]);
    _streamUrlBox = boxes[0];
    _homeFeedBox = boxes[1];
    _paletteBox = boxes[2];
    _lyricsBox = boxes[3];
    _searchedPlayedTracksBox = boxes[4];
    _offlineTracksBox = boxes[5];
    _sponsorBlockBox = boxes[6];
    _searchCacheBox = boxes[7];
    _remoteConfigBox = boxes[8];
    _albumDetailBox = boxes[9];
    _offlineAlbumsBox = boxes[10];
    _initialized = true;
  }

  static String? getMappedVideoId(String trackId) {
    final box = _streamUrlBox;
    if (box == null || trackId.isEmpty) return null;
    final raw = box.get('vid:$trackId');
    return raw is String && raw.isNotEmpty ? raw : null;
  }

  static Future<void> saveMappedVideoId(String trackId, String videoId) async {
    final box = _streamUrlBox;
    if (box == null || trackId.isEmpty || videoId.isEmpty) return;
    await box.put('vid:$trackId', videoId);
  }

  static Future<void> pruneStreamUrlCache({int maxEntries = 100}) async {
    final box = _streamUrlBox;
    if (box == null) return;
    final expiredKeys = <dynamic>[];
    final validEntries = <({dynamic key, int cachedAt})>[];

    for (final key in box.keys) {
      if (key is String &&
          (key.startsWith('vid:') || key.startsWith('head:'))) {
        continue;
      }
      final raw = box.get(key);
      if (raw is! Map) {
        expiredKeys.add(key);
        continue;
      }
      final entry = CachedStreamEntry.fromMap(raw);
      if (!entry.isValid) {
        expiredKeys.add(key);
      } else {
        validEntries.add((key: key, cachedAt: entry.cachedAt));
      }
    }

    if (expiredKeys.isNotEmpty) {
      await box.deleteAll(expiredKeys);
    }

    if (validEntries.length > maxEntries) {
      validEntries.sort((a, b) => b.cachedAt.compareTo(a.cachedAt));
      final overflowKeys =
          validEntries.skip(maxEntries).map((e) => e.key).toList();
      await box.deleteAll(overflowKeys);
    }
  }

  static CachedStreamEntry? getValidStreamUrl(String videoId) {
    final box = _streamUrlBox;
    if (box == null || videoId.isEmpty) return null;
    final raw = box.get(videoId);
    if (raw is! Map) return null;
    final entry = CachedStreamEntry.fromMap(raw);
    if (!entry.isValid) {
      box.delete(videoId);
      return null;
    }
    return entry;
  }

  static Future<void> saveStreamUrl({
    required String videoId,
    required String url,
    required int expireEpochSeconds,
    required int bitrate,
    required String container,
    int contentLength = 0,
  }) async {
    final box = _streamUrlBox;
    if (box == null || videoId.isEmpty || url.isEmpty) return;
    await box.put(
      videoId,
      CachedStreamEntry(
        url: url,
        expireEpochSeconds: expireEpochSeconds,
        bitrate: bitrate,
        container: container,
        contentLength: contentLength,
        cachedAt: DateTime.now().millisecondsSinceEpoch,
      ).toMap(),
    );
    if (box.length > 105) {
      await pruneStreamUrlCache(maxEntries: 100);
    }
  }

  static Map<String, dynamic>? getHeadCacheMetaSync(String videoId) {
    final box = _streamUrlBox;
    if (box == null || videoId.isEmpty) return null;
    final raw = box.get('head:$videoId');
    if (raw is Map) {
      return Map<String, dynamic>.from(raw);
    }
    return null;
  }

  static Future<void> saveHeadCacheMeta(
    String videoId,
    Map<String, dynamic> meta,
  ) async {
    final box = _streamUrlBox;
    if (box == null || videoId.isEmpty) return;
    await box.put('head:$videoId', meta);
  }

  static Future<void> deleteHeadCacheMeta(String videoId) async {
    await _streamUrlBox?.delete('head:$videoId');
  }

  static Future<void> clearHeadCacheMetaAll() async {
    final box = _streamUrlBox;
    if (box == null) return;
    final keys = box.keys
        .where((key) => key is String && key.startsWith('head:'))
        .toList();
    if (keys.isNotEmpty) {
      await box.deleteAll(keys);
    }
  }

  static Future<void> clearStreamAndHeadUrlCaches() async {
    final box = _streamUrlBox;
    if (box == null) return;
    final keys = box.keys
        .where((key) => key is! String || !key.startsWith('vid:'))
        .toList();
    if (keys.isNotEmpty) {
      await box.deleteAll(keys);
    }
  }

  static Future<void> invalidateStreamUrl(String videoId) async {
    await _streamUrlBox?.delete(videoId);
  }

  static const int _homeFeedCacheVersion = 7;

  static ({
    List<Playlist> shelves,
    List<Track> recommended,
    List<AlbumSummary> albums,
    bool isFresh,
  }) getHomeFeedCacheSync() {
    final box = _homeFeedBox;
    if (box == null) {
      return (
        shelves: const [],
        recommended: const [],
        albums: const [],
        isFresh: false,
      );
    }
    try {
      final version = (box.get('cacheVersion') as num?)?.toInt() ?? 0;
      if (version < _homeFeedCacheVersion) {
        box.clear();
        return (
          shelves: const [],
          recommended: const [],
          albums: const [],
          isFresh: false,
        );
      }
      final shelvesRaw = box.get('shelves');
      final recRaw = box.get('recommended');
      final albumsRaw = box.get('albums');
      final updatedAt = (box.get('updatedAt') as num?)?.toInt() ?? 0;
      final isFresh = updatedAt > 0 &&
          (DateTime.now().millisecondsSinceEpoch - updatedAt) <
              const Duration(minutes: 15).inMilliseconds;
      final shelves = shelvesRaw is String && shelvesRaw.isNotEmpty
          ? (jsonDecode(shelvesRaw) as List)
              .whereType<Map>()
              .map((e) => Playlist.fromJson(Map<String, dynamic>.from(e)))
              .where((p) => p.id.isNotEmpty)
              .toList()
          : <Playlist>[];
      final recommended = recRaw is String && recRaw.isNotEmpty
          ? (jsonDecode(recRaw) as List)
              .whereType<Map>()
              .map((e) => Track.fromJson(Map<String, dynamic>.from(e)))
              .where((t) => t.id.isNotEmpty)
              .toList()
          : <Track>[];
      final albums = albumsRaw is String && albumsRaw.isNotEmpty
          ? (jsonDecode(albumsRaw) as List)
              .whereType<Map>()
              .map((e) => AlbumSummary.fromJson(Map<String, dynamic>.from(e)))
              .where((a) => a.id.isNotEmpty)
              .toList()
          : <AlbumSummary>[];
      return (
        shelves: shelves,
        recommended: recommended,
        albums: albums,
        isFresh: isFresh,
      );
    } catch (_) {
      return (
        shelves: const [],
        recommended: const [],
        albums: const [],
        isFresh: false,
      );
    }
  }

  static Future<void> saveHomeFeedCache({
    required List<Playlist> shelves,
    required List<Track> recommended,
    List<AlbumSummary> albums = const [],
  }) async {
    final box = _homeFeedBox;
    if (box == null) return;
    await Future.wait([
      box.put(
        'shelves',
        jsonEncode(shelves.map((s) => s.toJson()).toList()),
      ),
      box.put(
        'recommended',
        jsonEncode(recommended.map((t) => t.toJson()).toList()),
      ),
      box.put(
        'albums',
        jsonEncode(albums.map((a) => a.toJson()).toList()),
      ),
      box.put('cacheVersion', _homeFeedCacheVersion),
      box.put('updatedAt', DateTime.now().millisecondsSinceEpoch),
    ]);
  }

  static List<int>? getPaletteColors(String key) {
    final box = _paletteBox;
    if (box == null || key.isEmpty) return null;
    final raw = box.get(key);
    if (raw is List && raw.length == 3) {
      return raw.map((e) => (e as num).toInt()).toList();
    }
    return null;
  }

  static Future<void> savePaletteColors(String key, List<int> argbList) async {
    final box = _paletteBox;
    if (box == null || key.isEmpty || argbList.length != 3) return;
    await box.put(key, argbList);
  }

  static LyricsResult? getCachedLyrics(String key) {
    final box = _lyricsBox;
    if (box == null || key.isEmpty) return null;
    final raw = box.get(key);
    if (raw is! Map) return null;
    try {
      final syncedRaw = raw['synced'];
      final synced = syncedRaw is List
          ? syncedRaw
              .whereType<Map>()
              .map(
                (m) {
                  final ms = m['timestampMs'] is num
                      ? (m['timestampMs'] as num).toInt()
                      : (((m['time'] as num?)?.toDouble() ?? 0.0) * 1000)
                          .round();
                  final endMs = m['endTimestampMs'] is num
                      ? (m['endTimestampMs'] as num).toInt()
                      : (((m['endTime'] as num?)?.toDouble() ?? 0.0) * 1000)
                          .round();
                  return LyricLine(
                    timestamp: Duration(milliseconds: ms),
                    endTimestamp: Duration(milliseconds: endMs),
                    text: (m['text'] ?? '').toString(),
                  );
                },
              )
              .toList()
          : <LyricLine>[];
      final plain = raw['plain']?.toString();
      final res = LyricsResult(synced: synced, plain: plain);
      return res.isEmpty ? null : res;
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveCachedLyrics(String key, LyricsResult result) async {
    final box = _lyricsBox;
    if (box == null || key.isEmpty || result.isEmpty) return;
    await box.put(key, {
      'synced': result.synced
          .map(
            (l) => {
              'timestampMs': l.timestamp.inMilliseconds,
              'endTimestampMs': l.endTimestamp.inMilliseconds,
              'text': l.text,
            },
          )
          .toList(),
      'plain': result.plain,
      'cachedAt': DateTime.now().millisecondsSinceEpoch,
    });
  }

  static List<Track> getSearchedPlayedTracksSync() {
    final box = _searchedPlayedTracksBox;
    if (box == null) return [];
    final raw = box.get('items');
    if (raw is! String || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((e) => Track.fromJson(Map<String, dynamic>.from(e)))
          .where((t) => t.id.isNotEmpty)
          .take(20)
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveSearchedPlayedTracks(List<Track> tracks) async {
    final box = _searchedPlayedTracksBox;
    if (box == null) return;
    final payload = tracks.take(20).map((t) => t.toJson()).toList();
    await box.put('items', jsonEncode(payload));
  }

  static List<DownloadRecord> getOfflineTracksSync() {
    final box = _offlineTracksBox;
    if (box == null) return [];
    final list = <DownloadRecord>[];
    for (final raw in box.values) {
      if (raw is String && raw.isNotEmpty) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            list.add(DownloadRecord.fromJson(Map<String, dynamic>.from(decoded)));
          }
        } catch (_) {}
      }
    }
    list.sort((a, b) => b.downloadedAt.compareTo(a.downloadedAt));
    return list;
  }

  static Future<void> saveOfflineTrack(DownloadRecord record) async {
    final box = _offlineTracksBox;
    if (box == null) return;
    await box.put(record.track.id, jsonEncode(record.toJson()));
  }

  static Future<void> deleteOfflineTrack(String trackId) async {
    await _offlineTracksBox?.delete(trackId);
  }

  static List<SponsorSegment>? getSponsorSegments(String videoId) {
    final box = _sponsorBlockBox;
    if (box == null || videoId.isEmpty) return null;
    final raw = box.get(videoId);
    if (raw is! String) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return null;
      return decoded
          .whereType<Map>()
          .map((m) => SponsorSegment.fromJson(Map<String, dynamic>.from(m)))
          .toList();
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveSponsorSegments(
    String videoId,
    List<SponsorSegment> segments,
  ) async {
    final box = _sponsorBlockBox;
    if (box == null || videoId.isEmpty) return;
    await box.put(
      videoId,
      jsonEncode(segments.map((s) => s.toJson()).toList()),
    );
  }

  static Map<String, dynamic>? getSearchCache(String queryKey) {
    final box = _searchCacheBox;
    if (box == null || queryKey.isEmpty) return null;
    final raw = box.get(queryKey);
    if (raw is! String) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final cachedAt = (decoded['cachedAt'] as num?)?.toInt() ?? 0;
      const ttlMs = 30 * 60 * 1000;
      if (DateTime.now().millisecondsSinceEpoch - cachedAt > ttlMs) {
        box.delete(queryKey);
        return null;
      }
      return decoded;
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveSearchCache(
    String queryKey,
    Map<String, dynamic> payload,
  ) async {
    final box = _searchCacheBox;
    if (box == null || queryKey.isEmpty) return;
    await box.put(
      queryKey,
      jsonEncode({
        ...payload,
        'cachedAt': DateTime.now().millisecondsSinceEpoch,
      }),
    );
  }

  static Map<String, dynamic>? getRemoteConfigSync() {
    final box = _remoteConfigBox;
    if (box == null) return null;
    final raw = box.get('config');
    if (raw is! String || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveRemoteConfig(Map<String, dynamic> config) async {
    final box = _remoteConfigBox;
    if (box == null) return;
    await box.put('config', jsonEncode(config));
  }

  static AlbumSummary? getAlbumDetailSync(String albumId) {
    final box = _albumDetailBox;
    if (box == null || albumId.isEmpty) return null;
    final raw = box.get(albumId);
    if (raw is! String || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final album = AlbumSummary.fromJson(decoded);
      return album.tracks.isNotEmpty ? album : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveAlbumDetail(AlbumSummary album) async {
    final box = _albumDetailBox;
    if (box == null || album.id.isEmpty) return;
    await box.put(album.id, jsonEncode(album.toJson()));
  }

  static List<OfflineAlbumRecord> getOfflineAlbumsSync() {
    final box = _offlineAlbumsBox;
    if (box == null) return const [];
    final list = <OfflineAlbumRecord>[];
    for (final raw in box.values) {
      if (raw is! String || raw.isEmpty) continue;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final rec = OfflineAlbumRecord.fromJson(
            Map<String, dynamic>.from(decoded),
          );
          if (rec.albumId.isNotEmpty) list.add(rec);
        }
      } catch (_) {}
    }
    list.sort((a, b) => b.downloadedAt.compareTo(a.downloadedAt));
    return list;
  }

  static Future<void> saveOfflineAlbum(OfflineAlbumRecord record) async {
    final box = _offlineAlbumsBox;
    if (box == null || record.albumId.isEmpty) return;
    await box.put(record.albumId, jsonEncode(record.toJson()));
  }

  static Future<void> deleteOfflineAlbum(String albumId) async {
    final box = _offlineAlbumsBox;
    if (box == null || albumId.isEmpty) return;
    await box.delete(albumId);
  }

  static Future<void> pruneAllCaches({int maxEntries = 150}) async {
    await Future.wait([
      pruneStreamUrlCache(maxEntries: maxEntries),
      _pruneSearchCache(maxEntries: maxEntries),
      _pruneSponsorBlockCache(maxEntries: maxEntries),
    ]);
  }

  static Future<void> _pruneSearchCache({int maxEntries = 150}) async {
    final box = _searchCacheBox;
    if (box == null) return;
    const ttlMs = 30 * 60 * 1000;
    final now = DateTime.now().millisecondsSinceEpoch;
    final expiredKeys = <dynamic>[];
    final validEntries = <({dynamic key, int cachedAt})>[];

    for (final key in box.keys) {
      final raw = box.get(key);
      if (raw is! String) {
        expiredKeys.add(key);
        continue;
      }
      try {
        final decoded = jsonDecode(raw);
        final cachedAt =
            decoded is Map ? ((decoded['cachedAt'] as num?)?.toInt() ?? 0) : 0;
        if (now - cachedAt > ttlMs) {
          expiredKeys.add(key);
        } else {
          validEntries.add((key: key, cachedAt: cachedAt));
        }
      } catch (_) {
        expiredKeys.add(key);
      }
    }

    if (expiredKeys.isNotEmpty) {
      await box.deleteAll(expiredKeys);
    }
    if (validEntries.length > maxEntries) {
      validEntries.sort((a, b) => b.cachedAt.compareTo(a.cachedAt));
      await box.deleteAll(
        validEntries.skip(maxEntries).map((e) => e.key).toList(),
      );
    }
  }

  static Future<void> _pruneSponsorBlockCache({int maxEntries = 150}) async {
    final box = _sponsorBlockBox;
    if (box == null || box.length <= maxEntries) return;
    final keys = box.keys.toList();
    final overflowCount = keys.length - maxEntries;
    if (overflowCount > 0) {
      await box.deleteAll(keys.take(overflowCount).toList());
    }
  }

  static String? getUserAvatarPathSync() {
    final raw = _remoteConfigBox?.get('user_avatar_path');
    return raw is String && raw.isNotEmpty ? raw : null;
  }

  static Future<void> saveUserAvatarPath(String? path) async {
    if (_remoteConfigBox == null) return;
    if (path == null || path.isEmpty) {
      await _remoteConfigBox!.delete('user_avatar_path');
    } else {
      await _remoteConfigBox!.put('user_avatar_path', path);
    }
  }

  static int getLyricOffsetMs(String trackId) {
    final box = _lyricsBox;
    if (box == null || trackId.isEmpty) return 0;
    final raw = box.get('offset:$trackId');
    if (raw is num) {
      return raw.toInt().clamp(-15000, 15000);
    }
    return 0;
  }

  static Future<void> saveLyricOffsetMs(String trackId, int offsetMs) async {
    final box = _lyricsBox;
    if (box == null || trackId.isEmpty) return;
    final clamped = offsetMs.clamp(-15000, 15000);
    if (clamped == 0) {
      await box.delete('offset:$trackId');
    } else {
      await box.put('offset:$trackId', clamped);
    }
  }

  static String? getCustomLyrics(String trackId) {
    final box = _lyricsBox;
    if (box == null || trackId.isEmpty) return null;
    final raw = box.get('custom_lyric:$trackId');
    if (raw is String && raw.trim().isNotEmpty) return raw;
    return null;
  }

  static Future<void> saveCustomLyrics(String trackId, String content) async {
    final box = _lyricsBox;
    if (box == null || trackId.isEmpty) return;
    final trimmed = content.trim();
    if (trimmed.isEmpty) {
      await box.delete('custom_lyric:$trackId');
    } else {
      await box.put('custom_lyric:$trackId', trimmed);
    }
  }

  static Future<void> deleteCustomLyrics(String trackId) async {
    final box = _lyricsBox;
    if (box == null || trackId.isEmpty) return;
    await box.delete('custom_lyric:$trackId');
  }

  static LyricsTranslationBundle? getLyricsTranslation(String cacheKey) {
    final box = _lyricsBox;
    if (box == null || cacheKey.isEmpty) return null;
    final raw = box.get('tr_lyric:$cacheKey');
    if (raw is! String || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return LyricsTranslationBundle.fromJson(
          Map<String, dynamic>.from(decoded),
        );
      }
    } catch (_) {}
    return null;
  }

  static Future<void> saveLyricsTranslation(
    String cacheKey,
    LyricsTranslationBundle bundle,
  ) async {
    final box = _lyricsBox;
    if (box == null || cacheKey.isEmpty) return;
    await box.put('tr_lyric:$cacheKey', jsonEncode(bundle.toJson()));
  }

  static List<PodcastContinueEntry> getPodcastContinueEntries() {
    final box = _homeFeedBox;
    if (box == null) return const [];
    final raw = box.get('podcast_continue_v1');
    if (raw is! String || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final entries = decoded
          .whereType<Map>()
          .map(
            (e) => PodcastContinueEntry.fromJson(Map<String, dynamic>.from(e)),
          )
          .where((e) => e.track.id.isNotEmpty && e.positionSeconds > 5)
          .toList();
      entries.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return entries.take(12).toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<void> savePodcastContinueEntries(
    List<PodcastContinueEntry> entries,
  ) async {
    final box = _homeFeedBox;
    if (box == null) return;
    final sorted = List<PodcastContinueEntry>.from(entries)
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final capped = sorted.take(12).map((e) => e.toJson()).toList();
    await box.put('podcast_continue_v1', jsonEncode(capped));
  }
}
