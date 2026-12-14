import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../models/music_models.dart';
import 'backup_stream_service.dart';
import 'dsp_service.dart';
import 'encrypted_smart_cache_service.dart';
import 'head_cache_service.dart';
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
  final int durationSeconds;
  final String? streamKey;

  const HybridResolvedSource({
    this.url,
    this.proxyUri,
    this.localFilePath,
    required this.source,
    required this.resolvedMs,
    this.headers,
    this.durationSeconds = 0,
    this.streamKey,
  });

  bool get isValid =>
      (localFilePath != null && localFilePath!.isNotEmpty) ||
      proxyUri != null ||
      (url != null && url!.isNotEmpty);
}

class HybridMusicResolver {
  @visibleForTesting
  static bool? debugIsIosOverride;

  @visibleForTesting
  static bool shouldPreferProgressiveOverHls({
    bool? isIosOverride,
    bool? dspActiveOverride,
  }) {
    final isIos = isIosOverride ?? debugIsIosOverride ?? Platform.isIOS;
    final dspActive =
        dspActiveOverride ?? DspService.instance.config.hasAnyActive;
    return isIos && dspActive;
  }

  static bool shouldProxyOnAndroid(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        !uri.hasAuthority ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    return !trimmed.toLowerCase().contains('.m3u8');
  }

