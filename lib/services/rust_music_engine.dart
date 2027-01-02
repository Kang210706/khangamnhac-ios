import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../models/music_models.dart';
import '../utils/high_res_artwork.dart';
import 'rust_core_bridge.dart';

class RustStreamMeta {
  final Uri streamUri;
  final String mimeType;
  final int expiresAtMs;
  final String source;
  final String? localFilePath;
  final String? m3u8Url;
  final Map<String, String> headers;

  const RustStreamMeta({
    required this.streamUri,
    required this.mimeType,
    required this.expiresAtMs,
    required this.source,
    this.localFilePath,
    this.m3u8Url,
    this.headers = const {},
  });
}

class RustCacheStats {
  final int ramBytes;
  final int ramTracks;
  final int diskBytes;
  final int diskTracks;

  const RustCacheStats({
    this.ramBytes = 0,
    this.ramTracks = 0,
    this.diskBytes = 0,
    this.diskTracks = 0,
  });

  int get totalBytes => ramBytes + diskBytes;
}

class RustNetworkTestResult {
  final bool ok;
  final int latencyMs;
  final int status;
  final String message;

  const RustNetworkTestResult({
    required this.ok,
    required this.latencyMs,
    required this.status,
    required this.message,
  });
}

class RustLyricRecord {
  final String source;
  final String? syncedLyrics;
  final String? plainLyrics;
  final String? trackName;
  final String? artistName;
  final double? duration;

  const RustLyricRecord({
    required this.source,
    this.syncedLyrics,
    this.plainLyrics,
    this.trackName,
    this.artistName,
    this.duration,
  });

  bool get hasSynced => syncedLyrics != null && syncedLyrics!.trim().isNotEmpty;
  bool get hasPlain => plainLyrics != null && plainLyrics!.trim().isNotEmpty;

  factory RustLyricRecord.fromJson(Map<String, dynamic> json) {
    return RustLyricRecord(
      source: (json['source'] ?? 'lrclib').toString().trim(),
      syncedLyrics: json['syncedLyrics']?.toString(),
      plainLyrics: json['plainLyrics']?.toString(),
      trackName: json['trackName']?.toString(),
      artistName: json['artistName']?.toString(),
      duration: (json['duration'] is num)
          ? (json['duration'] as num).toDouble()
          : double.tryParse(json['duration']?.toString() ?? ''),
    );
  }
}

class RustLyricsTranslation {
  final String detectedLang;
  final List<String> translatedLines;
  final List<String> romanizedLines;

  const RustLyricsTranslation({
    this.detectedLang = '',
    this.translatedLines = const [],
    this.romanizedLines = const [],
  });

  factory RustLyricsTranslation.fromJson(Map<String, dynamic> json) {
    List<String> strList(dynamic raw) {
      if (raw is! List) return const [];
      return raw.map((e) => (e ?? '').toString()).toList();
    }

    return RustLyricsTranslation(
      detectedLang: (json['detectedLang'] ?? '').toString(),
      translatedLines: strList(json['translatedLines']),
      romanizedLines: strList(json['romanizedLines']),
    );
  }
}

class RustTrackDetails {
  final String artistName;
  final String artistBanner;
  final String subscriberCount;
  final String publishDate;
  final int viewCount;
  final String description;

  const RustTrackDetails({
    required this.artistName,
    this.artistBanner = '',
    this.subscriberCount = '',
    this.publishDate = '',
    this.viewCount = 0,
    this.description = '',
  });

  factory RustTrackDetails.fromJson(Map<String, dynamic> json) {
    return RustTrackDetails(
      artistName: (json['artistName'] ?? '').toString(),
      artistBanner: (json['artistBanner'] ?? '').toString(),
      subscriberCount: (json['subscriberCount'] ?? '').toString(),
      publishDate: (json['publishDate'] ?? '').toString(),
      viewCount: (json['viewCount'] is num)
          ? (json['viewCount'] as num).toInt()
          : int.tryParse(json['viewCount']?.toString() ?? '0') ?? 0,
      description: (json['description'] ?? '').toString(),
    );
  }
}

class RustHomeCharts {
  final List<Track> vnTracks;
  final List<Track> usTracks;

  const RustHomeCharts({
    this.vnTracks = const [],
    this.usTracks = const [],
  });
}

