import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/providers/app_state.dart';
import 'package:khangamnhac_mobile/services/audio_handler.dart';
import 'package:khangamnhac_mobile/services/encrypted_smart_cache_service.dart';
import 'package:khangamnhac_mobile/services/head_cache_service.dart';
import 'package:khangamnhac_mobile/services/hive_cache_service.dart';
import 'package:khangamnhac_mobile/services/local_hybrid_audio_proxy.dart';
import 'package:khangamnhac_mobile/services/progressive_audio_cache_service.dart';
import 'package:khangamnhac_mobile/services/sleep_timer_service.dart';
import 'package:khangamnhac_mobile/services/youtube_stream_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' hide Playlist;

Uint8List _makeM4aBytes(int length, {int seed = 11}) {
  final out = Uint8List(length);
  for (var i = 0; i < length; i++) {
    out[i] = (i * 19 + seed) & 0xFF;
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

class _FakeYtTransport implements InnerTubeTransport {
  final Future<InnerTubeTransportResponse?> Function(
    String clientName,
    Map<String, dynamic> body,
    Map<String, String> headers,
  ) onPostPlayer;

  _FakeYtTransport({required this.onPostPlayer});

  @override
  Future<InnerTubeTransportResponse?> fetchWebSession(
    String url, {
    required Map<String, String> headers,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    return const InnerTubeTransportResponse(
      statusCode: 200,
      rawText: '{"VISITOR_DATA":"CgtScreenOffTest123456"}',
      headers: {
        'set-cookie': ['YSC=screenoff; Path=/'],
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

class _TestAudioPlayer implements AudioPlayer {
  bool _disposed = false;
  bool _playing = false;
  ProcessingState _processingState = ProcessingState.idle;
  Duration _position = Duration.zero;
  Duration? _duration = const Duration(seconds: 120);
  double _volume = 1.0;
  LoopMode _loopMode = LoopMode.off;
  String? currentSourceTrackId;
  int pauseCalls = 0;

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

  void emitState(bool playing, ProcessingState proc) {
    if (_disposed) return;
    _playing = playing;
    _processingState = proc;
    _playerStateCtrl.add(PlayerState(playing, proc));
  }

  String? _extractTrackId(AudioSource source) {
    if (source is ConcatenatingAudioSource && source.children.isNotEmpty) {
      return _extractTrackId(source.children.first);
    }
    if (source is UriAudioSource) {
      final tag = source.tag;
      if (tag != null) {
        try {
          return (tag as dynamic).id as String?;
        } catch (_) {}
      }
      final seg = source.uri.pathSegments.isNotEmpty
          ? source.uri.pathSegments.last
          : '';
      return seg.split('.').first;
    }
    return null;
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
    currentSourceTrackId = _extractTrackId(source);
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
    _playing = false;
    _processingState = ProcessingState.idle;
    if (!_disposed) {
      _playerStateCtrl.add(PlayerState(false, ProcessingState.idle));
    }
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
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

class _TrackingCrossfadeHandler extends KhangAudioHandler {
  int beginTrueCrossfadeCalls = 0;
  int preloadStandbyCalls = 0;
  final List<String> preloadedIds = [];

  _TrackingCrossfadeHandler({required super.playerFactory});

  @override
  Future<bool> preloadStandby({
    required Track track,
    String? audioUrl,
    Uri? proxyUri,
    String? localFilePath,
    Map<String, String>? headers,
    int expectedDurationSeconds = 0,
  }) async {
    preloadStandbyCalls++;
    preloadedIds.add(track.id);
    return super.preloadStandby(
      track: track,
      audioUrl: audioUrl,
      proxyUri: proxyUri,
      localFilePath: localFilePath,
      headers: headers,
      expectedDurationSeconds: expectedDurationSeconds,
    );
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
    beginTrueCrossfadeCalls++;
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
    tempDir = await Directory.systemTemp.createTemp('khang_m1_screenoff_');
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
  });

  group('M1 Screen-Off Continuity, Crossfade & Sleep Timer', () {
    test(
      '1. Background crossfade triggers at remaining <= crossfadeDuration and fast-swaps at <= 0.4s without triggering UI banner',
      () async {
        final f1 = File('${tempDir.path}/bg_cf_1.m4a')
          ..writeAsBytesSync(_makeM4aBytes(64 * 1024, seed: 1));
        final f2 = File('${tempDir.path}/bg_cf_2.m4a')
          ..writeAsBytesSync(_makeM4aBytes(64 * 1024, seed: 2));
        final f3 = File('${tempDir.path}/bg_cf_3.m4a')
          ..writeAsBytesSync(_makeM4aBytes(64 * 1024, seed: 3));

        const t1 = Track(id: 'bgCfTrk0001', title: 'BG Song 1', artist: 'A', duration: 20);
        const t2 = Track(id: 'bgCfTrk0002', title: 'BG Song 2', artist: 'B', duration: 20);
        const t3 = Track(id: 'bgCfTrk0003', title: 'BG Song 3', artist: 'C', duration: 20);

        for (final pair in [(t1, f1), (t2, f2), (t3, f3)]) {
          await HiveCacheService.saveOfflineTrack(
            DownloadRecord(
              track: pair.$1,
              filePath: pair.$2.path,
              downloadedAt: DateTime.now().millisecondsSinceEpoch,
              fileSize: pair.$2.lengthSync(),
            ),
          );
        }
        addTearDown(() async {
          await HiveCacheService.deleteOfflineTrack(t1.id);
          await HiveCacheService.deleteOfflineTrack(t2.id);
          await HiveCacheService.deleteOfflineTrack(t3.id);
        });

        final players = <_TestAudioPlayer>[];
        final handler = _TrackingCrossfadeHandler(
          playerFactory: () {
            final p = _TestAudioPlayer();
            players.add(p);
            return p;
          },
        );
        final state = AppState(audioHandler: handler);
        state.setAutoplayRadioEnabled(false);
        state.setSkipSponsorIntroEnabled(false);
        state.setCrossfadeDuration(2);
        state.setCrossfadeEnabled(true);
        addTearDown(state.dispose);

        await state.playTrack(t1, contextQueue: [t1, t2, t3]);
        await Future<void>.delayed(const Duration(milliseconds: 30));

        // Put app in background (duplicate paused call must be safely deduped too)
        state.onAppLifecyclePaused();
        state.onAppLifecyclePaused();
        await Future<void>.delayed(const Duration(milliseconds: 40));

        // Emit position in crossfade window (remaining = 1.5s <= 2s)
        players[0].emitDuration(const Duration(seconds: 20));
        players[0].emitPosition(const Duration(milliseconds: 18500));

        final swapDeadline = DateTime.now().add(const Duration(seconds: 5));
        while (DateTime.now().isBefore(swapDeadline)) {
          if (state.currentTrack?.id == t2.id) break;
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
        expect(handler.beginTrueCrossfadeCalls, 1);
        expect(state.currentTrack?.id, t2.id);
        expect(state.isBannerCrossfadeSynced, isFalse);

        // Now test fast-swap when position coalescing jumps straight to remaining <= 0.4s
        await handler.preloadStandby(track: t3, localFilePath: f3.path);
        expect(handler.isStandbyReadyFor(t3.id), isTrue);

        final activeAfterSwap = handler.player as _TestAudioPlayer;
        activeAfterSwap.emitDuration(const Duration(seconds: 20));
        activeAfterSwap.emitPosition(const Duration(milliseconds: 19700)); // 0.3s remaining

        final fastSwapDeadline = DateTime.now().add(const Duration(seconds: 2));
        while (DateTime.now().isBefore(fastSwapDeadline)) {
          if (state.currentTrack?.id == t3.id) break;
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(state.currentTrack?.id, t3.id);
        expect(state.isPlaying, isTrue);
        expect(state.isBannerCrossfadeSynced, isFalse);
      },
    );

    test(
      '2. Standby preload resolves remote/proxy track cleanly and prevents dual-path hardware queue race',
      () async {
        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => upstream.close(force: true));
        final payload = _makeM4aBytes(128 * 1024, seed: 33);
        upstream.listen((req) async {
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set('Content-Type', 'audio/mp4');
          req.response.headers.set('Content-Range', 'bytes 0-${payload.length - 1}/${payload.length}');
          req.response.headers.set('Content-Length', '${payload.length}');
          req.response.add(payload);
          await req.response.close();
        });

        const t1 = Track(id: 'dualRace001', title: 'Race 1', artist: 'A', duration: 120);
        const t2 = Track(id: 'dualRace002', title: 'Race 2', artist: 'B', duration: 120);

        final f1 = File('${tempDir.path}/race1.m4a')
          ..writeAsBytesSync(_makeM4aBytes(64 * 1024, seed: 4));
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
          _FakeYtTransport(
            onPostPlayer: (clientName, body, headers) async {
              final vid = body['videoId'] as String;
              if (clientName == 'VISIONOS') {
                return InnerTubeTransportResponse(
                  statusCode: 200,
                  body: {
                    'playabilityStatus': {'status': 'OK'},
                    'videoDetails': {'lengthSeconds': '120'},
                    'streamingData': {
                      'adaptiveFormats': [
                        {
                          'itag': 140,
                          'url': 'http://127.0.0.1:${upstream.port}/audio?vid=$vid&itag=140&clen=${payload.length}&expire=2000000000',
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

        final players = <_TestAudioPlayer>[];
        final handler = _TrackingCrossfadeHandler(
          playerFactory: () {
            final p = _TestAudioPlayer();
            players.add(p);
            return p;
          },
        );
        final state = AppState(audioHandler: handler);
        state.setAutoplayRadioEnabled(false);
        state.setSkipSponsorIntroEnabled(false);
        state.setCrossfadeDuration(4);
        state.setCrossfadeEnabled(true);
        addTearDown(state.dispose);

        await state.playTrack(t1, contextQueue: [t1, t2]);
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // Background + crossfade enabled -> preloads t2 into standby via HybridMusicResolver
        state.onAppLifecyclePaused();
        final standbyDeadline = DateTime.now().add(const Duration(seconds: 5));
        while (DateTime.now().isBefore(standbyDeadline)) {
          if (handler.isStandbyReadyFor(t2.id)) break;
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }

        expect(handler.isStandbyReadyFor(t2.id), isTrue);
        expect(handler.preloadedIds, contains(t2.id));
        expect(handler.isTrackInHardwareQueue(t2.id), isFalse);

        // Guard: appendTrackToHardwareQueue MUST return false when standby is ready for track
        final appendBlocked = await handler.appendTrackToHardwareQueue(
          track: t2,
          audioUrl: 'http://127.0.0.1:${upstream.port}/audio?vid=${t2.id}',
        );
        expect(appendBlocked, isFalse);
      },
    );

    test(
      '3. Deterministic shuffle ensures nextTrack, standby preload, and skipNext() target the same shuffled track',
      () async {
        final tracks = List<Track>.generate(
          6,
          (i) => Track(
            id: 'shufTrk000${i + 1}',
            title: 'Shuffle ${i + 1}',
            artist: 'Artist ${i + 1}',
            duration: 120,
          ),
        );
        final files = <File>[];
        for (var i = 0; i < tracks.length; i++) {
          final f = File('${tempDir.path}/shuf_$i.m4a')
            ..writeAsBytesSync(_makeM4aBytes(32 * 1024, seed: i + 10));
          files.add(f);
          await HiveCacheService.saveOfflineTrack(
            DownloadRecord(
              track: tracks[i],
              filePath: f.path,
              downloadedAt: DateTime.now().millisecondsSinceEpoch,
              fileSize: f.lengthSync(),
            ),
          );
        }
        addTearDown(() async {
          for (final t in tracks) {
            await HiveCacheService.deleteOfflineTrack(t.id);
          }
        });

        final players = <_TestAudioPlayer>[];
        final handler = _TrackingCrossfadeHandler(
          playerFactory: () {
            final p = _TestAudioPlayer();
            players.add(p);
            return p;
          },
        );
        final state = AppState(audioHandler: handler);
        state.setAutoplayRadioEnabled(false);
        state.setSkipSponsorIntroEnabled(false);
        state.setCrossfadeDuration(4);
        state.setCrossfadeEnabled(true);
        addTearDown(state.dispose);

        await state.playTrack(tracks.first, contextQueue: tracks);
        state.toggleShuffle();
        expect(state.isShuffle, isTrue);

        // Multiple reads of nextTrack must return the exact same target
        final chosen = state.nextTrack;
        expect(chosen, isNotNull);
        expect(chosen!.id, isNot(tracks.first.id));
        expect(state.nextTrack?.id, chosen.id);

        // Trigger standby preload at pos=5s -> must preload `chosen`
        players.first.emitDuration(const Duration(seconds: 120));
        players.first.emitPosition(const Duration(seconds: 5));
        final preloadDeadline = DateTime.now().add(const Duration(seconds: 3));
        while (DateTime.now().isBefore(preloadDeadline)) {
          if (handler.isStandbyReadyFor(chosen.id)) break;
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(handler.preloadedIds, [chosen.id]);
        expect(handler.isStandbyReadyFor(chosen.id), isTrue);

        // skipNext() must transition to the exact same `chosen` track
        await state.skipNext(isManual: false);
        final skipDeadline = DateTime.now().add(const Duration(seconds: 6));
        while (DateTime.now().isBefore(skipDeadline)) {
          if (state.currentTrack?.id == chosen.id) break;
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        expect(state.currentTrack?.id, chosen.id);
      },
    );

    test(
      '4. markTransitioningToNextTrack() holds expectingPlay & playing=true across completed/idle events during slow (>1.5s) async resolve without emitting completed',
      () async {
        final players = <_TestAudioPlayer>[];
        final handler = KhangAudioHandler(
          playerFactory: () {
            final p = _TestAudioPlayer();
            players.add(p);
            return p;
          },
        );

        final f1 = File('${tempDir.path}/trans_1.m4a')
          ..writeAsBytesSync(_makeM4aBytes(32 * 1024, seed: 51));
        final f2 = File('${tempDir.path}/trans_2.m4a')
          ..writeAsBytesSync(_makeM4aBytes(32 * 1024, seed: 52));
        const t1 = Track(id: 'transTrk001', title: 'Trans 1', artist: 'A', duration: 60);
        const t2 = Track(id: 'transTrk002', title: 'Trans 2', artist: 'B', duration: 60);

        final states = <PlaybackState>[];
        final sub = handler.playbackState.listen(states.add);
        addTearDown(() async {
          await sub.cancel();
          await handler.dispose();
        });

        await handler.loadAndPlay(
          track: t1,
          localFilePath: f1.path,
          isManualSwitch: true,
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));
        states.clear();

        // Simulate AppState._handleTrackCompleted calling markTransitioningToNextTrack synchronously
        // while async resolution takes > 1.6s
        handler.onTrackCompletedCallback = () {
          handler.markTransitioningToNextTrack();
        };

        players.first.emitState(false, ProcessingState.completed);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        // Also emit idle / paused events mid-resolve
        players.first.emitState(false, ProcessingState.idle);

        // Wait 1.7s (past the old 1.2s / 1.5s _expectingPlayTimer cutoffs!)
        await Future<void>.delayed(const Duration(milliseconds: 1700));

        expect(
          states.any((s) => s.processingState == AudioProcessingState.completed),
          isFalse,
        );
        expect(states.any((s) => s.playing == false), isFalse);
        expect(handler.isPlaying, isTrue);
        expect(handler.playbackState.value.playing, isTrue);
        expect(
          handler.playbackState.value.processingState,
          AudioProcessingState.buffering,
        );

        // Now complete async resolution and load next track
        await handler.loadAndPlay(
          track: t2,
          localFilePath: f2.path,
          isManualSwitch: false,
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(handler.mediaItem.value?.id, t2.id);
        expect(handler.isPlaying, isTrue);
      },
    );

    test(
      '5a. SleepTimerService checkCountdown() fades within 0 < rem <= 5s and stops immediately after Doze jump past deadline without 5s delay',
      () async {
        final timer = SleepTimerService();
        addTearDown(timer.dispose);

        var fadeStarts = 0;
        var completions = 0;
        timer.onStartGentleFadeOut = () => fadeStarts++;
        timer.onTimerCompleted = () => completions++;

        // Path 1: 0 < rem <= 5s triggers fade once, keeps isFadingOut=true, then transitions to off at rem=-200ms without redundant completion
        timer.startMinutes(1);
        timer.setEndTimeForTest(
          DateTime.now().add(const Duration(seconds: 4)),
        );
        timer.checkCountdown();
        expect(fadeStarts, 1);
        expect(timer.state.mode, SleepTimerMode.countdown);
        expect(timer.state.isFadingOut, isTrue);

        timer.setEndTimeForTest(
          DateTime.now().add(const Duration(seconds: 2)),
        );
        timer.checkCountdown();
        expect(fadeStarts, 1);
        expect(timer.state.isFadingOut, isTrue);

        timer.setEndTimeForTest(
          DateTime.now().subtract(const Duration(milliseconds: 200)),
        );
        timer.checkCountdown();
        expect(timer.state.mode, SleepTimerMode.off);
        expect(completions, 0);

        // Path 2: Doze jump past deadline without prior fade -> stops immediately (no 5s delay)
        fadeStarts = 0;
        completions = 0;
        timer.startMinutes(1);
        timer.setEndTimeForTest(
          DateTime.now().subtract(const Duration(seconds: 3)),
        );
        timer.checkCountdown();
        expect(timer.state.mode, SleepTimerMode.off);
        expect(fadeStarts, 0);
        expect(completions, 1);

        // Path 3: Fade started at 4s, then Doze jumps to rem <= -1s -> completes immediately
        fadeStarts = 0;
        completions = 0;
        timer.startMinutes(1);
        timer.setEndTimeForTest(
          DateTime.now().add(const Duration(seconds: 4)),
        );
        timer.checkCountdown();
        expect(fadeStarts, 1);
        timer.setEndTimeForTest(
          DateTime.now().subtract(const Duration(seconds: 2)),
        );
        timer.checkCountdown();
        expect(timer.state.mode, SleepTimerMode.off);
        expect(completions, 1);
      },
    );

    test(
      '5b. gentleFadeOutAndPause uses wall-clock Stopwatch and pauses both players cleanly',
      () async {
        final players = <_TestAudioPlayer>[];
        final handler = KhangAudioHandler(
          playerFactory: () {
            final p = _TestAudioPlayer();
            players.add(p);
            return p;
          },
        );
        addTearDown(handler.dispose);

        final f1 = File('${tempDir.path}/sleep_1.m4a')
          ..writeAsBytesSync(_makeM4aBytes(32 * 1024, seed: 61));
        const t1 = Track(id: 'sleepTrk001', title: 'Sleep 1', artist: 'A', duration: 120);

        await handler.loadAndPlay(track: t1, localFilePath: f1.path);
        await Future<void>.delayed(const Duration(milliseconds: 25));

        var completedCalled = false;
        final sw = Stopwatch()..start();
        await handler.gentleFadeOutAndPause(
          duration: const Duration(milliseconds: 250),
          restoreVolume: 0.85,
          onCompleted: () => completedCalled = true,
        );
        sw.stop();

        expect(completedCalled, isTrue);
        expect(handler.isPlaying, isFalse);
        expect(players.first.playing, isFalse);
        expect(players.first.volume, 0.85);
        expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(200));
        expect(sw.elapsedMilliseconds, lessThan(1500));
      },
    );

    test(
      '5c. SleepTimerMode.endOfTrack completes even when RepeatMode.one is selected (including after cycleRepeatMode) and restores on cancel',
      () async {
        final f1 = File('${tempDir.path}/eot_1.m4a')
          ..writeAsBytesSync(_makeM4aBytes(32 * 1024, seed: 71));
        const t1 = Track(id: 'eotTrk0001', title: 'EOT 1', artist: 'A', duration: 60);
        const t2 = Track(id: 'eotTrk0002', title: 'EOT 2', artist: 'B', duration: 60);

        await HiveCacheService.saveOfflineTrack(
          DownloadRecord(
            track: t1,
            filePath: f1.path,
            downloadedAt: DateTime.now().millisecondsSinceEpoch,
            fileSize: f1.lengthSync(),
          ),
        );
        addTearDown(() => HiveCacheService.deleteOfflineTrack(t1.id));

        final players = <_TestAudioPlayer>[];
        final handler = KhangAudioHandler(
          playerFactory: () {
            final p = _TestAudioPlayer();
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
        await Future<void>.delayed(const Duration(milliseconds: 25));

        // Enable RepeatMode.one first
        state.cycleRepeatMode(); // all
        state.cycleRepeatMode(); // one
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(state.repeatMode, RepeatMode.one);
        expect(players.first.loopMode, LoopMode.one);

        // Enable SleepTimerMode.endOfTrack -> native loop mode MUST be forced off
        state.startSleepTimerEndOfTrack();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(state.sleepTimerState.mode, SleepTimerMode.endOfTrack);
        expect(players.first.loopMode, LoopMode.off);

        // Cycling repeat mode while endOfTrack is active must NOT re-enable native LoopMode.one
        state.cycleRepeatMode(); // off
        state.cycleRepeatMode(); // all
        state.cycleRepeatMode(); // one
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(state.repeatMode, RepeatMode.one);
        expect(players.first.loopMode, LoopMode.off);

        // Cancelling sleep timer restores native LoopMode.one
        state.cancelSleepTimer();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(players.first.loopMode, LoopMode.one);

        // Re-enable endOfTrack and emit ProcessingState.completed -> playback must stop cleanly
        state.startSleepTimerEndOfTrack();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        players.first.emitState(false, ProcessingState.completed);
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(state.sleepTimerState.mode, SleepTimerMode.off);
        expect(state.isPlaying, isFalse);
        expect(state.currentTrack?.id, t1.id);
      },
    );
  });
}
