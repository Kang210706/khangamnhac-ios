import '../models/music_models.dart';

class HighResArtworkHelper {
  static String upgrade(String url, {int size = 1000}) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return kFallbackArtwork;

    if (trimmed.contains('lh3.googleusercontent.com') ||
        trimmed.contains('yt3.ggpht.com')) {
      final replacedWh = trimmed.replaceAllMapped(
        RegExp(r'=(?:w\d+-h\d+|s\d+)[^/?#]*'),
        (_) => '=w$size-h$size-l90-rj',
      );
      if (replacedWh != trimmed) return replacedWh;
      return '$trimmed=w$size-h$size-l90-rj';
    }

    if (trimmed.contains('i.ytimg.com/vi/') ||
        trimmed.contains('img.youtube.com/vi/')) {
      final noQuery = trimmed.split('?').first;
      final targetFile = size >= 480 ? 'maxresdefault.jpg' : 'sddefault.jpg';
      return noQuery.replaceAllMapped(
        RegExp(r'/(?:default|mqdefault|hqdefault|sddefault|hq720)\.jpg$'),
        (_) => '/$targetFile',
      );
    }

    if (trimmed.contains('mzstatic.com')) {
      return trimmed.replaceAllMapped(
        RegExp(r'/\d+x\d+bb\.'),
        (_) => '/${size}x${size}bb.',
      );
    }

    if (trimmed.contains('sndcdn.com')) {
      return trimmed
          .replaceAll(RegExp(r'-large\.'), '-t500x500.')
          .replaceAll(RegExp(r'-t\d+x\d+\.'), '-t500x500.');
    }

    return trimmed;
  }

  static List<String> fallbackChain(String resolvedUrl) {
    if (resolvedUrl.contains('maxresdefault.jpg')) {
      return [
        resolvedUrl.replaceFirst('maxresdefault.jpg', 'sddefault.jpg'),
        resolvedUrl.replaceFirst('maxresdefault.jpg', 'hqdefault.jpg'),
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
