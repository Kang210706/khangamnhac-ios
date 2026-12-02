import 'dart:async';
import '../models/music_models.dart';
import 'head_cache_service.dart';
import 'local_hybrid_audio_proxy.dart';
import 'offline_download_service.dart';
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
  }) async {
    final sw = Stopwatch()..start();

    if (!forceRefresh) {
      final localPath = OfflineDownloadService.getLocalPathIfExists(track.id);
      if (localPath != null) {
        sw.stop();
        return HybridResolvedSource(
          localFilePath: localPath,
          source: 'OFFLINE',
          resolvedMs: sw.elapsedMilliseconds,
        );
      }
    }

    final vid = await YoutubeStreamService.instance.resolveVideoId(track);
    final streamKey = vid ?? track.id;
    final hasHead = !forceRefresh && HeadCacheService.hasHeadSync(streamKey);

    final entry = await YoutubeStreamService.instance.resolveStreamEntry(
      track,
      forceRefresh: forceRefresh,
      preferMuxed: preferMuxed,
    );
    if (entry == null || entry.url.isEmpty) return null;

    final mimeType = entry.container == 'webm' ? 'audio/webm' : 'audio/mp4';
    final proxyUri = await LocalHybridAudioProxy.instance.buildStreamUri(
      streamKey: streamKey,
      track: track,
      upstreamUrl: entry.url,
      contentLength: entry.contentLength,
      mimeType: mimeType,
      headers: YoutubeStreamService.iosPlaybackHeaders,
    );

    sw.stop();
    return HybridResolvedSource(
      url: entry.url,
      proxyUri: proxyUri,
      source: hasHead ? 'HEAD_CACHE' : 'NETWORK',
      resolvedMs: sw.elapsedMilliseconds,
      headers: YoutubeStreamService.iosPlaybackHeaders,
    );
  }
}
