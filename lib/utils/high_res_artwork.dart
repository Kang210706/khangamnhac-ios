import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/music_models.dart';

class HighResArtworkHelper {
  static final Map<String, String> _studioCoverCache = {};

  static Future<String?> resolveStudioCover(Track track, {int size = 1400}) async {
    final cached = _studioCoverCache[track.id];
    if (cached != null) return cached;

    final raw = track.artworkUrl.trim();
    if (raw.contains('mzstatic.com') || raw.contains('lh3.googleusercontent.com')) {
      final up = upgrade(raw, size: size);
      _studioCoverCache[track.id] = up;
      return up;
    }

    try {
      final q = '${track.title} ${track.artist}'.trim();
      if (q.isEmpty) return null;
      final uri = Uri.https('itunes.apple.com', '/search', {
        'term': q,
        'entity': 'song',
        'limit': '3',
      });
      final res = await http.get(uri).timeout(const Duration(milliseconds: 2500));
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      final results = (decoded is Map ? decoded['results'] : null) as List?;
      if (results == null || results.isEmpty) return null;
      for (final item in results) {
        if (item is! Map) continue;
        final art = (item['artworkUrl100'] ?? item['artworkUrl60'] ?? '').toString().trim();
        if (art.isEmpty) continue;
        final hiRes = upgrade(art, size: size);
        _studioCoverCache[track.id] = hiRes;
        if (_studioCoverCache.length > 200) {
          _studioCoverCache.remove(_studioCoverCache.keys.first);
        }
        return hiRes;
      }
    } catch (_) {}
    return null;
  }
  static String upgrade(String url, {int size = 1400}) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return kFallbackArtwork;

    if (trimmed.contains('lh3.googleusercontent.com') ||
        trimmed.contains('yt3.ggpht.com')) {
      final base = trimmed.split('?').first;
      final replacedWh = base.replaceAllMapped(
        RegExp(r'=(?:w\d+-h\d+|s\d+)[^/?#]*'),
        (_) => '=w$size-h$size-l95-rj',
      );
      if (replacedWh != base) return replacedWh;
      return '$base=w$size-h$size-l95-rj';
    }

    final ytWebp = RegExp(
      r'https?://i\d*\.ytimg\.com/vi_webp/([a-zA-Z0-9_-]{11})/[^/?#]+\.webp',
    ).firstMatch(trimmed);
    if (ytWebp != null) {
      final vid = ytWebp.group(1)!;
      final targetFile = size >= 300 ? 'maxresdefault.jpg' : 'sddefault.jpg';
      return 'https://i.ytimg.com/vi/$vid/$targetFile';
    }

    final ytImg = RegExp(
      r'https?://(?:i\d*\.ytimg\.com|img\.youtube\.com)/vi/([a-zA-Z0-9_-]{11})/[^/?#]+',
    ).firstMatch(trimmed);
    if (ytImg != null) {
      final vid = ytImg.group(1)!;
      final targetFile = size >= 300 ? 'maxresdefault.jpg' : 'sddefault.jpg';
      return 'https://i.ytimg.com/vi/$vid/$targetFile';
    }

    if (trimmed.contains('mzstatic.com')) {
      return trimmed.replaceAllMapped(
        RegExp(r'/\d+x\d+[a-z0-9-]*\.(?:jpg|jpeg|png|webp)', caseSensitive: false),
        (_) => '/${size}x${size}bb.jpg',
      );
    }

    if (trimmed.contains('sndcdn.com')) {
      return trimmed.replaceAll(
        RegExp(r'-(?:large|badge|small|tiny|mini|crop|t\d+x\d+)\.'),
        '-t1080x1080.',
      );
    }

    return trimmed;
  }

  static List<String> fallbackChain(String resolvedUrl) {
    if (resolvedUrl.contains('-t1080x1080.')) {
      return [
        resolvedUrl.replaceFirst('-t1080x1080.', '-t500x500.'),
        resolvedUrl.replaceFirst('-t1080x1080.', '-large.'),
      ];
    }
    if (resolvedUrl.contains('maxresdefault.jpg')) {
      return [
        resolvedUrl.replaceFirst('maxresdefault.jpg', 'hq720.jpg'),
        resolvedUrl.replaceFirst('maxresdefault.jpg', 'sddefault.jpg'),
        resolvedUrl.replaceFirst('maxresdefault.jpg', 'hqdefault.jpg'),
      ];
    }
    if (resolvedUrl.contains('hq720.jpg')) {
      return [
        resolvedUrl.replaceFirst('hq720.jpg', 'sddefault.jpg'),
        resolvedUrl.replaceFirst('hq720.jpg', 'hqdefault.jpg'),
      ];
    }
    if (resolvedUrl.contains('sddefault.jpg')) {
      return [resolvedUrl.replaceFirst('sddefault.jpg', 'hqdefault.jpg')];
    }
    return const [];
  }

  static String fallbackYoutubeThumb(String url) {
    if (url.contains('maxresdefault.jpg')) {
      return url.replaceFirst('maxresdefault.jpg', 'sddefault.jpg');
    }
    if (url.contains('sddefault.jpg')) {
      return url.replaceFirst('sddefault.jpg', 'hqdefault.jpg');
    }
    return kFallbackArtwork;
  }
}
