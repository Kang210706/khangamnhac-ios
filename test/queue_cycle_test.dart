import 'package:flutter_test/flutter_test.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/utils/queue_cycle.dart';

void main() {
  const t1 = Track(id: '1', title: 'Tìm Em', artist: 'Hngle');
  const t2 = Track(id: '2', title: 'Từng Quen', artist: 'Wren Evans');
  const t3 = Track(id: '3', title: 'Nếu Lúc Đó', artist: 'tlinh');

  test('advanceOrDetectQueueHit preserves remaining queue on hit', () {
    final res = advanceOrDetectQueueHit(const [t1, t2, t3], '2');
    expect(res.hit, isTrue);
    expect(res.skippedAndPlayed.map((t) => t.id).toList(), ['1', '2']);
    expect(res.remainingQueue.map((t) => t.id).toList(), ['3']);

    final miss = advanceOrDetectQueueHit(const [t1, t2, t3], '999');
    expect(miss.hit, isFalse);
  });

  test('filterNonOverlappingNextCycle excludes finished IDs and normalized titles', () {
    const dupTitle = Track(id: 'x', title: 'Tìm Em (Live)', artist: 'Hngle');
    const fresh = Track(id: '4', title: 'Mùa Hè Tuyệt Vời', artist: 'Đức Phúc');

    final next = filterNonOverlappingNextCycle(
      const [t1, dupTitle, fresh],
      {'1'},
      {normalizeQueueTitle('Tìm Em')},
      normalizeQueueTitle,
    );
    expect(next.map((t) => t.id).toList(), ['4']);
  });

  test('detectTrackLanguage detects Vietnamese, Korean, Japanese, Chinese', () {
    expect(detectTrackLanguage(title: 'Chúng Ta Của Tương Lai'), 'vi');
    expect(detectTrackLanguage(title: 'Tim Em', artist: 'hngle'), 'vi');
    expect(detectTrackLanguage(title: 'Dynamite', artist: '방탄소년단'), 'ko');
    expect(detectTrackLanguage(title: '夜に駆ける'), 'ja');
    expect(detectTrackLanguage(title: '青花瓷'), 'zh');
  });
}
