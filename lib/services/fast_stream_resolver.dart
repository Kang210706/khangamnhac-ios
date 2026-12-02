import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'remote_config_service.dart';

class ResolvedFastStream {
  final String url;
  final int bitrate;
  final String container;
  final String source;
  final int probeMs;
  final int contentLength;

  const ResolvedFastStream({
    required this.url,
    required this.bitrate,
    required this.container,
    required this.source,
    this.probeMs = 0,
    this.contentLength = 0,
  });
}

class FastStreamResolver {
  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 3),
      receiveTimeout: const Duration(seconds: 3),
      followRedirects: true,
    ),
  );

  static const List<String> _pipedInstances = [
    'https://pipedapi.kavin.rocks',
    'https://api.piped.private.coffee',
  ];

  static Future<int?> probeFirst64KbMs(
    String url, {
    Map<String, String>? headers,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final res = await _dio.get<List<int>>(
        url,
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(milliseconds: 1500),
          sendTimeout: const Duration(milliseconds: 1500),
          headers: {
            if (headers != null) ...headers,
            'Range': 'bytes=0-65535',
          },
          validateStatus: (code) => code != null && code >= 200 && code < 400,
        ),
      );
      sw.stop();
      final bytes = res.data?.length ?? 0;
      if (bytes >= 1024) {
        return sw.elapsedMilliseconds;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<ResolvedFastStream?> resolveProxyFallback(
    String videoId,
  ) async {
    final cfg = RemoteConfigService.current;
    final sw = Stopwatch()..start();

    for (final base in _pipedInstances) {
      final piped = await _queryPiped(base, videoId);
      if (piped != null) {
        final probe = await probeFirst64KbMs(piped.url);
        if (probe != null && probe < 1000) {
          sw.stop();
          debugPrint(
            '[StreamProbe] $videoId via PIPED -> 64KB in ${probe}ms (total ${sw.elapsedMilliseconds}ms)',
          );
          return ResolvedFastStream(
            url: piped.url,
            bitrate: piped.bitrate,
            container: piped.container,
            source: 'PIPED',
            probeMs: probe,
          );
        }
      }
    }

    for (final base in cfg.fallbackInvidiousInstances) {
      final inv = await _queryInvidiousInstance(base, videoId);
      if (inv != null) {
        final probe = await probeFirst64KbMs(inv.url);
        if (probe != null && probe < 1000) {
          sw.stop();
          debugPrint(
            '[StreamProbe] $videoId via INVIDIOUS -> 64KB in ${probe}ms (total ${sw.elapsedMilliseconds}ms)',
          );
          return ResolvedFastStream(
            url: inv.url,
            bitrate: inv.bitrate,
            container: inv.container,
            source: 'INVIDIOUS',
            probeMs: probe,
          );
        }
      }
    }

    return null;
  }

  static Future<ResolvedFastStream?> _queryPiped(
    String baseUrl,
    String videoId,
  ) async {
    try {
      final cleanBase = baseUrl.endsWith('/')
          ? baseUrl.substring(0, baseUrl.length - 1)
          : baseUrl;
      final res = await _dio.get<dynamic>(
        '$cleanBase/streams/$videoId',
        options: Options(
          responseType: ResponseType.json,
          receiveTimeout: const Duration(seconds: 3),
        ),
      );
      final data = res.data;
      if (data is! Map) return null;
      final streams = data['audioStreams'];
      if (streams is! List) return null;

      ResolvedFastStream? bestMp4;
      ResolvedFastStream? bestAny;
      for (final raw in streams) {
        if (raw is! Map) continue;
        final url = raw['url']?.toString() ?? '';
        if (!url.startsWith('http')) continue;
        final mime = (raw['mimeType'] ?? '').toString().toLowerCase();
        final bitrate = raw['bitrate'] is num ? (raw['bitrate'] as num).toInt() : 0;
        final isMp4 = mime.contains('mp4') || mime.contains('m4a');
        final cand = ResolvedFastStream(
          url: url,
          bitrate: bitrate,
          container: isMp4 ? 'mp4' : 'webm',
          source: 'PIPED',
        );
        if (isMp4) {
          if (bestMp4 == null || bitrate > bestMp4.bitrate) bestMp4 = cand;
        } else {
          if (bestAny == null || bitrate > bestAny.bitrate) bestAny = cand;
        }
      }
      return bestMp4 ?? bestAny;
    } catch (_) {
      return null;
    }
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
        options: Options(
          responseType: ResponseType.json,
          receiveTimeout: const Duration(seconds: 3),
        ),
      );
      final data = res.data;
      if (data is! Map) return null;
      final adaptive = data['adaptiveFormats'];
      if (adaptive is! List) return null;

      ResolvedFastStream? bestMp4;
      ResolvedFastStream? bestAny;
      for (final raw in adaptive) {
        if (raw is! Map) continue;
        final url = raw['url']?.toString() ?? '';
        if (!url.startsWith('http')) continue;
        final mime = (raw['type'] ?? raw['mimeType'] ?? '').toString().toLowerCase();
        if (!mime.startsWith('audio/')) continue;
        final rawBitrate = raw['bitrate'];
        final bitrate = rawBitrate is num
            ? rawBitrate.toInt()
            : (int.tryParse(rawBitrate?.toString() ?? '') ?? 0);
        final isMp4 = mime.contains('mp4') || mime.contains('m4a');
        final cand = ResolvedFastStream(
          url: url,
          bitrate: bitrate,
          container: isMp4 ? 'mp4' : 'webm',
          source: 'INVIDIOUS',
        );
        if (isMp4) {
          if (bestMp4 == null || bitrate > bestMp4.bitrate) bestMp4 = cand;
        } else {
          if (bestAny == null || bitrate > bestAny.bitrate) bestAny = cand;
        }
      }
      return bestMp4 ?? bestAny;
    } catch (_) {
      return null;
    }
  }
}
