import '../models/music_models.dart';

class ThumbnailHelper {
  static String getHighResUrl(String url, {bool isBanner = false}) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return kFallbackArtwork;

    if (trimmed.contains('lh3.googleusercontent.com') ||
        trimmed.contains('yt3.ggpht.com')) {
      final target = isBanner ? '=w1200-h1200-l90-rj' : '=w544-h544-l90-rj';
      if (RegExp(r'=w\d+-h\d+[^&\s]*').hasMatch(trimmed)) {
        return trimmed.replaceAllMapped(
          RegExp(r'=w\d+-h\d+[^&\s]*'),
          (_) => target,
        );
      }
      if (RegExp(r'=s\d+[^&\s]*').hasMatch(trimmed)) {
        return trimmed.replaceAllMapped(
          RegExp(r'=s\d+[^&\s]*'),
          (_) => target,
        );
      }
      return '$trimmed$target';
    }

    if (trimmed.contains('i.ytimg.com')) {
      if (isBanner) {
        return trimmed.replaceAllMapped(
          RegExp(r'/(?:default|mqdefault|hqdefault|sddefault)\.jpg'),
          (_) => '/maxresdefault.jpg',
        );
      }
      return trimmed.replaceAllMapped(
        RegExp(r'/(?:default|mqdefault)\.jpg'),
        (_) => '/hqdefault.jpg',
      );
    }

    if (trimmed.contains('mzstatic.com')) {
      final px = isBanner ? 1200 : 600;
      return trimmed.replaceAllMapped(
        RegExp(r'/\d+x\d+bb\.'),
        (_) => '/${px}x${px}bb.',
      );
    }

    return trimmed;
  }

  static String? getFallbackUrl(String url) {
    if (url.contains('/maxresdefault.jpg')) {
      return url.replaceFirst('/maxresdefault.jpg', '/sddefault.jpg');
    }
    if (url.contains('/sddefault.jpg')) {
      return url.replaceFirst('/sddefault.jpg', '/hqdefault.jpg');
    }
    return null;
  }
}
