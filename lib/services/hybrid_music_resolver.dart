import 'dart:async';
import 'package:dio/dio.dart';
import '../models/music_models.dart';
import 'offline_download_service.dart';
import 'progressive_audio_cache_service.dart';
import 'youtube_stream_service.dart';

class HybridResolvedSource {
  final String? url;
  final Uri? proxyUri;
  final String? localFilePath;
  final String source;
  final int resolvedMs;
  final Map<String, String>? headers;

  const HybridResolvedSource({
    this.url,
    this.proxyUri,
    this.localFilePath,
    required this.source,
    required this.resolvedMs,
    this.headers,
  });

  bool get isValid =>
      (localFilePath != null && localFilePath!.isNotEmpty) ||
      proxyUri != null ||
      (url != null && url!.isNotEmpty);
}

class HybridMusicResolver {
  static Future<HybridResolvedSource?> resolve({
    required Track track,
    bool forceRefresh = false,
    bool preferMuxed = false,
    bool allowExplodeFallback = true,
    CancelToken? cancelToken,
  }) async {
    final sw = Stopwatch()..start();

    if (!forceRefresh) {
      final offlinePath = OfflineDownloadService.getLocalPathIfExists(track.id);
      if (offlinePath != null) {
        sw.stop();
        return HybridResolvedSource(
          localFilePath: offlinePath,
          source: 'OFFLINE',
          resolvedMs: sw.elapsedMilliseconds,
        );
      }

      final cachedVid = YoutubeStreamService.instance.getCachedVideoIdSync(track);
      if (cachedVid != null) {
        final cachedFile =
            ProgressiveAudioCacheService.instance.getCachedFileSync(cachedVid);
        if (cachedFile != null) {
          sw.stop();
          return HybridResolvedSource(
            localFilePath: cachedFile.path,
            source: 'FILE_CACHE',
            resolvedMs: sw.elapsedMilliseconds,
          );
        }
      }
    }

    final vid = await YoutubeStreamService.instance.resolveVideoId(track);
    if (cancelToken?.isCancelled ?? false) return null;
    final streamKey = vid ?? track.id;

    if (!forceRefresh) {
      final cachedFile =
          ProgressiveAudioCacheService.instance.getCachedFileSync(streamKey);
      if (cachedFile != null) {
        sw.stop();
        return HybridResolvedSource(
          localFilePath: cachedFile.path,
          source: 'FILE_CACHE',
          resolvedMs: sw.elapsedMilliseconds,
        );
      }
    }

    final entry = await YoutubeStreamService.instance.resolveStreamEntry(
      track,
      forceRefresh: forceRefresh,
      preferMuxed: preferMuxed,
    );
    if (entry == null || entry.url.isEmpty || (cancelToken?.isCancelled ?? false)) {
      return null;
    }

    final downloadedFile =
        await ProgressiveAudioCacheService.instance.getOrDownloadTrack(
      streamKey,
      entry.url,
      entry.contentLength,
      cancelToken: cancelToken,
    );
    if (cancelToken?.isCancelled ?? false) return null;

    sw.stop();
    if (downloadedFile != null && downloadedFile.existsSync()) {
      return HybridResolvedSource(
        localFilePath: downloadedFile.path,
        source: 'PROGRESSIVE_FILE',
        resolvedMs: sw.elapsedMilliseconds,
      );
    }

    return HybridResolvedSource(
      url: entry.url,
      source: 'NETWORK_FALLBACK',
      resolvedMs: sw.elapsedMilliseconds,
      headers: const {
        'User-Agent': ProgressiveAudioCacheService.androidYoutubeUserAgent,
        'Accept': '*/*',
      },
    );
  }
}
