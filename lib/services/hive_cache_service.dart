import 'dart:convert';
import 'package:hive_ce_flutter/hive_flutter.dart';
import '../models/music_models.dart';

class CachedStreamEntry {
  final String url;
  final int expireEpochSeconds;
  final int bitrate;
  final String container;
  final int cachedAt;

  const CachedStreamEntry({
    required this.url,
    required this.expireEpochSeconds,
    required this.bitrate,
    required this.container,
    this.cachedAt = 0,
  });

  bool get isValid {
    final nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return url.isNotEmpty && nowSeconds < (expireEpochSeconds - 300);
  }

  Map<String, dynamic> toMap() => {
        'url': url,
        'expireEpochSeconds': expireEpochSeconds,
        'bitrate': bitrate,
        'container': container,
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
      cachedAt: map['cachedAt'] is num ? (map['cachedAt'] as num).toInt() : 0,
    );
  }
}

class HiveCacheService {
  static const String _streamUrlBoxName = 'stream_url_cache';
  static const String _homeFeedBoxName = 'home_feed_cache';
  static const String _paletteBoxName = 'palette_cache';
  static const String _lyricsBoxName = 'lyrics_cache';
  static const String _searchHistoryBoxName = 'search_history_cache';

  static Box<dynamic>? _streamUrlBox;
  static Box<dynamic>? _homeFeedBox;
  static Box<dynamic>? _paletteBox;
  static Box<dynamic>? _lyricsBox;
  static Box<dynamic>? _searchHistoryBox;
  static bool _initialized = false;

  static Future<void> init() async {
    if (_initialized) return;
    await Hive.initFlutter();
    final boxes = await Future.wait([
      Hive.openBox<dynamic>(_streamUrlBoxName),
      Hive.openBox<dynamic>(_homeFeedBoxName),
      Hive.openBox<dynamic>(_paletteBoxName),
      Hive.openBox<dynamic>(_lyricsBoxName),
      Hive.openBox<dynamic>(_searchHistoryBoxName),
    ]);
    _streamUrlBox = boxes[0];
    _homeFeedBox = boxes[1];
    _paletteBox = boxes[2];
    _lyricsBox = boxes[3];
    _searchHistoryBox = boxes[4];
    _initialized = true;
    await pruneStreamUrlCache();
  }

  static Future<void> pruneStreamUrlCache({int maxEntries = 100}) async {
    final box = _streamUrlBox;
    if (box == null) return;
    final expiredKeys = <dynamic>[];
    final validEntries = <({dynamic key, int cachedAt})>[];

    for (final key in box.keys) {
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
        cachedAt: DateTime.now().millisecondsSinceEpoch,
      ).toMap(),
    );
    if (box.length > 105) {
      await pruneStreamUrlCache(maxEntries: 100);
    }
  }

  static Future<void> invalidateStreamUrl(String videoId) async {
    await _streamUrlBox?.delete(videoId);
  }

  static ({List<Playlist> shelves, List<Track> recommended})
      getHomeFeedCacheSync() {
    final box = _homeFeedBox;
    if (box == null) {
      return (shelves: const [], recommended: const []);
    }
    try {
      final shelvesRaw = box.get('shelves');
      final recRaw = box.get('recommended');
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
      return (shelves: shelves, recommended: recommended);
    } catch (_) {
      return (shelves: const [], recommended: const []);
    }
  }

  static Future<void> saveHomeFeedCache({
    required List<Playlist> shelves,
    required List<Track> recommended,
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
                (m) => LyricLine(
                  time: (m['time'] as num).toDouble(),
                  endTime: (m['endTime'] as num).toDouble(),
                  text: (m['text'] ?? '').toString(),
                ),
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
          .map((l) => {'time': l.time, 'endTime': l.endTime, 'text': l.text})
          .toList(),
      'plain': result.plain,
      'cachedAt': DateTime.now().millisecondsSinceEpoch,
    });
  }

  static List<String> getSearchHistory() {
    final box = _searchHistoryBox;
    if (box == null) return [];
    final raw = box.get('items');
    if (raw is List) {
      return raw.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
    }
    return [];
  }

  static Future<void> saveSearchHistory(List<String> items) async {
    final box = _searchHistoryBox;
    if (box == null) return;
    await box.put('items', items.take(15).toList());
  }
}
