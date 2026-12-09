import 'dart:convert';
import 'package:dio/dio.dart';
import '../models/music_models.dart';
import 'hive_cache_service.dart';
import 'remote_config_service.dart';

class LyricsService {
  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 2),
      receiveTimeout: const Duration(seconds: 2),
    ),
  );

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
        .replaceAll(
          RegExp(r'\s+(?:feat\.?|ft\.?)\s+.*$', caseSensitive: false),
          '',
        )
        .replaceAll(
          RegExp(
            r'\s*[-|]\s*(?:single|ep|official.*|lyrics?.*|remix.*)$',
            caseSensitive: false,
          ),
          '',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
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

  static Future<LyricsResult> fetchLyrics(Track track) async {
    if (!RemoteConfigService.current.enableLrclib) {
      return const LyricsResult();
    }

    final cleanTitle = _cleanQueryPart(track.title);
    final cleanArtist = _cleanQueryPart(track.artist.split(',').first);
    final cacheKey =
        'v2:${cleanTitle.toLowerCase()}|${cleanArtist.toLowerCase()}|${track.duration}';

    if (_memoryCache.containsKey(cacheKey)) {
      return _memoryCache[cacheKey]!;
    }

    final hiveCached = HiveCacheService.getCachedLyrics(cacheKey);
    if (hiveCached != null) {
      _memoryCache[cacheKey] = hiveCached;
      return hiveCached;
    }

    try {
      final res = await _dio.get<dynamic>(
        'https://lrclib.net/api/get',
        queryParameters: {
          'track_name': cleanTitle,
          'artist_name': cleanArtist,
          if (track.duration > 0) 'duration': track.duration.toString(),
        },
        options: Options(
          receiveTimeout: const Duration(seconds: 2),
          validateStatus: (code) => code != null && code < 500,
        ),
      );
      if (res.statusCode == 200 && res.data != null) {
        final decoded =
            res.data is String ? jsonDecode(res.data as String) : res.data;
        final result = _parseLrcResponse(decoded);
        if (!result.isEmpty) {
          _memoryCache[cacheKey] = result;
          await HiveCacheService.saveCachedLyrics(cacheKey, result);
          return result;
        }
      }
    } catch (_) {}

    try {
      final res = await _dio.get<dynamic>(
        'https://lrclib.net/api/search',
        queryParameters: {'q': '$cleanTitle $cleanArtist'},
        options: Options(
          receiveTimeout: const Duration(seconds: 2),
          validateStatus: (code) => code != null && code < 500,
        ),
      );
      if (res.statusCode == 200 && res.data != null) {
        final decoded =
            res.data is String ? jsonDecode(res.data as String) : res.data;
        if (decoded is List && decoded.isNotEmpty) {
          Map<String, dynamic>? best;
          int bestScore = -9999;
          final titleLower = cleanTitle.toLowerCase();
          final artistLower = cleanArtist.toLowerCase();

          for (final item in decoded.whereType<Map>()) {
            final map = Map<String, dynamic>.from(item);
            final hasSynced = map['syncedLyrics'] is String &&
                (map['syncedLyrics'] as String).trim().isNotEmpty;
            final hasPlain = map['plainLyrics'] is String &&
                (map['plainLyrics'] as String).trim().isNotEmpty;
            if (!hasSynced && !hasPlain) continue;

            int score = hasSynced ? 50 : 0;
            final candDur = (map['duration'] as num?)?.toInt() ?? 0;
            if (track.duration > 0 && candDur > 0) {
              final diff = (candDur - track.duration).abs();
              if (diff <= 3) {
                score += 100;
              } else if (diff <= 7) {
                score += 65;
              } else if (diff <= 12) {
                score += 25;
              } else if (diff > 18) {
                score -= 70;
              }
            }
            final candTitle = (map['trackName'] ?? '').toString().toLowerCase();
            final candArtist = (map['artistName'] ?? '').toString().toLowerCase();
            if (titleLower.isNotEmpty && candTitle.contains(titleLower)) {
              score += 40;
            }
            if (artistLower.isNotEmpty && candArtist.contains(artistLower)) {
              score += 40;
            }
            if (score > bestScore) {
              bestScore = score;
              best = map;
            }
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
