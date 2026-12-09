import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/music_models.dart';
import '../utils/high_res_artwork.dart';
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

class ArtistProfileData {
  final String id;
  final String name;
  final String artworkUrl;
  final String subscribers;
  final List<Track> songs;
  final List<AlbumSummary> albums;

  const ArtistProfileData({
    required this.id,
    required this.name,
    required this.artworkUrl,
    this.subscribers = '',
    this.songs = const [],
    this.albums = const [],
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

List<Map<String, dynamic>> _parseAppleRssIsolate(String body) {
  final data = jsonDecode(body);
  if (data is! Map<String, dynamic>) return const [];
  final feed = data['feed'];
  if (feed is! Map<String, dynamic>) return const [];

  String upgradeArt(String url) {
    if (url.isEmpty) return kFallbackArtwork;
    return url.replaceAllMapped(RegExp(r'/\d+x\d+bb\.'), (_) => '/600x600bb.');
  }

  final results = feed['results'];
  if (results is List) {
    return results
        .whereType<Map>()
        .map((item) {
          final id = (item['id'] ?? '').toString();
          final title = (item['name'] ?? '').toString();
          final artist = (item['artistName'] ?? 'Unknown Artist').toString();
          final rawArt = (item['artworkUrl100'] ?? '').toString();
          final genres = item['genres'];
          String? genre;
          if (genres is List && genres.isNotEmpty && genres.first is Map) {
            genre = genres.first['name']?.toString();
          }
          return <String, dynamic>{
            'id': 'itunes-$id',
            'title': title,
            'artist': artist,
            'album': (item['collectionName'] ?? title).toString(),
            'artworkUrl': upgradeArt(rawArt),
            'duration': 215,
            if (genre != null) 'genre': genre,
          };
        })
        .where((m) => m['id'] != 'itunes-' && (m['title'] as String).isNotEmpty)
        .toList();
  }

  final entries = feed['entry'];
  if (entries is List) {
    return entries
        .whereType<Map>()
        .map((item) {
          final idObj = item['id'];
          final id = (idObj is Map && idObj['attributes'] is Map)
              ? (idObj['attributes']['im:id'] ?? '').toString()
              : '';
          final title = (item['im:name'] is Map)
              ? (item['im:name']['label'] ?? '').toString()
              : '';
          final artist = (item['im:artist'] is Map)
              ? (item['im:artist']['label'] ?? 'Unknown Artist').toString()
              : 'Unknown Artist';
          String rawArt = '';
          final images = item['im:image'];
          if (images is List && images.isNotEmpty && images.last is Map) {
            rawArt = (images.last['label'] ?? '').toString();
          }
          return <String, dynamic>{
            'id': 'itunes-$id',
            'title': title,
            'artist': artist,
            'album': title,
            'artworkUrl': upgradeArt(rawArt),
            'duration': 215,
          };
        })
        .where((m) => m['id'] != 'itunes-' && (m['title'] as String).isNotEmpty)
        .toList();
  }
  return const [];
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
  static final RegExp _cjkRegex =
      RegExp(r'[\uAC00-\uD7AF\u3040-\u30FF\u4E00-\u9FFF]');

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

  static const List<String> vietnameseVPopArtists = [
    'sơn tùng m-tp',
    'son tung',
    'hieuthuhai',
    'hngle',
    'soobin',
    'rpt mck',
    'mck',
    'tlinh',
    'wren evans',
    'grey d',
    'quang hùng masterd',
    'quang hung masterd',
    'dương domic',
    'duong domic',
    'dangrangto',
    'rhyder',
    'obito',
    'low g',
    'vũ.',
    'buitruonglinh',
    'kai đinh',
    'kai dinh',
    'hoàng dũng',
    'hoang dung',
    'amee',
    'mono',
    'phương mỹ chi',
    'phuong my chi',
    'jack - j97',
    'jack',
    'trúc nhân',
    'bích phương',
    'hòa minzy',
    'erik',
    'đức phúc',
    'chillies',
    'ngọt',
    'cá hồi hoang',
    'da lab',
    'đen',
    'phan mạnh quỳnh',
    'trung quân',
    'văn mai hương',
    'min',
    'tăng duy tân',
    '24k.right',
    'double2t',
    'wxrdie',
    'gill',
    'andree right hand',
    'karik',
    'suboi',
    'thái đinh',
    'hà anh tuấn',
    'mỹ tâm',
    'noo phước thịnh',
    'justatee',
    'binz',
    'b ray',
    'thịnh suy',
    'vũ cát tường',
    'hoàng thùy linh',
    'chi pu',
    'tlinh',
    'pháo',
    'orange',
    'lyly',
    'anh tú',
    'quân a.p',
    'khắc việt',
    'bùi anh tuấn',
    'bảo anh',
    'hương tràm',
    'trịnh thăng bình',
    'phan duy anh',
    'ngô kiến huy',
    'isaac',
    'lou hoàng',
    'only c',
    'rhymastic',
    'touliver',
    'bùi công nam',
    'nguyễn trần trung quân',
    'đạt g',
    'k-icm',
    'masew',
    'trường thảo nhi',
    'hứa kim tuyền',
    'mỹ anh',
    'marzuz',
    'phùng khánh linh',
    'wean',
    'hurrykng',
    'negav',
    'captain boy',
    'pháp kiều',
    'wean le',
    'jsol',
    'nicky',
    'quang trung',
  ];

  static const List<String> strictBannedSearchKeywords = [
    'remix',
    'lofi',
    'lo-fi',
    'mix',
    'mashup',
    'speed up',
    'sped up',
    'slowed',
    'reverb',
    'nightcore',
    '8d',
    'karaoke',
    'beat',
    'instrumental',
    'cover',
    'live',
    'fancam',
    'reaction',
    'teaser',
    'trailer',
    'nhạc chế',
    'nonstop',
    'tuyển tập',
    'liên khúc',
  ];

  static final RegExp _validYtIdRegex = RegExp(r'^[a-zA-Z0-9_-]{11}$');

  static String? extractValidVideoId(String? raw) {
    if (raw == null) return null;
    var cleaned = raw.trim();
    if (cleaned.startsWith('yt-')) cleaned = cleaned.substring(3);
    if (cleaned.startsWith('VL') ||
        cleaned.startsWith('MPRE') ||
        cleaned.startsWith('UC') ||
        cleaned.startsWith('PL')) {
      if (cleaned.length != 11) return null;
    }
    return _validYtIdRegex.hasMatch(cleaned) ? cleaned : null;
  }

  static bool isVietnameseVPopTrack(Track track) {
    final text = '${track.title} ${track.artist}';
    final lower = text.toLowerCase();
    if (_cjkRegex.hasMatch(text)) return false;
    if (_nonVnBlocked.any((b) => lower.contains(b))) return false;
    if (_vietnameseRegex.hasMatch(track.title)) return true;
    final artistLower = track.artist.toLowerCase();
    if (_vietnameseRegex.hasMatch(track.artist)) return true;
    return vietnameseVPopArtists.any((a) => artistLower.contains(a));
  }

  static bool passesStrictOfficialFilter(
    Track track, {
    String userQuery = '',
  }) {
    if (track.title.trim().isEmpty) return false;
    if (track.duration > 510) return false;
    if (track.duration > 0 && track.duration < 60) return false;

    final titleLower = track.title.toLowerCase();
    final queryLower = userQuery.toLowerCase();

    for (final kw in strictBannedSearchKeywords) {
      if (queryLower.contains(kw)) continue;
      if (kw == 'mix') {
        if (RegExp(r'\bmix\b').hasMatch(titleLower)) return false;
      } else if (kw == 'live') {
        if (RegExp(r'\blive\b').hasMatch(titleLower)) return false;
      } else if (kw == 'beat') {
        if (RegExp(r'\bbeat\b').hasMatch(titleLower)) return false;
      } else if (titleLower.contains(kw)) {
        return false;
      }
    }
    return true;
  }

  static const List<String> _oldEraBannedKeywords = [
    'bolero',
    'trữ tình',
    'nhạc vàng',
    'nhạc xưa',
    '8x',
    '9x',
    '2000',
    '2010',
    'cải lương',
    'liên khúc',
    'quê hương',
    'nhạc sến',
    'tình khúc vượt thời gian',
  ];

  static bool passesEraFreshnessFilter(Track track) {
    final text = '${track.title} ${track.artist} ${track.album}'.toLowerCase();
    return !_oldEraBannedKeywords.any((kw) => text.contains(kw));
  }

  static String normalizeTitleForDedupe(String raw) =>
      _normalizeSongBaseKey(raw);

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

  static String cleanTrackTitle(String raw) => _cleanTrackTitle(raw);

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

  static String normalizeSearchQuery(String raw) {
    var q = raw.trim();
    if (q.isEmpty) return '';
    q = q.replaceAll(
      RegExp(
        r'\b(?:của|bài\s+hát|bài|nhạc|ca\s+khúc)\b',
        caseSensitive: false,
      ),
      ' ',
    );
    q = q.replaceAll(RegExp(r'\s+'), ' ').trim();
    return q.isNotEmpty ? q : raw.trim();
  }

  static String _upgradeMusicArtworkUrl(String url) {
    return HighResArtworkHelper.upgrade(url, size: 1080);
  }

  static String upgradeArtwork(String url, {int size = 600}) {
    if (url.isEmpty) return kFallbackArtwork;
    return url.replaceAllMapped(
      RegExp(r'/\d+x\d+bb\.'),
      (_) => '/${size}x${size}bb.',
    );
  }

  static Future<List<Track>> _fetchChart(
    String primaryUrl,
    String fallbackUrl,
  ) async {
    for (final url in [primaryUrl, fallbackUrl]) {
      try {
        final res = await http
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 8));
        if (res.statusCode == 200) {
          final body = utf8.decode(res.bodyBytes);
          final maps = await compute(_parseAppleRssIsolate, body);
          final parsed = maps.map(Track.fromJson).toList();
          if (parsed.isNotEmpty) return parsed;
        }
      } catch (_) {}
    }
    return [];
  }

  static const List<String> topCurrentVPopArtists = [
    'sơn tùng m-tp',
    'son tung',
    'hieuthuhai',
    'soobin',
    'rpt mck',
    'mck',
    'tlinh',
    'wren evans',
    'dương domic',
    'duong domic',
    'quang hùng masterd',
    'quang hung masterd',
    'rhyder',
    'obito',
    'low g',
    'vũ.',
    'amee',
    'mono',
    'phương mỹ chi',
    'phuong my chi',
    'hòa minzy',
    'hoa minzy',
    'trúc nhân',
    'truc nhan',
    'hngle',
    'buitruonglinh',
  ];

  static bool isTopCurrentVPopArtist(Track track) {
    final hay = '${track.artist} ${track.title}'.toLowerCase();
    return topCurrentVPopArtists.any((a) => hay.contains(a));
  }

  static const String _vnTrendingPlaylistId =
      'PL4fGSI1pDJn4bRKr6tjRWaGlqRg_zY_is';

  static Future<List<Track>> _fetchVietnamRealtimeChartBrowse() async {
    const browseIds = [
      'VL$_vnTrendingPlaylistId',
      'FEmusic_charts',
    ];
    for (final bId in browseIds) {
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
            receiveTimeout: const Duration(seconds: 6),
          ),
          data: {
            'context': {
              'client': {
                'clientName': 'WEB_REMIX',
                'clientVersion': '1.20240724.01.00',
                'hl': 'vi',
                'gl': 'VN',
                'location': 'VN',
              },
            },
            'browseId': bId,
          },
        );
        final root = res.data;
        if (root is! Map) continue;
        final chartTracks = <Track>[];
        final seen = <String>{};

        void walk(dynamic node) {
          if (node is List) {
            for (final child in node) {
              walk(child);
            }
            return;
          }
          if (node is! Map) return;
          final item = node['musicResponsiveListItemRenderer'];
          if (item is Map) {
            final vid = extractValidVideoId(
              item['playlistItemData']?['videoId']?.toString() ??
                  item['overlay']?['musicItemThumbnailOverlayRenderer']
                      ?['content']?['musicPlayButtonRenderer']
                      ?['playNavigationEndpoint']?['watchEndpoint']?['videoId']
                      ?.toString(),
            );
            if (vid != null && seen.add(vid)) {
              final flex = item['flexColumns'];
              String title = '';
              String artist = '';
              int durationSec = 210;
              if (flex is List && flex.isNotEmpty) {
                final r0 = flex[0]?['musicResponsiveListItemFlexColumnRenderer']
                    ?['text']?['runs'];
                if (r0 is List && r0.isNotEmpty) {
                  title = r0.map((e) => (e['text'] ?? '').toString()).join().trim();
                }
                if (flex.length > 1) {
                  final r1 = flex[1]?['musicResponsiveListItemFlexColumnRenderer']
                      ?['text']?['runs'];
                  if (r1 is List && r1.isNotEmpty) {
                    final parts = r1
                        .map((e) => (e['text'] ?? '').toString().trim())
                        .where((s) =>
                            s.isNotEmpty &&
                            s != '•' &&
                            !RegExp(r'^\d+:\d+$').hasMatch(s) &&
                            !s.toLowerCase().contains('lượt') &&
                            !s.toLowerCase().contains('views'))
                        .toList();
                    if (parts.isNotEmpty) artist = parts.first;
                  }
                }
              }
              final fixed = item['fixedColumns'];
              if (fixed is List && fixed.isNotEmpty) {
                final rDur = fixed.first?[
                    'musicResponsiveListItemFixedColumnRenderer']?['text']?['runs'];
                if (rDur is List && rDur.isNotEmpty) {
                  final parsed = _parseDurationText((rDur.first['text'] ?? '').toString());
                  if (parsed > 30) durationSec = parsed;
                }
              }
              final thumbs = item['thumbnail']?['musicThumbnailRenderer']
                  ?['thumbnail']?['thumbnails'];
              String thumbUrl = 'https://i.ytimg.com/vi/$vid/hqdefault.jpg';
              if (thumbs is List && thumbs.isNotEmpty && thumbs.last is Map) {
                final raw = (thumbs.last['url'] ?? '').toString();
                if (raw.startsWith('http')) {
                  thumbUrl = HighResArtworkHelper.upgrade(raw, size: 300);
                }
              }
              if (title.isNotEmpty) {
                chartTracks.add(
                  Track(
                    id: vid,
                    title: cleanTrackTitle(title),
                    artist: artist.isNotEmpty ? artist : 'V-Pop',
                    album: cleanTrackTitle(title),
                    artworkUrl: thumbUrl,
                    duration: durationSec,
                    genre: 'V-Pop',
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
        if (chartTracks.length >= 5) return chartTracks;
      } catch (_) {}
    }

    try {
      final res = await _dio.post<dynamic>(
        'https://music.youtube.com/youtubei/v1/next?prettyPrint=false',
        options: Options(
          headers: const {
            'Content-Type': 'application/json',
            'Origin': 'https://music.youtube.com',
            'Referer': 'https://music.youtube.com/',
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36',
          },
          receiveTimeout: const Duration(seconds: 6),
        ),
        data: {
          'context': {
            'client': {
              'clientName': 'WEB_REMIX',
              'clientVersion': '1.20240724.01.00',
              'hl': 'vi',
              'gl': 'VN',
              'location': 'VN',
            },
          },
          'playlistId': _vnTrendingPlaylistId,
        },
      );
      final root = res.data;
      if (root is Map) {
        final nextTracks = <Track>[];
        final seen = <String>{};

        void walkNext(dynamic node) {
          if (node is List) {
            for (final child in node) {
              walkNext(child);
            }
            return;
          }
          if (node is! Map) return;
          final item = node['playlistPanelVideoRenderer'];
          if (item is Map) {
            final vid = extractValidVideoId(item['videoId']?.toString());
            if (vid != null && seen.add(vid)) {
              final titleRuns = item['title']?['runs'];
              final title = titleRuns is List
                  ? titleRuns.map((r) => (r['text'] ?? '').toString()).join().trim()
                  : '';
              final bylineRuns = item['longBylineText']?['runs'] ??
                  item['shortBylineText']?['runs'];
              final artist = bylineRuns is List && bylineRuns.isNotEmpty
                  ? (bylineRuns.first['text'] ?? '').toString().trim()
                  : 'V-Pop';
              final lengthText = (item['lengthText']?['runs'] is List &&
                      (item['lengthText']['runs'] as List).isNotEmpty)
                  ? (item['lengthText']['runs'][0]['text'] ?? '').toString()
                  : '';
              final dur = _parseDurationText(lengthText);
              final thumbs = item['thumbnail']?['thumbnails'];
              String thumbUrl = 'https://i.ytimg.com/vi/$vid/hqdefault.jpg';
              if (thumbs is List && thumbs.isNotEmpty && thumbs.last is Map) {
                final raw = (thumbs.last['url'] ?? '').toString();
                if (raw.startsWith('http')) {
                  thumbUrl = HighResArtworkHelper.upgrade(raw, size: 300);
                }
              }
              if (title.isNotEmpty) {
                nextTracks.add(
                  Track(
                    id: vid,
                    title: cleanTrackTitle(title),
                    artist: artist.isNotEmpty ? artist : 'V-Pop',
                    album: cleanTrackTitle(title),
                    artworkUrl: thumbUrl,
                    duration: dur > 30 ? dur : 210,
                    genre: 'V-Pop',
                  ),
                );
              }
            }
            return;
          }
          for (final v in node.values) {
            if (v is Map || v is List) walkNext(v);
          }
        }

        walkNext(root['contents']);
        if (nextTracks.isNotEmpty) return nextTracks;
      }
    } catch (_) {}

    return const [];
  }

  static Future<List<Track>> fetchVietnamTrendingVPop() async {
    const queries = [
      'Top 50 Nhạc Việt Mới Nhất Thịnh Hành',
      'V-Pop Thịnh Hành Việt Nam',
      'Sơn Tùng M-TP SOOBIN HIEUTHUHAI Vũ.',
      'Wren Evans tlinh Quang Hùng MasterD Phương Mỹ Chi',
      'Dương Domic RPT MCK Rhyder Obito Low G',
    ];

    final chartFuture = _fetchVietnamRealtimeChartBrowse();
    final searchFuture = Future.wait(
      queries.map(
        (q) => _searchYouTubeMusicSongs(
          q,
          preferredArtists: const {},
          prefersVietnamese: true,
        ),
      ),
    );
    final realtimeChart = await chartFuture;
    final results = await searchFuture;

    final merged = <Track>[];
    final seenIds = <String>{};
    final seenTitles = <String>{};

    for (final t in realtimeChart) {
      final titleKey = _normalizeSongBaseKey(t.title);
      if (seenIds.contains(t.id) ||
          (titleKey.isNotEmpty && seenTitles.contains(titleKey))) {
        continue;
      }
      seenIds.add(t.id);
      if (titleKey.isNotEmpty) seenTitles.add(titleKey);
      merged.add(t);
      if (merged.length >= 25) return merged;
    }

    for (final list in results) {
      for (final c in list) {
        final t = c.track;
        if (!isVietnameseVPopTrack(t)) continue;
        if (!passesStrictOfficialFilter(t)) continue;
        if (!passesEraFreshnessFilter(t)) continue;
        final titleKey = _normalizeSongBaseKey(t.title);
        if (seenIds.contains(t.id) ||
            (titleKey.isNotEmpty && seenTitles.contains(titleKey))) {
          continue;
        }
        seenIds.add(t.id);
        if (titleKey.isNotEmpty) seenTitles.add(titleKey);
        merged.add(t);
        if (merged.length >= 25) return merged;
      }
    }

    if (merged.length >= 6) return merged;

    final rssVn = await _fetchChart(
      'https://rss.applemarketingtools.com/api/v2/vn/music/most-played/25/songs.json',
      'https://itunes.apple.com/vn/rss/topsongs/limit=25/json',
    );
    for (final t in rssVn) {
      if (!isVietnameseVPopTrack(t)) continue;
      if (!passesStrictOfficialFilter(t)) continue;
      if (!passesEraFreshnessFilter(t)) continue;
      final titleKey = _normalizeSongBaseKey(t.title);
      if (seenIds.contains(t.id) ||
          (titleKey.isNotEmpty && seenTitles.contains(titleKey))) {
        continue;
      }
      seenIds.add(t.id);
      if (titleKey.isNotEmpty) seenTitles.add(titleKey);
      merged.add(t);
      if (merged.length >= 25) break;
    }

    return merged.isNotEmpty ? merged : _fallbackVPopTracks;
  }

  static Future<List<Track>> fetchGlobalUsUkHits() async {
    const queries = [
      'Global Top Songs 2025 2026 official',
      'The Weeknd Sabrina Carpenter Billie Eilish Bruno Mars Lady Gaga',
      'Kendrick Lamar SZA Taylor Swift Post Malone Ariana Grande',
      'Justin Bieber Charlie Puth Travis Scott Keshi',
    ];

    final results = await Future.wait(
      queries.map(
        (q) => _searchYouTubeMusicSongs(
          q,
          preferredArtists: const {},
          prefersVietnamese: false,
          gl: 'US',
          hl: 'en',
        ),
      ),
    );

    final merged = <Track>[];
    final seenIds = <String>{};
    final seenTitles = <String>{};

    for (final list in results) {
      for (final c in list) {
        final t = c.track;
        if (isVietnameseVPopTrack(t)) continue;
        if (!passesStrictOfficialFilter(t)) continue;
        final titleKey = _normalizeSongBaseKey(t.title);
        if (seenIds.contains(t.id) ||
            (titleKey.isNotEmpty && seenTitles.contains(titleKey))) {
          continue;
        }
        seenIds.add(t.id);
        if (titleKey.isNotEmpty) seenTitles.add(titleKey);
        merged.add(t);
        if (merged.length >= 20) return merged;
      }
    }

    if (merged.length >= 6) return merged;
    final rssUs = await _fetchChart(
      'https://rss.applemarketingtools.com/api/v2/us/music/most-played/25/songs.json',
      'https://itunes.apple.com/us/rss/topsongs/limit=25/json',
    );
    return rssUs.isNotEmpty ? rssUs : _fallbackGlobalTracks;
  }

  static Future<List<Track>> fetchNewVPopReleases() async {
    const queries = [
      'Nhạc Việt Mới Ra Mắt 2026 Official',
      'Sơn Tùng M-TP HIEUTHUHAI SOOBIN RPT MCK mới nhất',
      'Dương Domic Quang Hùng MasterD Rhyder tlinh Wren Evans mới',
      'Vũ. AMEE MONO Phương Mỹ Chi Hòa Minzy Trúc Nhân buitruonglinh',
    ];
    final results = await Future.wait(
      queries.map(
        (q) => _searchYouTubeMusicSongs(
          q,
          preferredArtists: const {},
          prefersVietnamese: true,
          gl: 'VN',
          hl: 'vi',
        ),
      ),
    );

    final merged = <Track>[];
    final seenIds = <String>{};
    final seenTitles = <String>{};
    for (final list in results) {
      for (final c in list) {
        final t = c.track;
        if (!isVietnameseVPopTrack(t)) continue;
        if (!passesStrictOfficialFilter(t)) continue;
        if (!passesEraFreshnessFilter(t)) continue;
        final titleKey = _normalizeSongBaseKey(t.title);
        if (seenIds.contains(t.id) ||
            (titleKey.isNotEmpty && seenTitles.contains(titleKey))) {
          continue;
        }
        seenIds.add(t.id);
        if (titleKey.isNotEmpty) seenTitles.add(titleKey);
        merged.add(t);
      }
    }

    merged.sort((a, b) {
      final aTop = isTopCurrentVPopArtist(a) ? 1 : 0;
      final bTop = isTopCurrentVPopArtist(b) ? 1 : 0;
      return bTop.compareTo(aTop);
    });
    return merged.take(16).toList();
  }

  static Future<List<Track>> fetchVietnamesePodcasts() async {
    const queries = [
      'Vietcetera Have A Sip podcast',
      'Tri Kỷ Cảm Xúc Đắp Chăn Nằm Nghe Tun Kể podcast',
      'Giang Ơi Radio Sunhuyn Podcast The Present Writer',
      'HIEU.TV Amateur Psychology Spiderum podcast',
      'Mây Podcast Lên Thuyền Đi Bít Tất podcast',
      'Podcast kể chuyện đêm khuya chữa lành tài chính',
    ];

    final results = await Future.wait(
      queries.map((q) => _searchPodcastEpisodes(q, maxDurationSec: 10800)),
    );

    final merged = <Track>[];
    final seenIds = <String>{};
    for (final list in results) {
      for (final t in list) {
        if (seenIds.add(t.id)) {
          merged.add(t);
          if (merged.length >= 36) return merged;
        }
      }
    }
    return merged;
  }

  static Future<List<Track>> searchPodcasts(String query) async {
    final cleaned = query.trim();
    if (cleaned.isEmpty) return const [];
    final q = cleaned.toLowerCase().contains('podcast')
        ? cleaned
        : '$cleaned podcast';
    final results = await Future.wait([
      _searchPodcastEpisodes(q, maxDurationSec: 10800, limit: 14),
      if (q != cleaned)
        _searchPodcastEpisodes(cleaned, maxDurationSec: 10800, limit: 10),
    ]);
    final merged = <Track>[];
    final seen = <String>{};
    for (final list in results) {
      for (final t in list) {
        if (seen.add(t.id)) merged.add(t);
      }
    }
    return merged;
  }

  static Future<List<Track>> _searchPodcastEpisodes(
    String query, {
    int maxDurationSec = 10800,
    int limit = 8,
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
          'query': query,
        },
      );

      final root = res.data;
      if (root is! Map) return const [];
      final episodes = <Track>[];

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
          final vid = extractValidVideoId(vr['videoId']?.toString());
          if (vid != null) {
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
            if (duration >= 180 &&
                duration <= maxDurationSec &&
                title.trim().isNotEmpty) {
              final thumbs = vr['thumbnail']?['thumbnails'];
              String thumbUrl = 'https://i.ytimg.com/vi/$vid/hqdefault.jpg';
              if (thumbs is List && thumbs.isNotEmpty && thumbs.last is Map) {
                final rawThumb = (thumbs.last['url'] ?? '').toString();
                if (rawThumb.startsWith('http')) {
                  thumbUrl = HighResArtworkHelper.upgrade(rawThumb, size: 720);
                }
              }
              episodes.add(
                Track(
                  id: vid,
                  title: title.trim(),
                  artist: author.trim().isNotEmpty ? author.trim() : 'Podcast',
                  album: 'Podcast',
                  artworkUrl: thumbUrl,
                  duration: duration,
                  genre: 'Podcast',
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
      return episodes.take(limit).toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<List<AlbumSummary>> fetchNewOfficialAlbums() async {
    const queries = [
      'RPT MCK 99% HIEUTHUHAI Ai Cũng Phải Bắt Đầu Từ Đâu Đó',
      'SOOBIN Bật Nó Lên Wren Evans Loi Choi tlinh Ái',
      'Sơn Tùng M-TP Vũ. Bảo Tàng Của Nuối Tiếc GREY D',
      'Obito Đánh Đổi Dương Domic Quang Hùng MasterD',
    ];
    final results = await Future.wait(
      queries.map((q) => _searchAlbumsInnerTube(q)),
    );
    final merged = <AlbumSummary>[];
    final seenIds = <String>{};
    final seenKeys = <String>{};
    for (final list in results) {
      for (final album in list) {
        if (!album.id.startsWith('MPREb_')) continue;
        final key =
            '${_normalizeSongBaseKey(album.title)}|${album.artist.toLowerCase().trim()}';
        if (seenIds.contains(album.id) || seenKeys.contains(key)) continue;
        seenIds.add(album.id);
        seenKeys.add(key);
        merged.add(album);
        if (merged.length >= 12) return merged;
      }
    }
    return merged;
  }

  static Future<List<Playlist>> getHomeShelves() async {
    final results = await Future.wait([
      fetchVietnamTrendingVPop(),
      fetchGlobalUsUkHits(),
      fetchVietnamesePodcasts(),
    ]);

    final vnTracks = results[0].isNotEmpty ? results[0] : _fallbackVPopTracks;
    final usTracks = results[1].isNotEmpty ? results[1] : _fallbackGlobalTracks;
    final podcasts = results[2];

    return [
      Playlist(
        id: 'rss-vn-songs',
        name: 'Bảng xếp hạng Trending V-Pop',
        description: 'Top bài hát V-Pop Gen Z thịnh hành nhất tại Việt Nam.',
        owner: 'Khang Music',
        artworkUrl: vnTracks.first.artworkUrl,
        tracks: vnTracks,
        type: 'playlist',
      ),
      Playlist(
        id: 'rss-us-songs',
        name: 'Nhạc Quốc Tế Thịnh Hành',
        description: 'Những bản hit US-UK & quốc tế thịnh hành nhất hiện nay.',
        owner: 'Khang Music',
        artworkUrl: usTracks.first.artworkUrl,
        tracks: usTracks,
        type: 'playlist',
      ),
      if (podcasts.isNotEmpty)
        Playlist(
          id: 'vn-podcasts',
          name: 'Podcast & Tâm Sự',
          description: 'Các tập Podcast nổi bật dành cho giới trẻ Việt Nam.',
          owner: 'Khang Music',
          artworkUrl: podcasts.first.artworkUrl,
          tracks: podcasts,
          type: 'podcast',
        ),
    ];
  }

  static Future<List<String>> fetchAutocompleteSuggestions(
    String query, {
    List<String> localHistory = const [],
    List<Track> likedSongs = const [],
    List<Track> recentHistory = const [],
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final qLower = trimmed.toLowerCase();

    final merged = <String>[];
    final seen = <String>{};

    const spamKeywords = [
      'karaoke',
      'kara',
      'beat',
      'tone nam',
      'tone nu',
      'tone nữ',
      'hop am',
      'hợp âm',
      'loi bai hat',
      'lời bài hát',
      'lyric',
      '1 gio',
      '1 giờ',
      '1 hour',
      'sped up',
      'speed up',
      'slowed',
      'nightcore',
      '8d',
      'nhac chuong',
      'nhạc chuông',
      'cover',
    ];

    bool isCleanSuggestion(String s) {
      if (s.contains('\uFFFD') || s.contains('?')) return false;
      final lower = s.toLowerCase();
      for (final kw in spamKeywords) {
        if (lower.contains(kw) && !qLower.contains(kw)) {
          return false;
        }
      }
      return true;
    }

    void addCandidate(String s) {
      final clean = s.trim();
      final key = clean.toLowerCase();
      if (clean.isEmpty || seen.contains(key) || !isCleanSuggestion(clean)) {
        return;
      }
      seen.add(key);
      merged.add(clean);
    }

    try {
      final res = await _dio.get<List<int>>(
        'https://suggestqueries-clients6.youtube.com/complete/search',
        queryParameters: {
          'client': 'firefox',
          'ds': 'yt',
          'hl': 'vi',
          'gl': 'vn',
          'ie': 'utf-8',
          'oe': 'utf-8',
          'q': trimmed,
        },
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(milliseconds: 1800),
        ),
      );
      if (res.statusCode == 200 && res.data != null) {
        var body = utf8.decode(res.data!, allowMalformed: true).trim();
        final openParen = body.indexOf('(');
        final closeParen = body.lastIndexOf(')');
        if (openParen != -1 && closeParen > openParen) {
          body = body.substring(openParen + 1, closeParen);
        }
        final decoded = jsonDecode(body);
        if (decoded is List && decoded.length >= 2 && decoded[1] is List) {
          for (final item in decoded[1] as List) {
            final text = item is List && item.isNotEmpty
                ? item.first.toString()
                : item.toString();
            addCandidate(text);
            if (merged.length >= 8) break;
          }
        }
      }
    } catch (_) {}

    if (merged.isEmpty) {
      for (final h in localHistory) {
        if (h.toLowerCase().contains(qLower)) addCandidate(h);
      }
      for (final t in [...likedSongs, ...recentHistory]) {
        if (t.title.toLowerCase().contains(qLower)) addCandidate(t.title);
        if (t.artist.toLowerCase().contains(qLower)) addCandidate(t.artist);
      }
    }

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
    final m = RegExp(r'(\d+(?:\.\d+)?)\s*([kmb]|nghìn|ngàn|triệu|tỷ)?').firstMatch(lower);
    if (m == null) return 0;
    final numVal = double.tryParse(m.group(1) ?? '0') ?? 0;
    final unit = m.group(2) ?? '';
    if (unit == 'k' || unit == 'nghìn' || unit == 'ngàn') {
      return (numVal * 1000).round();
    }
    if (unit == 'm' || unit == 'triệu') {
      return (numVal * 1000000).round();
    }
    if (unit == 'b' || unit == 'tỷ') {
      return (numVal * 1000000000).round();
    }
    return numVal.round();
  }

  static Future<List<Track>> _searchYouTubeExactOrder(String query) async {
    try {
      final res = await _dio.post<dynamic>(
        'https://www.youtube.com/youtubei/v1/search?prettyPrint=false',
        options: Options(
          headers: const {
            'Content-Type': 'application/json',
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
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
          'query': query,
        },
      );

      final root = res.data;
      if (root is! Map) return const [];
      final tier1Official = <Track>[];
      final tier2Standard = <Track>[];
      final tier3Unofficial = <Track>[];
      final seenIds = <String>{};
      final queryLower = query.toLowerCase();
      const junkTags = [
        'cover', 'remix', 'lofi', 'lo-fi', 'sped up', 'slowed',
        'mashup', 'nightcore', 'karaoke', '8d', 'wedj', 'dj ',
      ];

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
          if (videoId.length == 11 && !seenIds.contains(videoId)) {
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
            if (isLive || (duration > 0 && duration < 55)) return;

            final badges = vr['ownerBadges'];
            bool verified = false;
            if (badges is List) {
              verified = badges.any(
                (b) =>
                    b.toString().toLowerCase().contains('verified') ||
                    b.toString().toLowerCase().contains('artist'),
              );
            }

            final thumbs = vr['thumbnail']?['thumbnails'];
            String thumbUrl = 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';
            if (thumbs is List && thumbs.isNotEmpty && thumbs.last is Map) {
              final rawThumb = (thumbs.last['url'] ?? '').toString();
              if (rawThumb.startsWith('http')) thumbUrl = rawThumb;
            }
            final cleanArtist = author.replaceAll(' - Topic', '').trim();
            final trimmedTitle = title.trim();
            if (trimmedTitle.isNotEmpty) {
              seenIds.add(videoId);
              final track = Track(
                id: videoId,
                title: trimmedTitle,
                artist: cleanArtist.isNotEmpty ? cleanArtist : 'YouTube',
                album: 'YouTube',
                artworkUrl: HighResArtworkHelper.upgrade(thumbUrl, size: 1200),
                duration: duration,
              );

              final tLower = trimmedTitle.toLowerCase();
              final aLower = author.toLowerCase();
              final isJunk = junkTags.any(
                (tag) =>
                    !queryLower.contains(tag) &&
                    (tLower.contains(tag) || aLower.contains(tag)),
              );
              final isOfficial = verified ||
                  aLower.contains('official') ||
                  aLower.contains('vevo') ||
                  aLower.contains('- topic') ||
                  tLower.contains('official music video') ||
                  tLower.contains('official mv') ||
                  tLower.contains('official audio') ||
                  tLower.contains('official lyric video') ||
                  tLower.contains('official equalizer') ||
                  tLower.contains('official visualizer') ||
                  tLower.contains('official video');

              if (isJunk) {
                tier3Unofficial.add(track);
              } else if (isOfficial) {
                tier1Official.add(track);
              } else {
                tier2Standard.add(track);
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
      return [...tier1Official, ...tier2Standard, ...tier3Unofficial];
    } catch (_) {
      return const [];
    }
  }

  // ignore: unused_element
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

    if (isOfficialChannel) score += 95;
    if (titleLower.contains('official music video') ||
        titleLower.contains('official mv') ||
        titleLower.contains('official lyric video') ||
        titleLower.contains('official audio') ||
        titleLower.contains('official equalizer') ||
        titleLower.contains('official visualizer')) {
      score += 85;
    } else if (titleLower.contains('official')) {
      score += 45;
    }

    if (artistLower.contains('official') ||
        artistLower.contains('vevo') ||
        artistLower.endsWith('- topic')) {
      score += 65;
    }

    final isUnofficialLyrics = (titleLower.contains('lyrics') ||
            titleLower.contains('lyric')) &&
        !titleLower.contains('official') &&
        !isOfficialChannel;
    if (isUnofficialLyrics || artistLower.contains('lyric')) {
      score -= 95;
    }

    const junkTags = [
      'cover', 'remix', 'lofi', 'lo-fi', 'sped up', 'slowed',
      'mashup', 'nightcore', 'karaoke', '8d', 'piano version', 'guitar version',
    ];
    for (final tag in junkTags) {
      if (!queryLower.contains(tag) &&
          (titleLower.contains(tag) || artistLower.contains(tag))) {
        score -= 65;
        break;
      }
    }

    final primaryArtist = track.artist.split(',').first.trim().toLowerCase();
    if (preferredArtists.contains(primaryArtist)) {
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
              'location': 'VN',
            },
          },
          'query': query,
          'params': 'EgWKAQIYAWoKEAMQBBAJEAoQBQ%3D%3D',
        },
      );

      final root = res.data;
      if (root is! Map) return const [];
      final albums = <AlbumSummary>[];
      final seenIds = <String>{};
      final seenKeys = <String>{};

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
          final browseId = (item['navigationEndpoint']?['browseEndpoint']
                      ?['browseId'] ??
                  '')
              .toString()
              .trim();
          if (browseId.startsWith('MPREb_') && !seenIds.contains(browseId)) {
            final cols = item['flexColumns'];
            String title = '';
            String artist = '';
            String? year;
            if (cols is List && cols.isNotEmpty) {
              title = readRuns(
                cols[0]?['musicResponsiveListItemFlexColumnRenderer']?['text'],
              );
              if (cols.length > 1) {
                final sub = readRuns(
                  cols[1]?['musicResponsiveListItemFlexColumnRenderer']
                      ?['text'],
                );
                final parts = sub
                    .split('•')
                    .map((p) => p.trim())
                    .where((p) => p.isNotEmpty)
                    .toList();
                for (final part in parts) {
                  if (RegExp(r'^(19|20)\d{2}$').hasMatch(part)) {
                    year = part;
                  } else if (part.toLowerCase() != 'album' &&
                      part.toLowerCase() != 'ep' &&
                      part.toLowerCase() != 'single' &&
                      part.toLowerCase() != 'đĩa đơn' &&
                      artist.isEmpty) {
                    artist = part;
                  }
                }
              }
            }

            final thumbs = item['thumbnail']?['musicThumbnailRenderer']
                ?['thumbnail']?['thumbnails'];
            String thumbUrl = kFallbackArtwork;
            if (thumbs is List && thumbs.isNotEmpty && thumbs.last is Map) {
              final raw = (thumbs.last['url'] ?? '').toString();
              if (raw.startsWith('http')) {
                thumbUrl = HighResArtworkHelper.upgrade(raw, size: 1080);
              }
            }

            final key =
                '${_normalizeSongBaseKey(title)}|${artist.toLowerCase().trim()}';
            if (title.isNotEmpty && !seenKeys.contains(key)) {
              seenIds.add(browseId);
              seenKeys.add(key);
              albums.add(
                AlbumSummary(
                  id: browseId,
                  title: title.trim(),
                  artist: artist.isNotEmpty ? artist : 'YouTube Music',
                  artworkUrl: thumbUrl,
                  year: year,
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
      return albums.take(12).toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<AlbumSummary> fetchAlbumDetail(AlbumSummary album) async {
    final cached = HiveCacheService.getAlbumDetailSync(album.id);
    if (cached != null && cached.tracks.isNotEmpty) {
      return cached;
    }

    if (album.id.startsWith('MPREb_')) {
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
            receiveTimeout: const Duration(seconds: 6),
          ),
          data: {
            'context': {
              'client': {
                'clientName': 'WEB_REMIX',
                'clientVersion': '1.20240724.01.00',
                'hl': 'vi',
                'gl': 'VN',
                'location': 'VN',
              },
            },
            'browseId': album.id,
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
              String? vid = extractValidVideoId(
                item['playlistItemData']?['videoId']?.toString(),
              );
              vid ??= extractValidVideoId(
                item['overlay']?['musicItemThumbnailOverlayRenderer']
                        ?['content']?['musicPlayButtonRenderer']
                        ?['playNavigationEndpoint']?['watchEndpoint']
                        ?['videoId']
                    ?.toString(),
              );
              if (vid != null && !seenIds.contains(vid)) {
                final cols = item['flexColumns'];
                String title = '';
                String artist = album.artist;
                if (cols is List && cols.isNotEmpty) {
                  title = readRuns(
                    cols[0]?['musicResponsiveListItemFlexColumnRenderer']
                        ?['text'],
                  );
                  if (cols.length > 1) {
                    final sub = readRuns(
                      cols[1]?['musicResponsiveListItemFlexColumnRenderer']
                          ?['text'],
                    );
                    if (sub.isNotEmpty &&
                        !sub.toLowerCase().contains('lượt phát') &&
                        !sub.toLowerCase().contains('plays')) {
                      artist = sub.split('•').first.trim();
                    }
                  }
                }
                int duration = 0;
                final fixedCols = item['fixedColumns'];
                if (fixedCols is List && fixedCols.isNotEmpty) {
                  final durStr = readRuns(
                    fixedCols.first?['musicResponsiveListItemFixedColumnRenderer']
                        ?['text'],
                  );
                  duration = _parseDurationText(durStr);
                }
                if (title.isNotEmpty) {
                  seenIds.add(vid);
                  tracks.add(
                    Track(
                      id: vid,
                      title: _cleanTrackTitle(title),
                      artist: artist.isNotEmpty ? artist : album.artist,
                      album: album.title,
                      artworkUrl: HighResArtworkHelper.upgrade(
                        album.artworkUrl,
                        size: 1080,
                      ),
                      duration: duration,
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
          if (tracks.isNotEmpty) {
            final fullAlbum = album.copyWith(
              trackCount: tracks.length,
              tracks: tracks,
            );
            await HiveCacheService.saveAlbumDetail(fullAlbum);
            return fullAlbum;
          }
        }
      } catch (_) {}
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
            ? HighResArtworkHelper.upgrade(v.thumbnails.highResUrl, size: 1080)
            : HighResArtworkHelper.upgrade(album.artworkUrl, size: 1080);
        tracks.add(
          Track(
            id: vid,
            title: _cleanTrackTitle(v.title),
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

  static Future<List<_ScoredCandidate>> _searchYouTubeMusicSongs(
    String query, {
    required Set<String> preferredArtists,
    required bool prefersVietnamese,
    String gl = 'VN',
    String hl = 'vi',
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
              'hl': hl,
              'gl': gl,
              'location': gl,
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
          String? videoId = extractValidVideoId(
            item['playlistItemData']?['videoId']?.toString(),
          );
          videoId ??= extractValidVideoId(
            item['overlay']?['musicItemThumbnailOverlayRenderer']?['content']
                    ?['musicPlayButtonRenderer']?['playNavigationEndpoint']
                    ?['watchEndpoint']?['videoId']
                ?.toString(),
          );
          if (videoId == null) {
            final flexCols = item['flexColumns'];
            if (flexCols is List && flexCols.isNotEmpty) {
              final runs = flexCols[0]?['musicResponsiveListItemFlexColumnRenderer']
                  ?['text']?['runs'];
              if (runs is List && runs.isNotEmpty && runs.first is Map) {
                videoId = extractValidVideoId(
                  runs.first['navigationEndpoint']?['watchEndpoint']?['videoId']
                      ?.toString(),
                );
              }
            }
          }
          if (videoId != null) {
            final cols = item['flexColumns'];
            String rawTitle = '';
            String artist = '';
            String album = 'YouTube Music';
            int duration = 0;

            if (cols is List && cols.isNotEmpty) {
              rawTitle = readRunsText(
                cols[0]?['musicResponsiveListItemFlexColumnRenderer']?['text'],
              );
              if (cols.length > 1) {
                final subText = readRunsText(
                  cols[1]?['musicResponsiveListItemFlexColumnRenderer']?['text'],
                );
                final parts = subText
                    .split('•')
                    .map((p) => p.trim())
                    .where((p) => p.isNotEmpty)
                    .toList();
                if (parts.isNotEmpty) {
                  artist = parts.first;
                }
                for (final part in parts.skip(1)) {
                  if (RegExp(r'^\d{1,2}:\d{2}(?::\d{2})?$').hasMatch(part)) {
                    duration = _parseDurationText(part);
                  } else if (album == 'YouTube Music' &&
                      !part.toLowerCase().contains('lượt phát') &&
                      !part.toLowerCase().contains('plays')) {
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
              final score = _computeSmartScore(
                    track: track,
                    queryLower: queryLower,
                    viewCount: 500000,
                    isOfficialChannel: true,
                    isLive: false,
                    preferredArtists: preferredArtists,
                    prefersVietnamese: prefersVietnamese,
                  ) +
                  40;
              if (score > -50) {
                candidates.add(
                  _ScoredCandidate(
                    track: track,
                    viewCount: 500000,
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

  // ignore: unused_element
  static List<Track> _dedupeRepresentativeSongs(
    List<_ScoredCandidate> scored, {
    required String userQuery,
  }) {
    final grouped = <String, List<_ScoredCandidate>>{};
    final groupOrder = <String>[];

    for (final c in scored) {
      if (extractValidVideoId(c.track.id) == null) continue;
      if (!passesStrictOfficialFilter(c.track, userQuery: userQuery)) {
        continue;
      }
      final baseKey = _normalizeSongBaseKey(c.track.title);
      if (baseKey.isEmpty) continue;
      if (!grouped.containsKey(baseKey)) {
        grouped[baseKey] = [];
        groupOrder.add(baseKey);
      }
      grouped[baseKey]!.add(c);
    }

    final result = <Track>[];
    final seenIds = <String>{};

    for (final key in groupOrder) {
      final list = grouped[key]!..sort((a, b) => b.score.compareTo(a.score));

      _ScoredCandidate? original;
      _ScoredCandidate? secondMatch;

      for (final c in list) {
        if (seenIds.contains(c.track.id)) continue;
        final isVariant = _variantTagRegex.hasMatch(c.track.title);
        if (!isVariant && original == null) {
          original = c;
        } else {
          secondMatch ??= c;
        }
        if (original != null && secondMatch != null) break;
      }

      if (original != null) {
        seenIds.add(original.track.id);
        result.add(original.track);
      } else if (list.isNotEmpty) {
        final fallback = list.first;
        if (!seenIds.contains(fallback.track.id)) {
          seenIds.add(fallback.track.id);
          result.add(fallback.track);
        }
      }

      if (result.length >= 20) break;
    }

    return result;
  }

  // ignore: unused_element
  static Future<List<_ScoredCandidate>> _searchYouTubeMusicTopResult(
    String query, {
    required Set<String> preferredArtists,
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
              'location': 'VN',
            },
          },
          'query': query,
        },
      );

      final root = res.data;
      if (root is! Map) return const [];
      final results = <_ScoredCandidate>[];
      final seen = <String>{};
      int rankIdx = 0;

      void walk(dynamic node) {
        if (node is List) {
          for (final c in node) {
            walk(c);
          }
          return;
        }
        if (node is! Map) return;

        final card = node['musicCardShelfRenderer'];
        if (card is Map) {
          final vid = extractValidVideoId(
            card['title']?['runs'] is List && (card['title']['runs'] as List).isNotEmpty
                ? (card['title']['runs'][0]['navigationEndpoint']
                        ?['watchEndpoint']?['videoId'])
                    ?.toString()
                : null,
          );
          if (vid != null && seen.add(vid)) {
            final titleRuns = card['title']?['runs'];
            final title = titleRuns is List
                ? titleRuns.map((r) => (r['text'] ?? '').toString()).join().trim()
                : '';
            final subRuns = card['subtitle']?['runs'];
            String artist = '';
            int durationSec = 210;
            if (subRuns is List) {
              final parts = subRuns
                  .map((r) => (r['text'] ?? '').toString().trim())
                  .where((s) =>
                      s.isNotEmpty &&
                      s != '•' &&
                      s.toLowerCase() != 'song' &&
                      s.toLowerCase() != 'bài hát' &&
                      s.toLowerCase() != 'video')
                  .toList();
              for (final p in parts) {
                if (RegExp(r'^\d+:\d+$').hasMatch(p)) {
                  final parsed = _parseDurationText(p);
                  if (parsed > 30) durationSec = parsed;
                } else if (artist.isEmpty &&
                    !p.toLowerCase().contains('lượt') &&
                    !p.toLowerCase().contains('views')) {
                  artist = p;
                }
              }
            }
            final thumbs = card['thumbnail']?['musicThumbnailRenderer']
                ?['thumbnail']?['thumbnails'];
            String thumbUrl = 'https://i.ytimg.com/vi/$vid/hqdefault.jpg';
            if (thumbs is List && thumbs.isNotEmpty && thumbs.last is Map) {
              final raw = (thumbs.last['url'] ?? '').toString();
              if (raw.startsWith('http')) {
                thumbUrl = HighResArtworkHelper.upgrade(raw, size: 600);
              }
            }
            if (title.isNotEmpty) {
              results.add(
                _ScoredCandidate(
                  track: Track(
                    id: vid,
                    title: _cleanTrackTitle(title),
                    artist: artist.isNotEmpty ? artist : 'YouTube Music',
                    album: _cleanTrackTitle(title),
                    artworkUrl: thumbUrl,
                    duration: durationSec,
                  ),
                  viewCount: 5000000,
                  isOfficialChannel: true,
                  isLive: false,
                  score: 620,
                ),
              );
            }
          }
        }

        final listItem = node['musicResponsiveListItemRenderer'];
        if (listItem is Map) {
          final vid = extractValidVideoId(
            listItem['playlistItemData']?['videoId']?.toString() ??
                listItem['overlay']?['musicItemThumbnailOverlayRenderer']
                    ?['content']?['musicPlayButtonRenderer']
                    ?['playNavigationEndpoint']?['watchEndpoint']?['videoId']
                    ?.toString(),
          );
          if (vid != null && seen.add(vid)) {
            final flex = listItem['flexColumns'];
            String title = '';
            String artist = '';
            int durationSec = 210;
            if (flex is List && flex.isNotEmpty) {
              final r0 = flex[0]?['musicResponsiveListItemFlexColumnRenderer']
                  ?['text']?['runs'];
              if (r0 is List && r0.isNotEmpty) {
                title = r0.map((e) => (e['text'] ?? '').toString()).join().trim();
              }
              if (flex.length > 1) {
                final r1 = flex[1]?['musicResponsiveListItemFlexColumnRenderer']
                    ?['text']?['runs'];
                if (r1 is List && r1.isNotEmpty) {
                  for (final r in r1) {
                    final s = (r['text'] ?? '').toString().trim();
                    if (s.isEmpty || s == '•') continue;
                    if (RegExp(r'^\d+:\d+$').hasMatch(s)) {
                      final parsed = _parseDurationText(s);
                      if (parsed > 30) durationSec = parsed;
                    } else if (artist.isEmpty &&
                        s.toLowerCase() != 'song' &&
                        s.toLowerCase() != 'bài hát' &&
                        s.toLowerCase() != 'video' &&
                        !s.toLowerCase().contains('lượt') &&
                        !s.toLowerCase().contains('views')) {
                      artist = s;
                    }
                  }
                }
              }
            }
            final thumbs = listItem['thumbnail']?['musicThumbnailRenderer']
                ?['thumbnail']?['thumbnails'];
            String thumbUrl = 'https://i.ytimg.com/vi/$vid/hqdefault.jpg';
            if (thumbs is List && thumbs.isNotEmpty && thumbs.last is Map) {
              final raw = (thumbs.last['url'] ?? '').toString();
              if (raw.startsWith('http')) {
                thumbUrl = HighResArtworkHelper.upgrade(raw, size: 600);
              }
            }
            if (title.isNotEmpty) {
              final rankBonus = (220 - rankIdx * 14).clamp(20, 220);
              rankIdx++;
              final track = Track(
                id: vid,
                title: _cleanTrackTitle(title),
                artist: artist.isNotEmpty ? artist : 'YouTube Music',
                album: _cleanTrackTitle(title),
                artworkUrl: thumbUrl,
                duration: durationSec,
              );
              results.add(
                _ScoredCandidate(
                  track: track,
                  viewCount: 0,
                  isOfficialChannel: true,
                  isLive: false,
                  score: rankBonus +
                      _computeSmartScore(
                        track: track,
                        queryLower: query.toLowerCase(),
                        viewCount: 0,
                        isOfficialChannel: true,
                        isLive: false,
                        preferredArtists: preferredArtists,
                        prefersVietnamese: prefersVietnamese,
                      ),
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
      return results;
    } catch (_) {
      return const [];
    }
  }

  static Future<SearchResponse> searchMusic(
    String query, {
    Set<String> preferredArtists = const {},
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

    final normalizedQuery = normalizeSearchQuery(trimmed);
    final cacheKey = 'ytm9_official:${trimmed.toLowerCase()}';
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
        return SearchResponse(
          tracks: cachedTracks,
          artists: cachedArtists,
          albums: cachedAlbums,
          playlists: cachedPlaylists,
        );
      }
    }

    final parallelResults = await Future.wait([
      _searchYouTubeExactOrder(trimmed),
      _searchAlbumsInnerTube(normalizedQuery),
    ]);

    var exactTracks = parallelResults[0] as List<Track>;
    final albums = parallelResults[1] as List<AlbumSummary>;

    if (exactTracks.isEmpty) {
      exactTracks = await _searchYouTubeExplodeFallback(trimmed);
    }

    final deduped = exactTracks.take(24).toList();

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

  static const List<String> _nonArtistChannelKeywords = [
    'entertainment',
    'records',
    'media',
    'production',
    'music network',
    'lyrics',
    'lyric',
    'studio',
    'company',
    'pops music',
    'yeah1',
    'metub',
    'bh media',
    '1989s',
    'm-tp entertainment',
    'space speakers label',
    'st.319',
    's-music',
    'official channel',
    'vevo',
    'topic',
    'channel',
    'compilation',
    'nonstop',
  ];

  static bool isOfficialRealArtistName(String name) {
    final lower = name.trim().toLowerCase();
    if (lower.isEmpty || lower == 'unknown artist' || lower == 'youtube music') {
      return false;
    }
    return !_nonArtistChannelKeywords.any((k) => lower.contains(k));
  }

  static String extractRealArtistQuery(
    String rawArtist, {
    String? fallbackTitle,
  }) {
    final parts = rawArtist
        .split(RegExp(r'[,&•/×xX]|feat\.?|ft\.?', caseSensitive: false))
        .map((s) => s.replaceAll(' - Topic', '').trim())
        .where((s) => s.isNotEmpty)
        .toList();

    for (final part in parts) {
      if (isOfficialRealArtistName(part)) {
        return part;
      }
    }

    if (fallbackTitle != null && fallbackTitle.trim().isNotEmpty) {
      final t = fallbackTitle.trim();
      final dashParts = t.split(RegExp(r'\s[-–—|]\s'));
      if (dashParts.length >= 2) {
        for (final seg in dashParts.reversed) {
          final clean = seg
              .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), '')
              .trim();
          if (clean.length >= 2 &&
              clean.length <= 36 &&
              isOfficialRealArtistName(clean)) {
            return clean;
          }
        }
      }
    }

    return parts.isNotEmpty ? parts.first : rawArtist.trim();
  }

  static Future<ArtistSearchResult?> resolveOfficialArtist(
    String rawArtist, {
    String? fallbackTitle,
  }) async {
    final query = extractRealArtistQuery(
      rawArtist,
      fallbackTitle: fallbackTitle,
    );
    if (query.isEmpty) return null;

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
          'query': query,
          'params': 'EgWKAQIgAWoKEAMQBBAJEAoQBQ%3D%3D',
        },
      );

      final root = res.data;
      if (root is! Map) return null;

      final candidates = <ArtistSearchResult>[];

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
          final browseId = (item['navigationEndpoint']?['browseEndpoint']
                  ?['browseId'] ??
              '')
              .toString();
          if (browseId.startsWith('UC')) {
            final flex = item['flexColumns'];
            String name = '';
            String subs = '';
            if (flex is List && flex.isNotEmpty) {
              final r0 = flex[0]?['musicResponsiveListItemFlexColumnRenderer']
                  ?['text']?['runs'];
              if (r0 is List && r0.isNotEmpty) {
                name = r0.map((e) => (e['text'] ?? '').toString()).join().trim();
              }
              if (flex.length > 1) {
                final r1 = flex[1]?['musicResponsiveListItemFlexColumnRenderer']
                    ?['text']?['runs'];
                if (r1 is List && r1.isNotEmpty) {
                  subs =
                      r1.map((e) => (e['text'] ?? '').toString()).join().trim();
                }
              }
            }
            if (name.isNotEmpty && isOfficialRealArtistName(name)) {
              final thumbs = item['thumbnail']?['musicThumbnailRenderer']
                  ?['thumbnail']?['thumbnails'];
              String avatar = kFallbackArtwork;
              if (thumbs is List && thumbs.isNotEmpty && thumbs.last is Map) {
                final rawUrl = (thumbs.last['url'] ?? '').toString();
                if (rawUrl.startsWith('http')) {
                  avatar = HighResArtworkHelper.upgrade(rawUrl, size: 720);
                }
              }
              candidates.add(
                ArtistSearchResult(
                  id: browseId,
                  name: name,
                  avatar: avatar,
                  subscribers: subs,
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
      if (candidates.isEmpty) return null;

      final qLower = query.toLowerCase();
      candidates.sort((a, b) {
        final aExact = a.name.toLowerCase() == qLower ? 2 : (a.name.toLowerCase().contains(qLower) ? 1 : 0);
        final bExact = b.name.toLowerCase() == qLower ? 2 : (b.name.toLowerCase().contains(qLower) ? 1 : 0);
        return bExact.compareTo(aExact);
      });
      return candidates.first;
    } catch (_) {
      return null;
    }
  }

  static Future<ArtistProfileData> fetchArtistProfileRealTime(
    String artistName, {
    String? browseId,
    String? fallbackTrackTitle,
  }) async {
    String resolvedId = browseId ?? '';
    String resolvedName = extractRealArtistQuery(
      artistName,
      fallbackTitle: fallbackTrackTitle,
    );
    String avatarUrl = kFallbackArtwork;
    String subscribers = '';

    if (!resolvedId.startsWith('UC')) {
      final found = await resolveOfficialArtist(
        artistName,
        fallbackTitle: fallbackTrackTitle,
      );
      if (found != null) {
        resolvedId = found.id;
        resolvedName = found.name;
        avatarUrl = found.avatar;
        subscribers = found.subscribers ?? '';
      }
    }

    final songs = <Track>[];
    final albums = <AlbumSummary>[];
    final seenSongIds = <String>{};
    final seenAlbumIds = <String>{};

    if (resolvedId.startsWith('UC')) {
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
            receiveTimeout: const Duration(seconds: 6),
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
            'browseId': resolvedId,
          },
        );

        final root = res.data;
        if (root is Map) {
          final header = root['header']?['musicImmersiveHeaderRenderer'] ??
              root['header']?['musicVisualHeaderRenderer'];
          if (header is Map) {
            final titleRuns = header['title']?['runs'];
            if (titleRuns is List && titleRuns.isNotEmpty) {
              final hName =
                  titleRuns.map((r) => (r['text'] ?? '').toString()).join().trim();
              if (hName.isNotEmpty) resolvedName = hName;
            }
            final subRuns = header['subscriptionButton']
                ?['subscribeButtonRenderer']?['subscriberCountText']?['runs'];
            if (subRuns is List && subRuns.isNotEmpty) {
              subscribers =
                  subRuns.map((r) => (r['text'] ?? '').toString()).join().trim();
            }
            final hThumbs = header['thumbnail']?['musicThumbnailRenderer']
                ?['thumbnail']?['thumbnails'] ??
                header['foregroundThumbnail']?['musicThumbnailRenderer']
                ?['thumbnail']?['thumbnails'];
            if (hThumbs is List && hThumbs.isNotEmpty && hThumbs.last is Map) {
              final raw = (hThumbs.last['url'] ?? '').toString();
              if (raw.startsWith('http')) {
                avatarUrl = HighResArtworkHelper.upgrade(raw, size: 1080);
              }
            }
          }

          void walk(dynamic node) {
            if (node is List) {
              for (final child in node) {
                walk(child);
              }
              return;
            }
            if (node is! Map) return;

            final listItem = node['musicResponsiveListItemRenderer'];
            if (listItem is Map) {
              final vid = extractValidVideoId(
                listItem['playlistItemData']?['videoId']?.toString() ??
                    listItem['overlay']?['musicItemThumbnailOverlayRenderer']
                        ?['content']?['musicPlayButtonRenderer']
                        ?['playNavigationEndpoint']?['watchEndpoint']
                        ?['videoId']
                        ?.toString(),
              );
              if (vid != null && seenSongIds.add(vid)) {
                final flex = listItem['flexColumns'];
                String title = '';
                String albumName = resolvedName;
                if (flex is List && flex.isNotEmpty) {
                  final r0 = flex[0]?['musicResponsiveListItemFlexColumnRenderer']
                      ?['text']?['runs'];
                  if (r0 is List && r0.isNotEmpty) {
                    title = r0.map((e) => (e['text'] ?? '').toString()).join().trim();
                  }
                  if (flex.length > 2) {
                    final r2 = flex[2]?['musicResponsiveListItemFlexColumnRenderer']
                        ?['text']?['runs'];
                    if (r2 is List && r2.isNotEmpty) {
                      final a = r2.map((e) => (e['text'] ?? '').toString()).join().trim();
                      if (a.isNotEmpty) albumName = a;
                    }
                  }
                }
                final thumbs = listItem['thumbnail']?['musicThumbnailRenderer']
                    ?['thumbnail']?['thumbnails'];
                String thumbUrl = 'https://i.ytimg.com/vi/$vid/hqdefault.jpg';
                if (thumbs is List && thumbs.isNotEmpty && thumbs.last is Map) {
                  final raw = (thumbs.last['url'] ?? '').toString();
                  if (raw.startsWith('http')) {
                    thumbUrl = HighResArtworkHelper.upgrade(raw, size: 600);
                  }
                }
                if (title.isNotEmpty) {
                  songs.add(
                    Track(
                      id: vid,
                      title: cleanTrackTitle(title),
                      artist: resolvedName,
                      album: albumName,
                      artworkUrl: thumbUrl,
                      duration: 210,
                    ),
                  );
                }
              }
              return;
            }

            final twoRow = node['musicTwoRowItemRenderer'];
            if (twoRow is Map) {
              final bId = (twoRow['navigationEndpoint']?['browseEndpoint']
                      ?['browseId'] ??
                  '')
                  .toString();
              if (bId.startsWith('MPREb_') && seenAlbumIds.add(bId)) {
                final titleRuns = twoRow['title']?['runs'];
                final aTitle = titleRuns is List
                    ? titleRuns.map((r) => (r['text'] ?? '').toString()).join().trim()
                    : '';
                final subRuns = twoRow['subtitle']?['runs'];
                final subText = subRuns is List
                    ? subRuns.map((r) => (r['text'] ?? '').toString()).join().trim()
                    : '';
                final yearMatch = RegExp(r'\b(20\d{2}|19\d{2})\b').firstMatch(subText);
                final thumbs = twoRow['thumbnailRenderer']
                    ?['musicThumbnailRenderer']?['thumbnail']?['thumbnails'];
                String thumbUrl = avatarUrl;
                if (thumbs is List && thumbs.isNotEmpty && thumbs.last is Map) {
                  final raw = (thumbs.last['url'] ?? '').toString();
                  if (raw.startsWith('http')) {
                    thumbUrl = HighResArtworkHelper.upgrade(raw, size: 720);
                  }
                }
                if (aTitle.isNotEmpty) {
                  albums.add(
                    AlbumSummary(
                      id: bId,
                      title: aTitle,
                      artist: resolvedName,
                      artworkUrl: thumbUrl,
                      year: yearMatch?.group(1),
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
        }
      } catch (_) {}
    }

    if (songs.length < 10) {
      final extraSongs = await _searchYouTubeMusicSongs(
        resolvedName,
        preferredArtists: {resolvedName.toLowerCase()},
        prefersVietnamese: _vietnameseRegex.hasMatch(resolvedName),
      );
      for (final c in extraSongs) {
        final t = c.track;
        if (!passesStrictOfficialFilter(t)) continue;
        if (seenSongIds.add(t.id)) {
          songs.add(t);
          if (songs.length >= 30) break;
        }
      }
    }

    if (albums.isEmpty) {
      final extraAlbums = await _searchAlbumsInnerTube(resolvedName);
      for (final a in extraAlbums) {
        if (a.id.startsWith('MPREb_') && seenAlbumIds.add(a.id)) {
          albums.add(a);
          if (albums.length >= 12) break;
        }
      }
    }

    return ArtistProfileData(
      id: resolvedId.isNotEmpty ? resolvedId : 'artist:${resolvedName.toLowerCase()}',
      name: resolvedName,
      artworkUrl: avatarUrl != kFallbackArtwork
          ? avatarUrl
          : (songs.isNotEmpty ? songs.first.artworkUrl : kFallbackArtwork),
      subscribers: subscribers,
      songs: songs,
      albums: albums,
    );
  }

  static const List<Track> _fallbackVPopTracks = [
    Track(
      id: 'ab6g5768788',
      title: 'Đừng Làm Trái Tim Anh Đau',
      artist: 'Sơn Tùng M-TP',
      album: 'Đừng Làm Trái Tim Anh Đau',
      artworkUrl: 'https://i.ytimg.com/vi/ab6g5768788/hqdefault.jpg',
      duration: 279,
      genre: 'V-Pop',
    ),
    Track(
      id: 'zoEtcR5EW08',
      title: 'Chúng Ta Của Tương Lai',
      artist: 'Sơn Tùng M-TP',
      album: 'Chúng Ta Của Tương Lai',
      artworkUrl: 'https://i.ytimg.com/vi/zoEtcR5EW08/hqdefault.jpg',
      duration: 249,
      genre: 'V-Pop',
    ),
    Track(
      id: 'H5v3kku4y6Q',
      title: 'Bật Tình Yêu Lên',
      artist: 'Tăng Duy Tân, Hòa Minzy',
      album: 'Bật Tình Yêu Lên',
      artworkUrl: 'https://i.ytimg.com/vi/H5v3kku4y6Q/hqdefault.jpg',
      duration: 205,
      genre: 'V-Pop',
    ),
    Track(
      id: 'vpop-4',
      title: 'Sau Lời Từ Khước',
      artist: 'Phan Mạnh Quỳnh',
      album: 'MAI OST',
      artworkUrl: 'https://i.ytimg.com/vi/nQJEpLSYs-0/hqdefault.jpg',
      duration: 256,
      genre: 'V-Pop',
    ),
    Track(
      id: 'vpop-5',
      title: 'Nâng Chén Tiêu Sầu',
      artist: 'Bích Phương',
      album: 'Nâng Chén Tiêu Sầu',
      artworkUrl: 'https://i.ytimg.com/vi/xypzmu5mMPY/hqdefault.jpg',
      duration: 214,
      genre: 'V-Pop',
    ),
  ];

  static const List<Track> _fallbackGlobalTracks = [
    Track(
      id: 'kPa7bsKwL-c',
      title: 'Die With A Smile',
      artist: 'Lady Gaga, Bruno Mars',
      album: 'Die With A Smile',
      artworkUrl: 'https://i.ytimg.com/vi/kPa7bsKwL-c/hqdefault.jpg',
      duration: 251,
      genre: 'Pop',
    ),
    Track(
      id: 'V9PVRfjEBTI',
      title: 'Birds of a Feather',
      artist: 'Billie Eilish',
      album: 'HIT ME HARD AND SOFT',
      artworkUrl: 'https://i.ytimg.com/vi/V9PVRfjEBTI/hqdefault.jpg',
      duration: 210,
      genre: 'Pop',
    ),
  ];
}