class RustMusicEngine {
  RustMusicEngine._();

  static final RustMusicEngine instance = RustMusicEngine._();

  String? _lastError;
  String? get lastError => _lastError;

  Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 3),
      receiveTimeout: const Duration(seconds: 18),
      sendTimeout: const Duration(seconds: 5),
      validateStatus: (s) => s != null && s < 500,
    ),
  );

  @visibleForTesting
  void setDioForTest(Dio dio) {
    _dio = dio;
  }

  /// Normalizes track IDs for the Rust engine (`yt-` prefix for 11-char YouTube IDs).
  static String toRustTrackId(Track track) {
    final id = track.id.trim();
    if (id.startsWith('yt-') ||
        id.startsWith('sc-') ||
        id.startsWith('itunes-') ||
        id.startsWith('sp-')) {
      return id;
    }
    if (RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(id)) {
      return 'yt-$id';
    }
    return id;
  }

  static Map<String, dynamic> trackToInput(Track track) => {
        'id': toRustTrackId(track),
        'title': track.title,
        'artist': track.artist,
        'album': track.album,
        if (track.duration > 0) 'duration': track.duration.toDouble(),
        if (track.genre != null && track.genre!.isNotEmpty) 'genre': track.genre,
        if (track.source != null && track.source!.isNotEmpty)
          'source': track.source,
        if (track.permalinkUrl != null && track.permalinkUrl!.isNotEmpty)
          'permalinkUrl': track.permalinkUrl,
      };

  static Track trackFromRustJson(Map<String, dynamic> json) {
    final rawId = (json['id'] ?? '').toString().trim();
    // Preserve `sc-` prefix; strip `yt-` so existing Hive liked/history IDs stay compatible.
    final normalizedId =
        rawId.startsWith('yt-') ? rawId.substring(3) : rawId;
    final rawArt = (json['artworkUrl'] ?? '').toString().trim();
    return Track(
      id: normalizedId,
      title: (json['title'] ?? '').toString().trim(),
      artist: (json['artist'] ?? 'Unknown Artist').toString().trim(),
      album: (json['album'] ?? 'Single').toString().trim(),
      artworkUrl: rawArt.isNotEmpty
          ? HighResArtworkHelper.upgrade(rawArt, size: 1000)
          : kFallbackArtwork,
      duration: (json['duration'] is num)
          ? (json['duration'] as num).toInt()
          : int.tryParse(json['duration']?.toString() ?? '0') ?? 0,
      genre: json['genre']?.toString(),
      plays: (json['plays'] is num) ? (json['plays'] as num).toInt() : null,
      source: json['source']?.toString(),
      permalinkUrl: json['permalinkUrl']?.toString(),
    );
  }

  Future<Options?> _authOptions({Duration? receiveTimeout}) async {
    final ok = await RustCoreBridge.instance.ensureStarted();
    if (!ok) return null;
    return Options(
      headers: {
        'X-Khang-Token': RustCoreBridge.instance.token,
        'Content-Type': 'application/json',
      },
      receiveTimeout: receiveTimeout ?? const Duration(seconds: 12),
    );
  }

  Future<RustStreamMeta?> resolveStream(
    Track track, {
    bool forceRefresh = false,
    bool preferDirectAdaptive = false,
    CancelToken? cancelToken,
  }) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final opts =
          await _authOptions(receiveTimeout: const Duration(seconds: 22));
      if (opts == null) {
        _lastError = RustCoreBridge.instance.lastError ?? 'bridge_not_ready';
        return null;
      }
      final queryParams = <String>[
        if (forceRefresh && attempt == 0) 'force=1',
        if (preferDirectAdaptive) 'mode=direct',
      ];
      final qs = queryParams.isEmpty ? '' : '?${queryParams.join('&')}';
      final url = '${RustCoreBridge.instance.baseUrl}/api/stream-meta$qs';
      try {
        final res = await _dio.post<dynamic>(
          url,
          data: trackToInput(track),
          options: opts,
          cancelToken: cancelToken,
        );
        if (res.statusCode != 200 || res.data is! Map) {
          final errBody = res.data is Map ? (res.data as Map)['error'] : null;
          _lastError = 'http_${res.statusCode}:${errBody ?? 'invalid_response'}';
          return null;
        }
        final map = Map<String, dynamic>.from(res.data as Map);
        final streamUrl = (map['streamUrl'] ?? '').toString();
        final uri = Uri.tryParse(streamUrl);
        if (uri == null || !uri.hasAuthority) {
          _lastError = 'invalid_stream_url';
          return null;
        }
        final rawLocal = map['localFilePath']?.toString().trim();
        final rawM3u8 = map['m3u8Url']?.toString().trim();
        final rawHeaders = map['headers'];
        final headers = <String, String>{};
        if (rawHeaders is Map) {
          rawHeaders.forEach((k, v) {
            if (k != null && v != null) {
              headers[k.toString()] = v.toString();
            }
          });
        }
        _lastError = null;
        return RustStreamMeta(
          streamUri: uri,
          mimeType: (map['mimeType'] ?? 'audio/mp4').toString(),
          expiresAtMs: (map['expiresAt'] is num)
              ? (map['expiresAt'] as num).toInt()
              : DateTime.now().millisecondsSinceEpoch + 3600 * 1000,
          source: (map['source'] ?? 'rust_core').toString(),
          localFilePath:
              (rawLocal != null && rawLocal.isNotEmpty) ? rawLocal : null,
          m3u8Url: (rawM3u8 != null && rawM3u8.isNotEmpty) ? rawM3u8 : null,
          headers: headers,
        );
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel) {
          return null;
        }
        final isSocketDrop = e.type == DioExceptionType.connectionError ||
            e.type == DioExceptionType.connectionTimeout ||
            e.type == DioExceptionType.unknown;
        if (attempt == 0 && isSocketDrop) {
          final alive = await RustCoreBridge.instance.ensureAlive();
          if (alive) continue;
        }
        _lastError = 'dio_${e.type.name}';
        return null;
      } catch (e) {
        _lastError = e.toString();
        return null;
      }
    }
    return null;
  }

  Future<void> preload(Track track) async {
    final opts = await _authOptions(receiveTimeout: const Duration(seconds: 3));
    if (opts == null) return;
    try {
      await _dio.post<dynamic>(
        '${RustCoreBridge.instance.baseUrl}/api/preload',
        data: trackToInput(track),
        options: opts,
      );
    } catch (_) {}
  }

  Future<List<Track>> searchTracks(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final opts = await _authOptions(receiveTimeout: const Duration(seconds: 10));
    if (opts == null) return const [];
    try {
      final res = await _dio.post<dynamic>(
        '${RustCoreBridge.instance.baseUrl}/api/search/tracks',
        data: {'query': trimmed},
        options: opts,
      );
      if (res.statusCode != 200 || res.data is! List) return const [];
      return (res.data as List)
          .whereType<Map>()
          .map((m) => trackFromRustJson(Map<String, dynamic>.from(m)))
          .where((t) => t.id.isNotEmpty && t.title.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<Track>> searchSoundCloud(String query, {int limit = 18}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final opts = await _authOptions(receiveTimeout: const Duration(seconds: 10));
    if (opts == null) return const [];
    try {
      final res = await _dio.post<dynamic>(
        '${RustCoreBridge.instance.baseUrl}/api/search/soundcloud',
        data: {'query': trimmed, 'limit': limit},
        options: opts,
      );
      if (res.statusCode != 200 || res.data is! List) return const [];
      return (res.data as List)
          .whereType<Map>()
          .map((m) => trackFromRustJson(Map<String, dynamic>.from(m)))
          .where((t) => t.id.isNotEmpty && t.title.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<AlbumSummary>> searchAlbums(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final opts = await _authOptions(receiveTimeout: const Duration(seconds: 10));
    if (opts == null) return const [];
    try {
      final res = await _dio.post<dynamic>(
        '${RustCoreBridge.instance.baseUrl}/api/search/albums',
        data: {'query': trimmed},
        options: opts,
      );
      if (res.statusCode != 200 || res.data is! List) return const [];
      return (res.data as List)
          .whereType<Map>()
          .map((raw) {
            final m = Map<String, dynamic>.from(raw);
            final browseId = (m['browseId'] ?? '').toString();
            final art = (m['artworkUrl'] ?? '').toString();
            return AlbumSummary(
              id: (m['id'] ?? browseId).toString(),
              title: (m['name'] ?? '').toString(),
              artist: (m['artist'] ?? '').toString(),
              artworkUrl: art.isNotEmpty
                  ? HighResArtworkHelper.upgrade(art, size: 1000)
                  : kFallbackArtwork,
              year: m['releaseYear']?.toString(),
              trackCount: (m['trackCount'] is num)
                  ? (m['trackCount'] as num).toInt()
                  : 0,
            );
          })
          .where((a) => a.title.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<Track>> getAlbumTracks(String browseId) async {
    if (browseId.isEmpty) return const [];
    final opts = await _authOptions(receiveTimeout: const Duration(seconds: 10));
    if (opts == null) return const [];
    try {
      final res = await _dio.post<dynamic>(
        '${RustCoreBridge.instance.baseUrl}/api/album-tracks',
        data: {'browseId': browseId},
        options: opts,
      );
      if (res.statusCode != 200 || res.data is! List) return const [];
      return (res.data as List)
          .whereType<Map>()
          .map((m) => trackFromRustJson(Map<String, dynamic>.from(m)))
          .where((t) => t.id.isNotEmpty && t.title.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<String>> searchSuggestions(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final opts = await _authOptions(receiveTimeout: const Duration(seconds: 4));
    if (opts == null) return const [];
    try {
      final res = await _dio.post<dynamic>(
        '${RustCoreBridge.instance.baseUrl}/api/search/suggestions',
        data: {'query': trimmed},
        options: opts,
      );
      if (res.statusCode != 200 || res.data is! List) return const [];
      return (res.data as List)
          .map((e) => e.toString().trim())
          .where((s) => s.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<Track>> getRelatedQueue(
    Track track, {
    List<Map<String, String>> tasteSeeds = const [],
    List<String> excludeIds = const [],
    List<String> excludeTitles = const [],
    int targetSize = 18,
  }) async {
    final opts = await _authOptions(receiveTimeout: const Duration(seconds: 12));
    if (opts == null) return const [];
    try {
      final expandedExcludes = <String>{
        ...excludeIds,
        for (final id in excludeIds)
          if (RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(id)) 'yt-$id',
      }.toList();
      final res = await _dio.post<dynamic>(
        '${RustCoreBridge.instance.baseUrl}/api/related-queue',
        data: {
          'track': trackToInput(track),
          'options': {
            'tasteSeeds': tasteSeeds,
            'excludeIds': expandedExcludes,
            'excludeTitles': excludeTitles,
            'targetSize': targetSize,
          },
        },
        options: opts,
      );
      if (res.statusCode != 200 || res.data is! List) return const [];
      return (res.data as List)
          .whereType<Map>()
          .map((m) => trackFromRustJson(Map<String, dynamic>.from(m)))
          .where((t) => t.id.isNotEmpty && t.title.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<RustHomeCharts> getHomeCharts() async {
    final opts = await _authOptions(receiveTimeout: const Duration(seconds: 12));
    if (opts == null) return const RustHomeCharts();
    try {
      final res = await _dio.get<dynamic>(
        '${RustCoreBridge.instance.baseUrl}/api/home-charts',
        options: opts,
      );
      if (res.statusCode != 200 || res.data is! Map) {
        return const RustHomeCharts();
      }
      final map = Map<String, dynamic>.from(res.data as Map);
      List<Track> parseList(dynamic raw) {
        if (raw is! List) return const [];
        return raw
            .whereType<Map>()
            .map((m) => trackFromRustJson(Map<String, dynamic>.from(m)))
            .where((t) => t.id.isNotEmpty && t.title.isNotEmpty)
            .toList();
      }

      return RustHomeCharts(
        vnTracks: parseList(map['vnTracks']),
        usTracks: parseList(map['usTracks']),
      );
    } catch (_) {
      return const RustHomeCharts();
    }
  }

  Future<List<Playlist>> getPodcasts() async {
    final opts = await _authOptions(receiveTimeout: const Duration(seconds: 25));
    if (opts == null) return const [];
    try {
      final res = await _dio.get<dynamic>(
        '${RustCoreBridge.instance.baseUrl}/api/podcasts',
        options: opts,
      );
      if (res.statusCode != 200 || res.data is! List) return const [];
      return (res.data as List)
          .whereType<Map>()
          .map((raw) {
            final m = Map<String, dynamic>.from(raw);
            final tracksRaw = m['tracks'];
            final tracks = tracksRaw is List
                ? tracksRaw
                    .whereType<Map>()
                    .map((t) => trackFromRustJson(Map<String, dynamic>.from(t)))
                    .toList()
                : <Track>[];
            final art = (m['artworkUrl'] ?? '').toString();
            return Playlist(
              id: (m['id'] ?? '').toString(),
              name: (m['name'] ?? 'Podcast').toString(),
              description: (m['description'] ?? '').toString(),
              owner: (m['owner'] ?? '').toString(),
              artworkUrl: art.isNotEmpty
                  ? HighResArtworkHelper.upgrade(art, size: 1000)
                  : (tracks.isNotEmpty ? tracks.first.artworkUrl : null),
              type: 'playlist',
              tracks: tracks,
            );
          })
          .where((p) => p.tracks.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<RustTrackDetails?> getTrackDetails(Track track) async {
    final opts = await _authOptions(receiveTimeout: const Duration(seconds: 12));
    if (opts == null) return null;
    try {
      final res = await _dio.post<dynamic>(
        '${RustCoreBridge.instance.baseUrl}/api/track-details',
        data: {'track': trackToInput(track)},
        options: opts,
      );
      if (res.statusCode != 200 || res.data is! Map) return null;
      return RustTrackDetails.fromJson(
        Map<String, dynamic>.from(res.data as Map),
      );
    } catch (_) {
      return null;
    }
  }

  Future<List<RustLyricRecord>> fetchLyrics(Track track) async {
    final opts = await _authOptions(receiveTimeout: const Duration(seconds: 14));
    if (opts == null) return const [];
    try {
      final res = await _dio.post<dynamic>(
        '${RustCoreBridge.instance.baseUrl}/api/lyrics',
        data: {
          'title': track.title,
          'artist': track.artist,
          if (track.duration > 0) 'duration': track.duration.toDouble(),
          'trackId': toRustTrackId(track),
        },
        options: opts,
      );
      if (res.statusCode != 200 || res.data is! List) return const [];
      return (res.data as List)
          .whereType<Map>()
          .map((m) => RustLyricRecord.fromJson(Map<String, dynamic>.from(m)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<RustLyricsTranslation?> translateLyrics(
    List<String> lines, {
    required String targetLang,
  }) async {
    if (lines.isEmpty) return null;
    final opts = await _authOptions(receiveTimeout: const Duration(seconds: 18));
    if (opts == null) return null;
    try {
      final res = await _dio.post<dynamic>(
        '${RustCoreBridge.instance.baseUrl}/api/lyrics/translate',
        data: {
          'lines': lines.take(400).toList(),
          'targetLang': targetLang,
        },
        options: opts,
      );
      if (res.statusCode != 200 || res.data is! Map) return null;
      return RustLyricsTranslation.fromJson(
        Map<String, dynamic>.from(res.data as Map),
      );
    } catch (_) {
      return null;
    }
  }

  Future<PlaylistImportResult> importPlaylist(String rawUrl) async {
    final opts = await _authOptions(receiveTimeout: const Duration(seconds: 25));
    if (opts == null) {
      return const PlaylistImportResult(
        ok: false,
        error: 'engine_unavailable',
        message: 'Lõi phát nhạc đang khởi động, vui lòng thử lại.',
      );
    }
    try {
      final res = await _dio.post<dynamic>(
        '${RustCoreBridge.instance.baseUrl}/api/import-playlist',
        data: {'url': rawUrl.trim()},
        options: opts,
      );
      if (res.statusCode != 200 || res.data is! Map) {
        return const PlaylistImportResult(
          ok: false,
          error: 'network_error',
          message: 'Không thể nhập playlist. Vui lòng thử lại.',
        );
      }
      final m = Map<String, dynamic>.from(res.data as Map);
      final rawTracks = m['tracks'];
      final tracks = rawTracks is List
          ? rawTracks
              .whereType<Map>()
              .map((t) => trackFromRustJson(Map<String, dynamic>.from(t)))
              .toList()
          : <Track>[];
      return PlaylistImportResult(
        ok: m['ok'] == true,
        source: m['source']?.toString(),
        error: m['error']?.toString(),
        message: m['message']?.toString(),
        playlistId: m['playlistId']?.toString(),
        name: m['name']?.toString(),
        coverUrl: m['coverUrl']?.toString(),
        tracks: tracks,
        totalCount: tracks.length,
        addedCount: tracks.length,
      );
    } catch (_) {
      return const PlaylistImportResult(
        ok: false,
        error: 'network_error',
        message: 'Lỗi kết nối khi nhập playlist.',
      );
    }
  }

  Future<RustNetworkTestResult> testConnection() async {
    final opts = await _authOptions(receiveTimeout: const Duration(seconds: 8));
    if (opts == null) {
      return const RustNetworkTestResult(
        ok: false,
        latencyMs: 0,
        status: 0,
        message: 'Rust engine chưa sẵn sàng',
      );
    }
    try {
      final res = await _dio.get<dynamic>(
        '${RustCoreBridge.instance.baseUrl}/api/network/test',
        options: opts,
      );
      if (res.statusCode != 200 || res.data is! Map) {
        return const RustNetworkTestResult(
          ok: false,
          latencyMs: 0,
          status: 0,
          message: 'Không nhận được phản hồi kiểm tra mạng',
        );
      }
      final m = Map<String, dynamic>.from(res.data as Map);
      return RustNetworkTestResult(
        ok: m['ok'] == true,
        latencyMs: (m['latencyMs'] is num) ? (m['latencyMs'] as num).toInt() : 0,
        status: (m['status'] is num) ? (m['status'] as num).toInt() : 0,
        message: (m['message'] ?? '').toString(),
      );
    } catch (e) {
      return RustNetworkTestResult(
        ok: false,
        latencyMs: 0,
        status: 0,
        message: e.toString(),
      );
    }
  }

  Future<void> setBackupStreamEnabled(bool enabled) async {
    final opts = await _authOptions(receiveTimeout: const Duration(seconds: 4));
    if (opts == null) return;
    try {
      await _dio.post<dynamic>(
        '${RustCoreBridge.instance.baseUrl}/api/network/backup',
        data: {'enabled': enabled},
        options: opts,
      );
    } catch (_) {}
  }

  Future<RustCacheStats> getCacheStats() async {
    final opts = await _authOptions(receiveTimeout: const Duration(seconds: 4));
    if (opts == null) return const RustCacheStats();
    try {
      final res = await _dio.get<dynamic>(
        '${RustCoreBridge.instance.baseUrl}/api/cache/stats',
        options: opts,
      );
      if (res.statusCode != 200 || res.data is! Map) {
        return const RustCacheStats();
      }
      final m = Map<String, dynamic>.from(res.data as Map);
      return RustCacheStats(
        ramBytes: (m['ramBytes'] is num) ? (m['ramBytes'] as num).toInt() : 0,
        ramTracks: (m['ramTracks'] is num) ? (m['ramTracks'] as num).toInt() : 0,
        diskBytes: (m['diskBytes'] is num) ? (m['diskBytes'] as num).toInt() : 0,
        diskTracks:
            (m['diskTracks'] is num) ? (m['diskTracks'] as num).toInt() : 0,
      );
    } catch (_) {
      return const RustCacheStats();
    }
  }

  Future<RustCacheStats> clearCache() async {
    final opts = await _authOptions(receiveTimeout: const Duration(seconds: 6));
    if (opts == null) return const RustCacheStats();
    try {
      final res = await _dio.post<dynamic>(
        '${RustCoreBridge.instance.baseUrl}/api/cache/clear',
        options: opts,
      );
      if (res.statusCode != 200 || res.data is! Map) {
        return const RustCacheStats();
      }
      final m = Map<String, dynamic>.from(res.data as Map);
      return RustCacheStats(
        ramBytes: (m['ramBytes'] is num) ? (m['ramBytes'] as num).toInt() : 0,
        ramTracks: (m['ramTracks'] is num) ? (m['ramTracks'] as num).toInt() : 0,
        diskBytes: (m['diskBytes'] is num) ? (m['diskBytes'] as num).toInt() : 0,
        diskTracks:
            (m['diskTracks'] is num) ? (m['diskTracks'] as num).toInt() : 0,
      );
    } catch (_) {
      return const RustCacheStats();
    }
  }
}
