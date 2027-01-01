import '../models/music_models.dart';

class QueueHitResult {
  final bool hit;
  final List<Track> remainingQueue;
  final List<Track> skippedAndPlayed;

  const QueueHitResult({
    required this.hit,
    this.remainingQueue = const [],
    this.skippedAndPlayed = const [],
  });
}

/// 1:1 port of Desktop `src/utils/queueCycle.ts`.
/// If `trackId` already lives inside `queue`, advance to it while preserving the
/// remaining upcoming list intact instead of generating a brand-new queue.
QueueHitResult advanceOrDetectQueueHit(List<Track> queue, String trackId) {
  final idx = queue.indexWhere((t) => t.id == trackId);
  if (idx == -1) {
    return const QueueHitResult(hit: false);
  }
  return QueueHitResult(
    hit: true,
    remainingQueue: queue.sublist(idx + 1),
    skippedAndPlayed: queue.sublist(0, idx + 1),
  );
}

/// Filters candidate tracks for a newly generated next queue cycle so ZERO items
/// overlap the finished cycle's IDs or normalized titles.
List<Track> filterNonOverlappingNextCycle(
  List<Track> candidates,
  Set<String> excludeIds,
  Set<String> excludeTitles,
  String Function(String) normalizeTitle, {
  int limit = 15,
}) {
  final seenIds = Set<String>.from(excludeIds);
  final seenTitles = Set<String>.from(excludeTitles);
  final out = <Track>[];

  for (final item in candidates) {
    if (item.id.isEmpty) continue;
    final normTitle = normalizeTitle(item.title);
    if (seenIds.contains(item.id)) continue;
    if (normTitle.isNotEmpty && seenTitles.contains(normTitle)) continue;
    seenIds.add(item.id);
    if (normTitle.isNotEmpty) seenTitles.add(normTitle);
    out.add(item);
    if (out.length >= limit) break;
  }

  return out;
}

String normalizeQueueTitle(String s) {
  return s
      .toLowerCase()
      .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), '')
      .replaceAll(RegExp(r'[^a-z0-9\u00C0-\u024F\u1E00-\u1EFF]'), '')
      .trim();
}

String primaryArtistKey(String artist) {
  final first = artist
      .split(RegExp(r'[,&•|/]|\s+(?:feat\.?|ft\.?|x|with|cùng với|vs\.?)\s+',
          caseSensitive: false))
      .first
      .trim()
      .toLowerCase();
  return first.isNotEmpty ? first : artist.trim().toLowerCase();
}

const Set<String> knownVnAsciiArtists = {
  'low g', 'wren evans', 'tlinh', 'hieuthuhai', 'osad', 'gill', 'mono', 'mck',
  'rpt mck', 'obito', 'wxrdie', 'grey d', 'justatee', 'rhymastic', 'binz',
  'soobin', 'soobin hoang son', 'amee', 'erik', 'min', 'da lab', 'masew',
  'shiki', 'marzuz', 'changg', 'hngle', "mad'l", 'zane.h', 'karik', 'suboi',
  'b ray', 'andree', 'rhyder', 'captain boy', 'negav', 'hurrykng', 'manbo',
  'wean', 'sivan', 'lil zpoet', 'dangrangto', 'touliver', '2pillz', 'chillies',
  'orange', 'lyly', 'vu.', 'hoang thuy linh', 'bich phuong', 'noo phuoc thinh',
  'son tung m-tp', 'quang hung masterd', 'lou hoang', 'duc phuc', 'jack',
  'my tam', 'den', 'den vau', 'phan manh quynh', 'ha anh tuan', 'phuong ly',
  'tang duy tan', 'bao anh', 'quoc thien',
};

String detectTrackLanguage({
  String title = '',
  String artist = '',
  String album = '',
  String? genre,
}) {
  final combined = '$title $artist $album';
  if (RegExp(
    r'[àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ]',
    caseSensitive: false,
  ).hasMatch(combined)) {
    return 'vi';
  }
  if (RegExp(r'[\uAC00-\uD7AF\u1100-\u11FF\u3130-\u318F]').hasMatch(combined)) {
    return 'ko';
  }
  if (RegExp(r'[\u3040-\u30FF]').hasMatch(combined)) {
    return 'ja';
  }
  if (RegExp(r'[\u4E00-\u9FFF]').hasMatch(combined)) {
    return 'zh';
  }
  final g = (genre ?? '').toLowerCase();
  if (RegExp(r'v-pop|v-rap|viet|nhạc|bolero').hasMatch(g)) return 'vi';
  if (RegExp(r'k-pop|korean').hasMatch(g)) return 'ko';
  if (RegExp(r'j-pop|anime|japanese').hasMatch(g)) return 'ja';
  if (RegExp(r'c-pop|mandopop|cantopop|chinese').hasMatch(g)) return 'zh';

  final parts = artist
      .split(RegExp(r'[,&•|/]|\s+(?:feat\.?|ft\.?|x|with|cùng với|vs\.?)\s+',
          caseSensitive: false))
      .map((s) => s.trim().toLowerCase());
  if (parts.any(knownVnAsciiArtists.contains)) {
    return 'vi';
  }
  return 'en';
}

void addWithCap(Set<String> set, String value, {int maxSize = 160}) {
  if (value.isEmpty) return;
  set.remove(value);
  set.add(value);
  while (set.length > maxSize) {
    set.remove(set.first);
  }
}
