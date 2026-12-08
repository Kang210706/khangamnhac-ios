import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import '../models/music_models.dart';
import 'backup_stream_service.dart';
import 'offline_download_service.dart';
import 'progressive_audio_cache_service.dart';
import 'soundcloud_service.dart';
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

    if (track.id.startsWith('sc-') || track.source == 'soundcloud') {
      final sc = await SoundCloudService.resolveStreamUrl(track);
      if (cancelToken?.isCancelled ?? false) return null;
      if (sc != null) {
        if (sc.localFilePath != null && File(sc.localFilePath!).existsSync()) {
          sw.stop();
          return HybridResolvedSource(
            localFilePath: sc.localFilePath,
            source: 'SOUNDCLOUD_HLS_FILE',
            resolvedMs: sw.elapsedMilliseconds,
          );
        }
        if (sc.url.isNotEmpty) {
          sw.stop();
          return HybridResolvedSource(
            url: sc.url,
            headers: sc.headers,
            source: 'SOUNDCLOUD_DIRECT',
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
    if (cancelToken?.isCancelled ?? false) return null;

    if (entry == null || entry.url.isEmpty) {
      final backup = await BackupStreamService.resolveBackupStream(
        track,
        videoId: vid,
      );
      sw.stop();
      if (backup != null) {
        return HybridResolvedSource(
          url: backup.url,
          headers: backup.headers,
          source: 'BACKUP_${backup.source}',
          resolvedMs: sw.elapsedMilliseconds,
        );
      }
      return null;
    }

    if (Platform.isAndroid) {
      sw.stop();
      unawaited(
        ProgressiveAudioCacheService.instance.getOrDownloadTrack(
          streamKey,
          entry.url,
          entry.contentLength,
        ),
      );
      return HybridResolvedSource(
        url: entry.url,
        source: 'ANDROID_DIRECT',
        resolvedMs: sw.elapsedMilliseconds,
        headers: const {
          'User-Agent': ProgressiveAudioCacheService.androidYoutubeUserAgent,
          'Accept': '*/*',
        },
      );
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
