import 'dart:math' as math;
import 'package:dio/dio.dart';
import '../models/music_models.dart';
import '../utils/strict_official_track_filter.dart';
import 'artist_era_graph.dart';
import 'hive_cache_service.dart';
import 'youtube_stream_service.dart';

class SearchResponse {
  final List<Track> tracks;
  final List<ArtistSearchResult> artists;
  final List<AlbumSummary> albums;
  final List<Playlist> playlists;

  const SearchResponse({
    required this.tracks,
    required this.artists,
    this.albums = const [],
    this.playlists = const [],
  });
}

class _ScoredCandidate {
  final Track track;
  final int viewCount;
  final bool isOfficialChannel;
  final bool isLive;
  final int score;

  const _ScoredCandidate({
    required this.track,
    required this.viewCount,
    required this.isOfficialChannel,
    required this.isLive,
    required this.score,
  });
}

class MusicApiService {
  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: const Duration(seconds: 4),
    ),
  );

  static final RegExp _vietnameseRegex = RegExp(
    r'[àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ]',
    caseSensitive: false,
  );
  static final RegExp _nonVnScriptRegex = RegExp(
    r'[\u0400-\u04FF\u0900-\u097F\u0600-\u06FF\uAC00-\uD7AF\u3040-\u30FF\u4E00-\u9FFF]',
  );

  static const List<String> _popularVPopArtists = [
    'sơn tùng',
    'm-tp',
    'hieuthuhai',
    'wren evans',
    'tlinh',
    'hoàng thùy linh',
    'bích phương',
    'erik',
    'đức phúc',
    'vũ.',
    'đen',
    'phương mỹ chi',
    'trúc nhân',
    'hòa minzy',
    'mỹ tâm',
    'karik',
    'binz',
    'justatee',
    'rhyder',
    'quang hùng',
    'negav',
    'dương domic',
    'mono',
    'amee',
    'chi pu',
    'tăng duy tân',
    'phan mạnh quỳnh',
    'hà anh tuấn',
    'soobin',
    'low g',
    'mck',
    'obito',
    'grey d',
    'bùi anh tuấn',
    'khắc việt',
    'noo phước thịnh',
    'đông nhi',
    'bảo anh',
    'trịnh thăng bình',
    'văn mai hương',
    'hương tràm',
    'min',
    'da lab',
    'ngọt',
    'cá hồi hoang',
    'chillies',
  ];

  static const List<String> _nonVnBlocked = [
    'taeyeon',
    'uprize',
    'mariah carey',
    'blackpink',
    'bts',
    'newjeans',
    'aespa',
    'taylor swift',
    'bruno mars',
    'rosé',
    'jennie',
  ];

  static const List<String> _junkVideoMarkers = [
    '#shorts',
    'shorts',
    'reaction',
    'review',
    'unboxing',
    'behind the scenes',
    'interview',
    'phỏng vấn',
    'livestream',
    'teaser',
    'trailer',
    'tiktok compilation',
    'karaoke',
    'beat chuẩn',
  ];

  static final RegExp _noisyTitleSuffixRegex = RegExp(
    r'\s*(?:\||-|–)?\s*(?:\(|\[)?(?:official\s*(?:music\s*)?(?:video|mv|audio|lyric(?:s)?(?:\s*video)?)|lyrics?\s*video|mv\s*official|audio\s*official|visualizer|hd|4k)(?:\)|\])?',
    caseSensitive: false,
  );

  static final RegExp _variantTagRegex = RegExp(
    r'\b(remix|lofi|lo-fi|acoustic|live|cover|speed\s*up|sped\s*up|mashup|nightcore|slowed|reverb|instrumental|beat)\b',
    caseSensitive: false,
  );

  static String _cleanTrackTitle(String raw) {
    var cleaned = raw.replaceAll(_noisyTitleSuffixRegex, '').trim();
    cleaned = cleaned.replaceAll(RegExp(r'[\|\-–]\s*$'), '').trim();
    return cleaned.isNotEmpty ? cleaned : raw.trim();
  }

  static String _stripVietnameseDiacritics(String input) {
    const src =
        'àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ'
        'ÀÁẠẢÃÂẦẤẬẨẪĂẰẮẶẲẴÈÉẸẺẼÊỀẾỆỂỄÌÍỊỈĨÒÓỌỎÕÔỒỐỘỔỖƠỜỚỢỞỠÙÚỤỦŨƯỪỨỰỬỮỲÝỴỶỸĐ';
    const dst =
        'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd'
        'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd';
    final buf = StringBuffer();
    for (int i = 0; i < input.length; i++) {
      final idx = src.indexOf(input[i]);
      buf.write(idx >= 0 ? dst[idx] : input[i]);
    }
    return buf.toString();
  }

  static String _normalizeSongBaseKey(String title) {
    var s = _stripVietnameseDiacritics(_cleanTrackTitle(title).toLowerCase());
    s = s.replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' ');
    s = s.replaceAll(_variantTagRegex, ' ');
    s = s.replaceAll(RegExp(r'\b(feat|ft|prod|ver|version)\b\.?'), ' ');
    s = s.replaceAll(RegExp(r'[^a-z0-9\s]'), ' ');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return s;
  }

  static String _upgradeMusicArtworkUrl(String url) {
    if (url.isEmpty) return kFallbackArtwork;
    if (url.contains('lh3.googleusercontent.com') ||
        url.contains('yt3.ggpht.com')) {
      return url.replaceAllMapped(
        RegExp(r'=w\d+-h\d+[^&\s]*'),
        (_) => '=w544-h544-l90-rj',
      );
    }
    return url;
  }

  static String upgradeArtwork(String url, {int size = 600}) {
    if (url.isEmpty) return kFallbackArtwork;
    return url.replaceAllMapped(
      RegExp(r'/\d+x\d+bb\.'),
      (_) => '/${size}x${size}bb.',
    );
  }

  static bool _isStrictVn(Track t) {
    final text = '${t.title} ${t.artist}';
    final lower = text.toLowerCase();
    if (_nonVnScriptRegex.hasMatch(text)) return false;
    if (_nonVnBlocked.any((b) => lower.contains(b))) return false;
    if (_vietnameseRegex.hasMatch(text)) return true;
    return _popularVPopArtists.any((a) => lower.contains(a));
  }

  static String cleanTrackTitle(String raw) => _cleanTrackTitle(raw);

  static String normalizeSongBaseKey(String title) =>
      _normalizeSongBaseKey(title);

  static String upgradeMusicArtworkUrl(String url) =>
      _upgradeMusicArtworkUrl(url);

  static Future<List<Track>> searchYouTubeMusicTracks(String query) async {
    final scored = await _searchYouTubeMusicSongs(
      query,
      artistPlayCounts: const {},
      playedTrackIds: const {},
      playedBaseKeys: const {},
      preferredGenres: const {},
      prefersVietnamese: true,
    );
    return scored.map((c) => c.track).toList();
  }

  static Future<List<AlbumSummary>> getHomeNewReleaseAlbums() =>
      _searchAlbumsInnerTube('Album V-Pop mới nhất');

  static Future<List<Track>> _fetchVnYouTubeMusicChartTracks() async {
    try {
      final res = await _dio.post<dynamic>(
        'https://music.youtube.com/youtubei/v1/browse?prettyPrint=false',
        options: Options(
          headers: const {
            'Content-Type': 'application/json',
            'Origin': 'https://music.youtube.com',
            'Referer': 'https://music.youtube.com/',
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36',
          },
          receiveTimeout: const Duration(seconds: 5),
        ),
        data: {
          'context': {
            'client': {
              'clientName': 'WEB_REMIX',
              'clientVersion': '1.20240724.01.00',
              'hl': 'vi',
              'gl': 'VN',
            },
          },
          'browseId': 'FEmusic_charts',
          'params': 'ggMGCgJWThAA',
        },
      );

      final root = res.data;
      if (root is Map) {
        final tracks = <Track>[];
        final seenIds = <String>{};

        String readRuns(dynamic obj) {
          if (obj is! Map) return '';
          final runs = obj['runs'];
          if (runs is List) {
            return runs.map((r) => (r['text'] ?? '').toString()).join().trim();
          }
          return (obj['simpleText'] ?? '').toString().trim();
        }

        void walk(dynamic node) {
          if (node is List) {
            for (final item in node) {
              walk(item);
            }
            return;
          }
          if (node is! Map) return;
          final item = node['musicResponsiveListItemRenderer'];
          if (item is Map) {
            String videoId =
                (item['playlistItemData']?['videoId'] ?? '').toString();
            if (videoId.isEmpty) {
              videoId = (item['overlay']?['musicItemThumbnailOverlayRenderer']
                          ?['content']?['musicPlayButtonRenderer']
                          ?['playNavigationEndpoint']?['watchEndpoint']
                          ?['videoId'] ??
                      '')
                  .toString();
            }
            if (videoId.length == 11 && !seenIds.contains(videoId)) {
              final cols = item['flexColumns'];
              String rawTitle = '';
              String artist = '';
              int duration = 0;
              if (cols is List && cols.isNotEmpty) {
                rawTitle = readRuns(
                  cols[0]?['musicResponsiveListItemFlexColumnRenderer']?['text'],
                );
                if (cols.length > 1) {
                  final subText = readRuns(
                    cols[1]?['musicResponsiveListItemFlexColumnRenderer']
                        ?['text'],
                  );
                  final parts = subText
                      .split('•')
                      .map((p) => p.trim())
                      .where((p) => p.isNotEmpty)
                      .toList();
                  if (parts.isNotEmpty) artist = parts.first;
                  for (final part in parts.skip(1)) {
                    if (RegExp(r'^\d{1,2}:\d{2}(?::\d{2})?$').hasMatch(part)) {
                      duration = _parseDurationText(part);
                    }
                  }
                }
              }
              final thumbs = item['thumbnail']?['musicThumbnailRenderer']
                  ?['thumbnail']?['thumbnails'];
              String thumbUrl =
                  'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';
              if (thumbs is List && thumbs.isNotEmpty && thumbs.last is Map) {
                final rawThumb = (thumbs.last['url'] ?? '').toString();
                if (rawThumb.startsWith('http')) {
                  thumbUrl = _upgradeMusicArtworkUrl(rawThumb);
                }
              }
              final cleanTitle = _cleanTrackTitle(rawTitle);
              if (cleanTitle.isNotEmpty) {
                final candidate = Track(
                  id: videoId,
                  title: cleanTitle,
                  artist: artist.isNotEmpty ? artist : 'YouTube Music',
                  album: 'Top Thịnh Hành Việt Nam',
                  artworkUrl: thumbUrl,
                  duration: duration,
                );
                if (_isStrictVn(candidate)) {
                  seenIds.add(videoId);
                  tracks.add(candidate);
                }
              }
            }
            return;
          }
          for (final v in node.values) {
            if (v is Map || v is List) walk(v);
          }
        }

        walk(root['contents']);
        if (tracks.isNotEmpty) return tracks.take(25).toList();
      }
    } catch (_) {}
    return const [];
  }

  static bool _isCleanTrendingVPop(Track t) {
    if (!_isStrictVn(t)) return false;
    if (t.duration > 0 && (t.duration < 120 || t.duration > 360)) {
      return false;
    }
    return StrictOfficialTrackFilter.isOfficialStudioTrack(t);
  }

  static Future<List<Playlist>> getHomeShelves() async {
    final results = await Future.wait([
      _fetchVnYouTubeMusicChartTracks(),
      searchYouTubeMusicTracks('Top 50 Nhạc Việt Mới Nhất Thịnh Hành'),
      searchYouTubeMusicTracks('V-Pop Thịnh Hành Việt Nam'),
      searchYouTubeMusicTracks('Sơn Tùng M-TP SOOBIN HIEUTHUHAI Vũ.'),
      searchYouTubeMusicTracks('Wren Evans tlinh Quang Hùng MasterD Phương Mỹ Chi'),
      searchYouTubeMusicTracks('V-Pop Ballad Indie Việt nổi bật'),
    ]);

    final chartTracks = results[0].where(_isCleanTrendingVPop).toList();
    final desktopPool = [
      ...results[1],
      ...results[2],
      ...results[3],
      ...results[4],
    ].where(_isCleanTrendingVPop).toList();
    final balladIndieRaw = results[5];

    final vnMerged = <Track>[];
    final seenVn = <String>{};
    for (final t in [...desktopPool, ...chartTracks]) {
      final key = _normalizeSongBaseKey(t.title);
      if (seenVn.add(t.id) && (key.isEmpty || seenVn.add('k:$key'))) {
        vnMerged.add(t);
      }
      if (vnMerged.length >= 25) break;
    }

    final vnTracks = vnMerged.isNotEmpty ? vnMerged : _fallbackVPopTracks;
    final cleanIndie = balladIndieRaw.where(_isCleanTrendingVPop).toList();
    final indieTracks =
        cleanIndie.isNotEmpty ? cleanIndie : _fallbackVPopTracks;

    return [
      Playlist(
        id: 'rss-vn-songs',
        name: 'Top Thịnh Hành Việt Nam',
        description:
            'Bảng xếp hạng ca khúc V-Pop & nhạc Việt thịnh hành nhất hiện nay.',
        owner: 'Khang Music',
        artworkUrl: vnTracks.first.artworkUrl,
        tracks: vnTracks,
        type: 'playlist',
      ),
      Playlist(
        id: 'rss-us-songs',
        name: 'V-Pop Ballad & Indie Việt Nổi Bật',
        description:
            'Tuyển tập Ballad & Indie Việt được yêu thích và nghe nhiều nhất.',
        owner: 'Khang Music',
        artworkUrl: indieTracks.first.artworkUrl,
        tracks: indieTracks,
        type: 'playlist',
      ),
    ];
  }

  static Future<List<String>> fetchAutocompleteSuggestions(
    String query, {
    List<String> localHistory = const [],
    List<Track> likedSongs = const [],
    List<Track> recentHistory = const [],
    List<String> topArtists = const [],
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final qLower = trimmed.toLowerCase();
    final qNorm = _stripVietnameseDiacritics(qLower);

    final merged = <String>[];
    final seen = <String>{};

    void addCandidate(String s) {
      final clean = s.trim();
      final key = _stripVietnameseDiacritics(clean.toLowerCase());
      if (clean.isEmpty || seen.contains(key)) return;
      seen.add(key);
      merged.add(clean);
    }

    for (final h in localHistory) {
      final hNorm = _stripVietnameseDiacritics(h.toLowerCase());
      if (hNorm.startsWith(qNorm) || hNorm.contains(qNorm)) {
        addCandidate(h);
      }
    }

    for (final artist in topArtists.take(3)) {
      final aClean = artist.trim();
      if (aClean.isEmpty) continue;
      final aLower = aClean.toLowerCase();
      if (!qLower.contains(aLower)) {
        addCandidate('$trimmed $aClean');
      }
    }

    for (final t in [...likedSongs, ...recentHistory]) {
      final tNorm = _stripVietnameseDiacritics(t.title.toLowerCase());
      final aNorm = _stripVietnameseDiacritics(t.artist.toLowerCase());
      if (tNorm.contains(qNorm)) {
        addCandidate('${t.title} ${t.artist.split(',').first.trim()}');
      }
      if (aNorm.contains(qNorm)) {
        addCandidate(t.artist);
      }
    }

    try {
      final res = await _dio.post<dynamic>(
        'https://music.youtube.com/youtubei/v1/music/get_search_suggestions?prettyPrint=false',
        options: Options(
          headers: const {
            'Content-Type': 'application/json',
            'Origin': 'https://music.youtube.com',
            'Referer': 'https://music.youtube.com/',
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36',
          },
          receiveTimeout: const Duration(milliseconds: 1800),
        ),
        data: {
          'context': {
            'client': {
              'clientName': 'WEB_REMIX',
              'clientVersion': '1.20240724.01.00',
              'hl': 'vi',
              'gl': 'VN',
            },
          },
          'input': trimmed,
        },
      );

      final root = res.data;
      if (root is Map) {
        void walk(dynamic node) {
          if (node is List) {
            for (final item in node) {
              walk(item);
            }
            return;
          }
          if (node is! Map) return;
          final ssr = node['searchSuggestionRenderer'] ??
              node['historySuggestionRenderer'];
          if (ssr is Map) {
            final runs = ssr['suggestion']?['runs'];
            if (runs is List) {
              final text =
                  runs.map((r) => (r['text'] ?? '').toString()).join().trim();
              addCandidate(text);
            }
            return;
          }
          for (final v in node.values) {
            if (v is Map || v is List) walk(v);
          }
        }

        walk(root['contents']);
      }
    } catch (_) {}

    return merged.take(8).toList();
  }

  static int _parseDurationText(String text) {
    final parts = text.trim().split(':').map((p) => int.tryParse(p) ?? 0).toList();
    if (parts.length == 2) return parts[0] * 60 + parts[1];
    if (parts.length == 3) return parts[0] * 3600 + parts[1] * 60 + parts[2];
    return 0;
  }

  static int _parseViewCount(String text) {
    final lower = text.toLowerCase().replaceAll(',', '.');
    final m = RegExp(
      r'(\d+(?:\.\d+)?)\s*(tr|triệu|nghìn|ngàn|tỷ|[kmbnt])?',
    ).firstMatch(lower);
    if (m == null) return 0;
    final numVal = double.tryParse(m.group(1) ?? '0') ?? 0;
    final unit = m.group(2) ?? '';
    if (unit == 'k' || unit == 'n' || unit == 'nghìn' || unit == 'ngàn') {
      return (numVal * 1000).round();
    }
    if (unit == 'm' || unit == 'tr' || unit == 'triệu') {
      return (numVal * 1000000).round();
    }
    if (unit == 'b' || unit == 't' || unit == 'tỷ') {
      return (numVal * 1000000000).round();
    }
    return numVal.round();
  }

  static Future<List<_ScoredCandidate>> _searchInnerTubeFast(
    String query, {
    required Set<String> preferredArtists,
    required bool prefersVietnamese,
  }) async {
    try {
      final res = await _dio.post<dynamic>(
        'https://www.youtube.com/youtubei/v1/search?prettyPrint=false',
        options: Options(
          headers: const {
            'Content-Type': 'application/json',
            'User-Agent':
                'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1',
          },
        ),
        data: {
          'context': {
            'client': {
              'clientName': 'WEB',
              'clientVersion': '2.20240726.00.00',
              'hl': 'vi',
              'gl': 'VN',
            },
          },
          'query': query,
        },
      );

      final root = res.data;
      if (root is! Map) return const [];
      final candidates = <_ScoredCandidate>[];
      final queryLower = query.toLowerCase();

      void walk(dynamic node) {
        if (node is List) {
          for (final child in node) {
            walk(child);
          }
          return;
        }
        if (node is! Map) return;
        final vr = node['videoRenderer'];
        if (vr is Map) {
          final videoId = (vr['videoId'] ?? '').toString();
          if (videoId.length == 11) {
            String title = '';
            final titleRuns = vr['title']?['runs'];
            if (titleRuns is List && titleRuns.isNotEmpty) {
              title = titleRuns.map((r) => (r['text'] ?? '').toString()).join();
            }
            String author = '';
            final ownerRuns = vr['ownerText']?['runs'];
            if (ownerRuns is List && ownerRuns.isNotEmpty) {
              author = ownerRuns.map((r) => (r['text'] ?? '').toString()).join();
            }
            final lengthText =
                (vr['lengthText']?['simpleText'] ?? '').toString();
            final duration = _parseDurationText(lengthText);
            final isLive = lengthText.isEmpty;
            final viewText =
                (vr['viewCountText']?['simpleText'] ?? '').toString();
            final viewCount = _parseViewCount(viewText);

            final thumbs = vr['thumbnail']?['thumbnails'];
            String thumbUrl = 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';
            if (thumbs is List && thumbs.isNotEmpty && thumbs.last is Map) {
              final rawThumb = (thumbs.last['url'] ?? '').toString();
              if (rawThumb.startsWith('http')) thumbUrl = rawThumb;
            }

            final badges = vr['ownerBadges'];
            bool verified = false;
            if (badges is List) {
              verified = badges.any(
                (b) => b.toString().toLowerCase().contains('verified') ||
                    b.toString().toLowerCase().contains('artist'),
              );
            }
            final authorLower = author.toLowerCase();
            final isOfficialChannel = verified ||
                authorLower.contains('- topic') ||
                authorLower.contains('official') ||
                authorLower.contains('vevo');

            final cleanArtist = author.replaceAll(' - Topic', '').trim();
            final track = Track(
              id: videoId,
              title: title.trim(),
              artist: cleanArtist.isNotEmpty ? cleanArtist : 'YouTube Music',
              album: 'YouTube Music',
              artworkUrl: thumbUrl,
              duration: duration,
            );

            final score = _computeSmartScore(
              track: track,
              queryLower: queryLower,
              viewCount: viewCount,
              isOfficialChannel: isOfficialChannel,
              isLive: isLive,
              preferredArtists: preferredArtists,
              prefersVietnamese: prefersVietnamese,
            );

            if (score > -50 && track.title.isNotEmpty) {
              candidates.add(
                _ScoredCandidate(
                  track: track,
                  viewCount: viewCount,
                  isOfficialChannel: isOfficialChannel,
                  isLive: isLive,
                  score: score,
                ),
              );
            }
          }
          return;
        }
        for (final v in node.values) {
          if (v is Map || v is List) walk(v);
        }
      }

      walk(root['contents']);
      candidates.sort((a, b) => b.score.compareTo(a.score));
      return candidates;
    } catch (_) {
      return const [];
    }
  }

  static int _computeSmartScore({
    required Track track,
    required String queryLower,
    required int viewCount,
    required bool isOfficialChannel,
    required bool isLive,
    required Set<String> preferredArtists,
    required bool prefersVietnamese,
  }) {
    final titleLower = track.title.toLowerCase();
    final artistLower = track.artist.toLowerCase();

    if (isLive ||
        (track.duration > 0 && track.duration < 60) ||
        track.duration > 900 ||
        _junkVideoMarkers.any((m) => titleLower.contains(m))) {
      return -100;
    }

    int score = 0;

    if (titleLower == queryLower) score += 60;
    if (titleLower.startsWith(queryLower)) score += 35;
    if (titleLower.contains(queryLower)) score += 25;
    if (artistLower.contains(queryLower)) score += 20;

    if (isOfficialChannel ||
        titleLower.contains('official audio') ||
        titleLower.contains('official mv') ||
        titleLower.contains('official music video') ||
        titleLower.contains('lyrics')) {
      score += 50;
    }

    final primaryArtist = track.artist.split(',').first.trim().toLowerCase();
    if (preferredArtists.contains(primaryArtist) ||
        (prefersVietnamese && _vietnameseRegex.hasMatch(track.title))) {
      score += 30;
    }

    if (viewCount >= 100000 && track.duration >= 90 && track.duration <= 420) {
      score += 20;
    } else if (track.duration >= 90 && track.duration <= 420) {
      score += 10;
    }

    return score;
  }

  static Future<List<AlbumSummary>> _searchAlbumsInnerTube(String query) async {
    try {
      final res = await _dio.post<dynamic>(
        'https://www.youtube.com/youtubei/v1/search?prettyPrint=false',
        options: Options(
          headers: const {
            'Content-Type': 'application/json',
            'User-Agent':
                'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1',
          },
          receiveTimeout: const Duration(seconds: 4),
        ),
        data: {
          'context': {
            'client': {
              'clientName': 'WEB',
              'clientVersion': '2.20240726.00.00',
              'hl': 'vi',
              'gl': 'VN',
            },
          },
          'query': '$query album',
          'params': 'EgIQAw%3D%3D',
        },
      );

      final root = res.data;
      if (root is! Map) return const [];
      final rawAlbums = <({AlbumSummary album, int score})>[];
      final seenIds = <String>{};
      final qLower = query.toLowerCase();

      String readText(dynamic obj) {
        if (obj is String) return obj;
        if (obj is Map) {
          if (obj['simpleText'] is String) return obj['simpleText'] as String;
          if (obj['content'] is String) return obj['content'] as String;
          final runs = obj['runs'];
          if (runs is List) {
            return runs.map((r) => (r['text'] ?? '').toString()).join();
          }
        }
        return '';
      }

      String extractBestThumb(dynamic node) {
        String best = '';
        void findThumbs(dynamic cur) {
          if (cur is List) {
            for (final item in cur) {
              if (item is Map && item['url'] is String) {
                final u = item['url'] as String;
                if (u.startsWith('http')) best = u;
              } else {
                findThumbs(item);
              }
            }
          } else if (cur is Map) {
            if (cur['thumbnails'] is List) {
              findThumbs(cur['thumbnails']);
            } else if (cur['sources'] is List) {
              findThumbs(cur['sources']);
            } else {
              for (final v in cur.values) {
                if (v is Map || v is List) findThumbs(v);
              }
            }
          }
        }

        findThumbs(node);
        return best.isNotEmpty ? best : kFallbackArtwork;
      }

      void addCandidate({
        required String id,
        required String title,
        required String artist,
        required String artworkUrl,
        required int trackCount,
      }) {
        if (id.isEmpty || title.isEmpty || seenIds.contains(id)) return;
        seenIds.add(id);
        final tLower = title.toLowerCase();
        final aLower = artist.toLowerCase();
        int score = 0;
        if (id.startsWith('OLAK5uy_')) score += 60;
        if (tLower.contains('album') || tLower.contains('full album')) {
          score += 35;
        }
        if (tLower.contains(qLower)) score += 30;
        if (aLower.contains(qLower)) score += 20;
        if (aLower.contains('- topic') || aLower.contains('official')) {
          score += 25;
        }
        if (trackCount >= 4 && trackCount <= 35) score += 15;

        final yearMatch = RegExp(r'\b(19|20)\d{2}\b').firstMatch(title);
        final cleanArtist = artist.replaceAll(' - Topic', '').trim();

        rawAlbums.add((
          album: AlbumSummary(
            id: id,
            title: title.trim(),
            artist: cleanArtist.isNotEmpty ? cleanArtist : 'YouTube Music',
            artworkUrl: artworkUrl,
            year: yearMatch?.group(0),
            trackCount: trackCount,
          ),
          score: score,
        ));
      }

      void walk(dynamic node) {
        if (node is List) {
          for (final item in node) {
            walk(item);
          }
          return;
        }
        if (node is! Map) return;

        final pr = node['playlistRenderer'];
        if (pr is Map) {
          final id = (pr['playlistId'] ?? '').toString();
          final title = readText(pr['title']);
          final artist = readText(pr['shortBylineText']).isNotEmpty
              ? readText(pr['shortBylineText'])
              : readText(pr['longBylineText']);
          final countStr =
              (pr['videoCount'] ?? readText(pr['videoCountText'])).toString();
          final count = int.tryParse(
                RegExp(r'\d+').firstMatch(countStr)?.group(0) ?? '',
              ) ??
              0;
          final thumb = extractBestThumb(pr['thumbnails'] ?? pr['thumbnail']);
          addCandidate(
            id: id,
            title: title,
            artist: artist,
            artworkUrl: thumb,
            trackCount: count,
          );
          return;
        }

        final lockup = node['lockupViewModel'];
        if (lockup is Map &&
            (lockup['contentType'] ?? '').toString().contains('PLAYLIST')) {
          final id = (lockup['contentId'] ?? '').toString();
          final meta = lockup['metadata']?['lockupMetadataViewModel'];
          final title = readText(meta?['title']);
          String artist = '';
          final rows = meta?['metadata']?['contentMetadataViewModel']
              ?['metadataRows'];
          if (rows is List && rows.isNotEmpty) {
            final parts = rows.first['metadataParts'];
            if (parts is List && parts.isNotEmpty) {
              artist = readText(parts.first['text']);
            }
          }
          final thumb = extractBestThumb(lockup['contentImage']);
          addCandidate(
            id: id,
            title: title,
            artist: artist,
            artworkUrl: thumb,
            trackCount: 0,
          );
          return;
        }

        for (final v in node.values) {
          if (v is Map || v is List) walk(v);
        }
      }

      walk(root['contents']);
      rawAlbums.sort((a, b) => b.score.compareTo(a.score));
      return rawAlbums.take(12).map((e) => e.album).toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<AlbumSummary> fetchAlbumDetail(AlbumSummary album) async {
    final cached = HiveCacheService.getAlbumDetailSync(album.id);
    if (cached != null && cached.tracks.isNotEmpty) {
      return cached;
    }

    try {
      final yt = YoutubeStreamService.instance.client;
      final videos = await yt.playlists
          .getVideos(album.id)
          .take(60)
          .toList()
          .timeout(const Duration(seconds: 10));

      final tracks = <Track>[];
      final seenIds = <String>{};
      for (final v in videos) {
        final vid = v.id.value;
        if (vid.isEmpty || seenIds.contains(vid)) continue;
        seenIds.add(vid);
        final cleanArtist = v.author.replaceAll(' - Topic', '').trim();
        final thumb = v.thumbnails.highResUrl.isNotEmpty
            ? v.thumbnails.highResUrl
            : album.artworkUrl;
        tracks.add(
          Track(
            id: vid,
            title: v.title.trim(),
            artist: cleanArtist.isNotEmpty ? cleanArtist : album.artist,
            album: album.title,
            artworkUrl: thumb,
            duration: v.duration?.inSeconds ?? 0,
          ),
        );
      }

      final fullAlbum = album.copyWith(
        trackCount: tracks.isNotEmpty ? tracks.length : album.trackCount,
        tracks: tracks,
      );
      if (tracks.isNotEmpty) {
        await HiveCacheService.saveAlbumDetail(fullAlbum);
      }
      return fullAlbum;
    } catch (_) {
      return album;
    }
  }

  static String _normalizeArtistKey(String artist) {
    final primary = artist
        .split(RegExp(r'\s*(?:,|&|feat\.?|ft\.?|x)\s*', caseSensitive: false))
        .first
        .trim();
    return _stripVietnameseDiacritics(primary.toLowerCase())
        .replaceAll(RegExp(r'[^a-z0-9]'), '');
  }

  static int _computeTotalSearchScore({
    required Track track,
    required String queryLower,
    required int viewCount,
    required bool isOfficialChannel,
    required bool isLive,
    required Map<String, int> artistPlayCounts,
    required Set<String> playedTrackIds,
    required Set<String> playedBaseKeys,
    required Set<String> preferredGenres,
    EraCluster? dominantEra,
    required bool prefersVietnamese,
  }) {
    final titleLower = track.title.toLowerCase();
    final artistLower = track.artist.toLowerCase();
    final titleNorm = _stripVietnameseDiacritics(titleLower);
    final artistNorm = _stripVietnameseDiacritics(artistLower);
    final qNorm = _stripVietnameseDiacritics(queryLower);

    if (isLive ||
        (track.duration > 0 && track.duration < 60) ||
        track.duration > 900 ||
        _junkVideoMarkers.any((m) => titleLower.contains(m))) {
      return -1000;
    }

    int userAffinityScore = 0;
    final artistKey = _normalizeArtistKey(track.artist);
    int artistPlays = artistPlayCounts[artistKey] ?? 0;
    if (artistPlays == 0) {
      for (final entry in artistPlayCounts.entries) {
        if (entry.key.isNotEmpty &&
            (artistKey.contains(entry.key) || entry.key.contains(artistKey))) {
          artistPlays = entry.value;
          break;
        }
      }
    }
    if (artistPlays > 0) {
      userAffinityScore += 1000 * artistPlays.clamp(1, 5);
    }

    final baseKey = '${_normalizeSongBaseKey(track.title)}|$artistKey';
    if (playedTrackIds.contains(track.id) || playedBaseKeys.contains(baseKey)) {
      userAffinityScore += 500;
    }

    final genreLower = (track.genre ?? '').toLowerCase();
    final matchesPreferredGenre =
        (genreLower.isNotEmpty && preferredGenres.contains(genreLower)) ||
            (prefersVietnamese && _isStrictVn(track));
    if (matchesPreferredGenre) {
      userAffinityScore += 300;
    }

    if (dominantEra != null &&
        dominantEra != EraCluster.unknown &&
        ArtistEraGraph.classifyArtistSync(track.artist) == dominantEra) {
      userAffinityScore += 300;
    }

    final double logViews =
        viewCount > 0 ? (math.log(viewCount + 1) / math.ln10) : 0.0;
    final int popularityScore = (logViews * 120).round();

    int relevanceScore = 0;
    if (titleNorm == qNorm || artistNorm == qNorm) {
      relevanceScore += 400;
    } else if (titleNorm.startsWith(qNorm) || artistNorm.startsWith(qNorm)) {
      relevanceScore += 250;
    } else if (titleNorm.contains(qNorm) || artistNorm.contains(qNorm)) {
      relevanceScore += 150;
    }

    if (isOfficialChannel) {
      relevanceScore += 150;
    }

    return userAffinityScore + popularityScore + relevanceScore;
  }

  static Future<List<_ScoredCandidate>> _searchYouTubeMusicSongs(
    String query, {
    required Map<String, int> artistPlayCounts,
    required Set<String> playedTrackIds,
    required Set<String> playedBaseKeys,
    required Set<String> preferredGenres,
    EraCluster? dominantEra,
    required bool prefersVietnamese,
  }) async {
    try {
      final res = await _dio.post<dynamic>(
        'https://music.youtube.com/youtubei/v1/search?prettyPrint=false',
        options: Options(
          headers: const {
            'Content-Type': 'application/json',
            'Origin': 'https://music.youtube.com',
            'Referer': 'https://music.youtube.com/',
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36',
          },
          receiveTimeout: const Duration(seconds: 4),
        ),
        data: {
          'context': {
            'client': {
              'clientName': 'WEB_REMIX',
              'clientVersion': '1.20240724.01.00',
              'hl': 'vi',
              'gl': 'VN',
            },
          },
          'query': query,
          'params': 'EgWKAQIIAWoKEAMQBBAJEAoQBQ%3D%3D',
        },
      );

      final root = res.data;
      if (root is! Map) return const [];
      final candidates = <_ScoredCandidate>[];
      final queryLower = query.toLowerCase();

      String readRunsText(dynamic obj) {
        if (obj is! Map) return '';
        final runs = obj['runs'];
        if (runs is List) {
          return runs.map((r) => (r['text'] ?? '').toString()).join().trim();
        }
        return (obj['simpleText'] ?? '').toString().trim();
      }

      void walk(dynamic node) {
        if (node is List) {
          for (final item in node) {
            walk(item);
          }
          return;
        }
        if (node is! Map) return;

        final item = node['musicResponsiveListItemRenderer'];
        if (item is Map) {
          String videoId = (item['playlistItemData']?['videoId'] ?? '').toString();
          if (videoId.isEmpty) {
            videoId = (item['overlay']?['musicItemThumbnailOverlayRenderer']
                        ?['content']?['musicPlayButtonRenderer']
                        ?['playNavigationEndpoint']?['watchEndpoint']
                        ?['videoId'] ??
                    '')
                .toString();
          }
          if (videoId.length == 11) {
            final cols = item['flexColumns'];
            String rawTitle = '';
            String artist = '';
            String album = 'YouTube Music';
            int duration = 0;
            int viewCount = 0;

            if (cols is List && cols.isNotEmpty) {
              rawTitle = readRunsText(
                cols[0]?['musicResponsiveListItemFlexColumnRenderer']?['text'],
              );
              for (int cIdx = 1; cIdx < cols.length; cIdx++) {
                final subText = readRunsText(
                  cols[cIdx]?['musicResponsiveListItemFlexColumnRenderer']
                      ?['text'],
                );
                if (subText.isEmpty) continue;
                final parts = subText
                    .split('•')
                    .map((p) => p.trim())
                    .where((p) => p.isNotEmpty)
                    .toList();
                if (cIdx == 1 && parts.isNotEmpty && artist.isEmpty) {
                  artist = parts.first;
                }
                for (final part in parts) {
                  final lowerPart = part.toLowerCase();
                  if (RegExp(r'^\d{1,2}:\d{2}(?::\d{2})?$').hasMatch(part)) {
                    duration = _parseDurationText(part);
                  } else if (lowerPart.contains('lượt nghe') ||
                      lowerPart.contains('lượt phát') ||
                      lowerPart.contains('lượt xem') ||
                      lowerPart.contains('plays') ||
                      lowerPart.contains('views')) {
                    final parsed = _parseViewCount(part);
                    if (parsed > viewCount) viewCount = parsed;
                  } else if (cIdx == 1 &&
                      part != artist &&
                      album == 'YouTube Music') {
                    album = part;
                  }
                }
              }
            }

            final thumbs = item['thumbnail']?['musicThumbnailRenderer']
                ?['thumbnail']?['thumbnails'];
            String thumbUrl = 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';
            if (thumbs is List && thumbs.isNotEmpty && thumbs.last is Map) {
              final rawThumb = (thumbs.last['url'] ?? '').toString();
              if (rawThumb.startsWith('http')) {
                thumbUrl = _upgradeMusicArtworkUrl(rawThumb);
              }
            }

            final cleanTitle = _cleanTrackTitle(rawTitle);
            if (cleanTitle.isNotEmpty) {
              final track = Track(
                id: videoId,
                title: cleanTitle,
                artist: artist.isNotEmpty ? artist : 'YouTube Music',
                album: album,
                artworkUrl: thumbUrl,
                duration: duration,
              );
              final score = _computeTotalSearchScore(
                track: track,
                queryLower: queryLower,
                viewCount: viewCount > 0 ? viewCount : 250000,
                isOfficialChannel: true,
                isLive: false,
                artistPlayCounts: artistPlayCounts,
                playedTrackIds: playedTrackIds,
                playedBaseKeys: playedBaseKeys,
                preferredGenres: preferredGenres,
                dominantEra: dominantEra,
                prefersVietnamese: prefersVietnamese,
              );
              if (score > -500) {
                candidates.add(
                  _ScoredCandidate(
                    track: track,
                    viewCount: viewCount,
                    isOfficialChannel: true,
                    isLive: false,
                    score: score,
                  ),
                );
              }
            }
          }
          return;
        }

        for (final v in node.values) {
          if (v is Map || v is List) walk(v);
        }
      }

      walk(root['contents']);
      candidates.sort((a, b) => b.score.compareTo(a.score));
      return candidates;
    } catch (_) {
      return const [];
    }
  }

  static List<Track> _dedupeRepresentativeSongs(List<_ScoredCandidate> scored) {
    final grouped = <String, List<_ScoredCandidate>>{};
    final groupOrder = <String>[];

    for (final c in scored) {
      if (!StrictOfficialTrackFilter.isOfficialStudioTrack(c.track)) {
        continue;
      }
      final baseKey = _normalizeSongBaseKey(c.track.title);
      final artistKey = _normalizeArtistKey(c.track.artist);
      if (baseKey.isEmpty) continue;
      final compositeKey = '$baseKey|$artistKey';
      if (!grouped.containsKey(compositeKey)) {
        grouped[compositeKey] = [];
        groupOrder.add(compositeKey);
      }
      grouped[compositeKey]!.add(c);
    }

    groupOrder.sort((a, b) {
      final topA = grouped[a]!
          .map((e) => e.score)
          .reduce((x, y) => x > y ? x : y);
      final topB = grouped[b]!
          .map((e) => e.score)
          .reduce((x, y) => x > y ? x : y);
      return topB.compareTo(topA);
    });

    final result = <Track>[];
    final seenIds = <String>{};

    for (final key in groupOrder) {
      final list = grouped[key]!..sort((a, b) => b.score.compareTo(a.score));
      for (final c in list) {
        if (!seenIds.contains(c.track.id)) {
          seenIds.add(c.track.id);
          result.add(c.track);
          break;
        }
      }
      if (result.length >= 25) break;
    }

    return result;
  }

  static Future<SearchResponse> searchMusic(
    String query, {
    Set<String> preferredArtists = const {},
    Map<String, int> artistPlayCounts = const {},
    Set<String> playedTrackIds = const {},
    Set<String> playedBaseKeys = const {},
    Set<String> preferredGenres = const {},
    EraCluster? dominantEra,
    bool prefersVietnamese = true,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return const SearchResponse(
        tracks: [],
        artists: [],
        albums: [],
        playlists: [],
      );
    }

    final mergedArtistCounts = <String, int>{...artistPlayCounts};
    for (final a in preferredArtists) {
      final k = _normalizeArtistKey(a);
      if (k.isNotEmpty && !mergedArtistCounts.containsKey(k)) {
        mergedArtistCounts[k] = 1;
      }
    }

    final cacheKey = 'ytm3:${trimmed.toLowerCase()}';
    final cached = HiveCacheService.getSearchCache(cacheKey);
    if (cached != null) {
      final cachedTracks = (cached['tracks'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Track.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      final cachedArtists = (cached['artists'] as List? ?? const [])
          .whereType<Map>()
          .map(
            (e) => ArtistSearchResult(
              id: (e['id'] ?? '').toString(),
              name: (e['name'] ?? '').toString(),
              avatar: (e['avatar'] ?? kFallbackArtwork).toString(),
            ),
          )
          .toList();
      final cachedAlbums = (cached['albums'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => AlbumSummary.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      final cachedPlaylists = (cached['playlists'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Playlist.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      if (cachedTracks.isNotEmpty && cached.containsKey('albums')) {
        final reranked = cachedTracks
            .map(
              (t) => _ScoredCandidate(
                track: t,
                viewCount: t.plays ?? 250000,
                isOfficialChannel: true,
                isLive: false,
                score: _computeTotalSearchScore(
                  track: t,
                  queryLower: trimmed.toLowerCase(),
                  viewCount: t.plays ?? 250000,
                  isOfficialChannel: true,
                  isLive: false,
                  artistPlayCounts: mergedArtistCounts,
                  playedTrackIds: playedTrackIds,
                  playedBaseKeys: playedBaseKeys,
                  preferredGenres: preferredGenres,
                  dominantEra: dominantEra,
                  prefersVietnamese: prefersVietnamese,
                ),
              ),
            )
            .toList()
          ..sort((a, b) => b.score.compareTo(a.score));
        return SearchResponse(
          tracks: _dedupeRepresentativeSongs(reranked),
          artists: cachedArtists,
          albums: cachedAlbums,
          playlists: cachedPlaylists,
        );
      }
    }

    final parallelResults = await Future.wait([
      _searchYouTubeMusicSongs(
        trimmed,
        artistPlayCounts: mergedArtistCounts,
        playedTrackIds: playedTrackIds,
        playedBaseKeys: playedBaseKeys,
        preferredGenres: preferredGenres,
        dominantEra: dominantEra,
        prefersVietnamese: prefersVietnamese,
      ),
      _searchAlbumsInnerTube(trimmed),
    ]);

    var scored = parallelResults[0] as List<_ScoredCandidate>;
    final albums = parallelResults[1] as List<AlbumSummary>;

    if (scored.isEmpty) {
      scored = await _searchInnerTubeFast(
        trimmed,
        preferredArtists: preferredArtists,
        prefersVietnamese: prefersVietnamese,
      );
    }

    if (scored.isEmpty) {
      final fallbackYt = await _searchYouTubeExplodeFallback(trimmed);
      scored = fallbackYt
          .map(
            (t) => _ScoredCandidate(
              track: t.copyWith(title: _cleanTrackTitle(t.title)),
              viewCount: 0,
              isOfficialChannel: false,
              isLive: false,
              score: _computeTotalSearchScore(
                track: t,
                queryLower: trimmed.toLowerCase(),
                viewCount: 0,
                isOfficialChannel: false,
                isLive: false,
                artistPlayCounts: mergedArtistCounts,
                playedTrackIds: playedTrackIds,
                playedBaseKeys: playedBaseKeys,
                preferredGenres: preferredGenres,
                prefersVietnamese: prefersVietnamese,
              ),
            ),
          )
          .where((c) => c.score > -500)
          .toList()
        ..sort((a, b) => b.score.compareTo(a.score));
    }

    final deduped = _dedupeRepresentativeSongs(scored);

    final artistsMap = <String, ArtistSearchResult>{};
    for (final t in deduped) {
      final primaryArtist = t.artist.split(RegExp(r'[,&]')).first.trim();
      final artistKey = primaryArtist.toLowerCase();
      if (artistKey.isNotEmpty && !artistsMap.containsKey(artistKey)) {
        artistsMap[artistKey] = ArtistSearchResult(
          id: 'artist-${artistKey.hashCode.abs()}',
          name: primaryArtist,
          avatar: t.artworkUrl,
        );
      }
    }

    final response = SearchResponse(
      tracks: deduped,
      artists: artistsMap.values.take(6).toList(),
      albums: albums,
      playlists: const [],
    );

    if (deduped.isNotEmpty || albums.isNotEmpty) {
      await HiveCacheService.saveSearchCache(cacheKey, {
        'tracks': deduped.map((t) => t.toJson()).toList(),
        'artists': response.artists
            .map((a) => {'id': a.id, 'name': a.name, 'avatar': a.avatar})
            .toList(),
        'albums': albums.map((a) => a.toJson()).toList(),
        'playlists': const [],
      });
    }

    return response;
  }

  static Future<List<Track>> _searchYouTubeExplodeFallback(String query) async {
    try {
      final yt = YoutubeStreamService.instance.client;
      final searchList = await yt.search
          .search('$query official audio')
          .timeout(const Duration(seconds: 7));
      return searchList
          .where((video) {
            final sec = video.duration?.inSeconds ?? 0;
            return sec >= 60 && sec <= 900;
          })
          .take(15)
          .map(
            (video) => Track(
              id: video.id.value,
              title: video.title,
              artist: video.author.replaceAll(' - Topic', '').trim(),
              album: 'YouTube Music',
              artworkUrl: video.thumbnails.highResUrl,
              duration: video.duration?.inSeconds ?? 0,
            ),
          )
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static const List<Track> _fallbackVPopTracks = [
    Track(
      id: 'vpop-1',
      title: 'Đừng Làm Trái Tim Anh Đau',
      artist: 'Sơn Tùng M-TP',
      album: 'Đừng Làm Trái Tim Anh Đau',
      artworkUrl: kFallbackArtwork,
      duration: 279,
      genre: 'V-Pop',
    ),
    Track(
      id: 'vpop-2',
      title: 'Chúng Ta Của Tương Lai',
      artist: 'Sơn Tùng M-TP',
      album: 'Chúng Ta Của Tương Lai',
      artworkUrl: kFallbackArtwork,
      duration: 249,
      genre: 'V-Pop',
    ),
    Track(
      id: 'vpop-3',
      title: 'Bật Tình Yêu Lên',
      artist: 'Tăng Duy Tân, Hòa Minzy',
      album: 'Bật Tình Yêu Lên',
      artworkUrl: kFallbackArtwork,
      duration: 205,
      genre: 'V-Pop',
    ),
    Track(
      id: 'vpop-4',
      title: 'Sau Lời Từ Khước',
      artist: 'Phan Mạnh Quỳnh',
      album: 'MAI OST',
      artworkUrl: kFallbackArtwork,
      duration: 256,
      genre: 'V-Pop',
    ),
    Track(
      id: 'vpop-5',
      title: 'Nâng Chén Tiêu Sầu',
      artist: 'Bích Phương',
      album: 'Nâng Chén Tiêu Sầu',
      artworkUrl: kFallbackArtwork,
      duration: 214,
      genre: 'V-Pop',
    ),
  ];
}
