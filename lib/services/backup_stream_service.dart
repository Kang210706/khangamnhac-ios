import 'dart:async';
import '../models/music_models.dart';
import 'fast_stream_resolver.dart';
import 'soundcloud_service.dart';
import 'youtube_stream_service.dart';

class BackupResolvedStream {
  final String url;
  final Uri? proxyUri;
  final String source;
  final Map<String, String>? headers;

  const BackupResolvedStream({
    required this.url,
    this.proxyUri,
    required this.source,
    this.headers,
  });
}

class BackupStreamService {
  static bool enabled = true;

  static Future<BackupResolvedStream?> resolveBackupStream(
    Track track, {
    String? videoId,
  }) async {
    if (!enabled) return null;

    bool triedSoundCloud = false;
    // 1. Try SoundCloud CDN first when YouTube circuit breaker is tripped (sub-400ms fast path)
    if (YoutubeStreamService.instance.isYtCircuitOpen) {
      triedSoundCloud = true;
      try {
        final scStream = await SoundCloudService.resolveStreamUrl(track);
        if (scStream != null && (scStream.url.isNotEmpty || scStream.proxyUri != null)) {
          return BackupResolvedStream(
            url: scStream.url,
            proxyUri: scStream.proxyUri,
            source: scStream.proxyUri != null ? 'SOUNDCLOUD_HLS_PROXY' : 'SOUNDCLOUD_CDN',
            headers: scStream.headers,
          );
        }
      } catch (_) {}
    }

    if (videoId != null && videoId.length == 11) {
      try {
        final proxy = await FastStreamResolver.resolveProxyFallback(videoId);
        if (proxy != null && proxy.url.isNotEmpty) {
          return BackupResolvedStream(url: proxy.url, source: proxy.source);
        }
      } catch (_) {}
    }

    if (!triedSoundCloud) {
      try {
        final scStream = await SoundCloudService.resolveStreamUrl(track);
        if (scStream != null && (scStream.url.isNotEmpty || scStream.proxyUri != null)) {
          return BackupResolvedStream(
            url: scStream.url,
            proxyUri: scStream.proxyUri,
            source: scStream.proxyUri != null ? 'SOUNDCLOUD_HLS_PROXY' : 'SOUNDCLOUD_CDN',
            headers: scStream.headers,
          );
        }
      } catch (_) {}
    }

    return null;
  }
}
