import 'dart:async';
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

class YoutubeStreamService {
  YoutubeStreamService._internal() : _httpClient = http.Client() {
    _yt = YoutubeExplode(_KeepAliveYoutubeHttpClient(_httpClient));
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
  final Map<String, String> _videoIdCache = {};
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
    return HiveCacheService.getValidStreamUrl(vid)?.url;
  }

  Future<String?> resolveVideoId(Track track) async {
    final existing = getCachedVideoIdSync(track);
    if (existing != null) return existing;

    try {
      final query = '${track.title} ${track.artist} official audio';
      final results = await _yt.search
          .search(query)
          .timeout(const Duration(seconds: 7));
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

  StreamInfo? _pickStreamFromManifest(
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

  Future<StreamInfo?> _fetchStreamInfoSingleShot(
    String videoId, {
    bool preferMuxed = false,
  }) async {
    try {
      final manifest = await _yt.videos.streamsClient
          .getManifest(
            videoId,
            ytClients: [
              YoutubeApiClient.ios,
              YoutubeApiClient.androidVr,
            ],
            requireWatchPage: false,
          )
          .timeout(const Duration(seconds: 8));
      final picked = _pickStreamFromManifest(
        manifest,
        preferMuxed: preferMuxed,
      );
      if (picked != null) return picked;
    } catch (_) {}

    try {
      final manifest = await _yt.videos.streamsClient
          .getManifest(
            videoId,
            ytClients: [
              YoutubeApiClient.tvSimplyEmbedded,
              YoutubeApiClient.mweb,
              YoutubeApiClient.tv,
            ],
            requireWatchPage: true,
          )
          .timeout(const Duration(seconds: 10));
      final picked = _pickStreamFromManifest(
        manifest,
        preferMuxed: preferMuxed,
      );
      if (picked != null) return picked;
    } catch (_) {}

    try {
      final manifest = await _yt.videos.streamsClient
          .getManifest(videoId)
          .timeout(const Duration(seconds: 10));
      return _pickStreamFromManifest(manifest, preferMuxed: preferMuxed);
    } catch (_) {
      return null;
    }
  }

  Future<String?> resolveAudioUrl(
    Track track, {
    bool forceRefresh = false,
    bool preferMuxed = false,
  }) async {
    if (!forceRefresh && !preferMuxed) {
      final instant = getCachedAudioUrlSync(track);
      if (instant != null) return instant;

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
      final cached = HiveCacheService.getValidStreamUrl(videoId);
      if (cached != null) return cached.url;
    } else {
      await HiveCacheService.invalidateStreamUrl(videoId);
    }

    final fast = await FastStreamResolver.resolveFast(
      videoId,
      preferMuxed: preferMuxed,
    );
    if (fast != null && fast.url.isNotEmpty) {
      final expire = _extractExpireEpoch(fast.url);
      unawaited(
        HiveCacheService.saveStreamUrl(
          videoId: videoId,
          url: fast.url,
          expireEpochSeconds: expire,
          bitrate: fast.bitrate,
          container: fast.container,
        ),
      );
      return fast.url;
    }

    final best = await _fetchStreamInfoSingleShot(
      videoId,
      preferMuxed: preferMuxed,
    );
    if (best == null) return null;

    final url = best.url.toString();
    final expire = _extractExpireEpoch(url);
    unawaited(
      HiveCacheService.saveStreamUrl(
        videoId: videoId,
        url: url,
        expireEpochSeconds: expire,
        bitrate: best.bitrate.bitsPerSecond,
        container: best.container.name.toLowerCase(),
      ),
    );
    return url;
  }

  Future<StreamInfo?> resolveAudioStreamInfo(Track track) async {
    final videoId = await resolveVideoId(track);
    if (videoId == null) return null;
    return _fetchStreamInfoSingleShot(videoId);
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

  Future<void> preloadBatchStreams(List<Track> tracks) async {
    if (_disposed || tracks.isEmpty) return;
    await Future.wait(
      tracks.take(3).map((t) => prefetchTrackStream(t)),
    );
  }

  Future<void> invalidateTrackCache(Track track) async {
    final videoId = getCachedVideoIdSync(track);
    if (videoId != null) {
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
    _yt.close();
    _httpClient.close();
  }
}
