import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/providers/app_state.dart';
import 'package:khangamnhac_mobile/services/audio_handler.dart';
import 'package:khangamnhac_mobile/services/backup_stream_service.dart';
import 'package:khangamnhac_mobile/services/dsp_service.dart';
import 'package:khangamnhac_mobile/services/encrypted_smart_cache_service.dart';
import 'package:khangamnhac_mobile/services/head_cache_service.dart';
import 'package:khangamnhac_mobile/services/hive_cache_service.dart';
import 'package:khangamnhac_mobile/services/hybrid_music_resolver.dart';
import 'package:khangamnhac_mobile/services/local_hybrid_audio_proxy.dart';
import 'package:khangamnhac_mobile/services/progressive_audio_cache_service.dart';
import 'package:khangamnhac_mobile/services/sleep_timer_service.dart';
import 'package:khangamnhac_mobile/services/youtube_stream_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' hide Playlist;

Uint8List _makeProbeM4a(int length, {int seed = 17}) {
  final out = Uint8List(length);
  for (var i = 0; i < length; i++) {
    out[i] = (i * 13 + seed) & 0xFF;
  }
  if (length >= 12) {
    out[0] = 0x00;
    out[1] = 0x00;
    out[2] = 0x00;
    out[3] = 0x18;
    out[4] = 0x66;
    out[5] = 0x74;
    out[6] = 0x79;
    out[7] = 0x70;
    out[8] = 0x4D;
    out[9] = 0x34;
    out[10] = 0x41;
    out[11] = 0x20;
  }
  return out;
}

class _ProbeFakeYtTransport implements InnerTubeTransport {
  final Future<InnerTubeTransportResponse?> Function(
    String clientName,
    Map<String, dynamic> body,
    Map<String, String> headers,
  ) onPostPlayer;

  _ProbeFakeYtTransport({required this.onPostPlayer});

  @override
  Future<InnerTubeTransportResponse?> fetchWebSession(
    String url, {
    required Map<String, String> headers,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    return const InnerTubeTransportResponse(
      statusCode: 200,
      rawText: '{"VISITOR_DATA":"CgtProbeTestVisitor123"}',
      headers: {
        'set-cookie': ['YSC=probe; Path=/'],
      },
    );
  }

  @override
  Future<InnerTubeTransportResponse?> postPlayer({
    required String clientName,
    required String url,
    required Map<String, String> headers,
    required Map<String, dynamic> body,
    Duration timeout = const Duration(seconds: 4),
  }) =>
      onPostPlayer(clientName, body, headers);

  @override
  Future<StreamManifest?> getExplodeManifest(
    String videoId,
    YoutubeApiClient client,
  ) async =>
      null;
}

class _ProbeAudioPlayer implements AudioPlayer {
  bool _disposed = false;
  bool _playing = false;
  ProcessingState _processingState = ProcessingState.idle;
  Duration _position = Duration.zero;
  Duration? _duration = const Duration(seconds: 120);
  double _volume = 1.0;
  LoopMode _loopMode = LoopMode.off;
  bool throwOnNextSeek = false;
  int pauseCalls = 0;
  int playCalls = 0;
  int stopCalls = 0;

  final _playbackEventCtrl = StreamController<PlaybackEvent>.broadcast();
  final _playerStateCtrl = StreamController<PlayerState>.broadcast();
  final _currentIndexCtrl = StreamController<int?>.broadcast();
  final _positionCtrl = StreamController<Duration>.broadcast();
  final _bufferedCtrl = StreamController<Duration>.broadcast();
  final _durationCtrl = StreamController<Duration?>.broadcast();
  final _sidCtrl = StreamController<int?>.broadcast();

  void emitPosition(Duration p) {
    if (_disposed) return;
    _position = p;
    _positionCtrl.add(p);
  }

  void emitDuration(Duration d) {
    if (_disposed) return;
    _duration = d;
    _durationCtrl.add(d);
  }

  void emitCompleted() {
    if (_disposed) return;
    _playing = false;
    _processingState = ProcessingState.completed;
    _playerStateCtrl.add(PlayerState(false, ProcessingState.completed));
  }

