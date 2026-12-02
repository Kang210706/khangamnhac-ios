import 'dart:async';
import 'dart:math';
import 'package:dio/dio.dart';
import '../models/music_models.dart';
import 'music_api_service.dart';
import 'youtube_stream_service.dart';

class DuplicateTrackGuard {
  final Set<String> blockedVideoIds;
  final Set<String> blockedNormalizedTitles;

  DuplicateTrackGuard({
    required Set<String> blockedVideoIds,
    required Set<String> blockedNormalizedTitles,
  })  : blockedVideoIds = Set<String>.from(blockedVideoIds),
        blockedNormalizedTitles = Set<String>.from(blockedNormalizedTitles);

  static String normalizeTitle(String raw) =>
      MusicApiService.normalizeTitleForDedupe(raw);

  bool acceptAndRecord(Track track) {
    final validId = MusicApiService.extractValidVideoId(track.id);
    if (validId == null || blockedVideoIds.contains(validId)) return false;

    final normTitle = normalizeTitle(track.title);
    if (normTitle.isEmpty || blockedNormalizedTitles.contains(normTitle)) {
      return false;
    }

    blockedVideoIds.add(validId);
    blockedNormalizedTitles.add(normTitle);
    return true;
  }
}

class GenreAndArtistRadioEngine {
  static const Map<String, List<String>> _vibeClusters = {
    'vpop_contemporary': [
      'Sơn Tùng M-TP',
      'HIEUTHUHAI',
      'SOOBIN',
      'Wren Evans',
      'GREY D',
      'Quang Hùng MasterD',
      'Dương Domic',
      'AMEE',
      'MONO',
      'Phương Mỹ Chi',
      'Tăng Duy Tân',
      'Bích Phương',
      'Hòa Minzy',
      'Trúc Nhân',
    ],
    'rap_rnb_viet': [
      'RPT MCK',
      'tlinh',
      'Low G',
      'Obito',
      'HIEUTHUHAI',
      'Dangrangto',
      'Rhyder',
      'Wxrdie',
      '24k.Right',
      'Double2T',
      'Gill',
      'Andree Right Hand',
      'Karik',
      'Suboi',
      'Đen',
      'JustaTee',
      'Binz',
      'B Ray',
    ],
    'indie_ballad_viet': [
      'Vũ.',
      'Hoàng Dũng',
      'Thái Đinh',
      'Chillies',
      'Ngọt',
      'Cá Hồi Hoang',
      'Da LAB',
      'Thịnh Suy',
      'Phan Mạnh Quỳnh',
      'Hà Anh Tuấn',
      'Trung Quân',
      'Văn Mai Hương',
      'Vũ Cát Tường',
      'ERIK',
      'Đức Phúc',
      'Mỹ Tâm',
      'Noo Phước Thịnh',
    ],
    'usuk_pop': [
      'The Weeknd',
      'Taylor Swift',
      'Billie Eilish',
      'Bruno Mars',
      'Ariana Grande',
      'Justin Bieber',
      'Dua Lipa',
      'SZA',
      'Charlie Puth',
      'Ed Sheeran',
    ],
    'kpop': [
      'BLACKPINK',
      'NewJeans',
      'aespa',
      'BTS',
      'Jungkook',
      'ROSÉ',
      'JENNIE',
      'IU',
      'BIGBANG',
      'SEVENTEEN',
    ],
  };

  static String detectVibeCluster(Track track) {
    final lowerArtist = track.artist.toLowerCase();
    for (final entry in _vibeClusters.entries) {
      if (entry.value.any((a) =>
          lowerArtist.contains(a.toLowerCase()) ||
          a.toLowerCase().contains(lowerArtist))) {
        return entry.key;
      }
    }
    if (MusicApiService.isVietnameseVPopTrack(track)) {
      return 'vpop_contemporary';
    }
    return 'usuk_pop';
  }

