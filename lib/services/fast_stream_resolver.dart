import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'remote_config_service.dart';

class ResolvedFastStream {
  final String url;
  final int bitrate;
  final String container;
  final String source;

  const ResolvedFastStream({
    required this.url,
    required this.bitrate,
    required this.container,
    this.source = 'innertube',
  });
}

class FastStreamResolver {
  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: const Duration(seconds: 4),
      responseType: ResponseType.json,
    ),
  );

  static const String _playerEndpoint =
      'https://www.youtube.com/youtubei/v1/player?prettyPrint=false';

  static Future<ResolvedFastStream?> resolveStreamFast(
    String videoId, {
    bool preferMuxed = false,
    Future<ResolvedFastStream?> Function()? explodeRacer,
  }) async {
    final sw = Stopwatch()..start();
    final cfg = RemoteConfigService.current;

    final racers = <Future<ResolvedFastStream?>>[
      _queryInnerTubeClient(
        videoId: videoId,
        preferMuxed: preferMuxed,
        source: 'IOS',
        clientPayload: {
          'clientName': 'IOS',
          'clientVersion': cfg.iosClientVersion,
          'deviceMake': 'Apple',
          'deviceModel': 'iPhone16,2',
          'osName': 'iOS',
          'osVersion': '17.5.1.21F90',
          'hl': 'vi',
          'gl': 'VN',
        },
        headers: {
          'User-Agent': cfg.iosUserAgent,
          'X-YouTube-Client-Name': '5',
          'X-YouTube-Client-Version': cfg.iosClientVersion,
          'Content-Type': 'application/json',
        },
      ),
      _queryInnerTubeClient(
        videoId: videoId,
        preferMuxed: preferMuxed,
        source: 'ANDROID_VR',
        clientPayload: {
          'clientName': 'ANDROID_VR',
          'clientVersion': cfg.androidVrClientVersion,
          'deviceMake': 'Oculus',
          'deviceModel': 'Quest 3',
          'osName': 'Android',
          'osVersion': '12L',
          'androidSdkVersion': 32,
          'hl': 'vi',
          'gl': 'VN',
        },
        headers: {
          'User-Agent':
              'com.google.android.apps.youtube.vr.oculus/${cfg.androidVrClientVersion} (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip',
          'X-YouTube-Client-Name': '28',
          'X-YouTube-Client-Version': cfg.androidVrClientVersion,
          'Content-Type': 'application/json',
        },
      ),
      if (explodeRacer != null) explodeRacer(),
    ];

    final winner = await _raceFirstValid(
      racers,
      timeout: const Duration(seconds: 4),
    );
    if (winner != null) {
      sw.stop();
      debugPrint(
        '[FastStream] Resolved $videoId in ${sw.elapsedMilliseconds}ms via ${winner.source}',
      );
      return winner;
    }

    if (cfg.fallbackInvidiousInstances.isNotEmpty) {
      final invRacers = cfg.fallbackInvidiousInstances
          .map((baseUrl) => _queryInvidiousInstance(baseUrl, videoId))
          .toList();
      final invWinner = await _raceFirstValid(
        invRacers,
        timeout: const Duration(seconds: 3),
      );
      if (invWinner != null) {
        sw.stop();
        debugPrint(
          '[FastStream] Resolved $videoId in ${sw.elapsedMilliseconds}ms via ${invWinner.source}',
        );
        return invWinner;
      }
    }

    sw.stop();
    debugPrint(
      '[FastStream] All parallel racers failed for $videoId after ${sw.elapsedMilliseconds}ms',
    );
    return null;
  }

  static Future<ResolvedFastStream?> resolveFast(
    String videoId, {
    bool preferMuxed = false,
  }) =>
      resolveStreamFast(videoId, preferMuxed: preferMuxed);

  static Future<ResolvedFastStream?> _raceFirstValid(
    List<Future<ResolvedFastStream?>> futures, {
    required Duration timeout,
  }) {
    if (futures.isEmpty) return Future.value(null);
    final completer = Completer<ResolvedFastStream?>();
    int remaining = futures.length;

    final timer = Timer(timeout, () {
      if (!completer.isCompleted) {
        completer.complete(null);
      }
    });

    for (final f in futures) {
      f.then((value) {
        if (value != null && value.url.isNotEmpty && !completer.isCompleted) {
          timer.cancel();
          completer.complete(value);
          return;
        }
        remaining--;
        if (remaining == 0 && !completer.isCompleted) {
          timer.cancel();
          completer.complete(null);
        }
      }).catchError((_) {
        remaining--;
        if (remaining == 0 && !completer.isCompleted) {
          timer.cancel();
          completer.complete(null);
        }
      });
    }

    return completer.future;
  }

  static Future<ResolvedFastStream?> _queryInvidiousInstance(
    String baseUrl,
    String videoId,
  ) async {
    try {
      final cleanBase = baseUrl.endsWith('/')
          ? baseUrl.substring(0, baseUrl.length - 1)
          : baseUrl;
      final res = await _dio.get<dynamic>(
        '$cleanBase/api/v1/videos/$videoId',
        options: Options(receiveTimeout: const Duration(seconds: 3)),
      );
      final data = res.data;
      if (data is! Map) return null;
      final adaptive = data['adaptiveFormats'];
      if (adaptive is List) {
        final mp4 = _pickBestFormat(
          adaptive,
          requireAudioOnly: true,
          preferMp4: true,
          source: 'INVIDIOUS',
        );
        if (mp4 != null) return mp4;
        final any = _pickBestFormat(
          adaptive,
          requireAudioOnly: true,
          source: 'INVIDIOUS',
        );
        if (any != null) return any;
      }
      final streams = data['formatStreams'];
      if (streams is List) {
        return _pickBestFormat(
          streams,
          requireAudioOnly: false,
          source: 'INVIDIOUS',
        );
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<ResolvedFastStream?> _queryInnerTubeClient({
    required String videoId,
    required bool preferMuxed,
    required String source,
    required Map<String, dynamic> clientPayload,
    required Map<String, String> headers,
  }) async {
    try {
      final response = await _dio.post<dynamic>(
        _playerEndpoint,
        options: Options(
          headers: headers,
          sendTimeout: const Duration(seconds: 4),
          receiveTimeout: const Duration(seconds: 4),
        ),
        data: {
          'context': {'client': clientPayload},
          'videoId': videoId,
          'contentCheckOk': true,
          'racyCheckOk': true,
        },
      );

      final data = response.data;
      if (data is! Map) return null;
      final streamingData = data['streamingData'];
      if (streamingData is! Map) return null;

      final adaptive = streamingData['adaptiveFormats'];
      final muxed = streamingData['formats'];

      if (preferMuxed && muxed is List) {
        final bestMuxed = _pickBestFormat(
          muxed,
          requireAudioOnly: false,
          source: source,
        );
        if (bestMuxed != null) return bestMuxed;
      }

      if (adaptive is List) {
        final bestMp4Audio = _pickBestFormat(
          adaptive,
          requireAudioOnly: true,
          preferMp4: true,
          source: source,
        );
        if (bestMp4Audio != null) return bestMp4Audio;

        final anyAudio = _pickBestFormat(
          adaptive,
          requireAudioOnly: true,
          preferMp4: false,
          source: source,
        );
        if (anyAudio != null) return anyAudio;
      }

      if (muxed is List) {
        return _pickBestFormat(
          muxed,
          requireAudioOnly: false,
          source: source,
        );
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static ResolvedFastStream? _pickBestFormat(
    List<dynamic> formats, {
    required bool requireAudioOnly,
    bool preferMp4 = false,
    String source = 'innertube',
  }) {
    ResolvedFastStream? best;
    for (final raw in formats) {
      if (raw is! Map) continue;
      final url = raw['url']?.toString() ?? '';
      if (url.isEmpty) continue;
      final mime = (raw['mimeType'] ?? raw['type'] ?? '')
          .toString()
          .toLowerCase();
      if (requireAudioOnly && !mime.startsWith('audio/')) continue;
      if (preferMp4 && !(mime.contains('audio/mp4') || mime.contains('mp4a'))) {
        continue;
      }
      final rawBitrate = raw['bitrate'] ?? raw['averageBitrate'];
      final bitrate = rawBitrate is num
          ? rawBitrate.toInt()
          : (int.tryParse(rawBitrate?.toString() ?? '') ?? 0);
      final container = mime.contains('mp4') ? 'mp4' : 'webm';
      if (best == null || bitrate > best.bitrate) {
        best = ResolvedFastStream(
          url: url,
          bitrate: bitrate,
          container: container,
          source: source,
        );
      }
    }
    return best;
  }
}