  void emitIdle() {
    if (_disposed) return;
    _playing = false;
    _processingState = ProcessingState.idle;
    _playerStateCtrl.add(PlayerState(false, ProcessingState.idle));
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
  Duration get position => _position;
  @override
  Duration? get duration => _duration;
  @override
  Duration get bufferedPosition => Duration.zero;
  @override
  double get volume => _volume;
  @override
  int? get currentIndex => 0;
  @override
  LoopMode get loopMode => _loopMode;

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume;
  }

  @override
  Future<void> setLoopMode(LoopMode mode) async {
    _loopMode = mode;
  }

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    _position = initialPosition ?? Duration.zero;
    _processingState = ProcessingState.ready;
    _duration ??= const Duration(seconds: 120);
    if (!_disposed) {
      _durationCtrl.add(_duration);
      _playerStateCtrl.add(PlayerState(_playing, _processingState));
    }
    return _duration;
  }

  @override
  Future<void> play() async {
    playCalls++;
    _playing = true;
    _processingState = ProcessingState.ready;
    if (!_disposed) {
      _playerStateCtrl.add(PlayerState(true, ProcessingState.ready));
      Future<void>.delayed(const Duration(milliseconds: 10), () {
        if (_disposed || !_playing) return;
        if (_position == Duration.zero) {
          emitPosition(const Duration(milliseconds: 50));
        }
      });
    }
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    _playing = false;
    if (!_disposed) {
      _playerStateCtrl.add(PlayerState(false, _processingState));
    }
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    _playing = false;
    _processingState = ProcessingState.idle;
    if (!_disposed) {
      _playerStateCtrl.add(PlayerState(false, ProcessingState.idle));
    }
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    if (throwOnNextSeek) {
      throwOnNextSeek = false;
      throw StateError('Simulated seek failure');
    }
    _position = position ?? Duration.zero;
    if (!_disposed) {
      _positionCtrl.add(_position);
    }
  }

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
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _ProbeAudioHandler extends KhangAudioHandler {
  int beginBgCalls = 0;
  int endBgCalls = 0;
  int beginCrossfadeCalls = 0;
  final List<bool> backgroundModeHistory = [];

  _ProbeAudioHandler({required super.playerFactory});

  @override
  void setBackgroundMode(bool inBackground) {
    backgroundModeHistory.add(inBackground);
    super.setBackgroundMode(inBackground);
  }

  @override
  void beginBackgroundTransition() {
    beginBgCalls++;
    super.beginBackgroundTransition();
  }

  @override
  void endBackgroundTransition() {
    endBgCalls++;
    super.endBackgroundTransition();
  }

  @override
  Future<bool> beginTrueCrossfade({
    required Track track,
    String? audioUrl,
    Uri? proxyUri,
    String? localFilePath,
    Map<String, String>? headers,
    required int crossfadeSeconds,
    required bool normalizeVolume,
    required bool isManualSwitch,
    int expectedDurationSeconds = 0,
    required void Function() onAudibleSwap,
    void Function()? onCrossfadeFailed,
  }) {
    beginCrossfadeCalls++;
    return super.beginTrueCrossfade(
      track: track,
      audioUrl: audioUrl,
      proxyUri: proxyUri,
      localFilePath: localFilePath,
      headers: headers,
      crossfadeSeconds: crossfadeSeconds,
      normalizeVolume: normalizeVolume,
      isManualSwitch: isManualSwitch,
      expectedDurationSeconds: expectedDurationSeconds,
      onAudibleSwap: onAudibleSwap,
      onCrossfadeFailed: onCrossfadeFailed,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('khang_challenger_probe_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
      return tempDir.path;
    });
    await HiveCacheService.init();
    await ProgressiveAudioCacheService.instance.init();
    await HeadCacheService.init();
    await EncryptedSmartCacheService.instance.init();
  });

