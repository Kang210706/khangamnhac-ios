import 'dart:async';
import 'dart:math';
import 'package:dio/dio.dart';
import '../models/music_models.dart';
import 'music_api_service.dart';
import 'youtube_stream_service.dart';

class ArtistEraGraph {
  static const Map<String, List<String>> _clusters = {
    'vpop_genz': [
      'HIEUTHUHAI',
      'SOOBIN',
      'Sơn Tùng M-TP',
      'RPT MCK',
      'tlinh',
      'Wren Evans',
      'GREY D',
      'Quang Hùng MasterD',
      'Dương Domic',
      'Dangrangto',
      'Rhyder',
      'Obito',
      'Low G',
      'AMEE',
      'MONO',
      'Phương Mỹ Chi',
    ],
    'vpop_rap': [
      'RPT MCK',
      'HIEUTHUHAI',
      'tlinh',
      'Low G',
      'Obito',
      'Dangrangto',
      'Rhyder',
      'Đen',
      'JustaTee',
      'Binz',
      'Karik',
      'B Ray',
      'Wxrdie',
      '24k.Right',
    ],
    'vpop_indie_ballad': [
      'Vũ.',
      'Hoàng Dũng',
      'GREY D',
      'Phan Mạnh Quỳnh',
      'Hà Anh Tuấn',
      'Vũ Cát Tường',
      'Trung Quân',
      'Hòa Minzy',
      'Erik',
      'Đức Phúc',
      'Mỹ Tâm',
      'Noo Phước Thịnh',
      'Bích Phương',
      'Thịnh Suy',
      'Ngọt',
      'Cá Hồi Hoang',
    ],
  };

  static const List<String> hotVPopArtists = [
    'Sơn Tùng M-TP',
    'HIEUTHUHAI',
    'SOOBIN',
    'RPT MCK',
    'tlinh',
    'Wren Evans',
    'GREY D',
    'Quang Hùng MasterD',
    'Dương Domic',
    'Dangrangto',
    'Rhyder',
    'Obito',
    'Low G',
    'Vũ.',
    'Hoàng Dũng',
    'AMEE',
    'MONO',
    'Phương Mỹ Chi',
  ];

  static List<String> getPeersForArtist(String artistName) {
    final lower = artistName.trim().toLowerCase();
    final peers = <String>[];
    for (final list in _clusters.values) {
      final matched = list.any((a) =>
          lower.contains(a.toLowerCase()) || a.toLowerCase().contains(lower));
      if (matched) {
        for (final a in list) {
          if (a.toLowerCase() != lower && !peers.contains(a)) {
            peers.add(a);
          }
        }
      }
    }
    if (peers.isEmpty) {
      peers.addAll(hotVPopArtists);
    }
    peers.shuffle(Random());
    return peers;
  }
}

class StrictOfficialTrackFilter {
  static final RegExp _vietnameseRegex = RegExp(
    r'[àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ]',
    caseSensitive: false,
  );
  static final RegExp _cjkRegex =
      RegExp(r'[\uAC00-\uD7AF\u3040-\u30FF\u4E00-\u9FFF]');

  static const List<String> _bannedKeywords = [
    'remix',
    'speed up',
    'sped up',
    'nightcore',
    'slowed',
    'karaoke',
    'cover',
    'reaction',
    'live',
    'mashup',
    'shorts',
    '#shorts',
    'teaser',
    'trailer',
    'beat chuẩn',
    'instrumental',
    'phỏng vấn',
    'interview',
    'review',
    'nhạc chế',
    'parody',
  ];

  static bool isVietnameseTrack(Track track) {
    final text = '${track.title} ${track.artist}';
    if (_vietnameseRegex.hasMatch(text)) return true;
    final lower = track.artist.toLowerCase();
    return ArtistEraGraph.hotVPopArtists
        .any((a) => lower.contains(a.toLowerCase()));
  }

