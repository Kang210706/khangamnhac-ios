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

class InnerTubeTransportResponse {
  final int statusCode;
  final Map<String, dynamic>? body;
  final String? rawText;
  final Map<String, List<String>> headers;

  const InnerTubeTransportResponse({
    this.statusCode = 200,
    this.body,
    this.rawText,
    this.headers = const {},
  });
}

abstract class InnerTubeTransport {
  Future<InnerTubeTransportResponse?> fetchWebSession(
    String url, {
    required Map<String, String> headers,
    Duration timeout = const Duration(seconds: 5),
  });

  Future<InnerTubeTransportResponse?> postPlayer({
    required String clientName,
    required String url,
    required Map<String, String> headers,
    required Map<String, dynamic> body,
    Duration timeout = const Duration(seconds: 4),
  });

  Future<StreamManifest?> getExplodeManifest(
    String videoId,
    YoutubeApiClient client,
  );
}

class _DefaultInnerTubeTransport implements InnerTubeTransport {
  final Dio _dio;
  final YoutubeExplode _yt;

  const _DefaultInnerTubeTransport(this._dio, this._yt);

  @override
  Future<InnerTubeTransportResponse?> fetchWebSession(
    String url, {
    required Map<String, String> headers,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final res = await _dio.get<String>(
      url,
      options: Options(
        responseType: ResponseType.plain,
        receiveTimeout: timeout,
        headers: headers,
      ),
    );
    return InnerTubeTransportResponse(
      statusCode: res.statusCode ?? 200,
      rawText: res.data,
      headers: res.headers.map,
    );
  }

  @override
  Future<InnerTubeTransportResponse?> postPlayer({
    required String clientName,
    required String url,
    required Map<String, String> headers,
    required Map<String, dynamic> body,
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final res = await _dio.post<dynamic>(
      url,
      options: Options(
        headers: headers,
        receiveTimeout: timeout,
        sendTimeout: timeout,
      ),
      data: body,
    );
    final data = res.data;
    return InnerTubeTransportResponse(
      statusCode: res.statusCode ?? 200,
      body: data is Map ? Map<String, dynamic>.from(data) : null,
      headers: res.headers.map,
    );
  }

  @override
  Future<StreamManifest?> getExplodeManifest(
    String videoId,
    YoutubeApiClient client,
  ) {
    final requireWatchPage = client != YoutubeApiClient.androidSdkless;
    return _yt.videos.streamsClient
        .getManifest(
          videoId,
          ytClients: [client],
          requireWatchPage: requireWatchPage,
        )
        .timeout(Duration(seconds: requireWatchPage ? 7 : 4));
  }
}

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
      : _httpClient = http.Client(),
        _clock = DateTime.now,
        _isIosOverride = null {
    _yt = YoutubeExplode(
      httpClient: _KeepAliveYoutubeHttpClient(_httpClient),
    );
    _transport = _DefaultInnerTubeTransport(_innerTubeDio, _yt);
  }

  @visibleForTesting
  YoutubeStreamService.forTesting({
    InnerTubeTransport? transport,
    DateTime Function()? clock,
    bool? isIosOverride,
  })  : _httpClient = http.Client(),
        _clock = clock ?? DateTime.now,
        _isIosOverride = isIosOverride {
    _yt = YoutubeExplode(
      httpClient: _KeepAliveYoutubeHttpClient(_httpClient),
    );
    _transport = transport ?? _DefaultInnerTubeTransport(_innerTubeDio, _yt);
  }

  static final YoutubeStreamService instance = YoutubeStreamService._internal();

  static String get iosUserAgent => RemoteConfigService.current.iosUserAgent;

  static String get androidVrUserAgent =>
      'com.google.android.apps.youtube.vr.oculus/${RemoteConfigService.current.androidVrClientVersion} (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip';

  static const String android20UserAgent =
      'com.google.android.youtube/20.10.38 (Linux; U; Android 14) gzip';

  static const String visionOsUserAgent =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15';

  static const String _webBootstrapUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/151.0.0.0 Safari/537.36';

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

  static Map<String, String> get visionOsPlaybackHeaders => const {
        'User-Agent': visionOsUserAgent,
        'Accept': '*/*',
        'Connection': 'keep-alive',
      };

  static Map<String, String> playbackHeadersForUrl(String url) {
    final c = (Uri.tryParse(url)?.queryParameters['c'] ?? '').toUpperCase();
    if (c == 'VISIONOS') return visionOsPlaybackHeaders;
    if (c == 'IOS') return iosPlaybackHeaders;
    if (c == 'ANDROID_VR') {
      return {
        'User-Agent': androidVrUserAgent,
        'Accept': '*/*',
        'Connection': 'keep-alive',
      };
    }
    if (c.startsWith('TV')) {
      return const {
        'User-Agent': _webBootstrapUserAgent,
        'Referer': 'https://www.youtube.com/',
        'Origin': 'https://www.youtube.com',
        'Accept': '*/*',
        'Connection': 'keep-alive',
      };
    }
    return const {
      'User-Agent': android20UserAgent,
      'Accept': '*/*',
      'Connection': 'keep-alive',
    };
  }

  final http.Client _httpClient;
  late final YoutubeExplode _yt;
  late InnerTubeTransport _transport;
  final DateTime Function() _clock;
  final bool? _isIosOverride;
  final Map<String, String> _videoIdCache = {};
  final Map<String, CachedStreamEntry> _memoryUrlCache = {};
  final Map<String, int> _durationSecondsCache = {};
  final Map<String, Future<CachedStreamEntry?>> _inflightResolves = {};
  String? _webCookieHeader;
  String? _webVisitorData;
  DateTime? _webSessionFetchedAt;
  Future<bool>? _webSessionFuture;
  int _webSessionFailCount = 0;
  DateTime? _webSessionBackoffUntil;
  int _visionOsHttp403Count = 0;
  DateTime? _visionOsRefreshBackoffUntil;
  int _prefetchActiveCount = 0;
  final List<Completer<void>> _prefetchWaiters = [];
  bool _disposed = false;
  static bool lowEndMode = false;

  static const int _ytCircuitFailureThreshold = 3;
  static const Duration _ytCircuitCooldown =
      Duration(minutes: 2, seconds: 30);
  static const int _clientFailureThreshold = 3;
  static const Duration _clientCooldownDuration = Duration(minutes: 3);

  int _ytConsecutiveFailures = 0;
  DateTime? _ytCircuitOpenUntil;
  final Map<String, int> _clientConsecutiveFailures = {};
  final Map<String, DateTime> _clientCooldownUntil = {};

  bool get _isIos => _isIosOverride ?? Platform.isIOS;

  @visibleForTesting
  void setTransportForTest(InnerTubeTransport? transport) {
    _transport = transport ?? _DefaultInnerTubeTransport(_innerTubeDio, _yt);
  }

  @visibleForTesting
  void resetHealthForTest() {
    _ytConsecutiveFailures = 0;
    _ytCircuitOpenUntil = null;
    _clientConsecutiveFailures.clear();
    _clientCooldownUntil.clear();
    _webCookieHeader = null;
    _webVisitorData = null;
    _webSessionFetchedAt = null;
    _webSessionFailCount = 0;
    _webSessionBackoffUntil = null;
    _visionOsHttp403Count = 0;
    _visionOsRefreshBackoffUntil = null;
    _memoryUrlCache.clear();
    _durationSecondsCache.clear();
    _inflightResolves.clear();
  }

  void resetCircuitForManualPlay() {
    _ytConsecutiveFailures = 0;
    _ytCircuitOpenUntil = null;
    _clientCooldownUntil.clear();
    _clientConsecutiveFailures.clear();
    _webSessionFailCount = 0;
    _webSessionBackoffUntil = null;
    _visionOsHttp403Count = 0;
    _visionOsRefreshBackoffUntil = null;
  }

  bool get isYtCircuitOpen {
    final until = _ytCircuitOpenUntil;
    if (until == null) return false;
    final now = _clock();
    if (!now.isBefore(until)) {
      // Half-open auto-reset after bounded cooldown window.
      _ytCircuitOpenUntil = null;
      _ytConsecutiveFailures = _ytCircuitFailureThreshold - 1;
      _clientCooldownUntil.clear();
      return false;
    }
    return true;
  }

  void reportYoutubeStreamFailure() {
    _ytConsecutiveFailures++;
    if (_ytConsecutiveFailures >= _ytCircuitFailureThreshold) {
      _ytCircuitOpenUntil = _clock().add(_ytCircuitCooldown);
    }
  }

  void reportYoutubeStreamSuccess() {
    _ytConsecutiveFailures = 0;
    _ytCircuitOpenUntil = null;
  }

  @visibleForTesting
  bool isClientInCooldown(String clientName) {
    final until = _clientCooldownUntil[clientName];
    if (until == null) return false;
    final now = _clock();
    if (!now.isBefore(until)) {
      _clientCooldownUntil.remove(clientName);
      _clientConsecutiveFailures[clientName] = _clientFailureThreshold - 1;
      return false;
    }
    return true;
  }

  @visibleForTesting
  int getClientConsecutiveFailures(String clientName) =>
      _clientConsecutiveFailures[clientName] ?? 0;

  void _recordClientFailure(String clientName) {
    final next = (_clientConsecutiveFailures[clientName] ?? 0) + 1;
    _clientConsecutiveFailures[clientName] = next;
    if (next >= _clientFailureThreshold) {
      _clientCooldownUntil[clientName] = _clock().add(_clientCooldownDuration);
    }
  }

  void _recordClientSuccess(String clientName) {
    _clientConsecutiveFailures[clientName] = 0;
    _clientCooldownUntil.remove(clientName);
  }

  Future<void> warmCdnConnections() async {
    const hosts = [
      'www.youtube.com',
      'music.youtube.com',
      'api-v2.soundcloud.com',
      'cf-hls-media.sndcdn.com',
    ];
    unawaited(_ensureWebSession());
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

  static const Set<String> _safeFullSessionClients = {
    'VISIONOS',
    'ANDROID_VR',
    'TVHTML5_SIMPLY_EMBEDDED_PLAYER',
  };

  static const Set<int> _videoOnlyItags = {
    133, 134, 135, 136, 137, 160,
    242, 243, 244, 247, 248, 271, 278, 313,
    394, 395, 396, 397, 398, 399, 400, 401,
  };

  static bool isLikelyVideoOnlyStreamUrl(String url) {
    if (url.isEmpty) return false;
    final lower = url.toLowerCase();
    final uri = Uri.tryParse(url);
    final itag = int.tryParse(uri?.queryParameters['itag'] ?? '');
    if (itag != null && _videoOnlyItags.contains(itag)) return true;
    // itag 18 is muxed MP4 (video+audio), not video-only.
    if (itag == 18 && !lower.contains('webm')) return false;
    if (lower.contains('mime=video%2f') || lower.contains('mime=video/')) {
      return true;
    }
    final mime = (uri?.queryParameters['mime'] ?? '').toLowerCase();
    return mime.startsWith('video/');
  }

  static bool isAdaptiveCutoffUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final itag = uri.queryParameters['itag'];
    if (itag == null || !_cutoffAdaptiveItags.contains(itag)) return false;
    final client = (uri.queryParameters['c'] ?? '').toUpperCase();
    // Full-session clients include session tokens without 40s PoToken cutoffs.
    return !_safeFullSessionClients.contains(client);
  }

  static bool _matchesContainer(String actual, String? requiredContainer) {
    if (requiredContainer == null || requiredContainer.isEmpty) return true;
    final req = requiredContainer.toLowerCase() == 'm4a'
        ? 'mp4'
        : requiredContainer.toLowerCase();
    final act = actual.toLowerCase() == 'm4a' ? 'mp4' : actual.toLowerCase();
    return act == req;
  }

  static bool _matchesPreferredItag(String url, String? preferredItag) {
    final pref = preferredItag?.trim();
    if (pref == null || pref.isEmpty) return true;
    return Uri.tryParse(url)?.queryParameters['itag'] == pref;
  }

  CachedStreamEntry? getCachedEntryByVideoIdSync(
    String videoId, {
    String? requiredContainer,
    String? preferredItag,
  }) {
    if (videoId.isEmpty) return null;
    final memEntry = _memoryUrlCache[videoId];
    if (memEntry != null) {
      if (memEntry.isValid &&
          !isAdaptiveCutoffUrl(memEntry.url) &&
          !isLikelyVideoOnlyStreamUrl(memEntry.url)) {
        return (_matchesContainer(memEntry.container, requiredContainer) &&
                _matchesPreferredItag(memEntry.url, preferredItag))
            ? memEntry
            : null;
      }
      _memoryUrlCache.remove(videoId);
    }

    final diskEntry = HiveCacheService.getValidStreamUrl(videoId);
    if (diskEntry != null) {
      if (!isAdaptiveCutoffUrl(diskEntry.url) &&
          !isLikelyVideoOnlyStreamUrl(diskEntry.url)) {
        _memoryUrlCache[videoId] = diskEntry;
        return (_matchesContainer(diskEntry.container, requiredContainer) &&
                _matchesPreferredItag(diskEntry.url, preferredItag))
            ? diskEntry
            : null;
      }
      unawaited(HiveCacheService.invalidateStreamUrl(videoId));
    }
    return null;
  }

  int getCachedDurationSecondsSync(String videoId) {
    if (videoId.isEmpty) return 0;
    return _durationSecondsCache[videoId] ?? 0;
  }

  int getDurationSecondsForTrackSync(Track track) {
    final vid = getCachedVideoIdSync(track);
    if (vid == null || vid.isEmpty) return 0;
    return _durationSecondsCache[vid] ?? 0;
  }

  void _recordDurationSeconds(String videoId, int durationSeconds) {
    if (videoId.isEmpty || durationSeconds <= 0) return;
    _durationSecondsCache[videoId] = durationSeconds;
    if (_durationSecondsCache.length > 300) {
      _durationSecondsCache.remove(_durationSecondsCache.keys.first);
    }
  }

  static int _parseDurationMsToSeconds(dynamic rawMs) {
    final ms = rawMs is num
        ? rawMs.toDouble()
        : (double.tryParse(rawMs?.toString() ?? '') ?? 0);
    return ms > 0 ? (ms / 1000).round() : 0;
  }

  @visibleForTesting
  static int extractDurationSeconds({
    Map<dynamic, dynamic>? playerData,
    Map<dynamic, dynamic>? format,
    String? chosenUrl,
  }) {
    final fromFormat = _parseDurationMsToSeconds(format?['approxDurationMs']);
    if (fromFormat > 0) return fromFormat;

    if (playerData != null) {
      final rawLength = playerData['videoDetails']?['lengthSeconds'];
      final fromDetails = rawLength is num
          ? rawLength.toInt()
          : (int.tryParse(rawLength?.toString() ?? '') ?? 0);
      if (fromDetails > 0) return fromDetails;

      final streaming = playerData['streamingData'];
      if (streaming is Map) {
        final lists = [
          streaming['adaptiveFormats'],
          streaming['formats'],
        ];
        if (chosenUrl != null && chosenUrl.isNotEmpty) {
          for (final list in lists) {
            if (list is! List) continue;
            for (final item in list) {
              if (item is Map && item['url']?.toString() == chosenUrl) {
                final sec = _parseDurationMsToSeconds(item['approxDurationMs']);
                if (sec > 0) return sec;
              }
            }
          }
        }
        for (final list in lists) {
          if (list is! List) continue;
          for (final item in list) {
            if (item is Map) {
              final sec = _parseDurationMsToSeconds(item['approxDurationMs']);
              if (sec > 0) return sec;
            }
          }
        }
      }
    }
    return 0;
  }

  @visibleForTesting
  static T? pickBestSearchCandidate<T>(
    List<T> candidates, {
    required int Function(T) durationOf,
    int targetDurationSeconds = 0,
  }) {
    final allowLong = targetDurationSeconds > 900;
    final valid = <T>[];
    for (final cand in candidates) {
      final dur = durationOf(cand);
      if (dur < 45) continue;
      if (!allowLong && dur > 900) continue;
      valid.add(cand);
    }
    if (valid.isEmpty) return null;
    if (targetDurationSeconds > 0) {
      T best = valid.first;
      int bestDiff = (durationOf(best) - targetDurationSeconds).abs();
      for (final cand in valid.skip(1)) {
        final diff = (durationOf(cand) - targetDurationSeconds).abs();
        if (diff < bestDiff) {
          best = cand;
          bestDiff = diff;
        }
      }
      return best;
    }
    for (final cand in valid) {
      final dur = durationOf(cand);
      if (dur >= 60 && dur <= 720) return cand;
    }
    return valid.first;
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
      final best = pickBestSearchCandidate<Video>(
        results.take(8).toList(),
        durationOf: (v) => v.duration?.inSeconds ?? 0,
        targetDurationSeconds: track.duration,
      );
      if (best == null) return null;
      final vid = best.id.value;
      _videoIdCache[track.id] = vid;
      final bestDur = best.duration?.inSeconds ?? 0;
      if (bestDur > 0 && !_durationSecondsCache.containsKey(vid)) {
        _recordDurationSeconds(vid, bestDur);
      }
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

  static int _extractContentLengthFromUrl(String url) {
    final uri = Uri.tryParse(url);
    final raw = uri?.queryParameters['clen'];
    final parsed = raw != null ? int.tryParse(raw) : null;
    return (parsed != null && parsed > 0) ? parsed : 0;
  }

  /// Pure adaptive audio selector optimizing highest safe bitrate within network/device bounds.
  static ResolvedFastStream? selectBestAudioStream({
    required List<dynamic> adaptiveFormats,
    List<dynamic> formats = const [],
    String? hlsManifestUrl,
    required String sourcePrefix,
    bool? isIos,
    bool? lowEnd,
    bool? slowNetwork,
    int? maxBitrateBps,
    bool preferMuxed = false,
    bool preferHls = false,
    bool allowAdaptive = true,
    String? requiredContainer,
    String? preferredItag,
  }) {
    final excludeWebm = isIos ?? Platform.isIOS;
    final reqContainer = requiredContainer?.toLowerCase() == 'm4a'
        ? 'mp4'
        : requiredContainer?.toLowerCase();
    final prefItag = int.tryParse((preferredItag ?? '').trim());
    final effectiveLowEnd = lowEnd ?? lowEndMode;
    final effectiveSlow =
        slowNetwork ?? NetworkSpeedEstimator.instance.isSlowNetwork;
    final capBps = maxBitrateBps ??
        ((effectiveLowEnd || effectiveSlow) ? 140000 : 280000);

    ResolvedFastStream? pickMuxed({bool onlyPreferred = false}) {
      if (reqContainer == 'webm') return null;
      Map<dynamic, dynamic>? bestMuxed;
      for (final raw in formats) {
        if (raw is! Map) continue;
        final url = (raw['url'] ?? '').toString();
        if (url.isEmpty || isLikelyVideoOnlyStreamUrl(url)) continue;
        final mime = (raw['mimeType'] ?? '').toString().toLowerCase();
        final itag = (raw['itag'] as num?)?.toInt() ?? 0;
        if (onlyPreferred) {
          if (prefItag != null && itag == prefItag) {
            bestMuxed = raw;
            break;
          }
          continue;
        }
        if (itag == 18 || mime.contains('mp4')) {
          bestMuxed = raw;
          if (itag == 18) break;
        }
        bestMuxed ??= raw;
      }
      if (bestMuxed == null) return null;
      final url = bestMuxed['url'].toString();
      final itag = (bestMuxed['itag'] as num?)?.toInt() ?? 0;
      final clen =
          int.tryParse(bestMuxed['contentLength']?.toString() ?? '') ??
              _extractContentLengthFromUrl(url);
      final bitrate = (bestMuxed['bitrate'] as num?)?.toInt() ?? 192000;
      return ResolvedFastStream(
        url: url,
        bitrate: bitrate,
        container: 'mp4',
        source: itag > 0 ? '${sourcePrefix}_$itag' : '${sourcePrefix}_MUXED',
        contentLength: clen,
      );
    }

    ResolvedFastStream? pickHls() {
      if (reqContainer != null && reqContainer.isNotEmpty) return null;
      final hlsUrl = (hlsManifestUrl ?? '').trim();
      if (hlsUrl.isEmpty) return null;
      return ResolvedFastStream(
        url: hlsUrl,
        bitrate: 128000,
        container: 'm3u8',
        source: '${sourcePrefix}_HLS',
        contentLength: 0,
      );
    }

    ResolvedFastStream? pickAdaptive({bool onlyPreferred = false}) {
      if (!allowAdaptive) return null;
      final candidates = <({
        String url,
        int itag,
        int bitrate,
        bool isWebm,
        int clen,
      })>[];

      for (final raw in adaptiveFormats) {
        if (raw is! Map) continue;
        final url = (raw['url'] ?? '').toString();
        if (url.isEmpty || isLikelyVideoOnlyStreamUrl(url)) continue;
        final mime = (raw['mimeType'] ?? '').toString().toLowerCase().trim();
        final itag = (raw['itag'] as num?)?.toInt() ?? 0;
        if (_videoOnlyItags.contains(itag)) continue;
        if (mime.startsWith('video/')) continue;
        if (mime.isNotEmpty && !mime.startsWith('audio/')) continue;
        final isWebm = mime.startsWith('audio/webm') ||
            mime.contains('opus') ||
            itag == 251 ||
            itag == 250 ||
            itag == 249;
        final isMp4 = mime.startsWith('audio/mp4') ||
            itag == 141 ||
            itag == 140 ||
            itag == 139;
        if (excludeWebm && isWebm) continue;
        if (!isMp4 && !isWebm) continue;
        if (reqContainer == 'mp4' && isWebm) continue;
        if (reqContainer == 'webm' && !isWebm) continue;

        final bitrate = (raw['bitrate'] as num?)?.toInt() ?? 0;
        final clen = int.tryParse(raw['contentLength']?.toString() ?? '') ??
            _extractContentLengthFromUrl(url);
        candidates.add((
          url: url,
          itag: itag,
          bitrate: bitrate,
          isWebm: isWebm,
          clen: clen,
        ));
      }

      if (candidates.isEmpty) return null;

      ({
        String url,
        int itag,
        int bitrate,
        bool isWebm,
        int clen,
      })? preferred;
      if (prefItag != null) {
        for (final c in candidates) {
          if (c.itag == prefItag) {
            preferred = c;
            break;
          }
        }
      }
      if (onlyPreferred && preferred == null) return null;

      final chosen = preferred ??
          () {
            final withinCap =
                candidates.where((c) => c.bitrate <= capBps).toList();
            if (withinCap.isNotEmpty) {
              withinCap.sort((a, b) {
                if (a.bitrate != b.bitrate) {
                  return b.bitrate.compareTo(a.bitrate);
                }
                // Prefer MP4/AAC on exact bitrate tie for broadest hardware decode.
                if (a.isWebm != b.isWebm) {
                  return a.isWebm ? 1 : -1;
                }
                return 0;
              });
              return withinCap.first;
            }
            candidates.sort((a, b) {
              if (a.bitrate != b.bitrate) {
                return a.bitrate.compareTo(b.bitrate);
              }
              if (a.isWebm != b.isWebm) {
                return a.isWebm ? 1 : -1;
              }
              return 0;
            });
            return candidates.first;
          }();

      final tagSuffix = chosen.itag > 0
          ? '${chosen.itag}'
          : (chosen.isWebm ? '251' : '140');
      return ResolvedFastStream(
        url: chosen.url,
        bitrate: chosen.bitrate > 0 ? chosen.bitrate : 128000,
        container: chosen.isWebm ? 'webm' : 'mp4',
        source: '${sourcePrefix}_$tagSuffix',
        contentLength: chosen.clen,
      );
    }

    if (prefItag != null) {
      final preferredMatch = preferMuxed
          ? (pickMuxed(onlyPreferred: true) ??
              pickAdaptive(onlyPreferred: true))
          : (pickAdaptive(onlyPreferred: true) ??
              pickMuxed(onlyPreferred: true));
      if (preferredMatch != null) return preferredMatch;
    }

    if (preferMuxed) {
      return pickMuxed() ?? pickAdaptive() ?? pickHls();
    }
    if (preferHls) {
      return pickHls() ?? pickMuxed() ?? pickAdaptive();
    }
    return pickAdaptive() ?? pickMuxed() ?? pickHls();
  }

  StreamInfo? _pickMp4AudioStream(
    StreamManifest manifest, {
    bool preferMuxed = false,
    String? requiredContainer,
    String? preferredItag,
  }) {
    final reqContainer = requiredContainer?.toLowerCase() == 'm4a'
        ? 'mp4'
        : requiredContainer?.toLowerCase();
    final prefItag = int.tryParse((preferredItag ?? '').trim());
    if (prefItag != null) {
      final audioAllowed = manifest.audioOnly.where((s) {
        final container = s.container.name.toLowerCase();
        if (_isIos && container == 'webm') return false;
        if (reqContainer != null && reqContainer.isNotEmpty) {
          return container == reqContainer;
        }
        return container == 'mp4' || (!_isIos && container == 'webm');
      });
      StreamInfo? audioMatch;
      for (final s in audioAllowed) {
        if (s.tag == prefItag) {
          audioMatch = s;
          break;
        }
      }
      StreamInfo? muxedMatch;
      if (reqContainer != 'webm') {
        for (final s in manifest.muxed) {
          if (s.tag == prefItag) {
            muxedMatch = s;
            break;
          }
        }
      }
      final matched = preferMuxed
          ? (muxedMatch ?? audioMatch)
          : (audioMatch ?? muxedMatch);
      if (matched != null) return matched;
    }
    if (preferMuxed && reqContainer != 'webm' && manifest.muxed.isNotEmpty) {
      return manifest.muxed.withHighestBitrate();
    }

    final audioOnly = manifest.audioOnly.toList();
    if (audioOnly.isNotEmpty) {
      final constrained =
          lowEndMode || NetworkSpeedEstimator.instance.isSlowNetwork;
      final targetBps = constrained ? 140000 : 280000;
      final allowed = audioOnly.where((s) {
        final container = s.container.name.toLowerCase();
        if (_isIos && container == 'webm') return false;
        if (reqContainer != null && reqContainer.isNotEmpty) {
          return container == reqContainer;
        }
        return container == 'mp4' || (!_isIos && container == 'webm');
      }).toList();

      final adaptive = allowed
          .where((s) => s.bitrate.bitsPerSecond <= targetBps)
          .toList();
      if (adaptive.isNotEmpty) {
        adaptive.sort((a, b) {
          if (a.bitrate.bitsPerSecond != b.bitrate.bitsPerSecond) {
            return b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond);
          }
          final aM4a = a.container.name.toLowerCase() == 'mp4' ? 1 : 0;
          final bM4a = b.container.name.toLowerCase() == 'mp4' ? 1 : 0;
          return bM4a.compareTo(aM4a);
        });
        return adaptive.first;
      }

      final mp4Audio = allowed
          .where((s) => s.container.name.toLowerCase() == 'mp4')
          .toList();
      if (mp4Audio.isNotEmpty) {
        return mp4Audio.withHighestBitrate();
      }
      if (allowed.isNotEmpty) {
        return allowed.withHighestBitrate();
      }
    }

    if (reqContainer != 'webm' && manifest.muxed.isNotEmpty) {
      return manifest.muxed.withHighestBitrate();
    }

    return null;
  }

  Future<bool> _ensureWebSession({bool forceRefresh = false}) async {
    final now = _clock();
    final backoffUntil = _webSessionBackoffUntil;
    if (backoffUntil != null && now.isBefore(backoffUntil)) {
      return false;
    }

    if (forceRefresh) {
      _webVisitorData = null;
      _webCookieHeader = null;
      _webSessionFetchedAt = null;
    }

    final fetchedAt = _webSessionFetchedAt;
    if (!forceRefresh &&
        _webVisitorData != null &&
        _webCookieHeader != null &&
        fetchedAt != null &&
        now.difference(fetchedAt) < const Duration(hours: 3)) {
      return true;
    }

    final inflight = _webSessionFuture;
    if (inflight != null && !forceRefresh) return inflight;

    final task = () async {
      final cookieMap = <String, String>{
        'PREF': 'hl=en&tz=UTC',
        'SOCS': 'CAI',
      };

      void mergeSetCookies(List<String>? rawList) {
        if (rawList == null) return;
        for (final raw in rawList) {
          final pair = raw.split(';').first.trim();
          final eq = pair.indexOf('=');
          if (eq > 0) {
            cookieMap[pair.substring(0, eq).trim()] =
                pair.substring(eq + 1).trim();
          }
        }
      }

      String? visitorData;
      for (final endpoint in const [
        'https://www.youtube.com/sw.js_data',
        'https://www.youtube.com/',
      ]) {
        try {
          final res = await _transport.fetchWebSession(
            endpoint,
            timeout: const Duration(seconds: 5),
            headers: {
              'User-Agent': _webBootstrapUserAgent,
              'Accept-Language': 'en-US,en;q=0.9',
              'Cookie': 'PREF=hl=en&tz=UTC; SOCS=CAI',
            },
          );
          if (res == null || res.statusCode >= 400) continue;
          mergeSetCookies(res.headers['set-cookie']);
          final body = res.rawText ?? '';
          visitorData =
              RegExp(r'"VISITOR_DATA"\s*:\s*"([^"]+)"').firstMatch(body)?.group(1) ??
                  RegExp(r'"(Cg[a-zA-Z0-9_%-]{20,})"').firstMatch(body)?.group(1);
          if (visitorData != null && visitorData.isNotEmpty) {
            break;
          }
        } catch (_) {}
      }

      if (visitorData == null || visitorData.isEmpty) {
        _webSessionFailCount++;
        final backoffSec = (_webSessionFailCount <= 1)
            ? 10
            : (_webSessionFailCount == 2 ? 30 : 120);
        _webSessionBackoffUntil = _clock().add(Duration(seconds: backoffSec));
        return false;
      }
      _webSessionFailCount = 0;
      _webSessionBackoffUntil = null;
      _webVisitorData = visitorData;
      _webCookieHeader =
          cookieMap.entries.map((e) => '${e.key}=${e.value}').join('; ');
      _webSessionFetchedAt = _clock();
      return true;
    }();

    _webSessionFuture = task;
    try {
      return await task;
    } finally {
      if (_webSessionFuture == task) {
        _webSessionFuture = null;
      }
    }
  }

  Future<ResolvedFastStream?> _queryVisionOs(
    String videoId, {
    bool allowRetry = true,
    bool preferMuxed = false,
    String? requiredContainer,
    String? preferredItag,
  }) async {
    final ready = await _ensureWebSession().timeout(
      const Duration(milliseconds: 2000),
      onTimeout: () => false,
    );
    if (!ready || _webVisitorData == null || _webCookieHeader == null) {
      return null;
    }

    try {
      final res = await _transport.postPlayer(
        clientName: 'VISIONOS',
        url: 'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
        timeout: const Duration(seconds: 4),
        headers: {
          'Content-Type': 'application/json',
          'User-Agent': visionOsUserAgent,
          'X-YouTube-Client-Name': '101',
          'X-YouTube-Client-Version': '1.02',
          'Origin': 'https://www.youtube.com',
          'X-Goog-Visitor-Id': _webVisitorData!,
          'Cookie': _webCookieHeader!,
        },
        body: {
          'context': {
            'client': {
              'clientName': 'VISIONOS',
              'clientVersion': '1.02',
              'deviceMake': 'Apple',
              'deviceModel': 'RealityDevice17,1',
              'userAgent': visionOsUserAgent,
              'osName': 'visionOS',
              'osVersion': '26.5.23O471',
              'hl': 'en',
              'timeZone': 'UTC',
              'utcOffsetMinutes': 0,
            },
          },
          'videoId': videoId,
          'playbackContext': {
            'contentPlaybackContext': {
              'html5Preference': 'HTML5_PREF_WANTS',
            },
          },
          'contentCheckOk': true,
          'racyCheckOk': true,
        },
      );

      if (res == null) return null;
      if (res.statusCode == 403 || res.statusCode == 429) {
        _webVisitorData = null;
        _webCookieHeader = null;
        _webSessionFetchedAt = null;
        _visionOsHttp403Count++;
        final now = _clock();
        final backoffUntil = _visionOsRefreshBackoffUntil;
        if (allowRetry &&
            (backoffUntil == null || !now.isBefore(backoffUntil))) {
          if (_visionOsHttp403Count >= 2) {
            final backoffSec = _visionOsHttp403Count == 2 ? 30 : 90;
            _visionOsRefreshBackoffUntil =
                now.add(Duration(seconds: backoffSec));
          }
          await _ensureWebSession(forceRefresh: true).timeout(
            const Duration(milliseconds: 2000),
            onTimeout: () => false,
          );
        }
        return null;
      }
      if (res.statusCode >= 400) return null;
      final data = res.body;
      if (data == null) return null;
      final status = data['playabilityStatus']?['status']?.toString() ?? '';
      if (status != 'OK') {
        if (allowRetry && (status == 'LOGIN_REQUIRED' || status == 'ERROR')) {
          final refreshed = await _ensureWebSession(forceRefresh: true).timeout(
            const Duration(milliseconds: 2000),
            onTimeout: () => false,
          );
          if (refreshed) {
            return await _queryVisionOs(
              videoId,
              allowRetry: false,
              preferMuxed: preferMuxed,
              requiredContainer: requiredContainer,
              preferredItag: preferredItag,
            );
          }
        }
        return null;
      }

      _visionOsHttp403Count = 0;
      _visionOsRefreshBackoffUntil = null;
      final streamingData = data['streamingData'];
      if (streamingData is! Map) return null;

      final picked = selectBestAudioStream(
        adaptiveFormats: (streamingData['adaptiveFormats'] as List?) ?? const [],
        formats: (streamingData['formats'] as List?) ?? const [],
        hlsManifestUrl: streamingData['hlsManifestUrl']?.toString(),
        sourcePrefix: 'VISIONOS',
        isIos: _isIos,
        preferMuxed: preferMuxed,
        requiredContainer: requiredContainer,
        preferredItag: preferredItag,
      );
      if (picked != null) {
        final durSec = extractDurationSeconds(
          playerData: data,
          chosenUrl: picked.url,
        );
        _recordDurationSeconds(videoId, durSec);
      }
      return picked;
    } catch (e) {
      debugPrint('[YoutubeStream] Direct VISIONOS failed ($videoId): $e');
      return null;
    }
  }

  Future<ResolvedFastStream?> _queryInnerTubeClient({
    required String videoId,
    required String clientName,
    required Map<String, dynamic> clientContext,
    required Map<String, String> headers,
    Map<String, dynamic>? extraBody,
    bool preferMuxed = false,
    bool preferHls = false,
    String? requiredContainer,
    String? preferredItag,
  }) async {
    try {
      final res = await _transport.postPlayer(
        clientName: clientName,
        url: 'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
        timeout: const Duration(seconds: 3),
        headers: headers,
        body: {
          'context': {'client': clientContext},
          'videoId': videoId,
          'contentCheckOk': true,
          'racyCheckOk': true,
          if (extraBody != null) ...extraBody,
        },
      );

      if (res == null || res.statusCode >= 400) return null;
      final data = res.body;
      if (data == null) return null;
      final status = data['playabilityStatus']?['status']?.toString() ?? '';
      if (status != 'OK') return null;

      final streamingData = data['streamingData'];
      if (streamingData is! Map) return null;

      final picked = selectBestAudioStream(
        adaptiveFormats: (streamingData['adaptiveFormats'] as List?) ?? const [],
        formats: (streamingData['formats'] as List?) ?? const [],
        hlsManifestUrl: streamingData['hlsManifestUrl']?.toString(),
        sourcePrefix: clientName,
        isIos: _isIos,
        preferMuxed: preferMuxed,
        preferHls: preferHls,
        requiredContainer: requiredContainer,
        preferredItag: preferredItag,
      );
      if (picked != null) {
        final durSec = extractDurationSeconds(
          playerData: data,
          chosenUrl: picked.url,
        );
        _recordDurationSeconds(videoId, durSec);
      }
      return picked;
    } catch (e) {
      debugPrint('[YoutubeStream] Direct $clientName failed ($videoId): $e');
      return null;
    }
  }

  Future<ResolvedFastStream?> _queryAndroidVr(
    String videoId, {
    bool preferMuxed = false,
    String? requiredContainer,
    String? preferredItag,
  }) {
    final vrVersion = RemoteConfigService.current.androidVrClientVersion;
    return _queryInnerTubeClient(
      videoId: videoId,
      clientName: 'ANDROID_VR',
      clientContext: {
        'clientName': 'ANDROID_VR',
        'clientVersion': vrVersion,
        'deviceModel': 'Quest 3',
        'osName': 'Android',
        'osVersion': '12',
        'androidSdkVersion': '32',
        'hl': 'en',
        'timeZone': 'UTC',
        'utcOffsetMinutes': 0,
      },
      headers: {
        'Content-Type': 'application/json',
        'User-Agent': androidVrUserAgent,
      },
      preferMuxed: preferMuxed,
      requiredContainer: requiredContainer,
      preferredItag: preferredItag,
    );
  }

  Future<ResolvedFastStream?> _queryTvSimplyEmbedded(
    String videoId, {
    bool preferMuxed = false,
    String? requiredContainer,
    String? preferredItag,
  }) {
    return _queryInnerTubeClient(
      videoId: videoId,
      clientName: 'TVHTML5_SIMPLY_EMBEDDED_PLAYER',
      clientContext: {
        'clientName': 'TVHTML5_SIMPLY_EMBEDDED_PLAYER',
        'clientVersion': '2.0',
        'hl': 'en',
        'timeZone': 'UTC',
        'gl': 'US',
        'utcOffsetMinutes': 0,
      },
      headers: const {
        'Content-Type': 'application/json',
        'User-Agent': _webBootstrapUserAgent,
        'Origin': 'https://www.youtube.com',
        'Referer': 'https://www.youtube.com/',
        'Sec-Fetch-Mode': 'navigate',
      },
      extraBody: const {
        'thirdParty': {'embedUrl': 'https://www.youtube.com/'},
      },
      preferMuxed: preferMuxed,
      requiredContainer: requiredContainer,
      preferredItag: preferredItag,
    );
  }

  Future<ResolvedFastStream?> _queryIos(
    String videoId, {
    bool preferMuxed = false,
    String? requiredContainer,
    String? preferredItag,
  }) {
    final cfg = RemoteConfigService.current;
    return _queryInnerTubeClient(
      videoId: videoId,
      clientName: 'IOS',
      clientContext: {
        'clientName': 'IOS',
        'clientVersion': cfg.iosClientVersion,
        'deviceMake': 'Apple',
        'deviceModel': 'iPhone16,2',
        'userAgent': cfg.iosUserAgent,
        'platform': 'MOBILE',
        'osName': 'IOS',
        'osVersion': '18.3.2',
        'hl': 'en',
        'timeZone': 'UTC',
        'utcOffsetMinutes': 0,
      },
      headers: {
        'Content-Type': 'application/json',
        'User-Agent': cfg.iosUserAgent,
      },
      preferMuxed: preferMuxed,
      preferHls: false,
      requiredContainer: requiredContainer,
      preferredItag: preferredItag,
    );
  }

  Future<ResolvedFastStream?> _queryAndroid(
    String videoId, {
    String? requiredContainer,
    String? preferredItag,
  }) {
    return _queryInnerTubeClient(
      videoId: videoId,
      clientName: 'ANDROID',
      clientContext: {
        'clientName': 'ANDROID',
        'clientVersion': '20.10.38',
        'androidSdkVersion': 34,
        'hl': 'vi',
        'gl': 'VN',
      },
      headers: const {
        'Content-Type': 'application/json',
        'User-Agent': android20UserAgent,
      },
      preferMuxed: true,
      requiredContainer: requiredContainer,
      preferredItag: preferredItag,
    );
  }

  Future<ResolvedFastStream?> _queryExplodeFallback(
    String videoId, {
    bool preferMuxed = false,
    String? requiredContainer,
    String? preferredItag,
  }) async {
    const clients = [
      (name: 'ANDROID_SDKLESS', client: YoutubeApiClient.androidSdkless),
      (name: 'TVHTML5', client: YoutubeApiClient.tv),
      (name: 'SAFARI', client: YoutubeApiClient.safari),
    ];
    for (final entry in clients) {
      try {
        final manifest =
            await _transport.getExplodeManifest(videoId, entry.client);
        if (manifest == null) continue;
        final picked = _pickMp4AudioStream(
          manifest,
          preferMuxed: preferMuxed,
          requiredContainer: requiredContainer,
          preferredItag: preferredItag,
        );
        if (picked != null &&
            picked.url.toString().isNotEmpty &&
            !isLikelyVideoOnlyStreamUrl(picked.url.toString())) {
          return ResolvedFastStream(
            url: picked.url.toString(),
            bitrate: picked.bitrate.bitsPerSecond,
            container: picked.container.name.toLowerCase(),
            source: entry.name,
            contentLength: picked.size.totalBytes,
          );
        }
      } catch (e) {
        debugPrint('[YoutubeStream] Explode ${entry.name} failed ($videoId): $e');
      }
    }
    return null;
  }

  Future<ResolvedFastStream?> _resolveMultiClientStream(
    String videoId, {
    bool preferMuxed = false,
    bool allowExplodeFallback = true,
    bool countForCircuit = true,
    String? requiredContainer,
    String? preferredItag,
  }) async {
    if (isYtCircuitOpen) {
      return null;
    }

    final tiers = <({
      String clientKey,
      Future<ResolvedFastStream?> Function() run,
    })>[
      (
        clientKey: 'VISIONOS',
        run: () => _queryVisionOs(
          videoId,
          preferMuxed: preferMuxed,
          requiredContainer: requiredContainer,
          preferredItag: preferredItag,
        ),
      ),
      (
        clientKey: 'ANDROID_VR',
        run: () => _queryAndroidVr(
          videoId,
          preferMuxed: preferMuxed,
          requiredContainer: requiredContainer,
          preferredItag: preferredItag,
        ),
      ),
      (
        clientKey: 'TVHTML5_SIMPLY_EMBEDDED_PLAYER',
        run: () => _queryTvSimplyEmbedded(
          videoId,
          preferMuxed: preferMuxed,
          requiredContainer: requiredContainer,
          preferredItag: preferredItag,
        ),
      ),
      (
        clientKey: 'IOS',
        run: () => _queryIos(
          videoId,
          preferMuxed: preferMuxed,
          requiredContainer: requiredContainer,
          preferredItag: preferredItag,
        ),
      ),
      (
        clientKey: 'ANDROID',
        run: () => _queryAndroid(
          videoId,
          requiredContainer: requiredContainer,
          preferredItag: preferredItag,
        ),
      ),
      if (allowExplodeFallback)
        (
          clientKey: 'EXPLODE',
          run: () => _queryExplodeFallback(
            videoId,
            preferMuxed: preferMuxed,
            requiredContainer: requiredContainer,
            preferredItag: preferredItag,
          ),
        ),
    ];

    for (final tier in tiers) {
      if (isClientInCooldown(tier.clientKey)) {
        continue;
      }
      final res = await tier.run();
      if (res != null && res.url.isNotEmpty) {
        _recordClientSuccess(tier.clientKey);
        reportYoutubeStreamSuccess();
        return res;
      }
      if (countForCircuit) {
        _recordClientFailure(tier.clientKey);
      }
    }

    if (countForCircuit) {
      reportYoutubeStreamFailure();
    }
    return null;
  }

  Future<T?> _runWithPrefetchGate<T>(Future<T?> Function() fn) async {
    while (_prefetchActiveCount >= 1) {
      if (_disposed) return null;
      final waiter = Completer<void>();
      _prefetchWaiters.add(waiter);
      await waiter.future;
      if (_disposed) return null;
    }
    _prefetchActiveCount++;
    try {
      return await fn();
    } finally {
      if (_prefetchActiveCount > 0) _prefetchActiveCount--;
      while (_prefetchWaiters.isNotEmpty) {
        final next = _prefetchWaiters.removeAt(0);
        if (!next.isCompleted) {
          next.complete();
          break;
        }
      }
    }
  }

  Future<CachedStreamEntry?> resolveStreamEntry(
    Track track, {
    bool forceRefresh = false,
    bool preferMuxed = false,
    bool allowExplodeFallback = true,
    bool countForCircuit = true,
    String? requiredContainer,
    String? preferredItag,
  }) async {
    if (_disposed) return null;
    final inflightKey =
        '${track.id}:${requiredContainer ?? ''}:${preferredItag ?? ''}:${countForCircuit ? 1 : 0}';
    if (!forceRefresh && !preferMuxed) {
      final vid = getCachedVideoIdSync(track);
      if (vid != null) {
        final instant = getCachedEntryByVideoIdSync(
          vid,
          requiredContainer: requiredContainer,
          preferredItag: preferredItag,
        );
        if (instant != null) return instant;
      }

      final inflight = _inflightResolves[inflightKey];
      if (inflight != null) return inflight;
    }

    Future<CachedStreamEntry?> runResolve() => _resolveStreamEntryInternal(
          track,
          forceRefresh: forceRefresh,
          preferMuxed: preferMuxed,
          allowExplodeFallback: allowExplodeFallback,
          countForCircuit: countForCircuit,
          requiredContainer: requiredContainer,
          preferredItag: preferredItag,
        ).timeout(const Duration(seconds: 22), onTimeout: () => null);

    final future = countForCircuit
        ? runResolve()
        : _runWithPrefetchGate(runResolve);

    if (!forceRefresh && !preferMuxed) {
      if (_inflightResolves.length > 32) {
        _inflightResolves.remove(_inflightResolves.keys.first);
      }
      _inflightResolves[inflightKey] = future;
    }

    try {
      return await future;
    } finally {
      if (_inflightResolves[inflightKey] == future) {
        _inflightResolves.remove(inflightKey);
      }
    }
  }

  Future<CachedStreamEntry?> _resolveStreamEntryInternal(
    Track track, {
    required bool forceRefresh,
    required bool preferMuxed,
    required bool allowExplodeFallback,
    required bool countForCircuit,
    String? requiredContainer,
    String? preferredItag,
  }) async {
    final videoId = await resolveVideoId(track);
    if (videoId == null) return null;

    if (!forceRefresh && !preferMuxed) {
      final cached = getCachedEntryByVideoIdSync(
        videoId,
        requiredContainer: requiredContainer,
        preferredItag: preferredItag,
      );
      if (cached != null) return cached;
    } else {
      _memoryUrlCache.remove(videoId);
      await HiveCacheService.invalidateStreamUrl(videoId);
    }

    final resolved = await _resolveMultiClientStream(
      videoId,
      preferMuxed: preferMuxed,
      allowExplodeFallback: allowExplodeFallback,
      countForCircuit: countForCircuit,
      requiredContainer: requiredContainer,
      preferredItag: preferredItag,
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
    bool countForCircuit = true,
    String? requiredContainer,
    String? preferredItag,
  }) async {
    final entry = await resolveStreamEntry(
      track,
      forceRefresh: forceRefresh,
      preferMuxed: preferMuxed,
      allowExplodeFallback: allowExplodeFallback,
      countForCircuit: countForCircuit,
      requiredContainer: requiredContainer,
      preferredItag: preferredItag,
    );
    return entry?.url;
  }

  Future<StreamInfo?> resolveAudioStreamInfo(Track track) async {
    final videoId = await resolveVideoId(track);
    if (videoId == null) return null;
    for (final client in [
      YoutubeApiClient.androidSdkless,
      YoutubeApiClient.android,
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
      await resolveAudioUrl(track, countForCircuit: false);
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
    while (_prefetchWaiters.isNotEmpty) {
      final w = _prefetchWaiters.removeAt(0);
      if (!w.isCompleted) w.complete();
    }
    _inflightResolves.clear();
    _memoryUrlCache.clear();
    _yt.close();
    _httpClient.close();
  }
}
