import 'dart:async';
import 'package:dio/dio.dart';
import '../models/music_models.dart';
import '../utils/strict_official_track_filter.dart';
import 'artist_era_graph.dart';
import 'music_api_service.dart';
import 'youtube_stream_service.dart';

enum _TrackLang { vi, cjk, en }

class AutoRadioService {
  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 5),
      responseType: ResponseType.json,
    ),
  );

  static final RegExp _viRegex = RegExp(
    r'[àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ]',
    caseSensitive: false,
  );
  static final RegExp _cjkRegex =
      RegExp(r'[\uAC00-\uD7AF\u3040-\u30FF\u4E00-\u9FFF]');

  static const List<String> _bannedMarkers = [
    'karaoke',
    'beat chuẩn',
    'reaction',
    'teaser',
    'trailer',
    '#shorts',
    'cover',
    'lofi chill 1 hour',
    'nhạc không lời',
    'instrumental',
    'podcast',
    'livestream',
    'full show',
    'liveshow',
  ];

  static _TrackLang _detectLang(Track t) {
    final text = '${t.title} ${t.artist}';
    if (_cjkRegex.hasMatch(text)) return _TrackLang.cjk;
    if (_viRegex.hasMatch(text)) return _TrackLang.vi;
    return _TrackLang.en;
  }

  static String _primaryArtist(String artist) =>
      ArtistEraGraph.normalizeArtistKey(artist);

  static int _parseDuration(String text) {
    final parts =
        text.trim().split(':').map((e) => int.tryParse(e) ?? 0).toList();
    if (parts.length == 2) return parts[0] * 60 + parts[1];
    if (parts.length == 3) return parts[0] * 3600 + parts[1] * 60 + parts[2];
    return 0;
  }

  static Future<List<Track>> fetchRadioTracks(
    Track seedTrack, {
    Set<String> excludeIds = const {},
    Set<String> excludeBaseTitles = const {},
    int targetSize = 20,
  }) async {
    final results = await Future.wait([
      YoutubeStreamService.instance.resolveVideoId(seedTrack),
      ArtistEraGraph.resolveArtistProfile(seedTrack.artist),
    ]);
    final videoId = results[0] as String?;
    final seedProfile = results[1] as ArtistEraProfile;
    if (videoId == null || videoId.isEmpty) return const [];

    final seedBaseTitle = MusicApiService.normalizeSongBaseKey(seedTrack.title);
    final seedPrimaryArtist = _primaryArtist(seedTrack.artist);
    _TrackLang targetLang = _detectLang(seedTrack);

    final seenIds = <String>{seedTrack.id, videoId, ...excludeIds};
    final seenTitles = <String>{
      if (seedBaseTitle.isNotEmpty) seedBaseTitle,
      ...excludeBaseTitles,
    };

    final rawCandidates = <Track>[];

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
      if (root is Map) {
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

          final pvr = node['playlistPanelVideoRenderer'];
          if (pvr is Map) {
            final vid = (pvr['videoId'] ?? '').toString();
            if (vid.length == 11 && !seenIds.contains(vid)) {
              final rawTitle = readRuns(pvr['title']);
              final cleanTitle = MusicApiService.cleanTrackTitle(rawTitle);
              final lower = cleanTitle.toLowerCase();
              final durText = readRuns(pvr['lengthText']);
              final dur = _parseDuration(durText);
              final artistRaw = readRuns(pvr['longBylineText']);
              final artistParts = artistRaw
                  .split('•')
                  .map((p) => p.trim())
                  .where((p) => p.isNotEmpty)
                  .toList();
              final artist =
                  artistParts.isNotEmpty ? artistParts.first : 'YouTube Music';
              final album =
                  artistParts.length > 1 ? artistParts[1] : 'YouTube Music';

              if (cleanTitle.isNotEmpty &&
                  !_bannedMarkers.any((m) => lower.contains(m)) &&
                  (dur == 0 || (dur >= 30 && dur <= 600))) {
                final thumbs = pvr['thumbnail']?['thumbnails'];
                String thumbUrl =
                    'https://i.ytimg.com/vi/$vid/hqdefault.jpg';
                if (thumbs is List && thumbs.isNotEmpty && thumbs.last is Map) {
                  final rawThumb = (thumbs.last['url'] ?? '').toString();
                  if (rawThumb.startsWith('http')) {
                    thumbUrl = MusicApiService.upgradeMusicArtworkUrl(rawThumb);
                  }
                }
                rawCandidates.add(
                  Track(
                    id: vid,
                    title: cleanTitle,
                    artist: artist,
                    album: album,
                    artworkUrl: thumbUrl,
                    duration: dur,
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

    if (targetLang == _TrackLang.en && rawCandidates.isNotEmpty) {
      int viVotes = 0;
      for (final c in rawCandidates.take(5)) {
        if (_detectLang(c) == _TrackLang.vi) viVotes++;
      }
      if (viVotes >= 2) targetLang = _TrackLang.vi;
    }

    final sameArtistPool = <({Track track, int score})>[];
    final eraPeerPool = <({Track track, int score})>[];
    final discoveryPool = <({Track track, int score})>[];

    bool matchesLanguage(Track c) {
      final lang = _detectLang(c);
      if (targetLang == _TrackLang.vi) return lang == _TrackLang.vi;
      if (targetLang == _TrackLang.cjk) {
        return lang == _TrackLang.cjk || lang == _TrackLang.en;
      }
      return lang == _TrackLang.en;
    }

    void classifyAndScore(Track c) {
      if (!StrictOfficialTrackFilter.isOfficialStudioTrack(c)) return;
      final base = MusicApiService.normalizeSongBaseKey(c.title);
      if (seenIds.contains(c.id) || (base.isNotEmpty && seenTitles.contains(base))) {
        return;
      }
      if (!matchesLanguage(c)) return;

      final eraScore = ArtistEraGraph.scoreEraMatch(
        seedTrack: seedTrack,
        candidate: c,
        seedProfile: seedProfile,
      );
      if (eraScore <= -1000) return;

      seenIds.add(c.id);
      if (base.isNotEmpty) seenTitles.add(base);

      final candArtist = _primaryArtist(c.artist);
      if (seedPrimaryArtist.isNotEmpty && candArtist == seedPrimaryArtist) {
        sameArtistPool.add((track: c, score: eraScore));
      } else if (eraScore >= 500) {
        eraPeerPool.add((track: c, score: eraScore));
      } else {
        discoveryPool.add((track: c, score: eraScore));
      }
    }

    for (final c in rawCandidates) {
      classifyAndScore(c);
    }

    if (eraPeerPool.length < 10) {
      final peerNames = seedProfile.peers
          .where((p) => p != seedPrimaryArtist && p.isNotEmpty)
          .take(3)
          .toList();
      final queries = peerNames.isNotEmpty
          ? peerNames
          : [
              targetLang == _TrackLang.vi
                  ? '${seedTrack.artist} V-Pop'
                  : '${seedTrack.artist} official audio',
            ];
      final extraBatches = await Future.wait(
        queries.map((q) => MusicApiService.searchYouTubeMusicTracks(q)),
      );
      for (final batch in extraBatches) {
        for (final c in batch) {
          final lower = c.title.toLowerCase();
          if (_bannedMarkers.any((m) => lower.contains(m))) continue;
          if (c.duration > 600) continue;
          classifyAndScore(c);
        }
      }
    }

    sameArtistPool.sort((a, b) => b.score.compareTo(a.score));
    eraPeerPool.sort((a, b) => b.score.compareTo(a.score));
    discoveryPool.sort((a, b) => b.score.compareTo(a.score));

    final maxSame = (targetSize * 0.25).round();
    final maxPeer = (targetSize * 0.65).round();
    final maxDisc = targetSize - maxSame - maxPeer;

    final sameQ = sameArtistPool.take(maxSame).map((e) => e.track).toList();
    final peerQ = eraPeerPool.take(maxPeer).map((e) => e.track).toList();
    final discQ = discoveryPool.take(maxDisc).map((e) => e.track).toList();

    final mixed = <Track>[];
    String lastArtist = seedPrimaryArtist;

    Track? popNextDifferent(List<Track> primary, List<Track> secondary) {
      for (int i = 0; i < primary.length; i++) {
        if (_primaryArtist(primary[i].artist) != lastArtist) {
          return primary.removeAt(i);
        }
      }
      for (int i = 0; i < secondary.length; i++) {
        if (_primaryArtist(secondary[i].artist) != lastArtist) {
          return secondary.removeAt(i);
        }
      }
      return primary.isNotEmpty
          ? primary.removeAt(0)
          : (secondary.isNotEmpty ? secondary.removeAt(0) : null);
    }

    int step = 0;
    while (mixed.length < targetSize &&
        (sameQ.isNotEmpty || peerQ.isNotEmpty || discQ.isNotEmpty)) {
      Track? picked;
      if (step % 4 == 0 && sameQ.isNotEmpty) {
        picked = popNextDifferent(sameQ, peerQ);
      } else if (step % 7 == 6 && discQ.isNotEmpty) {
        picked = popNextDifferent(discQ, peerQ);
      } else {
        picked = popNextDifferent(peerQ, discQ) ?? popNextDifferent(sameQ, []);
      }
      if (picked == null) break;
      lastArtist = _primaryArtist(picked.artist);
      mixed.add(picked);
      step++;
    }

    return mixed;
  }
}
