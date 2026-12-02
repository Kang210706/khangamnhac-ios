import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../models/music_models.dart';
import 'offline_download_service.dart';
import 'youtube_stream_service.dart';

class HybridResolvedSource {
  final String? url;
  final String? localFilePath;
  final String source;
  final int resolvedMs;
  final Map<String, String>? headers;

  const HybridResolvedSource({
    this.url,
    this.localFilePath,
    required this.source,
    required this.resolvedMs,
    this.headers,
  });

  bool get isValid =>
      (localFilePath != null && localFilePath!.isNotEmpty) ||
      (url != null && url!.isNotEmpty);
}

class HybridMusicResolver {
  static final Dio _cdnDio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 3),
      receiveTimeout: const Duration(seconds: 3),
      responseType: ResponseType.json,
    ),
  );

  static Future<HybridResolvedSource?> resolve({
    required Track track,
    bool forceRefresh = false,
    bool preferMuxed = false,
    bool allowExplodeFallback = true,
  }) async {
    final sw = Stopwatch()..start();

    if (!forceRefresh) {
      final localPath = OfflineDownloadService.getLocalPathIfExists(track.id);
      if (localPath != null) {
        sw.stop();
        debugPrint(
          '[StreamTimer] Resolved ${track.id} in ${sw.elapsedMilliseconds}ms via OFFLINE',
        );
        return HybridResolvedSource(
          localFilePath: localPath,
          source: 'OFFLINE',
          resolvedMs: sw.elapsedMilliseconds,
        );
      }

      if (!preferMuxed) {
        final cachedUrl =
            YoutubeStreamService.instance.getCachedAudioUrlSync(track);
        if (cachedUrl != null && cachedUrl.isNotEmpty) {
          sw.stop();
          debugPrint(
            '[StreamTimer] Resolved ${track.id} in ${sw.elapsedMilliseconds}ms via RAM_CACHE',
          );
          return HybridResolvedSource(
            url: cachedUrl,
            source: 'RAM_CACHE',
            resolvedMs: sw.elapsedMilliseconds,
            headers: YoutubeStreamService.iosPlaybackHeaders,
          );
        }
      }
    }

    final racers = <Future<HybridResolvedSource?>>[
      _resolveYouTubePath(
        track,
        forceRefresh: forceRefresh,
        preferMuxed: preferMuxed,
        allowExplodeFallback: allowExplodeFallback,
        sw: sw,
      ),
      if (!preferMuxed) _resolveJioSaavnCdn(track, sw),
    ];

    final winner = await _raceFirstValid(
      racers,
      timeout: const Duration(seconds: 5),
    );
    sw.stop();
    if (winner != null) {
      debugPrint(
        '[StreamTimer] Resolved ${track.id} in ${sw.elapsedMilliseconds}ms via ${winner.source}',
      );
      return HybridResolvedSource(
        url: winner.url,
        localFilePath: winner.localFilePath,
        source: winner.source,
        resolvedMs: sw.elapsedMilliseconds,
        headers: winner.headers,
      );
    }

    return null;
  }

  static Future<HybridResolvedSource?> _resolveYouTubePath(
    Track track, {
    required bool forceRefresh,
    required bool preferMuxed,
    required bool allowExplodeFallback,
    required Stopwatch sw,
  }) async {
    final url = await YoutubeStreamService.instance.resolveAudioUrl(
      track,
      forceRefresh: forceRefresh,
      preferMuxed: preferMuxed,
      allowExplodeFallback: allowExplodeFallback,
    );
    if (url == null || url.isEmpty) return null;
    return HybridResolvedSource(
      url: url,
      source: 'YOUTUBE_FAST',
      resolvedMs: sw.elapsedMilliseconds,
      headers: YoutubeStreamService.iosPlaybackHeaders,
    );
  }

  static Future<HybridResolvedSource?> _resolveJioSaavnCdn(
    Track track,
    Stopwatch sw,
  ) async {
    try {
      final query = '${track.title} ${track.artist}'.trim();
      if (query.isEmpty) return null;
      final res = await _cdnDio.get<dynamic>(
        'https://saavn.dev/api/search/songs',
        queryParameters: {'query': query, 'limit': 3},
      );
      final data = res.data;
      if (data is! Map) return null;
      final results = data['data']?['results'];
      if (results is! List || results.isEmpty) return null;

      final targetTitle = track.title.toLowerCase();
      for (final item in results) {
        if (item is! Map) continue;
        final name = (item['name'] ?? '').toString().toLowerCase();
        if (name.isEmpty) continue;
        if (!name.contains(targetTitle) && !targetTitle.contains(name)) {
          continue;
        }
        final downloads = item['downloadUrl'];
        if (downloads is List && downloads.isNotEmpty) {
          final best = downloads.last;
          final url = best is Map ? (best['url'] ?? '').toString() : '';
          if (url.startsWith('http')) {
            return HybridResolvedSource(
              url: url,
              source: 'JIOSAAVN_CDN',
              resolvedMs: sw.elapsedMilliseconds,
            );
          }
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<HybridResolvedSource?> _raceFirstValid(
    List<Future<HybridResolvedSource?>> futures, {
    required Duration timeout,
  }) {
    if (futures.isEmpty) return Future.value(null);
    final completer = Completer<HybridResolvedSource?>();
    int remaining = futures.length;

    final timer = Timer(timeout, () {
      if (!completer.isCompleted) {
        completer.complete(null);
      }
    });

    for (final f in futures) {
      f.then((value) {
        if (value != null && value.isValid && !completer.isCompleted) {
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
}