  tearDownAll(() async {
    await LocalHybridAudioProxy.instance.dispose();
    YoutubeStreamService.instance.setTransportForTest(null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    YoutubeStreamService.instance.resetHealthForTest();
    YoutubeStreamService.instance.setTransportForTest(null);
    LocalHybridAudioProxy.instance.cancelAllExcept(null);
    BackupStreamService.enabled = false;
  });

  group('Challenger R1 Concurrency & Edge-Case Probes', () {
    test(
      'Probe 1: Rapid lifecycle churn (paused -> paused -> resumed -> paused) keeps state & bg transitions balanced',
      () async {
        final f1 = File('${tempDir.path}/life_1.m4a')
          ..writeAsBytesSync(_makeProbeM4a(32 * 1024, seed: 1));
        final f2 = File('${tempDir.path}/life_2.m4a')
          ..writeAsBytesSync(_makeProbeM4a(32 * 1024, seed: 2));
        const t1 = Track(id: 'probeLife01', title: 'Life 1', artist: 'A', duration: 60);
        const t2 = Track(id: 'probeLife02', title: 'Life 2', artist: 'B', duration: 60);

        for (final p in [(t1, f1), (t2, f2)]) {
          await HiveCacheService.saveOfflineTrack(
            DownloadRecord(
              track: p.$1,
              filePath: p.$2.path,
              downloadedAt: DateTime.now().millisecondsSinceEpoch,
              fileSize: p.$2.lengthSync(),
            ),
          );
        }
        addTearDown(() async {
          await HiveCacheService.deleteOfflineTrack(t1.id);
          await HiveCacheService.deleteOfflineTrack(t2.id);
        });

        final players = <_ProbeAudioPlayer>[];
        final handler = _ProbeAudioHandler(
          playerFactory: () {
            final p = _ProbeAudioPlayer();
            players.add(p);
            return p;
          },
        );
        final state = AppState(audioHandler: handler);
        state.setAutoplayRadioEnabled(false);
        state.setSkipSponsorIntroEnabled(false);
        state.setCrossfadeEnabled(true);
        state.setCrossfadeDuration(2);
        addTearDown(state.dispose);

        await state.playTrack(t1, contextQueue: [t1, t2]);
        await Future<void>.delayed(const Duration(milliseconds: 30));

        // Rapid duplicate paused -> resumed -> duplicate paused
        state.onAppLifecyclePaused();
        state.onAppLifecyclePaused();
        state.onAppLifecycleResumed();
        state.onAppLifecyclePaused();
        state.onAppLifecyclePaused();
        expect(handler.backgroundModeHistory, [true, false, true]);

        await Future<void>.delayed(const Duration(milliseconds: 120));
        expect(handler.beginBgCalls, handler.endBgCalls);
        expect(handler.isStandbyReadyFor(t2.id), isTrue);
      },
    );

    test(
      'Probe 2a: Background completion with >2s slow resolve never emits completed/playing=false and advances cleanly',
      () async {
        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => upstream.close(force: true));
        final payload = _makeProbeM4a(64 * 1024, seed: 21);
        upstream.listen((req) async {
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set('Content-Type', 'audio/mp4');
          req.response.headers.set('Content-Range', 'bytes 0-${payload.length - 1}/${payload.length}');
          req.response.headers.set('Content-Length', '${payload.length}');
          req.response.add(payload);
          await req.response.close();
        });

        final f1 = File('${tempDir.path}/slow_1.m4a')
          ..writeAsBytesSync(_makeProbeM4a(32 * 1024, seed: 3));
        const t1 = Track(id: 'probeSlow01', title: 'Slow 1', artist: 'A', duration: 90);
        const t2 = Track(id: 'probeSlow02', title: 'Slow 2', artist: 'B', duration: 90);

        await HiveCacheService.saveOfflineTrack(
          DownloadRecord(
            track: t1,
            filePath: f1.path,
            downloadedAt: DateTime.now().millisecondsSinceEpoch,
            fileSize: f1.lengthSync(),
          ),
        );
        addTearDown(() => HiveCacheService.deleteOfflineTrack(t1.id));

        YoutubeStreamService.instance.setTransportForTest(
          _ProbeFakeYtTransport(
            onPostPlayer: (clientName, body, headers) async {
              if (clientName == 'VISIONOS') {
                // Simulate >2s slow network resolution in background
                await Future<void>.delayed(const Duration(milliseconds: 2200));
                return InnerTubeTransportResponse(
                  statusCode: 200,
                  body: {
                    'playabilityStatus': {'status': 'OK'},
                    'videoDetails': {'lengthSeconds': '90'},
                    'streamingData': {
                      'adaptiveFormats': [
                        {
                          'itag': 140,
                          'url': 'http://127.0.0.1:${upstream.port}/audio?vid=${body['videoId']}&itag=140&clen=${payload.length}&expire=2000000000',
                          'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                          'bitrate': 128000,
                          'contentLength': '${payload.length}',
                        },
                      ],
                    },
                  },
                );
              }
              return null;
            },
          ),
        );

        final players = <_ProbeAudioPlayer>[];
        final handler = _ProbeAudioHandler(
          playerFactory: () {
            final p = _ProbeAudioPlayer();
            players.add(p);
            return p;
          },
        );
        final state = AppState(audioHandler: handler);
        state.setAutoplayRadioEnabled(false);
        state.setSkipSponsorIntroEnabled(false);
        state.setCrossfadeEnabled(false);
        addTearDown(state.dispose);

        await state.playTrack(t1, contextQueue: [t1, t2]);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        // Go to background AFTER play starts; resolve for t2 hasn't finished yet
        state.onAppLifecyclePaused();

        final states = <PlaybackState>[];
        final sub = handler.playbackState.listen(states.add);
        addTearDown(sub.cancel);
        states.clear();

        // Track 1 completes while app is in background
        players.first.emitCompleted();
        await Future<void>.delayed(const Duration(milliseconds: 40));
        players.first.emitIdle();

        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (DateTime.now().isBefore(deadline)) {
          if (state.currentTrack?.id == t2.id && handler.isPlaying) {
            final activeP = handler.player as _ProbeAudioPlayer;
            if (activeP.processingState == ProcessingState.ready) break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }

        expect(state.currentTrack?.id, t2.id);
        expect(handler.isPlaying, isTrue);
        expect(
          states.any((s) => s.processingState == AudioProcessingState.completed),
          isFalse,
        );
        expect(states.any((s) => s.playing == false), isFalse);
      },
    );

    test(
      'Probe 2b: Background completion when stream resolution FAILS completely recovers and does not wedge _transitioningToNextTrack',
      () async {
        final f1 = File('${tempDir.path}/fail_1.m4a')
          ..writeAsBytesSync(_makeProbeM4a(32 * 1024, seed: 4));
        final f3 = File('${tempDir.path}/fail_3.m4a')
          ..writeAsBytesSync(_makeProbeM4a(32 * 1024, seed: 5));
        const t1 = Track(id: 'probeFail01', title: 'Fail 1', artist: 'A', duration: 90);
        const t2 = Track(id: 'probeFail02', title: 'Fail 2', artist: 'B', duration: 90);
        const t3 = Track(id: 'probeFail03', title: 'Fail 3', artist: 'C', duration: 90);

        for (final p in [(t1, f1), (t3, f3)]) {
          await HiveCacheService.saveOfflineTrack(
            DownloadRecord(
              track: p.$1,
              filePath: p.$2.path,
              downloadedAt: DateTime.now().millisecondsSinceEpoch,
              fileSize: p.$2.lengthSync(),
            ),
          );
        }
        addTearDown(() async {
          await HiveCacheService.deleteOfflineTrack(t1.id);
          await HiveCacheService.deleteOfflineTrack(t3.id);
        });

        YoutubeStreamService.instance.setTransportForTest(
          _ProbeFakeYtTransport(
            onPostPlayer: (clientName, body, headers) async {
              await Future<void>.delayed(const Duration(milliseconds: 120));
              return null; // All tiers fail completely
            },
          ),
        );

        final players = <_ProbeAudioPlayer>[];
        final handler = _ProbeAudioHandler(
          playerFactory: () {
            final p = _ProbeAudioPlayer();
            players.add(p);
            return p;
          },
        );
        final state = AppState(audioHandler: handler);
        state.setAutoplayRadioEnabled(false);
        state.setSkipSponsorIntroEnabled(false);
        state.setCrossfadeEnabled(false);
        addTearDown(state.dispose);

        await state.playTrack(t1, contextQueue: [t1, t2]);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        state.onAppLifecyclePaused();

        // Trigger completion -> tries to resolve t2 -> fails completely
        players.first.emitCompleted();

        final recoverDeadline = DateTime.now().add(const Duration(seconds: 4));
        while (DateTime.now().isBefore(recoverDeadline)) {
          if (!handler.isPlaying) break;
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
        expect(handler.isPlaying, isFalse);

        // Must not be wedged: manual playTrack(t3) must succeed cleanly
        await state.playTrack(t3, contextQueue: [t3]);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(state.currentTrack?.id, t3.id);
        expect(handler.isPlaying, isTrue);
      },
    );

    test(
      'Probe 2c: RepeatMode.one seek failure during _handleTrackCompleted recovers _transitioningToNextTrack instead of hanging',
      () async {
        final f1 = File('${tempDir.path}/rep_seek_1.m4a')
          ..writeAsBytesSync(_makeProbeM4a(32 * 1024, seed: 6));
        const t1 = Track(id: 'probeRepSk1', title: 'RepSeek 1', artist: 'A', duration: 90);
        await HiveCacheService.saveOfflineTrack(
          DownloadRecord(
            track: t1,
            filePath: f1.path,
            downloadedAt: DateTime.now().millisecondsSinceEpoch,
            fileSize: f1.lengthSync(),
          ),
        );
        addTearDown(() => HiveCacheService.deleteOfflineTrack(t1.id));

        final players = <_ProbeAudioPlayer>[];
        final handler = _ProbeAudioHandler(
          playerFactory: () {
            final p = _ProbeAudioPlayer();
            players.add(p);
            return p;
          },
        );
        final state = AppState(audioHandler: handler);
        state.setAutoplayRadioEnabled(false);
        state.setSkipSponsorIntroEnabled(false);
        addTearDown(state.dispose);

        state.cycleRepeatMode(); // all
        state.cycleRepeatMode(); // one
        await state.playTrack(t1, contextQueue: [t1]);
        await Future<void>.delayed(const Duration(milliseconds: 25));

        players.first.throwOnNextSeek = true;
        players.first.emitCompleted();
        await Future<void>.delayed(const Duration(milliseconds: 120));

        // If _transitioningToNextTrack got stuck true, emitting idle would keep handler.isPlaying == true forever
        players.first.emitIdle();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(handler.isPlaying, isFalse);
      },
    );

    test(
      'Probe 3a: gentleFadeOutAndPause during active crossfade must fade smoothly instead of abruptly stopping both decks into silence',
      () async {
        final f1 = File('${tempDir.path}/race_sleep_1.m4a')
          ..writeAsBytesSync(_makeProbeM4a(32 * 1024, seed: 7));
        final f2 = File('${tempDir.path}/race_sleep_2.m4a')
          ..writeAsBytesSync(_makeProbeM4a(32 * 1024, seed: 17));
        const t1 = Track(id: 'probeRaceS1', title: 'RaceS 1', artist: 'A', duration: 20);
        const t2 = Track(id: 'probeRaceS2', title: 'RaceS 2', artist: 'B', duration: 20);

        final players = <_ProbeAudioPlayer>[];
        final handler = _ProbeAudioHandler(
          playerFactory: () {
            final p = _ProbeAudioPlayer();
            players.add(p);
            return p;
          },
        );
        addTearDown(handler.dispose);

        await handler.loadAndPlay(track: t1, localFilePath: f1.path);
        await Future<void>.delayed(const Duration(milliseconds: 25));
        await handler.preloadStandby(track: t2, localFilePath: f2.path);

        final started = await handler.beginTrueCrossfade(
          track: t2,
          localFilePath: f2.path,
          crossfadeSeconds: 4,
          normalizeVolume: false,
          isManualSwitch: false,
          onAudibleSwap: () {},
        );
        expect(started, isTrue);
        expect(handler.isCrossfading, isTrue);

        // Sleep timer triggers gentleFadeOutAndPause mid-crossfade
        var completed = false;
        final fadeFuture = handler.gentleFadeOutAndPause(
          duration: const Duration(milliseconds: 300),
          onCompleted: () => completed = true,
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // At least one deck must still be playing during the fade-out instead of cutting to immediate silence!
        expect(
          players.any((p) => p.playing),
          isTrue,
          reason:
              'gentleFadeOutAndPause calls _cancelActiveCrossfade which immediately calls stop() on both outgoing and incoming players, causing an abrupt cut to silence instead of fading out.',
        );
        await fadeFuture;
        expect(completed, isTrue);
      },
    );

    test(
      'Probe 3b: SleepTimer 1-song RepeatMode.all + endOfTrack stops instead of looping forever',
      () async {
        final f1 = File('${tempDir.path}/one_rep_1.m4a')
          ..writeAsBytesSync(_makeProbeM4a(32 * 1024, seed: 8));
        const t1 = Track(id: 'probeOneRp1', title: 'OneRep 1', artist: 'A', duration: 60);
        await HiveCacheService.saveOfflineTrack(
          DownloadRecord(
            track: t1,
            filePath: f1.path,
            downloadedAt: DateTime.now().millisecondsSinceEpoch,
            fileSize: f1.lengthSync(),
          ),
        );
        addTearDown(() => HiveCacheService.deleteOfflineTrack(t1.id));

        final players = <_ProbeAudioPlayer>[];
        final handler = _ProbeAudioHandler(
          playerFactory: () {
            final p = _ProbeAudioPlayer();
            players.add(p);
            return p;
          },
        );
        final state = AppState(audioHandler: handler);
        state.setAutoplayRadioEnabled(false);
        state.setSkipSponsorIntroEnabled(false);
        addTearDown(state.dispose);

        state.cycleRepeatMode(); // RepeatMode.all
        expect(state.repeatMode, RepeatMode.all);
        await state.playTrack(t1, contextQueue: [t1]);
        await Future<void>.delayed(const Duration(milliseconds: 25));

        state.startSleepTimerEndOfTrack();
        players.first.emitCompleted();
        await Future<void>.delayed(const Duration(milliseconds: 60));

        expect(state.isPlaying, isFalse);
        expect(state.sleepTimerState.isActive, isFalse);
      },
    );

    test(
      'Probe 3c: SleepTimer cancel() or play() after rem <= 0 during active 5s fade cancels the fade instead of pausing later',
      () async {
        final f1 = File('${tempDir.path}/fade_can_1.m4a')
          ..writeAsBytesSync(_makeProbeM4a(32 * 1024, seed: 9));
        const t1 = Track(id: 'probeFadeC1', title: 'FadeCancel 1', artist: 'A', duration: 120);

        final players = <_ProbeAudioPlayer>[];
        final handler = _ProbeAudioHandler(
          playerFactory: () {
            final p = _ProbeAudioPlayer();
            players.add(p);
            return p;
          },
        );
        final sleepTimer = SleepTimerService();
        addTearDown(() async {
          sleepTimer.dispose();
          await handler.dispose();
        });

        sleepTimer.onStartGentleFadeOut = () {
          unawaited(
            handler.gentleFadeOutAndPause(
              duration: const Duration(milliseconds: 400),
            ),
          );
        };
        sleepTimer.onCancelGentleFadeOut = () {
          handler.cancelSleepFade();
        };
        sleepTimer.onTimerCompleted = () {
          unawaited(handler.pause().then((_) => handler.cancelSleepFade()));
        };

        await handler.loadAndPlay(track: t1, localFilePath: f1.path);
        await Future<void>.delayed(const Duration(milliseconds: 25));

        sleepTimer.startMinutes(1);
        sleepTimer.setEndTimeForTest(
          DateTime.now().add(const Duration(seconds: 4)),
        );
        sleepTimer.checkCountdown();
        expect(sleepTimer.state.isFadingOut, isTrue);

        // Now timer crosses 0s (rem = -100ms), before gentleFadeOutAndPause finishes
        sleepTimer.setEndTimeForTest(
          DateTime.now().subtract(const Duration(milliseconds: 100)),
        );
        sleepTimer.checkCountdown();

        // User cancels sleep timer or taps play() while timer just hit 0
        sleepTimer.cancel();
        await handler.play();

        // Wait past the fade duration -> playback MUST stay playing!
        await Future<void>.delayed(const Duration(milliseconds: 500));
        expect(
          handler.isPlaying,
          isTrue,
          reason:
              'SleepTimerService.checkCountdown cleared _fadeTriggered=false at rem <= 0 while gentleFadeOutAndPause was still running, and play() did not cancel _sleepFadeTimer.',
        );
      },
    );

    test(
      'Probe 4: Shuffle determinism updates cleanly on removeFromQueue/addToQueue and never repeats in 2-song queue',
      () async {
        final f1 = File('${tempDir.path}/sh_1.m4a')
          ..writeAsBytesSync(_makeProbeM4a(32 * 1024, seed: 10));
        final f2 = File('${tempDir.path}/sh_2.m4a')
          ..writeAsBytesSync(_makeProbeM4a(32 * 1024, seed: 11));
        final f3 = File('${tempDir.path}/sh_3.m4a')
          ..writeAsBytesSync(_makeProbeM4a(32 * 1024, seed: 12));
        const t1 = Track(id: 'probeShuf01', title: 'Shuf 1', artist: 'A', duration: 60);
        const t2 = Track(id: 'probeShuf02', title: 'Shuf 2', artist: 'B', duration: 60);
        const t3 = Track(id: 'probeShuf03', title: 'Shuf 3', artist: 'C', duration: 60);

        for (final p in [(t1, f1), (t2, f2), (t3, f3)]) {
          await HiveCacheService.saveOfflineTrack(
            DownloadRecord(
              track: p.$1,
              filePath: p.$2.path,
              downloadedAt: DateTime.now().millisecondsSinceEpoch,
              fileSize: p.$2.lengthSync(),
            ),
          );
        }
        addTearDown(() async {
          await HiveCacheService.deleteOfflineTrack(t1.id);
          await HiveCacheService.deleteOfflineTrack(t2.id);
          await HiveCacheService.deleteOfflineTrack(t3.id);
        });

        final handler = _ProbeAudioHandler(playerFactory: () => _ProbeAudioPlayer());
        final state = AppState(audioHandler: handler);
        state.setAutoplayRadioEnabled(false);
        state.setSkipSponsorIntroEnabled(false);
        addTearDown(state.dispose);

        await state.playTrack(t1, contextQueue: [t1, t2, t3]);
        state.toggleShuffle();
        final picked = state.nextTrack!;
        expect(picked.id, isNot(t1.id));

        // Remove the picked next track from queue -> nextTrack must immediately choose the remaining track
        state.removeFromQueue(picked.id);
        final updatedNext = state.nextTrack!;
        expect(updatedNext.id, isNot(picked.id));
        expect(updatedNext.id, isNot(t1.id));

        // Advance in 2-song queue 5 times -> must alternate, never get stuck
        var prevId = state.currentTrack!.id;
        for (var i = 0; i < 5; i++) {
          await state.skipNext(isManual: false);
          await Future<void>.delayed(const Duration(milliseconds: 25));
          expect(state.currentTrack!.id, isNot(prevId));
          prevId = state.currentTrack!.id;
        }
      },
    );
  });

  group('Challenger R2 DSP Probes (iOS HLS fallback + DSP Math + Android Release R8)', () {
    test(
      'Probe 5: HybridMusicResolver on iOS with DSP active falls back to HLS instead of failing when only HLS stream exists',
      () async {
        const dspChannel = MethodChannel('khang_music/dsp');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(dspChannel, (call) async => {'ok': true});
        addTearDown(() async {
          HybridMusicResolver.debugIsIosOverride = null;
          DspService.instance.setPlatformForTest();
          await DspService.instance.releaseAll();
          await DspService.instance.updateConfig(const DspConfig());
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(dspChannel, null);
        });

        HybridMusicResolver.debugIsIosOverride = true;
        DspService.instance.setPlatformForTest(isAndroid: false, isIos: true);
        await DspService.instance.updateConfig(
          const DspConfig(eqEnabled: true, eqBands: [3, 2, 0, 0, 0, 0, 0, 0, 2, 3]),
        );

        YoutubeStreamService.instance.setTransportForTest(
          _ProbeFakeYtTransport(
            onPostPlayer: (clientName, body, headers) async {
              if (clientName == 'IOS') {
                return InnerTubeTransportResponse(
                  statusCode: 200,
                  body: {
                    'playabilityStatus': {'status': 'OK'},
                    'videoDetails': {'lengthSeconds': '180'},
                    'streamingData': {
                      'hlsManifestUrl': 'https://manifest.googlevideo.com/api/manifest/hls_playlist/id/onlyhls123.m3u8',
                    },
                  },
                );
              }
              return null;
            },
          ),
        );

        const hlsOnlyTrack = Track(
          id: 'hlsOnly0001',
          title: 'HLS Only Track',
          artist: 'Artist',
          duration: 180,
        );

        // When YouTube only returns HLS, HybridMusicResolver.resolve on iOS with DSP active must fall back to HLS rather than returning null
        final resolved = await HybridMusicResolver.resolve(
          track: hlsOnlyTrack,
        );
        expect(
          resolved,
          isNotNull,
          reason:
              'HybridMusicResolver.resolve must fall back to HLS when no MP4 candidate exists on iOS with DSP active',
        );
        expect(resolved!.isValid, isTrue);
        expect(resolved.url, contains('.m3u8'));
        expect(resolved.source, contains('HLS'));
      },
    );

    test(
      'Probe 6a: iOS DSP softLimit / 8D panning / Reverb math preserves |x| <= 0.95 bit-exact and prevents clipping at 0 dBFS',
      () {
        double softLimit(double x) {
          final ax = x.abs();
          if (ax <= 0.95) return x;
          final excess = ax - 0.95;
          final limited = 0.95 + (0.05 * excess) / (0.05 + excess);
          return x < 0 ? -limited : limited;
        }

        // Bit-exact passthrough <= 0.95
        for (final x in [-0.95, -0.5, -0.001, 0.0, 0.25, 0.95]) {
          expect(softLimit(x), equals(x));
        }
        // Worst-case overdrive stays strictly < 1.0
        for (final x in [-10.0, -2.0, -1.05, 1.05, 2.0, 10.0]) {
          expect(softLimit(x).abs(), lessThan(1.0));
          expect(softLimit(x).abs(), greaterThan(0.95));
        }

        // 8D constant-power panning gain never exceeds 1.0 and sums power to 1.0
        for (var step = 0; step < 360; step++) {
          final lfoPhase = (step / 360.0) * 2.0 * pi;
          final pan = 0.5 + 0.42 * sin(lfoPhase);
          final gainL = cos(pan * pi * 0.5);
          final gainR = sin(pan * pi * 0.5);
          expect(gainL, inInclusiveRange(0.0, 1.0));
          expect(gainR, inInclusiveRange(0.0, 1.0));
          expect(gainL * gainL + gainR * gainR, closeTo(1.0, 1e-12));
        }
      },
    );

    test(
      'Probe 6b: Android release APK R8 keeps just_audio reflection targets used by MainActivity.kt',
      () {
        final mainActivity = File(
          'android/app/src/main/kotlin/com/khangmusic/khangamnhac_mobile/MainActivity.kt',
        ).readAsStringSync();
        final usesPrivateReflection = mainActivity.contains('getDeclaredField("methodCallHandler")') ||
            mainActivity.contains('getDeclaredField("players")') ||
            mainActivity.contains('getDeclaredField("player")');
        expect(usesPrivateReflection, isTrue);

        final buildGradle = File('android/app/build.gradle.kts').readAsStringSync();
        final proguardFile = File('android/app/proguard-rules.pro');
        final proguardText =
            proguardFile.existsSync() ? proguardFile.readAsStringSync() : '';
        final hasKeepRules = buildGradle.contains('proguard-rules.pro') &&
            proguardText.contains('com.ryanheise.just_audio') &&
            proguardText.contains('AuxEffectInfo') &&
            proguardText.contains('AudioOffloadPreferences');
        final disablesMinify = buildGradle.contains('isMinifyEnabled = false');

        expect(
          hasKeepRules || disablesMinify,
          isTrue,
          reason:
              'Flutter enables R8 minifyEnabled=true in release APK with allowobfuscation on plugins; without android/app/proguard-rules.pro keeping com.ryanheise.just_audio.** and androidx.media3.common.**, MainActivity reflection (disableJustAudioOffload & applyAuxEffectToAllPlayers) fails silently in release builds.',
        );
      },
    );
  });
}
