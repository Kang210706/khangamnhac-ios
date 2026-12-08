import 'dart:async';
import '../models/music_models.dart';
import 'fast_stream_resolver.dart';
import 'soundcloud_service.dart';

class BackupResolvedStream {
  final String url;
  final String source;
  final Map<String, String>? headers;

  const BackupResolvedStream({
    required this.url,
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

    if (videoId != null && videoId.length == 11) {
      try {
        final proxy = await FastStreamResolver.resolveProxyFallback(videoId);
        if (proxy != null && proxy.url.isNotEmpty) {
          return BackupResolvedStream(url: proxy.url, source: proxy.source);
        }
      } catch (_) {}
    }

    try {
      final scStream = await SoundCloudService.resolveStreamUrl(track);
      if (scStream != null && scStream.url.isNotEmpty) {
        return BackupResolvedStream(
          url: scStream.url,
          source: 'SOUNDCLOUD_BACKUP',
          headers: scStream.headers,
        );
      }
    } catch (_) {}

    return null;
  }
}
