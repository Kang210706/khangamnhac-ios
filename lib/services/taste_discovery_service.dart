import 'dart:math';
import '../models/music_models.dart';
import 'rust_music_engine.dart';

enum DiscoveryGenreId {
  forYou,
  vpop,
  indie,
  rap,
  rnb,
  usuk,
  kpop,
  jpop,
  lofi,
  ballad,
}

class DiscoveryGenreDef {
  final DiscoveryGenreId id;
  final String labelVi;
  final String labelEn;
  final List<String> queries;

  const DiscoveryGenreDef({
    required this.id,
    required this.labelVi,
    required this.labelEn,
    required this.queries,
  });
}

class TimeOfDayVibe {
  final String labelVi;
  final String labelEn;
  final String queryHint;

  const TimeOfDayVibe({
    required this.labelVi,
    required this.labelEn,
    required this.queryHint,
  });
}

class TasteDiscoveryService {
  TasteDiscoveryService._();

  static const Duration _cacheTtl = Duration(minutes: 15);
  static final Map<String, ({DateTime ts, List<Track> tracks})> _cache = {};

  static const List<DiscoveryGenreDef> genres = [
    DiscoveryGenreDef(
      id: DiscoveryGenreId.forYou,
      labelVi: 'Dành cho bạn',
      labelEn: 'For You',
      queries: [],
    ),
    DiscoveryGenreDef(
      id: DiscoveryGenreId.vpop,
      labelVi: 'V-Pop Mới',
      labelEn: 'Fresh V-Pop',
      queries: [
        'nhạc trẻ việt nam mới nhất 2026 official',
        'vpop hits 2026 official audio',
      ],
    ),
    DiscoveryGenreDef(
      id: DiscoveryGenreId.indie,
      labelVi: 'Indie & Chill',
      labelEn: 'Indie & Chill',
      queries: [
        'indie việt chill official audio',
        'nhạc indie việt nam hay nhất',
      ],
    ),
    DiscoveryGenreDef(
      id: DiscoveryGenreId.rap,
      labelVi: 'Rap / Hip-Hop',
      labelEn: 'Rap / Hip-Hop',
      queries: [
        'rap việt mới nhất official',
        'vietnamese hip hop hits',
      ],
    ),
    DiscoveryGenreDef(
      id: DiscoveryGenreId.rnb,
      labelVi: 'R&B / Soul',
      labelEn: 'R&B / Soul',
      queries: [
        'r&b vietnam chill official',
        'modern r&b hits official audio',
      ],
    ),
    DiscoveryGenreDef(
      id: DiscoveryGenreId.usuk,
      labelVi: 'US-UK Hits',
      labelEn: 'US-UK Hits',
      queries: [
        'pop hits 2026 official audio',
        'billboard hot 100 official audio',
      ],
    ),
    DiscoveryGenreDef(
      id: DiscoveryGenreId.kpop,
      labelVi: 'K-Pop',
      labelEn: 'K-Pop',
      queries: [
        'kpop hits 2026 official audio',
        'new kpop release official',
      ],
    ),
    DiscoveryGenreDef(
      id: DiscoveryGenreId.jpop,
      labelVi: 'J-Pop / Anime',
      labelEn: 'J-Pop / Anime',
      queries: [
        'jpop hits official audio',
        'anime opening popular official',
      ],
    ),
    DiscoveryGenreDef(
      id: DiscoveryGenreId.lofi,
      labelVi: 'Lo-Fi & Tập trung',
      labelEn: 'Lo-Fi & Focus',
      queries: [
        'lofi chill beats study official',
        'nhạc lofi việt chill',
      ],
    ),
    DiscoveryGenreDef(
      id: DiscoveryGenreId.ballad,
      labelVi: 'Ballad / Acoustic',
      labelEn: 'Ballad / Acoustic',
      queries: [
        'nhạc ballad việt buồn official',
        'acoustic cover vietnam official',
      ],
    ),
  ];

