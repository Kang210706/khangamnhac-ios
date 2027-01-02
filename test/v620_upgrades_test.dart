import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/providers/app_state.dart';
import 'package:khangamnhac_mobile/services/audio_handler.dart';
import 'package:khangamnhac_mobile/services/connectivity_service.dart';
import 'package:khangamnhac_mobile/services/hive_cache_service.dart';
import 'package:khangamnhac_mobile/utils/artwork_color_extractor.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SpeedStubAudioHandler implements KhangAudioHandler {
  double lastSpeed = 1.0;

  @override
  Stream<bool> get playingStream => const Stream<bool>.empty();

  @override
  Stream<bool> get bufferingStream => const Stream<bool>.empty();

  @override
  Stream<Duration> get positionStream => const Stream<Duration>.empty();

  @override
  Stream<Duration> get durationStream => const Stream<Duration>.empty();

  @override
  bool get isPlaying => false;

  @override
  Duration get currentDuration => Duration.zero;

  @override
  double get playbackSpeed => lastSpeed;

  @override
  Future<void> setPlaybackSpeed(double speed) async {
    lastSpeed = speed;
  }

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory tempHiveDir;

  setUpAll(() async {
    tempHiveDir = Directory.systemTemp.createTempSync('khang_v620_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
      return tempHiveDir.path;
    });
    await HiveCacheService.init();
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    await Hive.close();
    if (tempHiveDir.existsSync()) {
      tempHiveDir.deleteSync(recursive: true);
    }
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('ArtworkColorExtractor', () {
    test('extracts saturated red palette from synthetic 24x24 RGBA buffer', () {
      const pixelCount = 24 * 24;
      final bytes = Uint8List(pixelCount * 4);
      for (var i = 0; i < pixelCount; i++) {
        bytes[i * 4] = 235;
        bytes[i * 4 + 1] = 24;
        bytes[i * 4 + 2] = 28;
        bytes[i * 4 + 3] = 255;
      }

      final colors = ArtworkColorExtractor.extractFromRgbaBytes(
        bytes,
        pixelCount,
      );
      expect(colors.length, 3);
      final dominant = colors[0];
      final vibrant = colors[1];
      final darkMuted = colors[2];

      expect((dominant.r * 255).round(), greaterThan(200));
      expect((dominant.g * 255).round(), lessThan(40));
      expect((dominant.b * 255).round(), lessThan(40));
      expect((vibrant.r * 255).round(), greaterThan(200));
      expect((darkMuted.r * 255).round(), lessThan(120));
    });

    test('returns fallbackColors for empty or transparent buffers', () {
      expect(
        ArtworkColorExtractor.extractFromRgbaBytes(Uint8List(0), 0),
        ArtworkColorExtractor.fallbackColors,
      );
      final transparent = Uint8List(16 * 4);
      expect(
        ArtworkColorExtractor.extractFromRgbaBytes(transparent, 16),
        ArtworkColorExtractor.fallbackColors,
      );
    });
  });

  group('AppState queue & playlist editing', () {
    test('reorderQueue follows ReorderableListView index semantics', () {
      final handler = _SpeedStubAudioHandler();
      final state = AppState(audioHandler: handler);
      addTearDown(state.dispose);

      const t1 = Track(id: 't1', title: 'One', artist: 'A');
      const t2 = Track(id: 't2', title: 'Two', artist: 'B');
      const t3 = Track(id: 't3', title: 'Three', artist: 'C');
      state.addToQueue(t1);
      state.addToQueue(t2);
      state.addToQueue(t3);

      // ReorderableListView convention: moving item 0 to end passes newIndex = 3.
      state.reorderQueue(0, 3);
      expect(state.queue.map((t) => t.id).toList(), ['t2', 't3', 't1']);
    });

    test('rename, reorder tracks, and update artwork on custom playlist', () {
      final handler = _SpeedStubAudioHandler();
      final state = AppState(audioHandler: handler);
      addTearDown(state.dispose);

      const t1 = Track(id: 'p1', title: 'Song 1', artist: 'A');
      const t2 = Track(id: 'p2', title: 'Song 2', artist: 'B');
      const t3 = Track(id: 'p3', title: 'Song 3', artist: 'C');

      final pl = state.createPlaylist('Draft Mix', initialTrack: t1);
      state.addTrackToPlaylist(pl.id, t2);
      state.addTrackToPlaylist(pl.id, t3);

      state.renamePlaylist(pl.id, 'Late Night Vibes');
      state.reorderPlaylistTracks(pl.id, 0, 3);
      state.updatePlaylistArtwork(pl.id, '/tmp/custom_cover.jpg');

      final updated = state.customPlaylists.firstWhere((p) => p.id == pl.id);
      expect(updated.name, 'Late Night Vibes');
      expect(updated.tracks.map((t) => t.id).toList(), ['p2', 'p3', 'p1']);
      expect(updated.artworkUrl, '/tmp/custom_cover.jpg');
    });
  });

  group('Playback speed split', () {
    test('isPodcastTrack detects Podcast genre or album only', () {
      const podGenre = Track(
        id: 'pod1',
        title: 'Episode 1',
        artist: 'Host',
        genre: 'Podcast',
      );
      const podAlbum = Track(
        id: 'pod2',
        title: 'Episode 2',
        artist: 'Host',
        album: 'podcast',
      );
      const music = Track(
        id: 'm1',
        title: 'Song',
        artist: 'Singer',
        genre: 'Pop',
        album: 'Album',
      );

      expect(AppState.isPodcastTrack(podGenre), isTrue);
      expect(AppState.isPodcastTrack(podAlbum), isTrue);
      expect(AppState.isPodcastTrack(music), isFalse);
      expect(AppState.isPodcastTrack(null), isFalse);
    });

    test('setPlaybackSpeed keeps podcast speed separate from music tracks',
        () async {
      final handler = _SpeedStubAudioHandler();
      final state = AppState(audioHandler: handler);
      addTearDown(state.dispose);

      // No current track (non-podcast) -> updates playbackSpeed without overwriting podcastPlaybackSpeed.
      await state.setPlaybackSpeed(1.25);
      expect(state.playbackSpeed, 1.25);
      expect(handler.lastSpeed, 1.25);
      expect(state.podcastPlaybackSpeed, 1.0);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getDouble('khang_podcast_speed_v1'), isNull);
    });
  });

  group('HiveCacheService lyric offset persistence', () {
    test('saves, clamps to [-15000, 15000], and deletes when reset to 0',
        () async {
      expect(HiveCacheService.getLyricOffsetMs('trk_offset'), 0);

      await HiveCacheService.saveLyricOffsetMs('trk_offset', 750);
      expect(HiveCacheService.getLyricOffsetMs('trk_offset'), 750);

      await HiveCacheService.saveLyricOffsetMs('trk_offset', 99999);
      expect(HiveCacheService.getLyricOffsetMs('trk_offset'), 15000);

      await HiveCacheService.saveLyricOffsetMs('trk_offset', -99999);
      expect(HiveCacheService.getLyricOffsetMs('trk_offset'), -15000);

      await HiveCacheService.saveLyricOffsetMs('trk_offset', 0);
      expect(HiveCacheService.getLyricOffsetMs('trk_offset'), 0);
    });
  });

  group('ConnectivityService', () {
    test('transitions offline on failure/empty lookup and back online cleanly',
        () async {
      var failLookup = true;
      final events = <bool>[];
      final service = ConnectivityService(
        retryInterval: const Duration(minutes: 10),
        lookup: (host) async {
          if (failLookup) {
            throw const SocketException('unreachable');
          }
          return [InternetAddress('1.1.1.1')];
        },
      );
      final sub = service.offlineStream.listen(events.add);
      addTearDown(() async {
        await sub.cancel();
        service.dispose();
      });

      final offlineResult = await service.checkNow();
      expect(offlineResult, isTrue);
      expect(service.isOffline, isTrue);

      failLookup = false;
      final onlineResult = await service.checkNow();
      expect(onlineResult, isFalse);
      expect(service.isOffline, isFalse);

      await Future<void>.delayed(Duration.zero);
      expect(events, [true, false]);
    });
  });
}
