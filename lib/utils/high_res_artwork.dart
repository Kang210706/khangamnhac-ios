import '../models/music_models.dart';

class HighResArtworkHelper {
  static String upgrade(String url, {int size = 1080}) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return kFallbackArtwork;

    if (trimmed.contains('lh3.googleusercontent.com') ||
        trimmed.contains('yt3.ggpht.com')) {
      final replacedWh = trimmed.replaceAllMapped(
        RegExp(r'=w\d+-h\d+[^&\s]*'),
        (_) => '=w$size-h$size-l90-rj',
      );
      if (replacedWh != trimmed) return replacedWh;
      return trimmed.replaceAllMapped(
        RegExp(r'=s\d+[^&\s]*'),
        (_) => '=w$size-h$size-l90-rj',
      );
    }

    if (trimmed.contains('i.ytimg.com/vi/') ||
        trimmed.contains('img.youtube.com/vi/')) {
      final targetFile = size >= 720 ? 'maxresdefault.jpg' : 'sddefault.jpg';
      return trimmed.replaceAllMapped(
        RegExp(r'/(?:default|mqdefault|hqdefault|sddefault)\.jpg(?:\?.*)?$'),
        (_) => '/$targetFile',
      );
    }

    if (trimmed.contains('mzstatic.com')) {
      return trimmed.replaceAllMapped(
        RegExp(r'/\d+x\d+bb\.'),
        (_) => '/${size}x${size}bb.',
      );
    }

    return trimmed;
  }

  static String fallbackYoutubeThumb(String url) {
    if (url.contains('maxresdefault.jpg')) {
      return url.replaceFirst('maxresdefault.jpg', 'hqdefault.jpg');
    }
    if (url.contains('sddefault.jpg')) {
      return url.replaceFirst('sddefault.jpg', 'hqdefault.jpg');
    }
    return kFallbackArtwork;
  }
}
