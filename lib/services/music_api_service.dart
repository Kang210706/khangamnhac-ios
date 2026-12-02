import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/music_models.dart';
import 'youtube_stream_service.dart';

class SearchResponse {
  final List<Track> tracks;
  final List<ArtistSearchResult> artists;
  final List<Playlist> playlists;

  const SearchResponse({
    required this.tracks,
    required this.artists,
    this.playlists = const [],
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

List<Map<String, dynamic>> _parseItunesSearchIsolate(String body) {
  final decoded = jsonDecode(body);
  if (decoded is! Map) return const [];
  final items = decoded['results'];
  if (items is! List) return const [];

  String upgradeArt(String url) {
    if (url.isEmpty) return kFallbackArtwork;
    return url.replaceAllMapped(RegExp(r'/\d+x\d+bb\.'), (_) => '/600x600bb.');
  }

  return items
      .whereType<Map>()
      .map((item) {
        final trackId = (item['trackId'] ?? '').toString();
        final ms = item['trackTimeMillis'];
        final dur = ms is num ? (ms / 1000).round() : 210;
        return <String, dynamic>{
          'id': 'itunes-$trackId',
          'title': (item['trackName'] ?? '').toString(),
          'artist': (item['artistName'] ?? 'Unknown Artist').toString(),
          'album': (item['collectionName'] ?? 'Single').toString(),
          'artworkUrl': upgradeArt((item['artworkUrl100'] ?? '').toString()),
          'duration': dur,
          if (item['primaryGenreName'] != null)
            'genre': item['primaryGenreName'].toString(),
          if (item['trackExplicitness'] == 'explicit') 'explicit': true,
        };
      })
      .where((m) => m['id'] != 'itunes-' && (m['title'] as String).isNotEmpty)
      .toList();
}

class MusicApiService {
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
    'unboxing',
    'behind the scenes',
    'interview',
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

  static List<String> getSearchSuggestions(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    return [
      trimmed,
      '$trimmed official audio',
      '$trimmed lyrics',
      '$trimmed acoustic',
      '$trimmed remix',
    ];
  }

  static int _scoreTrackMatch(Track t, String queryLower) {
    final titleLower = t.title.toLowerCase();
    final artistLower = t.artist.toLowerCase();
    int score = 0;
    if (titleLower == queryLower) score += 100;
    if (titleLower.startsWith(queryLower)) score += 60;
    if (titleLower.contains(queryLower)) score += 40;
    if (artistLower.contains(queryLower)) score += 30;
    if (titleLower.contains('official audio') ||
        titleLower.contains('official mv') ||
        titleLower.contains('lyrics')) {
      score += 20;
    }
    if (!t.id.startsWith('itunes-')) score += 18;
    if (t.duration >= 90 && t.duration <= 480) score += 10;
    return score;
  }

  static Future<SearchResponse> searchMusic(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return const SearchResponse(tracks: [], artists: [], playlists: []);
    }

    final results = await Future.wait([
      _searchItunes(trimmed),
      _searchYouTube(trimmed),
    ]);
    final itunesTracks = results[0];
    final ytTracks = results[1];

    final deduped = <Track>[];
    final seenKeys = <String>{};
    for (final t in [...ytTracks, ...itunesTracks]) {
      final key = '${t.title.toLowerCase()}|${t.artist.toLowerCase()}';
      if (seenKeys.contains(key)) continue;
      seenKeys.add(key);
      deduped.add(t);
    }

    final queryLower = trimmed.toLowerCase();
    deduped.sort(
      (a, b) =>
          _scoreTrackMatch(b, queryLower).compareTo(_scoreTrackMatch(a, queryLower)),
    );

    final topTracks = deduped.take(25).toList();
    final artistsMap = <String, ArtistSearchResult>{};
    final albumGroups = <String, List<Track>>{};

    for (final t in topTracks) {
      final primaryArtist = t.artist.split(RegExp(r'[,&]')).first.trim();
      final artistKey = primaryArtist.toLowerCase();
      if (artistKey.isNotEmpty && !artistsMap.containsKey(artistKey)) {
        artistsMap[artistKey] = ArtistSearchResult(
          id: 'artist-${artistKey.hashCode.abs()}',
          name: primaryArtist,
          avatar: t.artworkUrl,
        );
      }
      final albumKey = t.album.trim();
      if (albumKey.isNotEmpty &&
          albumKey.toLowerCase() != 'single' &&
          albumKey.toLowerCase() != 'youtube music') {
        albumGroups.putIfAbsent(albumKey, () => []).add(t);
      }
    }

    final playlists = albumGroups.entries
        .take(6)
        .map(
          (entry) => Playlist(
            id: 'search-pl-${entry.key.hashCode.abs()}',
            name: entry.key,
            owner: entry.value.first.artist,
            artworkUrl: entry.value.first.artworkUrl,
            tracks: entry.value,
            type: 'album',
          ),
        )
        .toList();

    return SearchResponse(
      tracks: topTracks,
      artists: artistsMap.values.take(6).toList(),
      playlists: playlists,
    );
  }

  static Future<List<Track>> _searchItunes(String query) async {
    try {
      final uri = Uri.https('itunes.apple.com', '/search', {
        'term': query,
        'entity': 'song',
        'country': 'VN',
        'limit': '18',
      });
      final res = await http.get(uri).timeout(const Duration(seconds: 7));
      if (res.statusCode != 200) return [];
      final body = utf8.decode(res.bodyBytes);
      final maps = await compute(_parseItunesSearchIsolate, body);
      return maps.map(Track.fromJson).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<List<Track>> _searchYouTube(String query) async {
    try {
      final yt = YoutubeStreamService.instance.client;
      final searchList = await yt.search
          .search('$query official audio')
          .timeout(const Duration(seconds: 8));
      return searchList
          .where((video) {
            final sec = video.duration?.inSeconds ?? 0;
            if (sec < 65 || sec > 720) return false;
            final lower = video.title.toLowerCase();
            return !_junkVideoMarkers.any((m) => lower.contains(m));
          })
          .take(15)
          .map((video) {
            return Track(
              id: video.id.value,
              title: video.title,
              artist: video.author.replaceAll(' - Topic', '').trim(),
              album: 'YouTube Music',
              artworkUrl: video.thumbnails.highResUrl,
              duration: video.duration?.inSeconds ?? 0,
            );
          })
          .toList();
    } catch (_) {
      return [];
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