  static List<String> getPeersForVibe(String vibeKey, String excludeArtist) {
    final base = List<String>.from(
      _vibeClusters[vibeKey] ?? _vibeClusters['vpop_contemporary']!,
    );
    final excludeLower = excludeArtist.trim().toLowerCase();
    base.removeWhere(
      (a) =>
          a.toLowerCase() == excludeLower ||
          (excludeLower.isNotEmpty && a.toLowerCase().contains(excludeLower)),
    );
    base.shuffle(Random());
    return base;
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
    final validVid = MusicApiService.extractValidVideoId(videoId);
    if (validVid == null) return const [];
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
              'location': 'VN',
            },
          },
          'videoId': validVid,
          'playlistId': 'RDAMVM$validVid',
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
          final vid = MusicApiService.extractValidVideoId(
            renderer['videoId']?.toString(),
          );
          if (vid != null) {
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
    Set<String> excludedNormalizedTitles = const {},
    List<Track> trendingFallbackPool = const [],
    int count = 20,
  }) async {
    final videoId = await YoutubeStreamService.instance.resolveVideoId(seedTrack);
    final requireVn = MusicApiService.isVietnameseVPopTrack(seedTrack);
    final primaryArtist = seedTrack.artist
        .split(RegExp(r'[,&]|feat\.|ft\.', caseSensitive: false))
        .first
        .trim();
    final vibeKey = GenreAndArtistRadioEngine.detectVibeCluster(seedTrack);
    final peerArtists =
        GenreAndArtistRadioEngine.getPeersForVibe(vibeKey, primaryArtist);

    final results = await Future.wait<List<Track>>([
      if (videoId != null)
        _fetchYtmNextRadio(videoId)
      else
        Future.value(const []),
      if (primaryArtist.isNotEmpty)
        MusicApiService.searchMusic(primaryArtist)
            .then((r) => r.tracks)
            .catchError((_) => const <Track>[])
      else
        Future.value(const []),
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
    ]);

    final sourceARadio = results[0];
    final sourceBSameArtist = results[1];
    final sourceCPeers = [...results[2], ...results[3]];

    final guard = DuplicateTrackGuard(
      blockedVideoIds: {...excludedIds, seedTrack.id},
      blockedNormalizedTitles: {
        ...excludedNormalizedTitles,
        DuplicateTrackGuard.normalizeTitle(seedTrack.title),
      },
    );

    bool isValidCandidate(Track t) {
      if (!MusicApiService.passesStrictOfficialFilter(t)) return false;
      if (requireVn && !MusicApiService.isVietnameseVPopTrack(t)) return false;
      return guard.acceptAndRecord(t);
    }

    bool isSameArtist(Track t) {
      if (primaryArtist.isEmpty) return false;
      return t.artist.toLowerCase().contains(primaryArtist.toLowerCase());
    }

    final sameArtistBucket = <Track>[];
    final radioAndPeerBucket = <Track>[];
    final trendingBucket = <Track>[];

    for (final t in [...sourceBSameArtist, ...sourceARadio]) {
      if (!isSameArtist(t)) continue;
      if (sameArtistBucket.length >= 5) break;
      if (isValidCandidate(t)) {
        sameArtistBucket.add(t);
      }
    }

    for (final t in [...sourceARadio, ...sourceCPeers]) {
      if (isSameArtist(t)) continue;
      if (isValidCandidate(t)) {
        radioAndPeerBucket.add(t);
      }
    }

    for (final t in trendingFallbackPool) {
      if (isValidCandidate(t)) {
        trendingBucket.add(t);
      }
    }

    final targetSame = min(5, (count * 0.25).round());
    final targetPeers = (count * 0.55).round();
    final targetTrending = max(1, count - targetSame - targetPeers);

    final selected = <Track>[
      ...sameArtistBucket.take(targetSame),
      ...radioAndPeerBucket.take(targetPeers),
      ...trendingBucket.take(targetTrending),
    ];

    final overflow = <Track>[
      ...radioAndPeerBucket.skip(targetPeers),
      ...trendingBucket.skip(targetTrending),
      ...sameArtistBucket.skip(targetSame),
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
