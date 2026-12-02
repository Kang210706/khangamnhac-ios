import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/music_models.dart';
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
  ];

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
    if (_cjkRegex.hasMatch(text)) return false;
    if (_nonVnBlocked.any((b) => lower.contains(b))) return false;
    return _vietnameseRegex.hasMatch(text);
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

  static Future<List<Playlist>> getHomeShelves() async {
    final results = await Future.wait([
      _fetchChart(
        'https://rss.applemarketingtools.com/api/v2/vn/music/most-played/25/songs.json',
        'https://itunes.apple.com/vn/rss/topsongs/limit=25/json',
      ),
      _fetchChart(
        'https://rss.applemarketingtools.com/api/v2/us/music/most-played/25/songs.json',
        'https://itunes.apple.com/us/rss/topsongs/limit=25/json',
      ),
    ]);

    final rawVn = results[0];
    final strictVn = rawVn.where(_isStrictVn).toList();
    final vnTracks = strictVn.length >= 6
        ? strictVn
        : (rawVn.isNotEmpty ? rawVn : _fallbackVPopTracks);
    final usTracks = results[1].isNotEmpty ? results[1] : _fallbackGlobalTracks;

    return [
      Playlist(
        id: 'rss-vn-songs',
        name: 'Trending V-Pop',
        description: 'Bảng xếp hạng những ca khúc V-Pop mới và nghe nhiều nhất.',
        owner: 'Khang Music',
        artworkUrl: vnTracks.first.artworkUrl,
        tracks: vnTracks,
        type: 'playlist',
      ),
      Playlist(
        id: 'rss-us-songs',
        name: 'Nhạc Quốc Tế Mới & Thịnh Hành',
        description: 'Những bản hit US-UK & quốc tế thịnh hành nhất hiện nay.',
        owner: 'Khang Music',
        artworkUrl: usTracks.first.artworkUrl,
        tracks: usTracks,
        type: 'playlist',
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

    void addCandidate(String s) {
      final clean = s.trim();
      final key = clean.toLowerCase();
      if (clean.isEmpty || seen.contains(key)) return;
      seen.add(key);
      merged.add(clean);
    }

    for (final h in localHistory) {
      if (h.toLowerCase().contains(qLower)) addCandidate(h);
    }
    for (final t in [...likedSongs, ...recentHistory]) {
      if (t.title.toLowerCase().contains(qLower)) addCandidate(t.title);
      if (t.artist.toLowerCase().contains(qLower)) addCandidate(t.artist);
    }

    try {
      final res = await _dio.get<String>(
        'https://suggestqueries.google.com/complete/search',
        queryParameters: {
          'client': 'firefox',
          'ds': 'yt',
          'hl': 'vi',
          'gl': 'VN',
          'q': trimmed,
        },
        options: Options(
          responseType: ResponseType.plain,
          receiveTimeout: const Duration(milliseconds: 1500),
        ),
      );
      if (res.statusCode == 200 && res.data != null) {
        final decoded = jsonDecode(res.data!);
        if (decoded is List && decoded.length >= 2 && decoded[1] is List) {
          for (final item in decoded[1] as List) {
            addCandidate(item.toString());
            if (merged.length >= 8) break;
          }
        }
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

    final cacheKey = trimmed.toLowerCase();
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
      _searchInnerTubeFast(
        trimmed,
        preferredArtists: preferredArtists,
        prefersVietnamese: prefersVietnamese,
      ),
      _searchAlbumsInnerTube(trimmed),
    ]);

    var scored = parallelResults[0] as List<_ScoredCandidate>;
    final albums = parallelResults[1] as List<AlbumSummary>;

    if (scored.isEmpty) {
      final fallbackYt = await _searchYouTubeExplodeFallback(trimmed);
      scored = fallbackYt
          .map(
            (t) => _ScoredCandidate(
              track: t,
              viewCount: 0,
              isOfficialChannel: false,
              isLive: false,
              score: _computeSmartScore(
                track: t,
                queryLower: cacheKey,
                viewCount: 0,
                isOfficialChannel: false,
                isLive: false,
                preferredArtists: preferredArtists,
                prefersVietnamese: prefersVietnamese,
              ),
            ),
          )
          .where((c) => c.score > -50)
          .toList()
        ..sort((a, b) => b.score.compareTo(a.score));
    }

    final deduped = <Track>[];
    final seenIds = <String>{};
    final seenTitles = <String>{};
    for (final c in scored) {
      final t = c.track;
      final tKey = '${t.title.toLowerCase()}|${t.artist.toLowerCase()}';
      if (seenIds.contains(t.id) || seenTitles.contains(tKey)) continue;
      seenIds.add(t.id);
      seenTitles.add(tKey);
      deduped.add(t);
      if (deduped.length >= 25) break;
    }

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

  static const List<Track> _fallbackGlobalTracks = [
    Track(
      id: 'global-1',
      title: 'Die With A Smile',
      artist: 'Lady Gaga, Bruno Mars',
      album: 'Die With A Smile',
      artworkUrl: kFallbackArtwork,
      duration: 251,
      genre: 'Pop',
    ),
    Track(
      id: 'global-2',
      title: 'Birds of a Feather',
      artist: 'Billie Eilish',
      album: 'HIT ME HARD AND SOFT',
      artworkUrl: kFallbackArtwork,
      duration: 210,
      genre: 'Pop',
    ),
  ];
}