  static TimeOfDayVibe getTimeVibe([DateTime? now]) {
    final hour = (now ?? DateTime.now()).hour;
    if (hour >= 5 && hour < 11) {
      return const TimeOfDayVibe(
        labelVi: 'Sáng năng lượng',
        labelEn: 'Morning Boost',
        queryHint: 'upbeat feel good',
      );
    }
    if (hour >= 11 && hour < 17) {
      return const TimeOfDayVibe(
        labelVi: 'Chiều tập trung',
        labelEn: 'Afternoon Focus',
        queryHint: 'chill focus',
      );
    }
    if (hour >= 17 && hour < 22) {
      return const TimeOfDayVibe(
        labelVi: 'Tối thư giãn',
        labelEn: 'Evening Chill',
        queryHint: 'evening chill',
      );
    }
    return const TimeOfDayVibe(
      labelVi: 'Đêm muộn tâm trạng',
      labelEn: 'Late Night Mood',
      queryHint: 'late night ballad',
    );
  }

  static final RegExp _artistSplitRegex = RegExp(
    r'[,&•|]|\s+(?:feat\.?|ft\.?)\s+',
    caseSensitive: false,
  );

  static final RegExp _nonSingleTitleRegex = RegExp(
    r'\b(top\s*\d{2,3}\b|nonstop|megamix|full\s*album|1\s*hour|2\s*hours|3\s*hours|playlist\s*20\d\d|tuyển\s*tập|liên\s*khúc|tổng\s*hợp)\b',
    caseSensitive: false,
  );

  static List<String> extractTasteSeedArtists({
    required List<Track> history,
    required List<Track> likedSongs,
    required List<FollowedArtist> followedArtists,
    int limit = 4,
  }) {
    final scores = <String, ({String name, double score})>{};
    void bump(String rawArtist, double weight) {
      final primary = rawArtist.split(_artistSplitRegex).first.trim();
      if (primary.length < 2) return;
      final key = primary.toLowerCase();
      final prev = scores[key];
      scores[key] = (name: primary, score: (prev?.score ?? 0) + weight);
    }

    for (final h in history.take(150)) {
      bump(h.artist, 1.0);
    }
    for (final l in likedSongs.take(60)) {
      bump(l.artist, 2.5);
    }
    for (final f in followedArtists) {
      bump(f.name, 2.0);
    }

    final sorted = scores.values.toList()
      ..sort((a, b) => b.score.compareTo(a.score));
    return sorted.take(limit).map((e) => e.name).toList();
  }

  static bool _isSingleDiscoveryTrack(Track t) {
    if (t.duration > 720) return false;
    return !_nonSingleTitleRegex.hasMatch(t.title);
  }

  static Future<List<Track>> fetchDiscoveryGenreTracks(
    DiscoveryGenreId genreId,
    List<String> seedArtists, {
    bool forceRefresh = false,
  }) async {
    final cacheKey =
        '${genreId.name}:${seedArtists.take(3).join('|').toLowerCase()}';
    final cached = _cache[cacheKey];
    if (!forceRefresh &&
        cached != null &&
        DateTime.now().difference(cached.ts) < _cacheTtl) {
      return cached.tracks;
    }

    final def = genres.firstWhere(
      (g) => g.id == genreId,
      orElse: () => genres.first,
    );
    final vibe = getTimeVibe();
    final rng = Random();

    List<String> queryPool;
    if (genreId == DiscoveryGenreId.forYou) {
      if (seedArtists.isNotEmpty) {
        final picked = List<String>.from(seedArtists);
        if (forceRefresh) picked.shuffle(rng);
        queryPool = [
          ...picked.take(2).map((a) => '$a official audio'),
          'nhạc việt ${vibe.queryHint} official',
        ];
      } else {
        queryPool = [
          'nhạc trẻ việt nam mới nhất ${vibe.queryHint}',
          'vpop indie chill official audio',
        ];
      }
    } else {
      final pool = List<String>.from(def.queries);
      if (forceRefresh) pool.shuffle(rng);
      queryPool = pool.take(2).toList();
    }

    final batches = await Future.wait(
      queryPool.map(
        (q) => RustMusicEngine.instance
            .searchTracks(q)
            .catchError((_) => const <Track>[]),
      ),
    );

    final seen = <String>{};
    final merged = <Track>[];
    for (final list in batches) {
      for (final tr in list) {
        if (!_isSingleDiscoveryTrack(tr)) continue;
        final key =
            '${tr.title.toLowerCase().trim()}|${tr.artist.toLowerCase().split(',').first.trim()}';
        if (!seen.add(tr.id) || !seen.add(key)) continue;
        merged.add(tr);
      }
    }

    if (forceRefresh) merged.shuffle(rng);
    final result = merged.take(10).toList();
    if (result.isNotEmpty) {
      _cache[cacheKey] = (ts: DateTime.now(), tracks: result);
    }
    return result;
  }
}
