import 'dart:math';
import '../models/music_models.dart';

class NormalizedQuery {
  final String raw;
  final String lower;
  final String ascii;
  final String compact;
  final List<String> tokens;
  final List<String> asciiTokens;

  const NormalizedQuery({
    required this.raw,
    required this.lower,
    required this.ascii,
    required this.compact,
    required this.tokens,
    required this.asciiTokens,
  });
}

class SearchMatcher {
  static final RegExp _vnDiacriticRegex = RegExp(
    r'[àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ]',
    caseSensitive: false,
  );

  static final RegExp _vnSyllableHints = RegExp(
    r'\b(anh|em|yeu|thuong|nho|buon|mua|dem|ngay|thang|nam|tinh|nguoi|mot|hai|khong|chang|phia|sau|thanh|xuan|tung|quen|hen|gap|lai|noi|nay|co|gai|chieu|hom|ay|roi|cung|minh|ta|tim|dau|mat|moi)\b',
    caseSensitive: false,
  );

  static final RegExp _foreignNonLatinRegex =
      RegExp(r'[\u0400-\u04FF\u0600-\u06FF\u0900-\u097F\u0E00-\u0E7F]');

  static const List<String> _popularVnArtists = [
    'w/n', 'wn', 'wren evans', 'itsnk', 'sơn tùng', 'son tung', 'da lab', 'dalab',
    'đen', 'den vau', 'hieuthuhai', 'tlinh', 'mck', 'rpt mck', 'vũ.', 'vu.', 'hoàng dũng',
    'mono', 'soobin', 'grey d', 'obito', 'low g', 'amee', 'mỹ tâm', 'hà anh tuấn',
    'phan mạnh quỳnh', 'bùi anh tuấn', 'noo phước thịnh', 'erik', 'đức phúc', 'hòa minzy',
    'trúc nhân', 'bích phương', 'phương ly', 'ngọt', 'cá hồi hoang', 'chillies', 'thịnh suy',
    'tăng duy tân', 'quang hùng masterd', 'rhyder', 'dương domic', 'captain boy', 'osad',
    'hà an huy', 'juky san', 'hương tràm', 'văn mai hương', 'thùy chi', 'trung quân',
    'karik', 'binz', 'justatee', 'rhymastic', 'andree', 'wxrdie', '24k.right', 'tage',
    'lâm bảo ngọc', 'tóc tiên', 'hoàng thùy linh', 'masew', 'đạt g', 'quân a.p', 'anh tú',
    'lyly', 'orange', 'khói', 'b ray', 'suboi', 'touliver', '2pillz', 'wokeup', 'mr. siro',
    'trịnh thăng bình', 'đình dũng', 'lê bảo bình', 'thành đạt', 'tăng phúc', 'bùi công nam',
    '267', '3107', 'nâu', 'titie', 'dươngg', 'dương edward', 'min', 'lou hoàng', 'onlyc',
  ];

  static const List<String> _penalizedVariants = [
    'sped up',
    'speed up',
    'speedup',
    'slowed',
    'nightcore',
    'karaoke',
    'cover',
    'beat chuẩn',
    '1 hour',
    '1 giờ',
    '8d audio',
  ];

  static bool _isPopularVnArtistOrCode(String text) {
    final lower = text.toLowerCase();
    return _popularVnArtists.any((name) => lower.contains(name));
  }

  static bool hasVietnameseContext(String text) {
    if (text.isEmpty) return false;
    return _vnDiacriticRegex.hasMatch(text) ||
        _vnSyllableHints.hasMatch(removeVietnameseDiacritics(text));
  }