  static Future<HybridResolvedSource?> resolve({
    required Track track,
    bool forceRefresh = false,
    bool preferMuxed = false,
    bool allowExplodeFallback = true,
    bool countForCircuit = true,
    CancelToken? cancelToken,
  }) async {
    final sw = Stopwatch()..start();

    if (!EncryptedSmartCacheService.instance.isInitialized ||
        !ProgressiveAudioCacheService.instance.isInitialized ||
        !HeadCacheService.isInitialized) {
      await Future.wait([
        EncryptedSmartCacheService.instance.init(),
        ProgressiveAudioCacheService.instance.init(),
        HeadCacheService.init(),
      ]);
      if (cancelToken?.isCancelled ?? false) return null;
    }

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
        final knownDur = cachedVid != null
            ? YoutubeStreamService.instance.getCachedDurationSecondsSync(cachedVid)
            : 0;
        sw.stop();
        return HybridResolvedSource(
          proxyUri: encUri,
          source: 'SMART_ENC_CACHE',
          resolvedMs: sw.elapsedMilliseconds,
          durationSeconds: knownDur,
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
          final knownDur = YoutubeStreamService.instance
              .getCachedDurationSecondsSync(cachedVid);
          sw.stop();
          return HybridResolvedSource(
            localFilePath: cachedFile.path,
            source: 'FILE_CACHE',
            resolvedMs: sw.elapsedMilliseconds,
            durationSeconds: knownDur,
          );
        }
      }
    }

    if (track.id.startsWith('sc-') || track.source == 'soundcloud') {
      final sc = await SoundCloudService.resolveStreamUrl(
        track,
        forceRefresh: forceRefresh,
      );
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
        final knownDur = vid != null
            ? YoutubeStreamService.instance.getCachedDurationSecondsSync(vid)
            : 0;
        sw.stop();
        return HybridResolvedSource(
          proxyUri: encUri,
          source: 'SMART_ENC_CACHE',
          resolvedMs: sw.elapsedMilliseconds,
          durationSeconds: knownDur,
        );
      }

      final cachedFile =
          ProgressiveAudioCacheService.instance.getCachedFileSync(streamKey);
      if (cachedFile != null) {
        unawaited(
          EncryptedSmartCacheService.instance
              .saveEncryptedFromFile(smartKey, cachedFile),
        );
        final knownDur = vid != null
            ? YoutubeStreamService.instance.getCachedDurationSecondsSync(vid)
            : 0;
        sw.stop();
        return HybridResolvedSource(
          localFilePath: cachedFile.path,
          source: 'FILE_CACHE',
          resolvedMs: sw.elapsedMilliseconds,
          durationSeconds: knownDur,
        );
      }
    }

    // Always resolve exact YouTube videoId first (never hijack onto random SoundCloud tracks)
    final preferProgressiveIosDsp = shouldPreferProgressiveOverHls();
    var rawEntry = await YoutubeStreamService.instance.resolveStreamEntry(
      track,
      forceRefresh: forceRefresh,
      preferMuxed: preferMuxed,
      allowExplodeFallback: allowExplodeFallback,
      countForCircuit: preferProgressiveIosDsp ? false : countForCircuit,
      requiredContainer: preferProgressiveIosDsp ? 'mp4' : null,
    );
    if (cancelToken?.isCancelled ?? false) return null;
    if (preferProgressiveIosDsp && (rawEntry == null || rawEntry.url.isEmpty)) {
      rawEntry = await YoutubeStreamService.instance.resolveStreamEntry(
        track,
        forceRefresh: forceRefresh,
        preferMuxed: preferMuxed,
        allowExplodeFallback: allowExplodeFallback,
        countForCircuit: countForCircuit,
        requiredContainer: null,
      );
      if (cancelToken?.isCancelled ?? false) return null;
    }
    final entry = rawEntry;

    if (entry == null || entry.url.isEmpty) {
      final backup = await BackupStreamService.resolveBackupStream(
        track,
        videoId: vid,
      );
      if (cancelToken?.isCancelled ?? false) return null;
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

    final isIos = debugIsIosOverride ?? Platform.isIOS;
    if (Platform.isAndroid || isIos) {
      sw.stop();
      final knownDur = YoutubeStreamService.instance.getCachedDurationSecondsSync(
        vid ?? streamKey,
      );
      final directHeaders = YoutubeStreamService.playbackHeadersForUrl(entry.url);
      final clientTag =
          (Uri.tryParse(entry.url)?.queryParameters['c'] ?? '').toUpperCase();
      final isHls =
          entry.container == 'm3u8' || entry.url.contains('.m3u8');
      if (isHls) {
        if (preferProgressiveIosDsp) {
          final backup = await BackupStreamService.resolveBackupStream(
            track,
            videoId: vid,
          );
          if (cancelToken?.isCancelled ?? false) return null;
          if (backup != null &&
              backup.proxyUri == null &&
              backup.url.isNotEmpty &&
              !backup.url.toLowerCase().contains('.m3u8')) {
            sw.stop();
            return HybridResolvedSource(
              url: backup.url,
              headers: backup.headers,
              source: 'BACKUP_${backup.source}',
              resolvedMs: sw.elapsedMilliseconds,
              durationSeconds: knownDur,
            );
          }
        }
        return HybridResolvedSource(
          url: entry.url,
          source: clientTag == 'IOS'
              ? 'YT_IOS_HLS'
              : (clientTag == 'VISIONOS' ? 'YT_VISIONOS_HLS' : 'YT_HLS'),
          resolvedMs: sw.elapsedMilliseconds,
          headers: directHeaders,
          durationSeconds: knownDur,
        );
      }

      if (!(cancelToken?.isCancelled ?? false)) {
        unawaited(
          Future<void>.delayed(const Duration(seconds: 2)).then((_) async {
            if (cancelToken?.isCancelled ?? false) return;
            final file = await ProgressiveAudioCacheService.instance
                .getOrDownloadTrack(
              streamKey,
              entry.url,
              entry.contentLength,
              container: entry.container,
              cancelToken: cancelToken,
              trackId: track.id,
            );
            if (file != null && !(cancelToken?.isCancelled ?? false)) {
              await EncryptedSmartCacheService.instance
                  .saveEncryptedFromFile(smartKey, file);
            }
          }),
        );
      }
      final mimeType = entry.container == 'webm' ||
              entry.url.contains('mime=audio%2Fwebm') ||
              entry.url.contains('mime=audio/webm')
          ? 'audio/webm'
          : 'audio/mp4';

      if (isIos) {
        if (cancelToken?.isCancelled ?? false) return null;
        final proxyUri = await LocalHybridAudioProxy.instance.buildStreamUri(
          streamKey: streamKey,
          track: track,
          upstreamUrl: entry.url,
          contentLength: entry.contentLength,
          mimeType: mimeType,
          headers: directHeaders,
        );
        return HybridResolvedSource(
          proxyUri: proxyUri,
          source: 'YT_IOS_PROXY',
          resolvedMs: sw.elapsedMilliseconds,
          durationSeconds: knownDur,
          streamKey: streamKey,
        );
      }

      // On Android, proxy adaptive URLs from non-full-session clients to prevent 40s 403 cutoffs.
      if (shouldProxyOnAndroid(entry.url)) {
        if (cancelToken?.isCancelled ?? false) return null;
        final proxyUri = await LocalHybridAudioProxy.instance.buildStreamUri(
          streamKey: streamKey,
          track: track,
          upstreamUrl: entry.url,
          contentLength: entry.contentLength,
          mimeType: mimeType,
          headers: directHeaders,
        );
        return HybridResolvedSource(
          proxyUri: proxyUri,
          source: 'YT_ANDROID_PROXY',
          resolvedMs: sw.elapsedMilliseconds,
          durationSeconds: knownDur,
          streamKey: streamKey,
        );
      }

      return HybridResolvedSource(
        url: entry.url,
        source: clientTag == 'VISIONOS'
            ? 'YT_VISIONOS_FULL'
            : (clientTag.isNotEmpty ? 'YT_${clientTag}_FULL' : 'YT_DIRECT'),
        resolvedMs: sw.elapsedMilliseconds,
        headers: directHeaders,
        durationSeconds: knownDur,
      );
    }

    final downloadedFile =
        await ProgressiveAudioCacheService.instance.getOrDownloadTrack(
      streamKey,
      entry.url,
      entry.contentLength,
      container: entry.container,
      cancelToken: cancelToken,
      trackId: track.id,
    );
    if (cancelToken?.isCancelled ?? false) return null;

    final knownDur = YoutubeStreamService.instance.getCachedDurationSecondsSync(
      vid ?? streamKey,
    );
    sw.stop();
    if (downloadedFile != null && downloadedFile.existsSync()) {
      return HybridResolvedSource(
        localFilePath: downloadedFile.path,
        source: 'PROGRESSIVE_FILE',
        resolvedMs: sw.elapsedMilliseconds,
        durationSeconds: knownDur,
      );
    }

    return HybridResolvedSource(
      url: entry.url,
      source: 'NETWORK_FALLBACK',
      resolvedMs: sw.elapsedMilliseconds,
      durationSeconds: knownDur,
      headers: const {
        'User-Agent': ProgressiveAudioCacheService.androidYoutubeUserAgent,
        'Accept': '*/*',
      },
    );
  }
}
