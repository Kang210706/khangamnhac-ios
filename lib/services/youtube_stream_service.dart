import 'dart:async';
import 'dart:collection';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart' hide Playlist;
import '../models/music_models.dart';
import 'fast_stream_resolver.dart';
import 'hive_cache_service.dart';
import 'remote_config_service.dart';

class _KeepAliveYoutubeHttpClient extends YoutubeHttpClient {
  _KeepAliveYoutubeHttpClient(super.httpClient);

  @override
  Map<String, String> get headers => {
        ...YoutubeHttpClient.defaultHeaders,
        'Connection': 'keep-alive',
      };
}

class _SingleFlightLock {
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();
  bool _locked = false;

  Future<T> run<T>(Future<T> Function() action) async {
    if (_locked) {
      final completer = Completer<void>();
      _waiters.addLast(completer);
      await completer.future;
    }
    _locked = true;
    try {
      return await action();
    } finally {
      if (_waiters.isNotEmpty) {
        _waiters.removeFirst().complete();
      } else {
        _locked = false;
      }
    }
  }
}

class YoutubeStreamService {
  YoutubeStreamService._internal() : _httpClient = http.Client() {
    _yt = YoutubeExplode(
      httpClient: _KeepAliveYoutubeHttpClient(_httpClient),
    );
  }

  static final YoutubeStreamService instance = YoutubeStreamService._internal();

  static String get iosUserAgent => RemoteConfigService.current.iosUserAgent;

  static Map<String, String> get iosPlaybackHeaders => {
        'User-Agent': RemoteConfigService.current.iosUserAgent,
        'Referer': 'https://www.youtube.com/',
        'Origin': 'https://www.youtube.com',
        'Accept': '*/*',
        'Connection': 'keep-alive',
      };

  final http.Client _httpClient;
  late final YoutubeExplode _yt;
  final _SingleFlightLock _manifestLock = _SingleFlightLock();
  final Map<String, String> _videoIdCache = {};
  final Map<String, CachedStreamEntry> _memoryUrlCache = {};
  final Map<String, Future<String?>> _inflightResolves = {};
  bool _disposed = false;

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

  String? getCachedAudioUrlSync(Track track) {
    final vid = getCachedVideoIdSync(track);
    if (vid == null) return null;

    final memEntry = _memoryUrlCache[vid];
    if (memEntry != null) {
      if (memEntry.isValid) return memEntry.url;
      _memoryUrlCache.remove(vid);
    }

    final diskEntry = HiveCacheService.getValidStreamUrl(vid);
    if (diskEntry != null) {
      _memoryUrlCache[vid] = diskEntry;
      return diskEntry.url;
    }
    return null;
  }

