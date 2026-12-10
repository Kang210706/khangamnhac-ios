import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import '../models/music_models.dart';
import 'backup_stream_service.dart';
import 'encrypted_smart_cache_service.dart';
import 'local_hybrid_audio_proxy.dart';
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
      final smartKey = EncryptedSmartCacheService.instance.smartKeyForTrack(
        track,
        resolvedVideoId: cachedVid,
      );
      final encFile = EncryptedSmartCacheService.instance
          .getCachedEncryptedFileSync(smartKey);
      if (encFile != null) {
        EncryptedSmartCacheService.instance.recordPlay(smartKey);
        final encUri =
            await LocalHybridAudioProxy.instance.buildEncryptedCacheUri(smartKey);
        sw.stop();
        return HybridResolvedSource(
          proxyUri: encUri,
          source: 'SMART_ENC_CACHE',
          resolvedMs: sw.elapsedMilliseconds,
        );
      }

      if (cachedVid != null) {
        final cachedFile =
            ProgressiveAudioCacheService.instance.getCachedFileSync(cachedVid);
        if (cachedFile != null) {
          unawaited(
            EncryptedSmartCacheService.instance
                .saveEncryptedFromFile(smartKey, cachedFile),
          );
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
        if (sc.proxyUri != null) {
          unawaited(
            EncryptedSmartCacheService.instance.cacheHlsInBackground(
              key: track.id,
              m3u8Url: sc.url,
              headers: sc.headers,
            ),
          );
          sw.stop();
          return HybridResolvedSource(
            proxyUri: sc.proxyUri,
            headers: sc.headers,
            source: 'SOUNDCLOUD_HLS_PROXY',
            resolvedMs: sw.elapsedMilliseconds,
          );
        }
        if (sc.url.isNotEmpty) {
          unawaited(
            EncryptedSmartCacheService.instance.cacheStreamUrlInBackground(
              key: track.id,
              url: sc.url,
              headers: sc.headers,
            ),
          );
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
    final smartKey = EncryptedSmartCacheService.instance.smartKeyForTrack(
      track,
      resolvedVideoId: vid,
    );

    if (!forceRefresh) {
      final encFile = EncryptedSmartCacheService.instance
          .getCachedEncryptedFileSync(smartKey);
      if (encFile != null) {
        EncryptedSmartCacheService.instance.recordPlay(smartKey);
        final encUri =
            await LocalHybridAudioProxy.instance.buildEncryptedCacheUri(smartKey);
        sw.stop();
        return HybridResolvedSource(
          proxyUri: encUri,
          source: 'SMART_ENC_CACHE',
          resolvedMs: sw.elapsedMilliseconds,
        );
      }

      final cachedFile =
          ProgressiveAudioCacheService.instance.getCachedFileSync(streamKey);
      if (cachedFile != null) {
        unawaited(
          EncryptedSmartCacheService.instance
              .saveEncryptedFromFile(smartKey, cachedFile),
        );
        sw.stop();
        return HybridResolvedSource(
          localFilePath: cachedFile.path,
          source: 'FILE_CACHE',
          resolvedMs: sw.elapsedMilliseconds,
        );
      }
    }

    // Always resolve exact YouTube videoId first (never hijack onto random SoundCloud tracks)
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
        if (backup.proxyUri != null && backup.url.isNotEmpty) {
          unawaited(
            EncryptedSmartCacheService.instance.cacheHlsInBackground(
              key: smartKey,
              m3u8Url: backup.url,
              headers: backup.headers,
            ),
          );
        } else if (backup.url.isNotEmpty && !backup.url.contains('.m3u8')) {
          unawaited(
            EncryptedSmartCacheService.instance.cacheStreamUrlInBackground(
              key: smartKey,
              url: backup.url,
              headers: backup.headers,
            ),
          );
        }
        return HybridResolvedSource(
          url: backup.proxyUri != null ? null : backup.url,
          proxyUri: backup.proxyUri,
          headers: backup.headers,
          source: backup.proxyUri != null ? backup.source : 'BACKUP_${backup.source}',
          resolvedMs: sw.elapsedMilliseconds,
        );
      }
      return null;
    }

    if (Platform.isAndroid || Platform.isIOS) {
      sw.stop();
      final clientParam = Uri.tryParse(entry.url)?.queryParameters['c'] ?? '';
      final Map<String, String> directHeaders;
      if (clientParam == 'IOS') {
        directHeaders = YoutubeStreamService.iosPlaybackHeaders;
      } else if (clientParam.startsWith('TV')) {
        directHeaders = const {
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
          'Referer': 'https://www.youtube.com/',
          'Origin': 'https://www.youtube.com',
          'Accept': '*/*',
        };
      } else {
        directHeaders = const {
          'User-Agent': YoutubeStreamService.android20UserAgent,
          'Accept': '*/*',
        };
      }
      unawaited(
        ProgressiveAudioCacheService.instance
            .getOrDownloadTrack(
              streamKey,
              entry.url,
              entry.contentLength,
            )
            .then((file) {
          if (file != null) {
            return EncryptedSmartCacheService.instance
                .saveEncryptedFromFile(smartKey, file);
          }
        }),
      );
      if (Platform.isIOS) {
        final proxyUri = await LocalHybridAudioProxy.instance.buildStreamUri(
          streamKey: streamKey,
          track: track,
          upstreamUrl: entry.url,
          contentLength: entry.contentLength,
          mimeType: entry.url.contains('mime=audio%2Fwebm') ||
                  entry.url.contains('mime=audio/webm')
              ? 'audio/webm'
              : 'audio/mp4',
          headers: directHeaders,
        );
        return HybridResolvedSource(
          proxyUri: proxyUri,
          source: 'YT_IOS_PROXY',
          resolvedMs: sw.elapsedMilliseconds,
        );
      }

      return HybridResolvedSource(
        url: entry.url,
        source: 'YT_ANDROID20_FULL',
        resolvedMs: sw.elapsedMilliseconds,
        headers: directHeaders,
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