  static String removeVietnameseDiacritics(String input) {
    const withDia =
        'àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ'
        'ÀÁẠẢÃÂẦẤẬẨẪĂẰẮẶẲẴÈÉẸẺẼÊỀẾỆỂỄÌÍỊỈĨÒÓỌỎÕÔỒỐỘỔỖƠỜỚỢỞỠÙÚỤỦŨƯỪỨỰỬỮỲÝỴỶỸĐ';
    const withoutDia =
        'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd'
        'AAAAAAAAAAAAAAAAAEEEEEEEEEEEIIIIIOOOOOOOOOOOOOOOOOUUUUUUUUUUUYYYYYD';
    final buf = StringBuffer();
    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      final idx = withDia.indexOf(ch);
      buf.write(idx >= 0 ? withoutDia[idx] : ch);
    }
    return buf.toString();
  }

  static NormalizedQuery normalizeQuery(String input) {
    final raw = input.trim();
    final lower = raw
        .toLowerCase()
        .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final ascii = removeVietnameseDiacritics(lower)
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final compact = ascii.replaceAll(RegExp(r'\s+'), '');
    final tokens = lower.isNotEmpty
        ? lower.split(' ').where((e) => e.isNotEmpty).toList()
        : const <String>[];
    final asciiTokens = ascii.isNotEmpty
        ? ascii.split(' ').where((e) => e.isNotEmpty).toList()
        : const <String>[];
    return NormalizedQuery(
      raw: raw,
      lower: lower,
      ascii: ascii,
      compact: compact,
      tokens: tokens,
      asciiTokens: asciiTokens,
    );
  }

  static double bigramSimilarity(String a, String b) {
    if (a.isEmpty || b.isEmpty) return 0;
    if (a == b) return 1;
    if (a.length < 2 || b.length < 2) return a == b ? 1 : 0;

    final map = <String, int>{};
    for (var i = 0; i < a.length - 1; i++) {
      final bg = a.substring(i, i + 2);
      map[bg] = (map[bg] ?? 0) + 1;
    }
    var matches = 0;
    for (var i = 0; i < b.length - 1; i++) {
      final bg = b.substring(i, i + 2);
      final count = map[bg] ?? 0;
      if (count > 0) {
        matches++;
        map[bg] = count - 1;
      }
    }
    return (2 * matches) / (a.length + b.length - 2);
  }

  static int scoreTextMatch(String candidateText, String query) {
    final q = normalizeQuery(query);
    if (q.compact.isEmpty) return 0;

    final c = normalizeQuery(candidateText);
    if (c.compact.isEmpty) return 0;

    var score = 0;
    if (c.lower == q.lower) {
      score += 130;
    } else if (c.ascii == q.ascii) {
      score += 120;
    } else if (c.compact == q.compact) {
      score += 115;
    } else if (c.lower.startsWith(q.lower)) {
      score += 100;
    } else if (c.ascii.startsWith(q.ascii)) {
      score += 95;
    } else if (c.lower.contains(q.lower)) {
      score += 85;
    } else if (c.ascii.contains(q.ascii)) {
      score += 80;
    } else if (q.compact.length >= 4 && c.compact.contains(q.compact)) {
      score += 76;
    }

    if (q.asciiTokens.isNotEmpty) {
      var matchedTokens = 0;
      for (final qt in q.asciiTokens) {
        final ok = c.asciiTokens.contains(qt) ||
            c.ascii.contains(qt) ||
            c.compact.contains(qt) ||
            c.asciiTokens.any((ct) =>
                ct.startsWith(qt) ||
                (qt.length >= 4 && bigramSimilarity(qt, ct) >= 0.65));
        if (ok) matchedTokens++;
      }
      score += ((matchedTokens / q.asciiTokens.length) * 70).round();
    }

    if (q.compact.length >= 4) {
      final sim = bigramSimilarity(q.compact, c.compact);
      if (sim >= 0.45) {
        score += (sim * 60).round();
      }
    }

    return score;
  }

  static double scoreTrackRelevance(Track track, String query) {
    final qNorm = normalizeQuery(query);
    final fullMeta = '${track.title} ${track.artist}';
    final titleScore = scoreTextMatch(track.title, query);
    final artistScore = scoreTextMatch(track.artist, query);
    final combinedScore = scoreTextMatch(fullMeta, query);

    var total = max(titleScore * 1.15, combinedScore.toDouble()) +
        artistScore * 0.45;

    final numericTokens =
        qNorm.asciiTokens.where((tok) => RegExp(r'^\d{2,}$').hasMatch(tok)).toList();
    if (numericTokens.isNotEmpty) {
      final fullAscii = normalizeQuery(fullMeta).ascii;
      final allNumbersMatch =
          numericTokens.every((numTok) => fullAscii.contains(numTok));
      total += allNumbersMatch ? 120 : -95;
    }

    final queryLooksVn =
        hasVietnameseContext(query) || _isPopularVnArtistOrCode(query);
    final trackIsVn = _vnDiacriticRegex.hasMatch(fullMeta) ||
        _isPopularVnArtistOrCode(fullMeta) ||
        RegExp(r'v-?pop|nhạc việt|rap việt|indie việt', caseSensitive: false)
            .hasMatch(track.genre ?? '');

    if (trackIsVn) {
      total += queryLooksVn ? 65 : 35;
    } else if (queryLooksVn) {
      total -= 30;
    }

    if (_foreignNonLatinRegex.hasMatch(fullMeta) &&
        !_foreignNonLatinRegex.hasMatch(query)) {
      total -= 55;
    }

    final plays = track.plays ?? 0;
    if (plays > 0) {
      total += min(38, (log(plays + 1) / ln10 * 5.6).round());
    }

    final lowerTitle = track.title.toLowerCase();
    final lowerQuery = qNorm.lower;
    for (final kw in _penalizedVariants) {
      if (lowerTitle.contains(kw) && !lowerQuery.contains(kw)) {
        total -= 45;
        break;
      }
    }

    if (lowerTitle.contains('official audio') ||
        lowerTitle.contains('official mv') ||
        lowerTitle.contains('official music video')) {
      total += 16;
    }

    return total;
  }
}
