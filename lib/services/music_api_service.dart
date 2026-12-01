import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart' hide Playlist;
import '../models/music_models.dart';

class SearchResponse {
  final List<Track> tracks;
  final List<ArtistSearchResult> artists;

  const SearchResponse({
    required this.tracks,
    required this.artists,
  });
}

class MusicApiService {
  static final YoutubeExplode _yt = YoutubeExplode();
  static final Map<String, String> _videoIdCache = {};

  static final RegExp _ytIdRegex = RegExp(r'^[a-zA-Z0-9_-]{11}$');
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

  static List<Track> _parseAppleRss(dynamic data) {
    if (data is! Map<String, dynamic>) return [];
    final feed = data['feed'];
    if (feed is! Map<String, dynamic>) return [];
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
            return Track(
              id: 'itunes-$id',
              title: title,
              artist: artist,
              album: (item['collectionName'] ?? title).toString(),
              artworkUrl: upgradeArtwork(rawArt),
              duration: 215,
              genre: genre,
            );
          })
          .where((t) => t.id != 'itunes-' && t.title.isNotEmpty)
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
            return Track(
              id: 'itunes-$id',
              title: title,
              artist: artist,
              album: title,
              artworkUrl: upgradeArtwork(rawArt),
              duration: 215,
            );
          })
          .where((t) => t.id != 'itunes-' && t.title.isNotEmpty)
          .toList();
    }
    return [];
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
          final parsed = _parseAppleRss(jsonDecode(utf8.decode(res.bodyBytes)));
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

  static Future<SearchResponse> searchMusic(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return const SearchResponse(tracks: [], artists: []);
    }

    final tracks = <Track>[];
    final artistsMap = <String, ArtistSearchResult>{};

    final itunesFuture = _searchItunes(trimmed);
    final ytFuture = _searchYouTube(trimmed);

    final results = await Future.wait([itunesFuture, ytFuture]);
    final itunesTracks = results[0];
    final ytTracks = results[1];

    final seenKeys = <String>{};
    for (final t in [...itunesTracks, ...ytTracks]) {
      final key = '${t.title.toLowerCase()}|${t.artist.toLowerCase()}';
      if (seenKeys.contains(key)) continue;
      seenKeys.add(key);
      tracks.add(t);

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

    return SearchResponse(
      tracks: tracks.take(25).toList(),
      artists: artistsMap.values.take(6).toList(),
    );
  }

  static Future<List<Track>> _searchItunes(String query) async {
    try {
      final uri = Uri.https('itunes.apple.com', '/search', {
        'term': query,
        'entity': 'song',
        'country': 'VN',
        'limit': '15',
      });
      final res = await http.get(uri).timeout(const Duration(seconds: 7));
      if (res.statusCode != 200) return [];
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      final items = decoded['results'];
      if (items is! List) return [];
      return items
          .whereType<Map>()
          .map((item) {
            final trackId = (item['trackId'] ?? '').toString();
            final ms = item['trackTimeMillis'];
            final dur = ms is num ? (ms / 1000).round() : 210;
            return Track(
              id: 'itunes-$trackId',
              title: (item['trackName'] ?? '').toString(),
              artist: (item['artistName'] ?? 'Unknown Artist').toString(),
              album: (item['collectionName'] ?? 'Single').toString(),
              artworkUrl: upgradeArtwork((item['artworkUrl100'] ?? '').toString()),
              duration: dur,
              genre: item['primaryGenreName']?.toString(),
              explicit: item['trackExplicitness'] == 'explicit',
            );
          })
          .where((t) => t.id != 'itunes-' && t.title.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<List<Track>> _searchYouTube(String query) async {
    try {
      final searchList = await _yt.search
          .search('$query audio')
          .timeout(const Duration(seconds: 8));
      return searchList.take(12).map((video) {
        final vid = video.id.value;
        _videoIdCache[vid] = vid;
        return Track(
          id: vid,
          title: video.title,
          artist: video.author.replaceAll(' - Topic', '').trim(),
          album: 'YouTube Music',
          artworkUrl: video.thumbnails.highResUrl,
          duration: video.duration?.inSeconds ?? 0,
        );
      }).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<String?> resolveYouTubeVideoId(Track track) async {
    if (_ytIdRegex.hasMatch(track.id)) {
      return track.id;
    }
    if (_videoIdCache.containsKey(track.id)) {
      return _videoIdCache[track.id];
    }
    try {
      final query = '${track.title} ${track.artist} official audio';
      final results = await _yt.search
          .search(query)
          .timeout(const Duration(seconds: 10));
      if (results.isEmpty) return null;
      final vid = results.first.id.value;
      _videoIdCache[track.id] = vid;
      return vid;
    } catch (_) {
      return null;
    }
  }

  static Future<Uri?> resolveAudioStreamUri(Track track) async {
    final videoId = await resolveYouTubeVideoId(track);
    if (videoId == null) return null;
    try {
      final manifest = await _yt.videos.streamsClient
          .getManifest(videoId)
          .timeout(const Duration(seconds: 12));
      final audioStreams = manifest.audioOnly;
      if (audioStreams.isEmpty) return null;
      final mp4Streams = audioStreams
          .where((s) => s.container.name.toLowerCase() == 'mp4')
          .toList();
      final best = mp4Streams.isNotEmpty
          ? mp4Streams.reduce(
              (a, b) => a.bitrate.bitsPerSecond > b.bitrate.bitsPerSecond ? a : b,
            )
          : audioStreams.withHighestBitrate();
      return best.url;
    } catch (_) {
      return null;
    }
  }

  static Future<StreamInfo?> resolveAudioStreamInfo(Track track) async {
    final videoId = await resolveYouTubeVideoId(track);
    if (videoId == null) return null;
    try {
      final manifest = await _yt.videos.streamsClient
          .getManifest(videoId)
          .timeout(const Duration(seconds: 12));
      final audioStreams = manifest.audioOnly;
      if (audioStreams.isEmpty) return null;
      final mp4Streams = audioStreams
          .where((s) => s.container.name.toLowerCase() == 'mp4')
          .toList();
      return mp4Streams.isNotEmpty
          ? mp4Streams.reduce(
              (a, b) => a.bitrate.bitsPerSecond > b.bitrate.bitsPerSecond ? a : b,
            )
          : audioStreams.withHighestBitrate();
    } catch (_) {
      return null;
    }
  }

  static Stream<List<int>> openAudioByteStream(StreamInfo streamInfo) {
    return _yt.videos.streamsClient.get(streamInfo);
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
