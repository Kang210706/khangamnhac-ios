import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/providers/app_state.dart';
import 'package:khangamnhac_mobile/services/audio_handler.dart';
import 'package:khangamnhac_mobile/services/dsp_service.dart';
import 'package:khangamnhac_mobile/services/hive_cache_service.dart';
import 'package:khangamnhac_mobile/services/youtube_stream_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _BgTestAudioPlayer implements AudioPlayer {
  bool _disposed = false;
  bool _playing = false;
  ProcessingState _processingState = ProcessingState.idle;
  final Duration _duration = const Duration(seconds: 180);
  double _volume = 1.0;

  final _playbackEventCtrl = StreamController<PlaybackEvent>.broadcast();
  final _playerStateCtrl = StreamController<PlayerState>.broadcast();
  final _currentIndexCtrl = StreamController<int?>.broadcast();
  final _positionCtrl = StreamController<Duration>.broadcast();
  final _bufferedCtrl = StreamController<Duration>.broadcast();
  final _durationCtrl = StreamController<Duration?>.broadcast();
  final _sidCtrl = StreamController<int?>.broadcast();

  void emitState(bool playing, ProcessingState proc) {
    _playing = playing;
    _processingState = proc;
    if (!_playerStateCtrl.isClosed) {
      _playerStateCtrl.add(PlayerState(playing, proc));
    }
  }

  void emitIndex(int? index) {
    if (!_currentIndexCtrl.isClosed) {
      _currentIndexCtrl.add(index);
    }
  }

  void emitPos(Duration pos) {
    if (!_positionCtrl.isClosed) {
      _positionCtrl.add(pos);
    }
  }

  @override
  int? get androidAudioSessionId => null;
  @override
  Stream<int?> get androidAudioSessionIdStream => _sidCtrl.stream;
  @override
  Stream<PlaybackEvent> get playbackEventStream => _playbackEventCtrl.stream;
  @override
  Stream<PlayerState> get playerStateStream => _playerStateCtrl.stream;
  @override
  Stream<int?> get currentIndexStream => _currentIndexCtrl.stream;
  @override
  Stream<Duration> get positionStream => _positionCtrl.stream;
  @override
  Stream<Duration> get bufferedPositionStream => _bufferedCtrl.stream;
  @override
  Stream<Duration?> get durationStream => _durationCtrl.stream;
  @override
  ProcessingState get processingState => _processingState;
  @override
  bool get playing => _playing;
  @override
  Duration get position => Duration.zero;
  @override
  Duration? get duration => _duration;
  @override
  Duration get bufferedPosition => Duration.zero;
  @override
  double get volume => _volume;
  @override
  int? get currentIndex => 0;

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume;
  }

  @override
  Future<void> setLoopMode(LoopMode mode) async {}

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    _processingState = ProcessingState.ready;
    return _duration;
  }

  @override
  Future<void> play() async {
    emitState(true, ProcessingState.ready);
  }

  @override
  Future<void> pause() async {
    emitState(false, _processingState);
  }

  @override
  Future<void> stop() async {
    emitState(false, ProcessingState.idle);
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {}

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _playbackEventCtrl.close();
    await _playerStateCtrl.close();
    await _currentIndexCtrl.close();
    await _positionCtrl.close();
    await _bufferedCtrl.close();
    await _durationCtrl.close();
    await _sidCtrl.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Track _makeTrack(String id, String title) => Track(
      id: id,
      title: title,
      artist: 'Khang Artist',
      album: 'Khang Album',
      duration: 180,
      artworkUrl: '',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Background auto-advance', () {
    test(
      'allows hardware queue appending in background even with crossfade enabled, and trims on resume',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('khang_bg_test_');
        final f1 = File('${tempDir.path}/t1.m4a')..writeAsBytesSync([0, 1, 2, 3]);
        final f2 = File('${tempDir.path}/t2.m4a')..writeAsBytesSync([0, 1, 2, 3]);

        final playerA = _BgTestAudioPlayer();
        final playerB = _BgTestAudioPlayer();
        var idx = 0;
        final handler = KhangAudioHandler(
          playerFactory: () => (idx++ == 0) ? playerA : playerB,
        );

        try {
          final t1 = _makeTrack('t1', 'Track 1');
          final t2 = _makeTrack('t2', 'Track 2');

          await handler.loadAndPlay(
            track: t1,
            localFilePath: f1.path,
            crossfadeEnabled: true,
            crossfadeSeconds: 6,
            normalizeVolume: false,
            isManualSwitch: true,
          );

          // In foreground with crossfade enabled, hardware queue is disallowed.
          expect(
            await handler.appendTrackToHardwareQueue(
              track: t2,
              localFilePath: f2.path,
            ),
            isFalse,
          );

          // In background, hardware queue is allowed for OS-managed gapless advance.
          handler.setBackgroundMode(true);
          expect(
            await handler.appendTrackToHardwareQueue(
              track: t2,
              localFilePath: f2.path,
            ),
            isTrue,
          );
          expect(handler.isTrackInHardwareQueue('t2'), isTrue);

          // Returning to foreground with crossfade enabled trims upcoming queue.
          handler.setBackgroundMode(false);
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(handler.isTrackInHardwareQueue('t2'), isFalse);
        } finally {
          await handler.dispose();
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        }
      },
    );

    test(
      'ProcessingState.completed invokes onTrackCompletedCallback before emitting completed when advancing',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('khang_cmp_test_');
        final f1 = File('${tempDir.path}/t1.m4a')..writeAsBytesSync([0, 1, 2, 3]);
        final f2 = File('${tempDir.path}/t2.m4a')..writeAsBytesSync([0, 1, 2, 3]);

        final playerA = _BgTestAudioPlayer();
        final playerB = _BgTestAudioPlayer();
        var idx = 0;
        final handler = KhangAudioHandler(
          playerFactory: () => (idx++ == 0) ? playerA : playerB,
        );

        try {
          final states = <AudioProcessingState>[];
          final sub = handler.playbackState.listen((s) => states.add(s.processingState));

          final t1 = _makeTrack('t1', 'Track 1');
          final t2 = _makeTrack('t2', 'Track 2');

          await handler.loadAndPlay(
            track: t1,
            localFilePath: f1.path,
            crossfadeEnabled: false,
            crossfadeSeconds: 0,
            normalizeVolume: false,
            isManualSwitch: true,
          );
          states.clear();

          bool callbackInvoked = false;
          handler.onTrackCompletedCallback = () {
            callbackInvoked = true;
            unawaited(
              handler.loadAndPlay(
                track: t2,
                localFilePath: f2.path,
                crossfadeEnabled: false,
                crossfadeSeconds: 0,
                normalizeVolume: false,
                isManualSwitch: false,
              ),
            );
          };

          playerA.emitState(false, ProcessingState.completed);
          await Future<void>.delayed(const Duration(milliseconds: 50));

          expect(callbackInvoked, isTrue);
          expect(states.contains(AudioProcessingState.completed), isFalse);

          // Now when callback does not advance, completed state should be emitted.
          states.clear();
          handler.onTrackCompletedCallback = () {};
          playerA.emitState(false, ProcessingState.completed);
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(states.contains(AudioProcessingState.completed), isTrue);

          await sub.cancel();
        } finally {
          await handler.dispose();
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        }
      },
    );

    test(
      'appends remote proxy URI to hardware queue in background and syncs lock-screen on currentIndexStream advance',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('khang_hw_remote_');
        final f1 = File('${tempDir.path}/t1.m4a')..writeAsBytesSync([0, 1, 2, 3]);

        final playerA = _BgTestAudioPlayer();
        final playerB = _BgTestAudioPlayer();
        var idx = 0;
        final handler = KhangAudioHandler(
          playerFactory: () => (idx++ == 0) ? playerA : playerB,
        );

        try {
          final t1 = _makeTrack('t1', 'Track 1');
          final t2 = Track(
            id: 't2',
            title: 'Track 2 Remote',
            artist: 'Artist 2',
            album: 'Album 2',
            duration: 215,
            artworkUrl: '',
          );

          await handler.loadAndPlay(
            track: t1,
            localFilePath: f1.path,
            crossfadeEnabled: true,
            crossfadeSeconds: 6,
            normalizeVolume: false,
            isManualSwitch: true,
          );

          handler.setBackgroundMode(true);
          final appended = await handler.appendTrackToHardwareQueue(
            track: t2,
            proxyUri: Uri.parse('http://127.0.0.1:45678/audio/t2'),
          );
          expect(appended, isTrue);
          expect(handler.isTrackInHardwareQueue('t2'), isTrue);

          final emittedPositions = <Duration>[];
          final posSub = handler.positionStream.listen(emittedPositions.add);

          // Simulate native OS auto-advance to index 1 in background.
          playerA.emitIndex(1);
          await Future<void>.delayed(const Duration(milliseconds: 20));

          // Lock-screen metadata must update to Track 2 with null artUri (not empty Uri) and duration 215s.
          expect(handler.mediaItem.value?.id, 't2');
          expect(handler.mediaItem.value?.title, 'Track 2 Remote');
          expect(handler.mediaItem.value?.artUri, isNull);
          expect(handler.mediaItem.value?.duration, const Duration(seconds: 215));
          expect(handler.playbackState.value.playing, isTrue);
          expect(handler.playbackState.value.updatePosition, Duration.zero);

          // Stale end-of-Track-1 position (>5s within 1.2s of advance) must be ignored.
          emittedPositions.clear();
          playerA.emitPos(const Duration(seconds: 179));
          await Future<void>.delayed(const Duration(milliseconds: 20));
          expect(emittedPositions, isEmpty);

          // Real Track 2 position (1s) is accepted.
          playerA.emitPos(const Duration(seconds: 1));
          await Future<void>.delayed(const Duration(milliseconds: 20));
          expect(emittedPositions, contains(const Duration(seconds: 1)));

          // Wait for delayed 250ms post-advance lock-screen refresh.
          await Future<void>.delayed(const Duration(milliseconds: 280));
          expect(handler.playbackState.value.playing, isTrue);
          expect(handler.playbackState.value.processingState, AudioProcessingState.ready);

          await posSub.cancel();
        } finally {
          await handler.dispose();
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        }
      },
    );

    test(
      'standbyHit flips active deck before broadcasting and stopForSwitch(keepPlayingState: true) preserves playing state',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('khang_standby_');
        final f1 = File('${tempDir.path}/t1.m4a')..writeAsBytesSync([0, 1, 2, 3]);
        final f2 = File('${tempDir.path}/t2.m4a')..writeAsBytesSync([0, 1, 2, 3]);

        final playerA = _BgTestAudioPlayer();
        final playerB = _BgTestAudioPlayer();
        var idx = 0;
        final handler = KhangAudioHandler(
          playerFactory: () => (idx++ == 0) ? playerA : playerB,
        );

        try {
          final t1 = _makeTrack('t1', 'Track 1');
          final t2 = _makeTrack('t2', 'Track 2');

          await handler.loadAndPlay(
            track: t1,
            localFilePath: f1.path,
            crossfadeEnabled: false,
            crossfadeSeconds: 0,
            normalizeVolume: false,
            isManualSwitch: true,
          );
          await handler.preloadStandby(track: t2, localFilePath: f2.path);
          expect(handler.isStandbyReadyFor('t2'), isTrue);

          // Simulate playerA reached completed right before standby swap.
          playerA.emitState(false, ProcessingState.completed);
          await Future<void>.delayed(Duration.zero);
          final states = <AudioProcessingState>[];
          final sub = handler.playbackState.listen((s) => states.add(s.processingState));
          await Future<void>.delayed(Duration.zero);
          states.clear();

          await handler.loadAndPlay(
            track: t2,
            localFilePath: f2.path,
            crossfadeEnabled: false,
            crossfadeSeconds: 0,
            normalizeVolume: false,
            isManualSwitch: false,
          );

          expect(handler.mediaItem.value?.id, 't2');
          expect(states.contains(AudioProcessingState.completed), isFalse);
          expect(handler.playbackState.value.playing, isTrue);

          // Now verify stopForSwitch(keepPlayingState: true) preserves playing=true & buffering=true.
          await handler.stopForSwitch(keepPlayingState: true);
          expect(handler.playbackState.value.playing, isTrue);
          expect(handler.playbackState.value.processingState, AudioProcessingState.buffering);

          await sub.cancel();
        } finally {
          await handler.dispose();
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        }
      },
    );

    test(
      'AppState preserves strict queue order in background when middle track fails to resolve',
      () async {
        SharedPreferences.setMockInitialValues({});
        final tempDir = await Directory.systemTemp.createTemp('khang_order_');
        final f1 = File('${tempDir.path}/t1.m4a')..writeAsBytesSync([0, 1, 2, 3]);
        final f3 = File('${tempDir.path}/t3.m4a')..writeAsBytesSync([0, 1, 2, 3]);

        final pathDir = await Directory.systemTemp.createTemp('khang_hive_');
        const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pathChannel, (call) async => pathDir.path);
        await HiveCacheService.init();
        final t1 = _makeTrack('ord_t1', 'Order 1');
        final t2 = _makeTrack('ord_t2_missing', 'Order 2 Missing');
        final t3 = _makeTrack('ord_t3', 'Order 3 Cached');

        await HiveCacheService.saveOfflineTrack(
          DownloadRecord(
            track: t1,
            filePath: f1.path,
            downloadedAt: DateTime.now().millisecondsSinceEpoch,
            fileSize: f1.lengthSync(),
          ),
        );
        await HiveCacheService.saveOfflineTrack(
          DownloadRecord(
            track: t3,
            filePath: f3.path,
            downloadedAt: DateTime.now().millisecondsSinceEpoch,
            fileSize: f3.lengthSync(),
          ),
        );
        YoutubeStreamService.instance.resetCircuitForManualPlay();

        final playerA = _BgTestAudioPlayer();
        final playerB = _BgTestAudioPlayer();
        var idx = 0;
        final handler = KhangAudioHandler(
          playerFactory: () => (idx++ == 0) ? playerA : playerB,
        );
        final appState = AppState(audioHandler: handler);
        appState.setAutoplayRadioEnabled(false);
        appState.setCrossfadeEnabled(false);

        try {
          await appState.playTrack(t1, contextQueue: [t1, t2, t3]);
          appState.onAppLifecyclePaused();
          await Future<void>.delayed(const Duration(milliseconds: 250));

          // t2 could not resolve, so t3 MUST NOT be appended ahead of t2.
          expect(handler.isTrackInHardwareQueue('ord_t2_missing'), isFalse);
          expect(handler.isTrackInHardwareQueue('ord_t3'), isFalse);
        } finally {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(pathChannel, null);
          await HiveCacheService.deleteOfflineTrack('ord_t1');
          await HiveCacheService.deleteOfflineTrack('ord_t3');
          await handler.dispose();
          if (tempDir.existsSync()) {
            try {
              tempDir.deleteSync(recursive: true);
            } catch (_) {}
          }
          if (pathDir.existsSync()) {
            try {
              pathDir.deleteSync(recursive: true);
            } catch (_) {}
          }
        }
      },
    );
  });

  group('DspService & DspConfig', () {
    test('DspConfig round-trips JSON and detects active effects', () {
      const cfg = DspConfig(
        eqEnabled: true,
        eqPreset: 'Rock',
        eqBands: [5, 4, 2, 1, -1, -1, 2, 4, 5, 5],
        reverbEnabled: true,
        reverbMode: 'hall',
        bassBoost: 450,
        audio8DEnabled: true,
        loudnessGainMb: 200,
      );
      expect(cfg.hasAnyActive, isTrue);
      final parsed = DspConfig.fromJson(cfg.toJson());
      expect(parsed, equals(cfg));
      expect(const DspConfig().hasAnyActive, isFalse);
    });

    test('DspService persists config and forwards EQ/Reverb/8D over MethodChannel', () async {
      SharedPreferences.setMockInitialValues({});
      final calls = <MethodCall>[];
      const channel = MethodChannel('khang_music/dsp');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'applyDsp') {
          return {
            'ok': true,
            'eqActive': true,
            'reverbActive': true,
            'audio8DLfoActive': true,
          };
        }
        return true;
      });

      try {
        await DspService.instance.releaseAll();
        calls.clear();

        await DspService.instance.attachToSession(42);
        await DspService.instance.updateConfig(
          const DspConfig(
            eqEnabled: true,
            eqPreset: 'Pop',
            eqBands: [-1, 1, 4, 4, 2, 0, -1, 2, 3, 4],
            reverbEnabled: true,
            reverbMode: 'plate',
            audio8DEnabled: true,
          ),
        );

        if (Platform.isAndroid || Platform.isIOS) {
          final applyCalls = calls.where((c) => c.method == 'applyDsp').toList();
          expect(applyCalls, isNotEmpty);
          final args = Map<String, dynamic>.from(applyCalls.last.arguments as Map);
          expect(args['eqEnabled'], isTrue);
          expect(args['reverbEnabled'], isTrue);
          expect(args['reverbMode'], 'plate');
          expect(args['audio8DEnabled'], isTrue);
        }
      } finally {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      }
    });
  });
}
