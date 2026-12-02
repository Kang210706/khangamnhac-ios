import 'dart:async';
import 'package:dio/dio.dart';
import '../models/music_models.dart';
import '../utils/strict_official_track_filter.dart';
import 'hive_cache_service.dart';

enum EraCluster {
  genZRapVn,
  genZPopIndieVn,
  vpopClassic2015,
  usUkGenZ,
  kpopGen45,
  unknown,
}

class ArtistEraProfile {
  final EraCluster cluster;
  final Set<String> peers;

  const ArtistEraProfile({
    required this.cluster,
    required this.peers,
  });
}

class ArtistEraGraph {
  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: const Duration(seconds: 4),
      responseType: ResponseType.json,
    ),
  );

  static const List<String> hotVPopCoreArtists = [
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
    'Bùi Trường Linh',
    'Phương Mỹ Chi',
    'hngle',
    'HURRYKNG',
    'Negav',
    'VSTRA',
    'Pháp Kiều',
    'CAPTAIN BOY',
  ];

  static const List<String> starterHotVPopArtists = [
    'Sơn Tùng M-TP',
    'HIEUTHUHAI',
    'SOOBIN',
    'Wren Evans',
    'RPT MCK',
    'tlinh',
    'Quang Hùng MasterD',
    'Dương Domic',
    'Dangrangto',
  ];

  static const Map<EraCluster, List<String>> _clusterSeeds = {
    EraCluster.genZRapVn: [
      'HIEUTHUHAI',
      'HURRYKNG',
      'Negav',
      'MANBO',
      'MCK',
      'RPT MCK',
      'tlinh',
      'Low G',
      'Obito',
      'Wxrdie',
      'Rhyder',
      'Dangrangto',
      'CAPTAIN BOY',
      'Pháp Kiều',
      '24k.Right',
      'B Ray',
      'Double2T',
      'Gill',
      'Andree Right Hand',
    ],
    EraCluster.genZPopIndieVn: [
      'Wren Evans',
      'GREY D',
      'tlinh',
      'AMEE',
      'Hoàng Dũng',
      'Vũ.',
      'Bùi Trường Linh',
      'VSTRA',
      'Thịnh Suy',
      'hngle',
      'Marzuz',
      'Mỹ Anh',
      'Phùng Khánh Linh',
      'Tăng Duy Tân',
      'Quang Hùng MasterD',
      'JSOL',
      'Dương Domic',
      'Anh Tú Atus',
      'MONO',
      'SOOBIN',
      'Phương Mỹ Chi',
      'Sơn Tùng M-TP',
      'Jack - J97',
    ],
    EraCluster.vpopClassic2015: [
      'Noo Phước Thịnh',
      'Soobin Hoàng Sơn',
      'Bích Phương',
      'Min',
      'Erik',
      'Đức Phúc',
      'Hòa Minzy',
      'Trúc Nhân',
      'Phan Mạnh Quỳnh',
      'Karik',
      'Đen Vâu',
      'Binz',
      'JustaTee',
      'Rhymastic',
      'Hoàng Thùy Linh',
    ],
    EraCluster.usUkGenZ: [
      'The Weeknd',
      'Justin Bieber',
      'Ariana Grande',
      'Post Malone',
      'Kendrick Lamar',
      'Travis Scott',
      'SZA',
      'Billie Eilish',
      'Charlie Puth',
      'Troye Sivan',
      'Keshi',
      'wave to earth',
      'd4vd',
    ],
    EraCluster.kpopGen45: [
      'NewJeans',
      'aespa',
      'LE SSERAFIM',
      'IVE',
      'Stray Kids',
      'BABYMONSTER',
      'ILLIT',
      'SEVENTEEN',
      'Jungkook',
    ],
  };

  static String normalizeArtistKey(String raw) {
    final primary = raw
        .split(RegExp(r'\s*(?:,|&|feat\.?|ft\.?|x)\s*', caseSensitive: false))
        .first
        .trim()
        .toLowerCase();
    return primary.replaceAll(RegExp(r'\s+'), ' ');
  }

  static Set<String> extractAllArtistKeys(String raw) {
    return raw
        .split(RegExp(r'\s*(?:,|&|feat\.?|ft\.?|x)\s*', caseSensitive: false))
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();
  }

  static EraCluster classifyArtistSync(String artistName) {
    final norm = normalizeArtistKey(artistName);
    if (norm.isEmpty) return EraCluster.unknown;

    for (final entry in _clusterSeeds.entries) {
      for (final seed in entry.value) {
        final sNorm = seed.toLowerCase();
        if (norm == sNorm ||
            norm.contains(sNorm) ||
            sNorm.contains(norm)) {
          return entry.key;
        }
      }
    }

    final cached = HiveCacheService.getArtistEraCacheSync(norm);
    if (cached != null) {
      final name = cached['cluster']?.toString() ?? '';
      for (final c in EraCluster.values) {
        if (c.name == name) return c;
      }
    }

    return EraCluster.unknown;
  }

  static List<String> getClusterSeedArtists(EraCluster cluster) {
    return _clusterSeeds[cluster] ?? const [];
  }

  static Future<ArtistEraProfile> resolveArtistProfile(
    String artistName,
  ) async {
    final norm = normalizeArtistKey(artistName);
    final staticCluster = classifyArtistSync(artistName);
    final staticPeers = _clusterSeeds[staticCluster]
            ?.map((e) => e.toLowerCase())
            .toSet() ??
        <String>{};

    if (norm.isEmpty) {
      return ArtistEraProfile(cluster: staticCluster, peers: staticPeers);
    }

    final cached = HiveCacheService.getArtistEraCacheSync(norm);
    if (cached != null) {
      final rawPeers = cached['peers'];
      final cachedPeers = rawPeers is List
          ? rawPeers.map((e) => e.toString().toLowerCase()).toSet()
          : <String>{};
      return ArtistEraProfile(
        cluster: staticCluster,
        peers: {...staticPeers, ...cachedPeers},
      );
    }

    final discoveredPeers = await _fetchArtistRelatedPeersFromInnerTube(
      artistName,
    );
    final mergedPeers = {...staticPeers, ...discoveredPeers};
    if (discoveredPeers.isNotEmpty) {
      await HiveCacheService.saveArtistEraCache(norm, {
        'cluster': staticCluster.name,
        'peers': discoveredPeers.toList(),
      });
    }
    return ArtistEraProfile(
      cluster: staticCluster,
      peers: mergedPeers,
    );
  }

  static Future<Set<String>> _fetchArtistRelatedPeersFromInnerTube(
    String artistName,
  ) async {
    final peers = <String>{};
    try {
      final searchRes = await _dio.post<dynamic>(
        'https://music.youtube.com/youtubei/v1/search?prettyPrint=false',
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
          'query': artistName,
          'params': 'EgWKAQIgAWoKEAMQBBAJEAoQBQ%3D%3D',
        },
      );

      String? browseId;
      void findBrowse(dynamic node) {
        if (browseId != null) return;
        if (node is List) {
          for (final item in node) {
            findBrowse(item);
          }
        } else if (node is Map) {
          final id = node['browseId']?.toString() ?? '';
          if (id.startsWith('UC') && id.length >= 16) {
            browseId = id;
            return;
          }
          for (final v in node.values) {
            if (v is Map || v is List) findBrowse(v);
          }
        }
      }

      findBrowse(searchRes.data);
      if (browseId == null) return peers;

      final browseRes = await _dio.post<dynamic>(
        'https://music.youtube.com/youtubei/v1/browse?prettyPrint=false',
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
          'browseId': browseId,
        },
      );

      void walkPeers(dynamic node) {
        if (node is List) {
          for (final item in node) {
            walkPeers(item);
          }
          return;
        }
        if (node is! Map) return;
        final twoRow = node['musicTwoRowItemRenderer'];
        if (twoRow is Map) {
          final runs = twoRow['title']?['runs'];
          final pageType = twoRow['navigationEndpoint']?['browseEndpoint']
                  ?['browseEndpointContextSupportedConfigs']
                  ?['browseEndpointContextMusicConfig']?['pageType']
              ?.toString();
          if (pageType == 'MUSIC_PAGE_TYPE_ARTIST' && runs is List) {
            final name =
                runs.map((r) => (r['text'] ?? '').toString()).join().trim();
            if (name.isNotEmpty) {
              peers.add(name.toLowerCase());
            }
          }
          return;
        }
        for (final v in node.values) {
          if (v is Map || v is List) walkPeers(v);
        }
      }

      walkPeers(browseRes.data);
    } catch (_) {}
    return peers;
  }

  static int scoreEraMatch({
    required Track seedTrack,
    required Track candidate,
    required ArtistEraProfile seedProfile,
  }) {
    if (!StrictOfficialTrackFilter.isOfficialStudioTrack(candidate)) {
      return -2000;
    }

    final candPrimary = normalizeArtistKey(candidate.artist);
    final seedPrimary = normalizeArtistKey(seedTrack.artist);
    final candCluster = classifyArtistSync(candidate.artist);

    if (seedProfile.cluster != EraCluster.unknown &&
        candCluster != EraCluster.unknown) {
      if ((seedProfile.cluster == EraCluster.genZRapVn ||
              seedProfile.cluster == EraCluster.genZPopIndieVn) &&
          (candCluster != EraCluster.genZRapVn &&
              candCluster != EraCluster.genZPopIndieVn &&
              candCluster != EraCluster.vpopClassic2015)) {
        return -2000;
      }
      if (seedProfile.cluster == EraCluster.usUkGenZ &&
          (candCluster == EraCluster.vpopClassic2015 ||
              candCluster == EraCluster.genZRapVn)) {
        return -2000;
      }
    }

    int score = 0;

    if (candCluster != EraCluster.unknown &&
        candCluster == seedProfile.cluster) {
      score += 800;
    } else if (seedProfile.peers.any(
      (p) => p.isNotEmpty && (candPrimary == p || candPrimary.contains(p)),
    )) {
      score += 800;
    }

    final seedArtists = extractAllArtistKeys(
      '${seedTrack.artist} ${seedTrack.title}',
    );
    final candArtists = extractAllArtistKeys(
      '${candidate.artist} ${candidate.title}',
    );
    final hasCollab = candArtists.any(
      (a) => a != seedPrimary && seedArtists.contains(a),
    );
    if (hasCollab ||
        (candArtists.contains(seedPrimary) && candPrimary != seedPrimary)) {
      score += 500;
    }

    return score;
  }

  static EraCluster dominantEraFromHistory(
    List<PlayHistoryRecord> records,
    List<Track> likedSongs,
  ) {
    final counts = <EraCluster, int>{};
    void vote(String artist, int weight) {
      final c = classifyArtistSync(artist);
      if (c != EraCluster.unknown) {
        counts[c] = (counts[c] ?? 0) + weight;
      }
    }

    for (final t in likedSongs) {
      vote(t.artist, 3);
    }
    for (final r in records.take(60)) {
      vote(r.artist, 2);
    }

    if (counts.isEmpty) return EraCluster.genZPopIndieVn;
    EraCluster best = EraCluster.genZPopIndieVn;
    int bestCount = -1;
    for (final e in counts.entries) {
      if (e.value > bestCount) {
        bestCount = e.value;
        best = e.key;
      }
    }
    return best;
  }
}
