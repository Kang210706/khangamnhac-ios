import 'dart:async';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart' hide Playlist;
import '../models/music_models.dart';
import 'hive_cache_service.dart';

class _KeepAliveYoutubeHttpClient extends YoutubeHttpClient {
  _KeepAliveYoutubeHttpClient(super.httpClient);

  @override
  Map<String, String> get headers => {
        ...YoutubeHttpClient.defaultHeaders,
        'Connection': 'keep-alive',
      };
}

class YoutubeStreamService {
  YoutubeStreamService._internal()
      : _httpClient = http.Client() {
    _yt = YoutubeExplode(_KeepAliveYoutubeHttpClient(_httpClient));
  }

  static final YoutubeStreamService instance = YoutubeStreamService._internal();

  static const String iosUserAgent =
      'com.google.ios.youtube/19.29.1 (iPhone16,2; U; CPU iOS 17_5_1 like Mac OS X)';

  static const Map<String, String> iosPlaybackHeaders = {
    'User-Agent': iosUserAgent,
    'Accept': '*/*',
    'Connection': 'keep-alive',
  };

  final http.Client _httpClient;
  late final YoutubeExplode _yt;
  final Map<String, String> _videoIdCache = {};
  final Set<String> _inflightPrefetch = {};
  bool _disposed = false;

  static final RegExp _ytIdRegex = RegExp(r'^[a-zA-Z0-9_-]{11}$');

  YoutubeExplode get client => _yt;

  Future<String?> resolveVideoId(Track track) async {
    if (_ytIdRegex.hasMatch(track.id)) {
      return track.id;
    }
    if (_videoIdCache.containsKey(track.id)) {
      return _videoIdCache[track.id];
    }
    try {
      final query = '${track.title} ${track.artist} official audio';
      final results = await _yt.search
          .search(query)
          .timeout(const Duration(seconds: 9));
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

  AudioOnlyStreamInfo? _selectBestIosAudioStream(StreamManifest manifest) {
    final audioStreams = manifest.audioOnly;
    if (audioStreams.isEmpty) return null;
    final mp4Streams = audioStreams
        .where((s) => s.container.name.toLowerCase() == 'mp4')
        .toList();
    if (mp4Streams.isNotEmpty) {
      return mp4Streams.withHighestBitrate();
    }
    return audioStreams.withHighestBitrate();
  }

  Future<String?> resolveAudioUrl(
    Track track, {
    bool forceRefresh = false,
    bool useFallbackClientsOnly = false,
  }) async {
    final videoId = await resolveVideoId(track);
    if (videoId == null) return null;

    if (!forceRefresh) {
      final cached = HiveCacheService.getValidStreamUrl(videoId);
      if (cached != null) {
        return cached.url;
      }
    } else {
      await HiveCacheService.invalidateStreamUrl(videoId);
    }

    final clients = useFallbackClientsOnly
        ? <YoutubeApiClient>[
            YoutubeApiClient.androidVr,
            YoutubeApiClient.tvSimplyEmbedded,
            YoutubeApiClient.tv,
          ]
        : <YoutubeApiClient>[
            YoutubeApiClient.ios,
            YoutubeApiClient.androidVr,
            YoutubeApiClient.tvSimplyEmbedded,
          ];

    try {
      final manifest = await _yt.videos.streamsClient
          .getManifest(
            videoId,
            ytClients: clients,
          )
          .timeout(const Duration(seconds: 12));

      final best = _selectBestIosAudioStream(manifest);
      if (best == null) return null;

      final url = best.url.toString();
      final expire = _extractExpireEpoch(url);
      await HiveCacheService.saveStreamUrl(
        videoId: videoId,
        url: url,
        expireEpochSeconds: expire,
        bitrate: best.bitrate.bitsPerSecond,
        container: best.container.name.toLowerCase(),
      );
      return url;
    } catch (_) {
      if (!useFallbackClientsOnly) {
        return resolveAudioUrl(
          track,
          forceRefresh: true,
          useFallbackClientsOnly: true,
        );
      }
      return null;
    }
  }

  Future<AudioOnlyStreamInfo?> resolveAudioStreamInfo(Track track) async {
    final videoId = await resolveVideoId(track);
    if (videoId == null) return null;
    try {
      final manifest = await _yt.videos.streamsClient
          .getManifest(
            videoId,
            ytClients: [
              YoutubeApiClient.ios,
              YoutubeApiClient.androidVr,
              YoutubeApiClient.tvSimplyEmbedded,
            ],
          )
          .timeout(const Duration(seconds: 12));
      return _selectBestIosAudioStream(manifest);
    } catch (_) {
      return null;
    }
  }

  Stream<List<int>> openAudioByteStream(StreamInfo info) {
    return _yt.videos.streamsClient.get(info);
  }

  Future<void> prefetchTrackStream(Track track) async {
    if (_disposed || _inflightPrefetch.contains(track.id)) return;
    _inflightPrefetch.add(track.id);
    try {
      await resolveAudioUrl(track);
    } catch (_) {
    } finally {
      _inflightPrefetch.remove(track.id);
    }
  }

  Future<void> invalidateTrackCache(Track track) async {
    final videoId = _ytIdRegex.hasMatch(track.id)
        ? track.id
        : _videoIdCache[track.id];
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
          await _yt.videos.get(videoId).timeout(const Duration(seconds: 8));
      final related = await _yt.videos
          .getRelatedVideos(video)
          .timeout(const Duration(seconds: 9));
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
