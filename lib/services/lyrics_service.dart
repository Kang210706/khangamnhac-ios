import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/music_models.dart';
import 'hive_cache_service.dart';
import 'rust_music_engine.dart';

class LyricsSourceConfig {
  final String id;
  final String label;
  final bool enabled;

  const LyricsSourceConfig({
    required this.id,
    required this.label,
    this.enabled = true,
  });

  LyricsSourceConfig copyWith({bool? enabled}) => LyricsSourceConfig(
        id: id,
        label: label,
        enabled: enabled ?? this.enabled,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'enabled': enabled,
      };

  factory LyricsSourceConfig.fromJson(Map<String, dynamic> json) =>
      LyricsSourceConfig(
        id: (json['id'] ?? '').toString(),
        label: (json['label'] ?? '').toString(),
        enabled: json['enabled'] != false,
      );
}

class LyricsService {
  static const String _kSourcesPrefsKey = 'khang_lyrics_sources_v1';

  static const List<LyricsSourceConfig> defaultSources = [
    LyricsSourceConfig(id: 'lrclib', label: 'LRCLIB'),
    LyricsSourceConfig(id: 'kugou', label: 'Kugou'),
    LyricsSourceConfig(id: 'netease', label: 'NetEase Cloud'),
    LyricsSourceConfig(id: 'qqmusic', label: 'QQ Music'),
    LyricsSourceConfig(id: 'youtube-timedtext', label: 'YouTube TimedText'),
    LyricsSourceConfig(id: 'youtube-music', label: 'YouTube Music'),
    LyricsSourceConfig(id: 'lyrics-ovh', label: 'Lyrics.ovh'),
  ];

  static final Map<String, LyricsResult> _memoryCache = {};
  static List<LyricsSourceConfig> _sources = List<LyricsSourceConfig>.from(defaultSources);

  static List<LyricsSourceConfig> get sources => List.unmodifiable(_sources);

  static Future<List<LyricsSourceConfig>> loadSources() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kSourcesPrefsKey);
      if (raw == null || raw.isEmpty) return sources;
      final list = jsonDecode(raw);
      if (list is! List) return sources;
      final parsed = list
          .whereType<Map>()
          .map((e) => LyricsSourceConfig.fromJson(Map<String, dynamic>.from(e)))
          .where((s) => defaultSources.any((d) => d.id == s.id))
          .toList();
      final seen = parsed.map((s) => s.id).toSet();
      for (final d in defaultSources) {
        if (!seen.contains(d.id)) parsed.add(d);
      }
      _sources = parsed;
    } catch (_) {}
    return sources;
  }

  static Future<void> saveSources(List<LyricsSourceConfig> next) async {
    _sources = List<LyricsSourceConfig>.from(next);
    _memoryCache.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _kSourcesPrefsKey,
        jsonEncode(_sources.map((s) => s.toJson()).toList()),
      );
    } catch (_) {}
  }

  static List<LyricLine> parseLrc(String lrcText) {
    final parsed = <({Duration timestamp, String text})>[];
    final timeRegex = RegExp(r'\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]');

    for (final rawLine in lrcText.split('\n')) {
      final matches = timeRegex.allMatches(rawLine).toList();
      if (matches.isEmpty) continue;
      final cleaned = rawLine.replaceAll(timeRegex, '').trim();
      final displayText = cleaned.isEmpty ? '•••' : cleaned;

      for (final match in matches) {
        final mins = int.tryParse(match.group(1) ?? '0') ?? 0;
        final secs = int.tryParse(match.group(2) ?? '0') ?? 0;
        final msStr = match.group(3);
        int millis = 0;
        if (msStr != null && msStr.isNotEmpty) {
          final parsedMs = int.tryParse(msStr) ?? 0;
          if (msStr.length == 1) {
            millis = parsedMs * 100;
          } else if (msStr.length == 2) {
            millis = parsedMs * 10;
          } else {
            millis = parsedMs;
          }
        }
        final ts = Duration(
          minutes: mins,
          seconds: secs,
          milliseconds: millis,
        );
        parsed.add((timestamp: ts, text: displayText));
      }
    }

    parsed.sort((a, b) => a.timestamp.compareTo(b.timestamp));

    final filtered = <({Duration timestamp, String text})>[];
    for (final item in parsed) {
      if (item.text == '•••' &&
          filtered.isNotEmpty &&
          filtered.last.text == '•••') {
        continue;
      }
      filtered.add(item);
    }

    final resolved = <LyricLine>[];
    for (int i = 0; i < filtered.length; i++) {
      final current = filtered[i];
      final nextTs = i + 1 < filtered.length
          ? filtered[i + 1].timestamp
          : current.timestamp + const Duration(seconds: 5);
      resolved.add(
        LyricLine(
          timestamp: current.timestamp,
          endTimestamp: nextTs > current.timestamp
              ? nextTs
              : current.timestamp + const Duration(seconds: 4),
          text: current.text,
        ),
      );
    }
    return resolved;
  }

  static int findActiveLineIndex(
    List<LyricLine> lines,
    Duration currentPosition, {
    int offsetMs = 0,
  }) {
    if (lines.isEmpty) return -1;
    final adjusted = currentPosition + Duration(milliseconds: 80 + offsetMs);
    for (int i = lines.length - 1; i >= 0; i--) {
      if (adjusted >= lines[i].timestamp) {
        return i;
      }
    }
    return -1;
  }

  /// Selects the best lyric result from Rust's 7-source records respecting user
  /// enabled flags and priority order (synced always preferred over plain).
  static LyricsResult selectBestRecord(
    List<RustLyricRecord> records, {
    List<LyricsSourceConfig>? sourceOrder,
  }) {
    if (records.isEmpty) return const LyricsResult();
    final order = sourceOrder ?? _sources;
    final enabledOrder = order.where((s) => s.enabled).map((s) => s.id).toList();
    if (enabledOrder.isEmpty) return const LyricsResult();

    for (final srcId in enabledOrder) {
      for (final rec in records) {
        if (rec.source == srcId && rec.hasSynced) {
          final parsed = parseLrc(rec.syncedLyrics!);
          if (parsed.isNotEmpty) {
            return LyricsResult(synced: parsed, plain: rec.plainLyrics);
          }
        }
      }
    }

    for (final srcId in enabledOrder) {
      for (final rec in records) {
        if (rec.source == srcId && rec.hasPlain) {
          return LyricsResult(plain: rec.plainLyrics);
        }
      }
    }

    return const LyricsResult();
  }

  static Future<LyricsResult> fetchLyrics(Track track) async {
    final cacheKey = 'v3:${track.id}:${_sources.map((s) => '${s.id}:${s.enabled ? 1 : 0}').join(',')}';
    if (_memoryCache.containsKey(cacheKey)) {
      return _memoryCache[cacheKey]!;
    }

    final hiveCached = HiveCacheService.getCachedLyrics(cacheKey);
    if (hiveCached != null && !hiveCached.isEmpty) {
      _memoryCache[cacheKey] = hiveCached;
      return hiveCached;
    }

    final records = await RustMusicEngine.instance.fetchLyrics(track);
    final result = selectBestRecord(records);
    if (!result.isEmpty) {
      _memoryCache[cacheKey] = result;
      await HiveCacheService.saveCachedLyrics(cacheKey, result);
    }
    return result;
  }
}