  static bool isAcceptable({
    required Track candidate,
    required bool requireVietnamese,
    required Set<String> excludedIds,
    required Set<String> seenKeys,
  }) {
    if (candidate.id.isEmpty || excludedIds.contains(candidate.id)) {
      return false;
    }
    if (candidate.title.trim().isEmpty) return false;
    if (candidate.duration > 0 &&
        (candidate.duration < 70 || candidate.duration > 600)) {
      return false;
    }

    final lowerTitle = candidate.title.toLowerCase();
    if (_bannedKeywords.any((kw) => lowerTitle.contains(kw))) {
      return false;
    }

    final combined = '${candidate.title} ${candidate.artist}';
    if (requireVietnamese) {
      if (_cjkRegex.hasMatch(combined)) return false;
      if (!isVietnameseTrack(candidate)) return false;
    }

    final dedupeKey =
        '${candidate.title.toLowerCase().trim()}|${candidate.artist.split(',').first.toLowerCase().trim()}';
    if (seenKeys.contains(dedupeKey)) return false;
    seenKeys.add(dedupeKey);
    return true;
  }
}

class AutoRadioService {
  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: const Duration(seconds: 4),
      responseType: ResponseType.json,
    ),
  );

  static Future<List<Track>> _fetchYtmNextRadio(String videoId) async {
    if (videoId.length != 11) return const [];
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
          'videoId': videoId,
          'playlistId': 'RDAMVM$videoId',
          'isAudioOnly': true,
        },
      );

      final root = res.data;
      if (root is! Map) return const [];
      final tracks = <Track>[];

      String readRuns(dynamic obj) {
        if (obj is! Map) return '';
        final runs = obj['runs'];
        if (runs is List) {
          return runs.map((r) => (r['text'] ?? '').toString()).join().trim();
        }
        return (obj['simpleText'] ?? '').toString().trim();
      }

      int parseDur(String text) {
        final parts =
            text.trim().split(':').map((p) => int.tryParse(p) ?? 0).toList();
        if (parts.length == 2) return parts[0] * 60 + parts[1];
        if (parts.length == 3) {
          return parts[0] * 3600 + parts[1] * 60 + parts[2];
        }
        return 0;
      }

      String upgradeArt(String url) {
        if (url.contains('lh3.googleusercontent.com') ||
            url.contains('yt3.ggpht.com')) {
          return url.replaceAllMapped(
            RegExp(r'=w\d+-h\d+[^&\s]*'),
            (_) => '=w544-h544-l90-rj',
          );
        }
        return url;
      }

      void walk(dynamic node) {
        if (node is List) {
          for (final item in node) {
            walk(item);
          }
          return;
        }
        if (node is! Map) return;

        final renderer = node['playlistPanelVideoRenderer'];
        if (renderer is Map) {
          final vid = (renderer['videoId'] ?? '').toString();
          if (vid.length == 11) {
            final title = readRuns(renderer['title']);
            final byline = readRuns(renderer['shortBylineText']).isNotEmpty
                ? readRuns(renderer['shortBylineText'])
                : readRuns(renderer['longBylineText']);
            final artist = byline.split('•').first.trim();
            final durText = readRuns(renderer['lengthText']);
            final thumbs = renderer['thumbnail']?['thumbnails'];
            String thumbUrl = 'https://i.ytimg.com/vi/$vid/hqdefault.jpg';
            if (thumbs is List && thumbs.isNotEmpty && thumbs.last is Map) {
              final raw = (thumbs.last['url'] ?? '').toString();
              if (raw.startsWith('http')) thumbUrl = upgradeArt(raw);
            }
            if (title.isNotEmpty) {
              tracks.add(
                Track(
                  id: vid,
                  title: MusicApiService.cleanTrackTitle(title),
                  artist: artist.isNotEmpty ? artist : 'YouTube Music',
                  album: 'YouTube Music',
                  artworkUrl: thumbUrl,
                  duration: parseDur(durText),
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
      return tracks;
    } catch (_) {
      return const [];
    }
  }

  static Future<List<Track>> fetchMoreTracks({
    required Track seedTrack,
    required Set<String> excludedIds,
    List<Track> trendingFallbackPool = const [],
    int count = 20,
  }) async {
    final videoId = await YoutubeStreamService.instance.resolveVideoId(seedTrack);
    final requireVn = StrictOfficialTrackFilter.isVietnameseTrack(seedTrack);
    final primaryArtist =
        seedTrack.artist.split(RegExp(r'[,&]|feat\.|ft\.', caseSensitive: false)).first.trim();
    final peerArtists = ArtistEraGraph.getPeersForArtist(primaryArtist);

    final futures = <Future<List<Track>>>[
      if (videoId != null) _fetchYtmNextRadio(videoId) else Future.value(const []),
      MusicApiService.searchMusic(primaryArtist)
          .then((r) => r.tracks)
          .catchError((_) => const <Track>[]),
      if (peerArtists.isNotEmpty)
        MusicApiService.searchMusic(peerArtists.first)
            .then((r) => r.tracks)
            .catchError((_) => const <Track>[])
      else
        Future.value(const []),
      if (peerArtists.length > 1)
        MusicApiService.searchMusic(peerArtists[1])
            .then((r) => r.tracks)
            .catchError((_) => const <Track>[])
      else
        Future.value(const []),
    ];

    final results = await Future.wait(futures);
    final radioPool = results[0];
    final sameArtistRaw = results[1];
    final peerRaw = [...results[2], ...results[3]];

    final seenKeys = <String>{
      '${seedTrack.title.toLowerCase().trim()}|${primaryArtist.toLowerCase()}',
    };
    final effectiveExcluded = {...excludedIds, seedTrack.id};

    final sameArtistBucket = <Track>[];
    final peerEraBucket = <Track>[];
    final trendingBucket = <Track>[];

    bool isSameArtist(Track t) {
      final a = t.artist.toLowerCase();
      return primaryArtist.isNotEmpty &&
          a.contains(primaryArtist.toLowerCase());
    }

    for (final t in [...sameArtistRaw, ...radioPool]) {
      if (!isSameArtist(t)) continue;
      if (StrictOfficialTrackFilter.isAcceptable(
        candidate: t,
        requireVietnamese: requireVn,
        excludedIds: effectiveExcluded,
        seenKeys: seenKeys,
      )) {
        sameArtistBucket.add(t);
      }
    }

    for (final t in [...radioPool, ...peerRaw]) {
      if (isSameArtist(t)) continue;
      if (StrictOfficialTrackFilter.isAcceptable(
        candidate: t,
        requireVietnamese: requireVn,
        excludedIds: effectiveExcluded,
        seenKeys: seenKeys,
      )) {
        peerEraBucket.add(t);
      }
    }

    for (final t in trendingFallbackPool) {
      if (StrictOfficialTrackFilter.isAcceptable(
        candidate: t,
        requireVietnamese: requireVn,
        excludedIds: effectiveExcluded,
        seenKeys: seenKeys,
      )) {
        trendingBucket.add(t);
      }
    }

    final targetSame = (count * 0.35).round();
    final targetPeer = (count * 0.45).round();
    final targetTrending = max(1, count - targetSame - targetPeer);

    final selected = <Track>[
      ...sameArtistBucket.take(targetSame),
      ...peerEraBucket.take(targetPeer),
      ...trendingBucket.take(targetTrending),
    ];

    final overflow = <Track>[
      ...peerEraBucket.skip(targetPeer),
      ...sameArtistBucket.skip(targetSame),
      ...trendingBucket.skip(targetTrending),
    ];
    for (final t in overflow) {
      if (selected.length >= count) break;
      selected.add(t);
    }

    return _interleaveNoBackToBackArtist(selected).take(count).toList();
  }

  static List<Track> _interleaveNoBackToBackArtist(List<Track> input) {
    if (input.length <= 2) return input;
    final remaining = List<Track>.from(input);
    final ordered = <Track>[];
    String lastArtist = '';

    while (remaining.isNotEmpty) {
      int pickIdx = remaining.indexWhere(
        (t) => t.artist.split(',').first.trim().toLowerCase() != lastArtist,
      );
      if (pickIdx < 0) pickIdx = 0;
      final picked = remaining.removeAt(pickIdx);
      lastArtist = picked.artist.split(',').first.trim().toLowerCase();
      ordered.add(picked);
    }
    return ordered;
  }
}
