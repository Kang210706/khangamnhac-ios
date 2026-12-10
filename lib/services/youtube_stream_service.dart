import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart' hide Playlist;
import '../models/music_models.dart';
import 'fast_stream_resolver.dart';
import 'hive_cache_service.dart';
import 'network_speed_estimator.dart';
import 'remote_config_service.dart';

class _KeepAliveYoutubeHttpClient extends YoutubeHttpClient {
  _KeepAliveYoutubeHttpClient(super.httpClient);

  @override
  Map<String, String> get headers => {
        ...YoutubeHttpClient.defaultHeaders,
        'Connection': 'keep-alive',
      };
}

class YoutubeStreamService {
  YoutubeStreamService._internal() : _httpClient = http.Client() {
    _yt = YoutubeExplode(
      httpClient: _KeepAliveYoutubeHttpClient(_httpClient),
    );
  }

  static final YoutubeStreamService instance = YoutubeStreamService._internal();

  static String get iosUserAgent => RemoteConfigService.current.iosUserAgent;

  static const String android20UserAgent =
      'com.google.android.youtube/20.10.38 (Linux; U; Android 14) gzip';

  static final Dio _innerTubeDio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 3),
      receiveTimeout: const Duration(seconds: 4),
      followRedirects: true,
    ),
  );

  static Map<String, String> get iosPlaybackHeaders => {
        'User-Agent': RemoteConfigService.current.iosUserAgent,
        'Referer': 'https://www.youtube.com/',
        'Origin': 'https://www.youtube.com',
        'Accept': '*/*',
        'Connection': 'keep-alive',
      };

  final http.Client _httpClient;
  late final YoutubeExplode _yt;
  final Map<String, String> _videoIdCache = {};
  final Map<String, CachedStreamEntry> _memoryUrlCache = {};
  final Map<String, Future<CachedStreamEntry?>> _inflightResolves = {};
  bool _disposed = false;
  static bool lowEndMode = false;

  bool get isYtCircuitOpen => false;

  void reportYoutubeStreamFailure() {}

  void reportYoutubeStreamSuccess() {}

  Future<void> warmCdnConnections() async {
    const hosts = [
      'music.youtube.com',
      'api-v2.soundcloud.com',
      'cf-hls-media.sndcdn.com',
    ];
    await Future.wait(
      hosts.map((h) => InternetAddress.lookup(h).catchError((_) => <InternetAddress>[])),
    );
  }

  static final RegExp _ytIdRegex = RegExp(r'^[a-zA-Z0-9_-]{11}$');

  YoutubeExplode get client => _yt;

  String? getCachedVideoIdSync(Track track) {
    if (_ytIdRegex.hasMatch(track.id)) return track.id;
    final mem = _videoIdCache[track.id];
    if (mem != null) return mem;
    final persisted = HiveCacheService.getMappedVideoId(track.id);
    if (persisted != null) {
      _videoIdCache[track.id] = persisted;
      return persisted;
    }
    return null;
  }

  static const Set<String> _cutoffAdaptiveItags = {
    '140',
    '139',
    '251',
    '250',
    '249',
  };

  static bool isAdaptiveCutoffUrl(String url) {
    final itag = Uri.tryParse(url)?.queryParameters['itag'];
    return itag != null && _cutoffAdaptiveItags.contains(itag);
  }

  CachedStreamEntry? getCachedEntryByVideoIdSync(String videoId) {
    if (videoId.isEmpty) return null;
    final memEntry = _memoryUrlCache[videoId];
    if (memEntry != null) {
      if (memEntry.isValid && !isAdaptiveCutoffUrl(memEntry.url)) {
        return memEntry;
      }
      _memoryUrlCache.remove(videoId);
    }

    final diskEntry = HiveCacheService.getValidStreamUrl(videoId);
    if (diskEntry != null) {
      if (!isAdaptiveCutoffUrl(diskEntry.url)) {
        _memoryUrlCache[videoId] = diskEntry;
        return diskEntry;
      }
    }
    return null;
  }

  String? getCachedAudioUrlSync(Track track) {
    final vid = getCachedVideoIdSync(track);
    if (vid == null) return null;
    return getCachedEntryByVideoIdSync(vid)?.url;
  }

  CachedStreamEntry _storeStreamInCaches({
    required String videoId,
    required String url,
    required int expireEpochSeconds,
    required int bitrate,
    required String container,
    int contentLength = 0,
  }) {
    final resolvedLen =
        contentLength > 0 ? contentLength : _extractContentLengthFromUrl(url);
    final entry = CachedStreamEntry(
      url: url,
      expireEpochSeconds: expireEpochSeconds,
      bitrate: bitrate,
      container: container,
      contentLength: resolvedLen,
      cachedAt: DateTime.now().millisecondsSinceEpoch,
    );
    _memoryUrlCache[videoId] = entry;
    if (_memoryUrlCache.length > 150) {
      _memoryUrlCache.remove(_memoryUrlCache.keys.first);
    }
    unawaited(
      HiveCacheService.saveStreamUrl(
        videoId: videoId,
        url: url,
        expireEpochSeconds: expireEpochSeconds,
        bitrate: bitrate,
        container: container,
        contentLength: resolvedLen,
      ),
    );
    return entry;
  }

  Future<String?> resolveVideoId(Track track) async {
    final existing = getCachedVideoIdSync(track);
    if (existing != null) return existing;

    try {
      final query = '${track.title} ${track.artist} official audio';
      final results = await _yt.search
          .search(query)
          .timeout(const Duration(seconds: 6));
      if (results.isEmpty) return null;
      Video? best;
      for (final v in results.take(5)) {
        final dur = v.duration?.inSeconds ?? 0;
        if (dur >= 60 && dur <= 720) {
          best = v;
          break;
        }
      }
      best ??= results.first;
      final vid = best.id.value;
      _videoIdCache[track.id] = vid;
      unawaited(HiveCacheService.saveMappedVideoId(track.id, vid));
      return vid;
    } catch (_) {
      return null;
    }
  }

  int _extractExpireEpoch(String url) {
    final uri = Uri.tryParse(url);
    final raw = uri?.queryParameters['expire'];
    final parsed = raw != null ? int.tryParse(raw) : null;
    if (parsed != null && parsed > 0) return parsed;
    return (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 14400;
  }

  int _extractContentLengthFromUrl(String url) {
    final uri = Uri.tryParse(url);
    final raw = uri?.queryParameters['clen'];
    final parsed = raw != null ? int.tryParse(raw) : null;
    return (parsed != null && parsed > 0) ? parsed : 0;
  }

  StreamInfo? _pickMp4AudioStream(
    StreamManifest manifest, {
    bool preferMuxed = false,
  }) {
    if (preferMuxed && manifest.muxed.isNotEmpty) {
      return manifest.muxed.withHighestBitrate();
    }

    final audioOnly = manifest.audioOnly.toList();
    if (audioOnly.isNotEmpty) {
      final targetBps = NetworkSpeedEstimator.instance
          .targetMaxBitrateBps(lowEndMode: lowEndMode);
      // Prefer Opus (webm) or AAC (mp4) adaptively within target bitrate budget
      final adaptive = audioOnly
          .where((s) =>
              (s.container.name.toLowerCase() == 'mp4' ||
                  (Platform.isAndroid &&
                      s.container.name.toLowerCase() == 'webm')) &&
              s.bitrate.bitsPerSecond <= targetBps)
          .toList();
      if (adaptive.isNotEmpty) {
        adaptive.sort((a, b) {
          final aM4a = a.container.name.toLowerCase() == 'mp4' ? 1 : 0;
          final bM4a = b.container.name.toLowerCase() == 'mp4' ? 1 : 0;
          if (a.bitrate.bitsPerSecond != b.bitrate.bitsPerSecond) {
            return b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond);
          }
          return bM4a.compareTo(aM4a);
        });
        return adaptive.first;
      }

      final mp4Audio = audioOnly
          .where((s) => s.container.name.toLowerCase() == 'mp4')
          .toList();
      if (mp4Audio.isNotEmpty) {
        return mp4Audio.withHighestBitrate();
      }
      return audioOnly.withHighestBitrate();
    }

    if (manifest.muxed.isNotEmpty) {
      return manifest.muxed.withHighestBitrate();
    }

    return null;
  }

  Future<ResolvedFastStream?> _queryInnerTubeDirect({
    required String videoId,
    required String clientName,
    required String clientVersion,
    required String userAgent,
    int? androidSdkVersion,
  }) async {
    try {
      final clientMap = <String, dynamic>{
        'clientName': clientName,
        'clientVersion': clientVersion,
        'hl': 'vi',
        'gl': 'VN',
      };
      if (androidSdkVersion != null) {
        clientMap['androidSdkVersion'] = androidSdkVersion;
      }
      final res = await _innerTubeDio.post<dynamic>(
        'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
        options: Options(
          headers: {
            'Content-Type': 'application/json',
            'User-Agent': userAgent,
          },
          receiveTimeout: const Duration(milliseconds: 2500),
          sendTimeout: const Duration(milliseconds: 2500),
        ),
        data: {
          'context': {'client': clientMap},
          'videoId': videoId,
          'contentCheckOk': true,
          'racyCheckOk': true,
        },
      );

      final data = res.data;
      if (data is! Map) return null;
      final status = data['playabilityStatus']?['status']?.toString();
      if (status != 'OK') return null;

      final streamingData = data['streamingData'];
      if (streamingData is! Map) return null;

      // 1. Always prefer progressive muxed MP4 (itag 18) FIRST — adaptiveFormats
      // (itag 140/251) hit YouTube's ~40s HTTP 403 PoToken cutoff on mobile clients.
      final formats = streamingData['formats'];
      if (formats is List) {
        Map? bestMuxed;
        for (final raw in formats) {
          if (raw is! Map) continue;
          final url = (raw['url'] ?? '').toString();
          if (url.isEmpty) continue;
          final mime = (raw['mimeType'] ?? '').toString().toLowerCase();
          final itag = (raw['itag'] as num?)?.toInt() ?? 0;
          if (itag == 18 || mime.contains('mp4')) {
            bestMuxed = raw;
            if (itag == 18) break;
          }
          bestMuxed ??= raw;
        }
        if (bestMuxed != null) {
          final url = bestMuxed['url'].toString();
          final clen =
              int.tryParse(bestMuxed['contentLength']?.toString() ?? '') ??
                  _extractContentLengthFromUrl(url);
          final bitrate = (bestMuxed['bitrate'] as num?)?.toInt() ?? 192000;
          return ResolvedFastStream(
            url: url,
            bitrate: bitrate,
            container: 'mp4',
            source: '${clientName}_FULL',
            contentLength: clen,
          );
        }
      }

      // 2. Fallback to adaptive audio-only M4A only if progressive formats are absent
      final adaptiveFormats = streamingData['adaptiveFormats'];
      if (adaptiveFormats is List) {
        Map? bestAudio;
        for (final raw in adaptiveFormats) {
          if (raw is! Map) continue;
          final url = (raw['url'] ?? '').toString();
          if (url.isEmpty) continue;
          final mime = (raw['mimeType'] ?? '').toString().toLowerCase();
          if (!mime.startsWith('audio/mp4')) continue;
          final itag = (raw['itag'] as num?)?.toInt() ?? 0;
          if (itag == 140) {
            bestAudio = raw;
            break;
          }
          bestAudio ??= raw;
        }
        if (bestAudio != null) {
          final url = bestAudio['url'].toString();
          final clen =
              int.tryParse(bestAudio['contentLength']?.toString() ?? '') ??
                  _extractContentLengthFromUrl(url);
          final bitrate = (bestAudio['bitrate'] as num?)?.toInt() ?? 128000;
          return ResolvedFastStream(
            url: url,
            bitrate: bitrate,
            container: 'mp4',
            source: '${clientName}_AUDIO140',
            contentLength: clen,
          );
        }
      }
    } catch (e) {
      debugPrint('[YoutubeStream] Direct $clientName failed ($videoId): $e');
    }
    return null;
  }

  Future<ResolvedFastStream?> _resolveDirectInnerTubeMuxed(String videoId) async {
    final completer = Completer<ResolvedFastStream?>();
    int pending = 2;

    void finishOne(ResolvedFastStream? res) {
      if (res != null && res.url.isNotEmpty && !completer.isCompleted) {
        completer.complete(res);
        return;
      }
      pending--;
      if (pending == 0 && !completer.isCompleted) {
        completer.complete(null);
      }
    }

    unawaited(
      _queryInnerTubeDirect(
        videoId: videoId,
        clientName: 'ANDROID',
        clientVersion: '20.10.38',
        userAgent: android20UserAgent,
        androidSdkVersion: 34,
      ).then(finishOne),
    );

    unawaited(
      _queryInnerTubeDirect(
        videoId: videoId,
        clientName: 'IOS',
        clientVersion: '19.29.1',
        userAgent: 'com.google.ios.youtube/19.29.1 (iPhone16,2; U; CPU iOS 17_5_1 like Mac OS X)',
      ).then(finishOne),
    );

    return completer.future;
  }

  Future<ResolvedFastStream?> _extractSingleClientAudioMp4(
    String videoId, {
    bool preferMuxed = false,
  }) async {
    final direct = await _resolveDirectInnerTubeMuxed(videoId);
    if (direct != null && direct.url.isNotEmpty) {
      return direct;
    }

    final clients = <(String, YoutubeApiClient)>[
      ('ANDROID', YoutubeApiClient.android),
      ('ANDROID_MUSIC', YoutubeApiClient.androidMusic),
    ];

    final completer = Completer<ResolvedFastStream?>();
    int pending = clients.length;

    for (final (name, client) in clients) {
      unawaited(() async {
        try {
          if (_disposed || completer.isCompleted) return;
          final manifest = await _yt.videos.streamsClient
              .getManifest(
                videoId,
                ytClients: [client],
                requireWatchPage: false,
              )
              .timeout(const Duration(seconds: 4));
          if (completer.isCompleted) return;

          final picked = _pickMp4AudioStream(
            manifest,
            preferMuxed: true,
          );
          if (picked == null) return;

          final url = picked.url.toString();
          if (url.isEmpty) return;

          if (!completer.isCompleted) {
            completer.complete(
              ResolvedFastStream(
                url: url,
                bitrate: picked.bitrate.bitsPerSecond,
                container: picked.container.name.toLowerCase(),
                source: name,
                contentLength: picked.size.totalBytes,
              ),
            );
          }
        } catch (e) {
          debugPrint('[YoutubeStream] $name failed ($videoId): $e');
        } finally {
          pending--;
          if (pending == 0 && !completer.isCompleted) {
            completer.complete(null);
          }
        }
      }());
    }

    return completer.future;
  }

  Future<CachedStreamEntry?> resolveStreamEntry(
    Track track, {
    bool forceRefresh = false,
    bool preferMuxed = false,
  }) async {
    if (!forceRefresh && !preferMuxed) {
      final vid = getCachedVideoIdSync(track);
      if (vid != null) {
        final instant = getCachedEntryByVideoIdSync(vid);
        if (instant != null) return instant;
      }

      final inflight = _inflightResolves[track.id];
      if (inflight != null) return inflight;
    }

    final future = _resolveStreamEntryInternal(
      track,
      forceRefresh: forceRefresh,
      preferMuxed: preferMuxed,
    );
    if (!forceRefresh && !preferMuxed) {
      _inflightResolves[track.id] = future;
    }

    try {
      return await future;
    } finally {
      if (_inflightResolves[track.id] == future) {
        _inflightResolves.remove(track.id);
      }
    }
  }

  Future<CachedStreamEntry?> _resolveStreamEntryInternal(
    Track track, {
    required bool forceRefresh,
    required bool preferMuxed,
  }) async {
    final videoId = await resolveVideoId(track);
    if (videoId == null) return null;

    if (!forceRefresh && !preferMuxed) {
      final cached = getCachedEntryByVideoIdSync(videoId);
      if (cached != null) return cached;
    } else {
      _memoryUrlCache.remove(videoId);
      await HiveCacheService.invalidateStreamUrl(videoId);
    }

    final resolved = await _extractSingleClientAudioMp4(
      videoId,
      preferMuxed: preferMuxed,
    );
    if (resolved == null || resolved.url.isEmpty) return null;

    final expire = _extractExpireEpoch(resolved.url);
    return _storeStreamInCaches(
      videoId: videoId,
      url: resolved.url,
      expireEpochSeconds: expire,
      bitrate: resolved.bitrate,
      container: resolved.container,
      contentLength: resolved.contentLength,
    );
  }

  Future<String?> resolveAudioUrl(
    Track track, {
    bool forceRefresh = false,
    bool preferMuxed = false,
    bool allowExplodeFallback = true,
  }) async {
    final entry = await resolveStreamEntry(
      track,
      forceRefresh: forceRefresh,
      preferMuxed: preferMuxed,
    );
    return entry?.url;
  }

  Future<StreamInfo?> resolveAudioStreamInfo(Track track) async {
    final videoId = await resolveVideoId(track);
    if (videoId == null) return null;
    for (final client in [
      YoutubeApiClient.android,
      YoutubeApiClient.androidMusic,
    ]) {
      try {
        final manifest = await _yt.videos.streamsClient
            .getManifest(
              videoId,
              ytClients: [client],
              requireWatchPage: false,
            )
            .timeout(const Duration(seconds: 4));
        final picked = _pickMp4AudioStream(manifest);
        if (picked != null) return picked;
      } catch (_) {}
    }
    return null;
  }

  Stream<List<int>> openAudioByteStream(StreamInfo info) {
    return _yt.videos.streamsClient.get(info);
  }

  Future<void> prefetchTrackStream(Track track) async {
    if (_disposed) return;
    if (getCachedAudioUrlSync(track) != null) return;
    try {
      await resolveAudioUrl(track);
    } catch (_) {}
  }

  Future<void> prewarmQueue(List<Track> upcomingTracks) async {
    if (_disposed || upcomingTracks.isEmpty) return;
    final next = upcomingTracks.first;
    if (getCachedAudioUrlSync(next) != null) return;
    await prefetchTrackStream(next);
  }

  Future<void> preloadBatchStreams(List<Track> tracks) => prewarmQueue(tracks);

  Future<void> invalidateTrackCache(Track track) async {
    final videoId = getCachedVideoIdSync(track);
    if (videoId != null) {
      _memoryUrlCache.remove(videoId);
      await HiveCacheService.invalidateStreamUrl(videoId);
    }
  }

  Future<List<Track>> getRelatedTracks(
    Track seedTrack, {
    int limit = 12,
  }) async {
    final videoId = await resolveVideoId(seedTrack);
    if (videoId == null) return const [];
    try {
      final video =
          await _yt.videos.get(videoId).timeout(const Duration(seconds: 7));
      final related = await _yt.videos
          .getRelatedVideos(video)
          .timeout(const Duration(seconds: 8));
      if (related == null) return const [];
      return related
          .where((v) {
            final sec = v.duration?.inSeconds ?? 0;
            return sec >= 75 && sec <= 660;
          })
          .take(limit)
          .map((v) {
            final vid = v.id.value;
            _videoIdCache[vid] = vid;
            return Track(
              id: vid,
              title: v.title,
              artist: v.author.replaceAll(' - Topic', '').trim(),
              album: 'YouTube Music',
              artworkUrl: v.thumbnails.highResUrl,
              duration: v.duration?.inSeconds ?? 0,
            );
          })
          .toList();
    } catch (_) {
      return const [];
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _memoryUrlCache.clear();
    _yt.close();
    _httpClient.close();
  }
}
