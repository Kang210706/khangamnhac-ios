import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/music_models.dart';
import 'hive_cache_service.dart';

class LyricsService {
  static final Map<String, LyricsResult> _memoryCache = {};

  static String _cleanQueryPart(String input) {
    return input
        .replaceAll(
          RegExp(
            r'\s*\((?:official|lyrics?|audio|mv|music video|feat\.?|ft\.?|live|remix|prod\.?|version|ver\.?|cover|slowed|sped up)[^)]*\)',
            caseSensitive: false,
          ),
          '',
        )
        .replaceAll(
          RegExp(
            r'\s*\[(?:official|lyrics?|audio|mv|music video|feat\.?|ft\.?|live|remix|prod\.?|version|ver\.?|cover|slowed|sped up)[^\]]*\]',
            caseSensitive: false,
          ),
          '',
        )
        .replaceAll(RegExp(r'\s+(?:feat\.?|ft\.?)\s+.*$', caseSensitive: false), '')
        .replaceAll(
          RegExp(r'\s*[-|]\s*(?:single|ep|official.*|lyrics?.*|remix.*)$', caseSensitive: false),
          '',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static List<LyricLine> parseLrc(String lrcText) {
    final lines = <LyricLine>[];
    final timeRegex = RegExp(r'\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]');

    for (final rawLine in lrcText.split('\n')) {
      final matches = timeRegex.allMatches(rawLine).toList();
      if (matches.isEmpty) continue;
      final text = rawLine.replaceAll(timeRegex, '').trim();
      if (text.isEmpty) continue;

      for (final match in matches) {
        final mins = int.tryParse(match.group(1) ?? '0') ?? 0;
        final secs = int.tryParse(match.group(2) ?? '0') ?? 0;
        final fracRaw = match.group(3) ?? '0';
        final frac = fracRaw.length == 3
            ? (int.tryParse(fracRaw) ?? 0) / 1000.0
            : (int.tryParse(fracRaw) ?? 0) / 100.0;
        final time = mins * 60.0 + secs + frac;
        lines.add(LyricLine(time: time, endTime: time + 4.0, text: text));
      }
    }

    lines.sort((a, b) => a.time.compareTo(b.time));
    final resolved = <LyricLine>[];
    for (int i = 0; i < lines.length; i++) {
      final nextTime =
          i + 1 < lines.length ? lines[i + 1].time : lines[i].time + 5.0;
      resolved.add(
        LyricLine(
          time: lines[i].time,
          endTime: nextTime > lines[i].time ? nextTime : lines[i].time + 4.0,
          text: lines[i].text,
        ),
      );
    }
    return resolved;
  }

  static Future<LyricsResult> fetchLyrics(Track track) async {
    final cleanTitle = _cleanQueryPart(track.title);
    final cleanArtist = _cleanQueryPart(track.artist.split(',').first);
    final cacheKey =
        '${cleanTitle.toLowerCase()}|${cleanArtist.toLowerCase()}';

    if (_memoryCache.containsKey(cacheKey)) {
      return _memoryCache[cacheKey]!;
    }

    final hiveCached = HiveCacheService.getCachedLyrics(cacheKey);
    if (hiveCached != null) {
      _memoryCache[cacheKey] = hiveCached;
      return hiveCached;
    }

    try {
      final getUri = Uri.https('lrclib.net', '/api/get', {
        'track_name': cleanTitle,
        'artist_name': cleanArtist,
        if (track.duration > 0) 'duration': track.duration.toString(),
      });
      final res = await http.get(getUri).timeout(const Duration(seconds: 7));
      if (res.statusCode == 200) {
        final json = jsonDecode(utf8.decode(res.bodyBytes));
        final result = _parseLrcResponse(json);
        if (!result.isEmpty) {
          _memoryCache[cacheKey] = result;
          await HiveCacheService.saveCachedLyrics(cacheKey, result);
          return result;
        }
      }
    } catch (_) {}

    try {
      final searchUri = Uri.https('lrclib.net', '/api/search', {
        'q': '$cleanTitle $cleanArtist',
      });
      final res = await http.get(searchUri).timeout(const Duration(seconds: 7));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(res.bodyBytes));
        if (decoded is List && decoded.isNotEmpty) {
          Map<String, dynamic>? best;
          for (final item in decoded.whereType<Map>()) {
            final map = Map<String, dynamic>.from(item);
            if (map['syncedLyrics'] is String &&
                (map['syncedLyrics'] as String).trim().isNotEmpty) {
              best = map;
              break;
            }
            best ??= map;
          }
          if (best != null) {
            final result = _parseLrcResponse(best);
            if (!result.isEmpty) {
              _memoryCache[cacheKey] = result;
              await HiveCacheService.saveCachedLyrics(cacheKey, result);
              return result;
            }
          }
        }
      }
    } catch (_) {}

    const empty = LyricsResult();
    _memoryCache[cacheKey] = empty;
    return empty;
  }

  static LyricsResult _parseLrcResponse(dynamic data) {
    if (data is! Map) return const LyricsResult();
    final syncedRaw = data['syncedLyrics']?.toString();
    final plainRaw = data['plainLyrics']?.toString();
    final synced = (syncedRaw != null && syncedRaw.trim().isNotEmpty)
        ? parseLrc(syncedRaw)
        : <LyricLine>[];
    return LyricsResult(
      synced: synced,
      plain:
          (plainRaw != null && plainRaw.trim().isNotEmpty) ? plainRaw : null,
    );
  }
}
