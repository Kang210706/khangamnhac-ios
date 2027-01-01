import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/services/lockscreen_artwork_cache.dart';

Uint8List _fakeJpeg() {
  final bytes = Uint8List(256);
  bytes[0] = 0xFF;
  bytes[1] = 0xD8;
  bytes[2] = 0xFF;
  bytes[3] = 0xE0;
  return bytes;
}

Uint8List _fakePng() {
  final bytes = Uint8List(256);
  bytes[0] = 0x89;
  bytes[1] = 0x50;
  bytes[2] = 0x4E;
  bytes[3] = 0x47;
  return bytes;
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('khang_lockart_test_');
  });

  tearDown(() async {
    LockscreenArtworkCache.instance.configureForTest();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('isSupportedImageBytes accepts JPEG/PNG and rejects HTML/short payloads', () {
    expect(LockscreenArtworkCache.isSupportedImageBytes(_fakeJpeg()), isTrue);
    expect(LockscreenArtworkCache.isSupportedImageBytes(_fakePng()), isTrue);
    expect(
      LockscreenArtworkCache.isSupportedImageBytes(
        Uint8List.fromList(List<int>.filled(200, 0x3C)),
      ),
      isFalse,
    );
    expect(
      LockscreenArtworkCache.isSupportedImageBytes(Uint8List.fromList([0xFF, 0xD8, 0xFF])),
      isFalse,
    );
  });

  test('resolveLocalPath falls back past 404 maxresdefault and caches locally', () async {
    final requested = <String>[];
    LockscreenArtworkCache.instance.configureForTest(
      cacheDir: tempDir,
      fetcher: (url) async {
        requested.add(url);
        if (url.contains('maxresdefault.jpg')) return null;
        if (url.contains('hq720.jpg')) return _fakeJpeg();
        return null;
      },
    );

    const track = Track(
      id: 'PnGk00MuNM4',
      title: 'Tìm Em',
      artist: 'Hngle',
      artworkUrl: 'https://i.ytimg.com/vi/PnGk00MuNM4/maxresdefault.jpg',
    );

    final path = await LockscreenArtworkCache.instance.resolveLocalPath(track);
    expect(path, isNotNull);
    expect(File(path!).existsSync(), isTrue);
    expect(requested.any((u) => u.contains('maxresdefault.jpg')), isTrue);
    expect(requested.any((u) => u.contains('hq720.jpg')), isTrue);
    expect(
      LockscreenArtworkCache.instance.peekCachedPath(track.id, track.artworkUrl),
      path,
    );
  });

  test('resolveLocalPath prioritizes existing offline artwork file', () async {
    final offlineFile = File('${tempDir.path}/offline_cover.jpg');
    await offlineFile.writeAsBytes(_fakeJpeg(), flush: true);

    var fetchCalls = 0;
    LockscreenArtworkCache.instance.configureForTest(
      cacheDir: tempDir,
      fetcher: (_) async {
        fetchCalls++;
        return null;
      },
    );

    const track = Track(
      id: 'offline123',
      title: 'Offline Song',
      artist: 'Artist',
      artworkUrl: 'https://example.com/art.jpg',
    );
    final path = await LockscreenArtworkCache.instance.resolveLocalPath(
      track,
      offlineArtworkPath: offlineFile.path,
    );
    expect(path, offlineFile.path);
    expect(fetchCalls, 0);
  });
}
