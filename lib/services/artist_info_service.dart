import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import '../models/music_models.dart';
import '../utils/high_res_artwork.dart';
import '../utils/search_matcher.dart';
import 'youtube_stream_service.dart';

class TrackArtistDetails {
  final String artistName;
  final String artistBanner;
  final String subscriberCount;
  final String publishDate;
  final int viewCount;
  final String description;

  const TrackArtistDetails({
    required this.artistName,
    this.artistBanner = '',
    this.subscriberCount = '',
    this.publishDate = '',
    this.viewCount = 0,
    this.description = '',
  });
}

class ArtistInfoService {
  static final Map<String, TrackArtistDetails> _cache = {};
  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 6),
      validateStatus: (s) => s != null && s < 500,
    ),
  );

  static bool doesChannelMatchTrackArtist(
    String channelAuthor,
    String trackArtist,
  ) {
    String clean(String s) => SearchMatcher.removeVietnameseDiacritics(
          s
              .toLowerCase()
              .replaceAll(RegExp(r'\s*-\s*topic$', caseSensitive: false), '')
              .replaceAll(RegExp(r'\bofficial\b', caseSensitive: false), '')
              .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' '),
        ).replaceAll(RegExp(r'\s+'), ' ').trim();

    final cNorm = clean(channelAuthor);
    final primaryArtist = trackArtist
        .split(RegExp(r'[,&•|/]|\s+(?:feat\.?|ft\.?|x|with)\s+',
            caseSensitive: false))
        .first
        .trim();
    final aNorm = clean(primaryArtist.isNotEmpty ? primaryArtist : trackArtist);
    if (cNorm.isEmpty || aNorm.isEmpty) return false;
    if (cNorm == aNorm || cNorm.contains(aNorm) || aNorm.contains(cNorm)) {
      return true;
    }
    final cCompact = cNorm.replaceAll(' ', '');
    final aCompact = aNorm.replaceAll(' ', '');
    return cCompact.contains(aCompact) || aCompact.contains(cCompact);
  }

  static Future<TrackArtistDetails> getTrackDetails(Track track) async {
    final cached = _cache[track.id];
    if (cached != null) return cached;

    final yt = YoutubeExplode();
    try {
      var videoId = YoutubeStreamService.instance.getCachedVideoIdSync(track);
      videoId ??= await YoutubeStreamService.instance
          .resolveVideoId(track)
          .timeout(const Duration(seconds: 6), onTimeout: () => null);

      String artistName = track.artist;
      String artistBanner = '';
      String subscriberCount = '';
      String publishDate = '';
      int viewCount = track.plays ?? 0;
      String description = '';

      if (videoId != null && videoId.length == 11) {
        try {
          final video = await yt.videos
              .get(videoId)
              .timeout(const Duration(seconds: 6));
          viewCount = video.engagement.viewCount;
          description = video.description;
          if (video.publishDate != null) {
            final d = video.publishDate!;
            publishDate =
                '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
          }

          final rawAuthor = video.author
              .replaceAll(RegExp(r'\s*-\s*topic$', caseSensitive: false), '')
              .trim();
          final matchesArtist =
              doesChannelMatchTrackArtist(rawAuthor, track.artist);

          if (matchesArtist) {
            try {
              final channel = await yt.channels
                  .get(video.channelId)
                  .timeout(const Duration(seconds: 5));
              final chTitle = channel.title
                  .replaceAll(RegExp(r'\s*-\s*topic$', caseSensitive: false), '')
                  .trim();
              if (chTitle.isNotEmpty &&
                  doesChannelMatchTrackArtist(chTitle, track.artist)) {
                artistName = chTitle;
                if (channel.logoUrl.isNotEmpty) {
                  artistBanner = HighResArtworkHelper.upgrade(
                    channel.logoUrl,
                    size: 600,
                  );
                } else if (channel.bannerUrl.isNotEmpty) {
                  artistBanner = channel.bannerUrl;
                }
                final subs = channel.subscribersCount;
                if (subs != null && subs > 0) {
                  subscriberCount = _formatSubscribers(subs);
                }
              }
            } catch (_) {}
          }
        } catch (_) {}
      }

      if (artistBanner.isEmpty) {
        final verified = await _resolveVerifiedArtistFallback(track);
        if (verified != null) {
          if (verified.artistName.isNotEmpty) artistName = verified.artistName;
          if (verified.artistBanner.isNotEmpty) {
            artistBanner = verified.artistBanner;
          }
        }
      }

      final result = TrackArtistDetails(
        artistName: artistName.isNotEmpty ? artistName : track.artist,
        artistBanner: artistBanner,
        subscriberCount: subscriberCount,
        publishDate: publishDate,
        viewCount: viewCount,
        description: description,
      );
      _cache[track.id] = result;
      return result;
    } catch (_) {
      return TrackArtistDetails(artistName: track.artist);
    } finally {
      yt.close();
    }
  }

  static Future<({String artistName, String artistBanner})?>
      _resolveVerifiedArtistFallback(Track track) async {
    final primaryArtist = track.artist
        .split(RegExp(r'[,&•|/]|\s+(?:feat\.?|ft\.?|x|with)\s+',
            caseSensitive: false))
        .first
        .trim();
    if (primaryArtist.isEmpty) return null;
    for (final country in const ['VN', 'US']) {
      try {
        final res = await _dio.get<dynamic>(
          'https://itunes.apple.com/search',
          queryParameters: {
            'term': primaryArtist,
            'entity': 'song',
            'limit': 5,
            'country': country,
          },
        );
        if (res.statusCode != 200) continue;
        final data = res.data is String ? jsonDecode(res.data as String) : res.data;
        final items =
            (data is Map ? data['results'] as List? : null) ?? const [];
        for (final it in items.whereType<Map>()) {
          final itArtist = (it['artistName'] ?? '').toString().trim();
          final art = (it['artworkUrl100'] ?? '').toString().trim();
          if (art.isNotEmpty &&
              doesChannelMatchTrackArtist(itArtist, primaryArtist)) {
            return (
              artistName: itArtist,
              artistBanner: HighResArtworkHelper.upgrade(art, size: 600),
            );
          }
        }
      } catch (_) {}
    }
    return null;
  }

  static String _formatSubscribers(int count) {
    if (count >= 1000000) {
      return '${(count / 1000000).toStringAsFixed(1)}M người đăng ký';
    }
    if (count >= 1000) {
      return '${(count / 1000).toStringAsFixed(1)}K người đăng ký';
    }
    return '$count người đăng ký';
  }
}