  void _storeStreamInCaches({
    required String videoId,
    required String url,
    required int expireEpochSeconds,
    required int bitrate,
    required String container,
  }) {
    _memoryUrlCache[videoId] = CachedStreamEntry(
      url: url,
      expireEpochSeconds: expireEpochSeconds,
      bitrate: bitrate,
      container: container,
    );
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
      ),
    );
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
    return (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 18000;
  }

  StreamInfo? _pickAudioStream(
    StreamManifest manifest, {
    bool preferMuxed = false,
  }) {
    if (preferMuxed && manifest.muxed.isNotEmpty) {
      return manifest.muxed.withHighestBitrate();
    }

    final audioOnly = manifest.audioOnly;
    if (audioOnly.isNotEmpty) {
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

  Future<ResolvedFastStream?> _extractUnthrottledStream(
    String videoId, {
    bool preferMuxed = false,
  }) async {
    return _manifestLock.run(() async {
      final sw = Stopwatch()..start();
      ResolvedFastStream? slowFallback;

      final clients = <(String, YoutubeApiClient, bool)>[
        ('ANDROID', YoutubeApiClient.android, false),
        ('SAFARI', YoutubeApiClient.safari, false),
        ('IOS', YoutubeApiClient.ios, false),
        ('ANDROID_VR', YoutubeApiClient.androidVr, false),
      ];

      for (final (name, client, requireWatch) in clients) {
        if (_disposed) return null;
        try {
          final manifest = await _yt.videos.streamsClient
              .getManifest(
                videoId,
                ytClients: [client],
                requireWatchPage: requireWatch,
              )
              .timeout(const Duration(seconds: 4));

          final picked = _pickAudioStream(
            manifest,
            preferMuxed: preferMuxed,
          );
          if (picked == null) continue;

          final url = picked.url.toString();
          if (url.isEmpty) continue;

          final probeMs = await FastStreamResolver.probeFirst64KbMs(
            url,
            headers: iosPlaybackHeaders,
          );

          final candidate = ResolvedFastStream(
            url: url,
            bitrate: picked.bitrate.bitsPerSecond,
            container: picked.container.name.toLowerCase(),
            source: name,
            probeMs: probeMs ?? 9999,
          );

          if (probeMs != null && probeMs < 1000) {
            sw.stop();
            debugPrint(
              '[StreamProbe] $videoId via $name -> 64KB in ${probeMs}ms (resolved ${sw.elapsedMilliseconds}ms)',
            );
            return candidate;
          }

          debugPrint(
            '[StreamProbe] $videoId via $name throttled (${probeMs ?? -1}ms for 64KB), trying next client',
          );
          slowFallback ??= candidate;
        } catch (_) {}
      }

      final proxy = await FastStreamResolver.resolveProxyFallback(videoId);
      if (proxy != null) return proxy;

      return slowFallback;
    });
  }

  Future<String?> resolveAudioUrl(
    Track track, {
    bool forceRefresh = false,
    bool preferMuxed = false,
    bool allowExplodeFallback = true,
  }) async {
    if (!forceRefresh && !preferMuxed) {
      final instant = getCachedAudioUrlSync(track);
      if (instant != null) {
        debugPrint('[FastStream] RAM/Hive hit (0ms) for ${track.id}');
        return instant;
      }

      final inflight = _inflightResolves[track.id];
      if (inflight != null) return inflight;
    }

    final future = _resolveAudioUrlInternal(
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

  Future<String?> _resolveAudioUrlInternal(
    Track track, {
    required bool forceRefresh,
    required bool preferMuxed,
  }) async {
    final videoId = await resolveVideoId(track);
    if (videoId == null) return null;

    if (!forceRefresh && !preferMuxed) {
      final mem = _memoryUrlCache[videoId];
      if (mem != null && mem.isValid) return mem.url;
      final cached = HiveCacheService.getValidStreamUrl(videoId);
      if (cached != null) {
        _memoryUrlCache[videoId] = cached;
        return cached.url;
      }
    } else {
      _memoryUrlCache.remove(videoId);
      await HiveCacheService.invalidateStreamUrl(videoId);
    }

    final resolved = await _extractUnthrottledStream(
      videoId,
      preferMuxed: preferMuxed,
    );
    if (resolved == null || resolved.url.isEmpty) return null;

    final expire = _extractExpireEpoch(resolved.url);
    _storeStreamInCaches(
      videoId: videoId,
      url: resolved.url,
      expireEpochSeconds: expire,
      bitrate: resolved.bitrate,
      container: resolved.container,
    );
    return resolved.url;
  }

  Future<StreamInfo?> resolveAudioStreamInfo(Track track) async {
    final videoId = await resolveVideoId(track);
    if (videoId == null) return null;
    return _manifestLock.run(() async {
      for (final client in [
        YoutubeApiClient.android,
        YoutubeApiClient.safari,
        YoutubeApiClient.ios,
        YoutubeApiClient.androidVr,
      ]) {
        try {
          final manifest = await _yt.videos.streamsClient
              .getManifest(
                videoId,
                ytClients: [client],
                requireWatchPage: false,
              )
              .timeout(const Duration(seconds: 4));
          final picked = _pickAudioStream(manifest);
          if (picked != null) return picked;
        } catch (_) {}
      }
      return null;
    });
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
