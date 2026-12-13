import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/services/audio_handler.dart';
import 'package:khangamnhac_mobile/services/head_cache_service.dart';
import 'package:khangamnhac_mobile/services/hive_cache_service.dart';
import 'package:khangamnhac_mobile/services/local_hybrid_audio_proxy.dart';
import 'package:khangamnhac_mobile/services/youtube_stream_service.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' hide Playlist;

class _RecoveryFakeAudioPlayer implements AudioPlayer {
  final String label;
  final Duration setAudioSourceDelay;
  final bool hangSetAudioSource;
  final bool hangStop;
  final bool hangSeek;
  final bool throwSetVolumeOnPositive;
  final Object? setAudioSourceError;
  final bool emitStreamErrorOnSetSource;
  final bool stallPlayWithoutPlayingFlag;
  final Object? playError;
  final int? playErrorOnCall;

  int setAudioSourceCalls = 0;
  int playCalls = 0;
  int stopCalls = 0;
  int disposeCalls = 0;
  bool _disposed = false;
  bool _playing = false;
  ProcessingState _processingState = ProcessingState.idle;
  Duration _position = Duration.zero;
  Duration? _duration = const Duration(seconds: 180);
  double _volume = 1.0;

  final _playbackEventCtrl = StreamController<PlaybackEvent>.broadcast();
  final _playerStateCtrl = StreamController<PlayerState>.broadcast();
  final _currentIndexCtrl = StreamController<int?>.broadcast();
  final _positionCtrl = StreamController<Duration>.broadcast();
  final _bufferedCtrl = StreamController<Duration>.broadcast();
  final _durationCtrl = StreamController<Duration?>.broadcast();
  final _sidCtrl = StreamController<int?>.broadcast();

  _RecoveryFakeAudioPlayer({
    this.label = 'rec',
    this.setAudioSourceDelay = Duration.zero,
    this.hangSetAudioSource = false,
    this.hangStop = false,
    this.hangSeek = false,
    this.throwSetVolumeOnPositive = false,
    this.setAudioSourceError,
    this.emitStreamErrorOnSetSource = false,
    this.stallPlayWithoutPlayingFlag = false,
    this.playError,
    this.playErrorOnCall,
  });

  bool get isDisposed => _disposed;

  void emitState(bool playing, ProcessingState proc) {
    _playing = playing;
    _processingState = proc;
    if (!_playerStateCtrl.isClosed) {
      _playerStateCtrl.add(PlayerState(playing, proc));
    }
  }

  void emitDurationOnly(Duration dur) {
    _duration = dur;
    if (!_durationCtrl.isClosed) {
      _durationCtrl.add(dur);
    }
  }

  void emitStreamError(Object error) {
    if (!_playbackEventCtrl.isClosed) {
      _playbackEventCtrl.addError(error);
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
  Future<void> setVolume(double volume) async {
    if (throwSetVolumeOnPositive && volume > 0) {
      throw PlatformException(code: 'vol_err', message: 'Simulated setVolume error');
    }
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
    setAudioSourceCalls++;
    emitState(false, ProcessingState.loading);
    if (hangSetAudioSource) {
      await Completer<void>().future;
    }
    if (setAudioSourceDelay > Duration.zero) {
      await Future<void>.delayed(setAudioSourceDelay);
    }
    if (emitStreamErrorOnSetSource && !_playbackEventCtrl.isClosed) {
      _playbackEventCtrl.addError(
        PlayerException(403, 'Concurrent stream error', null),
      );
    }
    if (setAudioSourceError != null) {
      _processingState = ProcessingState.idle;
      throw setAudioSourceError!;
    }
    if (_disposed) return null;
    _processingState = ProcessingState.ready;
    _duration = const Duration(seconds: 180);
    if (!_durationCtrl.isClosed) _durationCtrl.add(_duration);
    if (!_playerStateCtrl.isClosed) {
      _playerStateCtrl.add(PlayerState(_playing, _processingState));
    }
    return _duration;
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    if (hangSeek) {
      await Completer<void>().future;
    }
    _position = position ?? Duration.zero;
    if (!_positionCtrl.isClosed) _positionCtrl.add(_position);
  }

  @override
  Future<void> play() async {
    playCalls++;
    if (playError != null &&
        (playErrorOnCall == null || playCalls == playErrorOnCall)) {
      throw playError!;
    }
    if (stallPlayWithoutPlayingFlag) {
      await Completer<void>().future;
    }
    _playing = true;
    _processingState = ProcessingState.ready;
    if (!_playerStateCtrl.isClosed) {
      _playerStateCtrl.add(PlayerState(true, _processingState));
    }
    if (_position == Duration.zero) {
      _position = const Duration(milliseconds: 50);
      if (!_positionCtrl.isClosed) _positionCtrl.add(_position);
    }
  }

  @override
  Future<void> pause() async {
    _playing = false;
    if (!_playerStateCtrl.isClosed) {
      _playerStateCtrl.add(PlayerState(false, _processingState));
    }
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    if (hangStop) {
      await Completer<void>().future;
    }
    _playing = false;
    _processingState = ProcessingState.idle;
    if (!_playerStateCtrl.isClosed) {
      _playerStateCtrl.add(PlayerState(false, ProcessingState.idle));
    }
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    disposeCalls++;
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

class _FakeYoutubeTransport implements InnerTubeTransport {
  final Future<InnerTubeTransportResponse?> Function(
    String clientName,
    Map<String, dynamic> body,
    Map<String, String> headers,
  ) onPostPlayer;

  _FakeYoutubeTransport({required this.onPostPlayer});

  @override
  Future<InnerTubeTransportResponse?> fetchWebSession(
    String url, {
    required Map<String, String> headers,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    return const InnerTubeTransportResponse(
      statusCode: 200,
      rawText: '{"VISITOR_DATA":"CgtRecoveryVisitor123456"}',
      headers: {
        'set-cookie': ['YSC=recovery; Path=/'],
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
  ) =>
      Future.value(null);
}

({int statusCode, Map<String, String> headers, Uint8List body})
    _splitHttpResponse(Uint8List raw) {
  for (var i = 0; i <= raw.length - 4; i++) {
    if (raw[i] == 13 &&
        raw[i + 1] == 10 &&
        raw[i + 2] == 13 &&
        raw[i + 3] == 10) {
      final headerText = ascii.decode(Uint8List.sublistView(raw, 0, i));
      final lines = headerText.split('\r\n');
      final statusMatch =
          RegExp(r'^HTTP/\d+\.\d+\s+(\d+)').firstMatch(lines.first);
      final statusCode = int.tryParse(statusMatch?.group(1) ?? '') ?? 0;
      final headers = <String, String>{};
      for (final line in lines.skip(1)) {
        final colon = line.indexOf(':');
        if (colon > 0) {
          headers[line.substring(0, colon).trim().toLowerCase()] =
              line.substring(colon + 1).trim();
        }
      }
      return (
        statusCode: statusCode,
        headers: headers,
        body: Uint8List.sublistView(raw, i + 4),
      );
    }
  }
  return (statusCode: 0, headers: const {}, body: Uint8List(0));
}

Future<({int statusCode, Map<String, String> headers, Uint8List body})>
    _rawHttpGet(
  Uri uri, {
  Map<String, String> headers = const {},
}) async {
  final socket = await Socket.connect(uri.host, uri.port);
  final chunks = BytesBuilder(copy: false);
  final buf = StringBuffer(
    'GET ${uri.path}${uri.hasQuery ? '?${uri.query}' : ''} HTTP/1.1\r\n',
  )
    ..write('Host: ${uri.host}:${uri.port}\r\n')
    ..write('Connection: close\r\n');
  headers.forEach((k, v) => buf.write('$k: $v\r\n'));
  buf.write('\r\n');
  socket.write(buf.toString());
  await socket.flush();
  await for (final data in socket) {
    chunks.add(data);
  }
  await socket.close();
  return _splitHttpResponse(chunks.takeBytes());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory tempDir;
  final prevOverrides = HttpOverrides.current;

  setUpAll(() async {
    HttpOverrides.global = null;
    tempDir = await Directory.systemTemp.createTemp('khang_handler_rec_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
      return tempDir.path;
    });
    await HiveCacheService.init();
    await HeadCacheService.init();
  });

  tearDownAll(() async {
    await LocalHybridAudioProxy.instance.dispose();
    HttpOverrides.global = prevOverrides;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  group('KhangAudioHandler command chain, timeout & recovery', () {
    test(
      '_commandChain survives hung stop() and hung seek() without deadlocking, recovers player, and subsequent loadAndPlay succeeds',
      () async {
        int idx = 0;
        final players = <_RecoveryFakeAudioPlayer>[];
        final handler = KhangAudioHandler(
          playerFactory: () {
            final i = idx++;
            // Player 0 (initial active): stop() hangs forever
            // Player 2 (recovered active): seek() hangs forever
            // Player 3+ (next recovery): healthy
            final p = _RecoveryFakeAudioPlayer(
              label: 'p$i',
              hangStop: i == 0,
              hangSeek: i == 2,
            );
            players.add(p);
            return p;
          },
        );
        addTearDown(handler.dispose);

        final failures = <String>[];
        handler.onPlaybackFailureCallback = (track, reason, {resumePosition}) {
          failures.add('${track.id}:$reason');
        };

        const t1 = Track(id: 'rec_t1', title: 'T1', artist: 'A', duration: 120);
        const t2 = Track(id: 'rec_t2', title: 'T2', artist: 'A', duration: 120);
        const t3 = Track(id: 'rec_t3', title: 'T3', artist: 'A', duration: 120);

        await handler.loadAndPlay(
          track: t1,
          audioUrl: 'https://example.com/1.m4a',
        );
        expect(handler.isPlaying, isTrue);

        // stopForSwitch hits hung stop() on player 0 -> escalates at 3s timeout -> recovers active deck
        await handler.stopForSwitch(nextTrackId: t2.id).timeout(
          const Duration(seconds: 6),
        );

        expect(players[0].disposeCalls, 1);
        expect(handler.isPlaying, isFalse);
        expect(handler.isBuffering, isFalse);

        // Next loadAndPlay on player 2 hits hung seek() -> times out at 3s, recovers, emits failure ONCE
        await handler
            .loadAndPlay(
              track: t2,
              audioUrl: 'https://example.com/2.m4a',
              initialPosition: const Duration(seconds: 10),
            )
            .timeout(const Duration(seconds: 6));

        expect(failures.length, 1);
        expect(failures.first, startsWith('rec_t2:'));
        expect(handler.isPlaying, isFalse);
        expect(handler.isBuffering, isFalse);

        // Subsequent loadAndPlay on healthy player succeeds cleanly
        await handler.loadAndPlay(
          track: t3,
          audioUrl: 'https://example.com/3.m4a',
        );
        expect(handler.isPlaying, isTrue);
        expect((handler.player as _RecoveryFakeAudioPlayer).playCalls, 1);
      },
    );

    test(
      'setAudioSource hang (>15s), PlayerException, PlayerInterruptedException, and PlatformException reset state and recover cleanly',
      () async {
        int idx = 0;
        final players = <_RecoveryFakeAudioPlayer>[];
        final handler = KhangAudioHandler(
          playerFactory: () {
            final i = idx++;
            final p = _RecoveryFakeAudioPlayer(
              label: 'err$i',
              hangSetAudioSource: i == 0,
              setAudioSourceError: i == 2
                  ? PlayerException(403, 'Forbidden', null)
                  : (i == 3
                      ? PlayerInterruptedException('Interrupted')
                      : (i == 4
                          ? PlatformException(code: 'native', message: 'Boom')
                          : null)),
            );
            players.add(p);
            return p;
          },
        );
        addTearDown(handler.dispose);

        final failures = <String>[];
        handler.onPlaybackFailureCallback = (track, reason, {resumePosition}) {
          failures.add('${track.id}:$reason');
        };

        const tHang = Track(id: 'err_hang', title: 'H', artist: 'A');
        const tPe = Track(id: 'err_pe', title: 'PE', artist: 'A');
        const tPi = Track(id: 'err_pi', title: 'PI', artist: 'A');
        const tPlat = Track(id: 'err_plat', title: 'PL', artist: 'A');
        const tOk = Track(id: 'err_ok', title: 'OK', artist: 'A');

        // 1. setAudioSource hangs -> 15s timeout -> recovers & emits once
        await handler
            .loadAndPlay(
              track: tHang,
              audioUrl: 'https://example.com/hang.m4a',
            )
            .timeout(const Duration(seconds: 20));
        expect(handler.isPlaying, isFalse);
        expect(handler.isBuffering, isFalse);
        expect(failures.length, 1);

        // 2. PlayerException, PlayerInterruptedException, PlatformException
        await handler.loadAndPlay(track: tPe, audioUrl: 'https://example.com/pe.m4a');
        expect(handler.isPlaying, isFalse);
        expect(handler.isBuffering, isFalse);
        await handler.loadAndPlay(track: tPi, audioUrl: 'https://example.com/pi.m4a');
        expect(handler.isPlaying, isFalse);
        expect(handler.isBuffering, isFalse);
        await handler.loadAndPlay(track: tPlat, audioUrl: 'https://example.com/pl.m4a');
        expect(handler.isPlaying, isFalse);
        expect(handler.isBuffering, isFalse);
        expect(failures.length, 4);

        // 3. Subsequent loadAndPlay succeeds
        await handler.loadAndPlay(track: tOk, audioUrl: 'https://example.com/ok.m4a');
        expect(handler.isPlaying, isTrue);
        expect((handler.player as _RecoveryFakeAudioPlayer).playCalls, 1);
      },
    );

    test(
      'standbyHit requires ProcessingState.ready, recovers cleanly on setVolume/seek error, and play() recovers on error',
      () async {
        int idx = 0;
        final players = <_RecoveryFakeAudioPlayer>[];
        final handler = KhangAudioHandler(
          playerFactory: () {
            final i = idx++;
            // Player 1 (initial standby): throws on setVolume(>0) during standbyHit swap!
            // Player 3 (later active): throws on 2nd play() call (direct handler.play() test)
            final p = _RecoveryFakeAudioPlayer(
              label: 'sb$i',
              throwSetVolumeOnPositive: i == 1,
              playError: i == 3
                  ? PlatformException(code: 'play', message: 'Play failed')
                  : null,
              playErrorOnCall: i == 3 ? 2 : null,
            );
            players.add(p);
            return p;
          },
        );
        addTearDown(handler.dispose);

        final failures = <String>[];
        handler.onPlaybackFailureCallback = (track, reason, {resumePosition}) {
          failures.add('${track.id}:$reason');
        };

        const t1 = Track(id: 'sb_t1', title: 'T1', artist: 'A');
        const t2 = Track(id: 'sb_t2', title: 'T2', artist: 'A');
        const t3 = Track(id: 'sb_t3', title: 'T3', artist: 'A');

        final preloaded = await handler.preloadStandby(
          track: t1,
          audioUrl: 'https://example.com/1.m4a',
        );
        expect(preloaded, isTrue);
        expect(handler.isStandbyReadyFor(t1.id), isTrue);

        // Even if standby has positive duration, idle/loading processingState must NOT be standby-ready
        players[1].emitState(false, ProcessingState.loading);
        players[1].emitDurationOnly(const Duration(seconds: 120));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(handler.isStandbyReadyFor(t1.id), isFalse);

        // Restore ready state so standbyHit executes and hits setVolume throw inside try/catch
        players[1].emitState(false, ProcessingState.ready);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(handler.isStandbyReadyFor(t1.id), isTrue);

        await handler.loadAndPlay(
          track: t1,
          audioUrl: 'https://example.com/1.m4a',
        );
        expect(failures, ['sb_t1:PlatformException(vol_err, Simulated setVolume error, null, null)']);
        expect(handler.isPlaying, isFalse);
        expect(handler.isBuffering, isFalse);
        expect(players[1].disposeCalls, 1);

        // Next track loads cleanly (player 2)
        await handler.loadAndPlay(
          track: t2,
          audioUrl: 'https://example.com/2.m4a',
        );
        expect(handler.isPlaying, isTrue);

        // Replace active with player 3: loadAndPlay succeeds (call 1), pause, then handler.play() throws (call 2)
        await handler.recoverPlayerInstance(recoverActive: true);
        expect((handler.player as _RecoveryFakeAudioPlayer).label, 'sb3');
        await handler.loadAndPlay(
          track: t3,
          audioUrl: 'https://example.com/3.m4a',
        );
        expect(handler.isPlaying, isTrue);
        await handler.pause();
        expect(handler.isPlaying, isFalse);
        await handler.play();
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(handler.isPlaying, isFalse);
        expect(failures.length, 2);
        expect(players[3].disposeCalls, 1);

        // Verify next loadAndPlay succeeds cleanly on fresh player 4
        await handler.loadAndPlay(
          track: t3,
          audioUrl: 'https://example.com/3.m4a',
        );
        expect(handler.isPlaying, isTrue);
      },
    );

    test(
      'Concurrent playbackEventStream.onError + setAudioSource throw emits at most ONE failure callback and does not double-recover',
      () async {
        int idx = 0;
        final players = <_RecoveryFakeAudioPlayer>[];
        final handler = KhangAudioHandler(
          playerFactory: () {
            final i = idx++;
            final p = _RecoveryFakeAudioPlayer(
              label: 'dup$i',
              emitStreamErrorOnSetSource: i == 0,
              setAudioSourceError: i == 0
                  ? PlayerException(403, 'Source failed', null)
                  : null,
            );
            players.add(p);
            return p;
          },
        );
        addTearDown(handler.dispose);

        final failures = <String>[];
        handler.onPlaybackFailureCallback = (track, reason, {resumePosition}) {
          failures.add('${track.id}:$reason');
        };

        const t1 = Track(id: 'dup_t1', title: 'T1', artist: 'A');
        const t2 = Track(id: 'dup_t2', title: 'T2', artist: 'A');

        await handler.loadAndPlay(
          track: t1,
          audioUrl: 'https://example.com/1.m4a',
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(failures.length, 1);
        // Active deck was recovered once (player 0 -> player 2); player 2 was NOT destroyed by queued duplicate recovery!
        expect(players.length, 3); // p0 (active), p1 (standby), p2 (fresh active)
        expect(players[0].disposeCalls, 1);
        expect(players[2].isDisposed, isFalse);

        await handler.loadAndPlay(
          track: t2,
          audioUrl: 'https://example.com/2.m4a',
        );
        expect(handler.isPlaying, isTrue);
        expect(players[2].playCalls, 1);
      },
    );

    test(
      'Stale recoverPlayerInstance(expectedGeneration) from old generation does not destroy newly loaded player',
      () async {
        final players = <_RecoveryFakeAudioPlayer>[];
        final handler = KhangAudioHandler(
          playerFactory: () {
            final p = _RecoveryFakeAudioPlayer(label: 'gen${players.length}');
            players.add(p);
            return p;
          },
        );
        addTearDown(handler.dispose);

        const t1 = Track(id: 'gen_t1', title: 'T1', artist: 'A');
        const t2 = Track(id: 'gen_t2', title: 'T2', artist: 'A');

        await handler.loadAndPlay(
          track: t1,
          audioUrl: 'https://example.com/1.m4a',
        );
        final firstPlayer = handler.player as _RecoveryFakeAudioPlayer;

        // Simulate stale recovery captured for generation 1 while generation 2 (stopForSwitch + t2) already happened
        await handler.stopForSwitch(nextTrackId: t2.id);
        await handler.loadAndPlay(
          track: t2,
          audioUrl: 'https://example.com/2.m4a',
        );
        final activeBefore = handler.player as _RecoveryFakeAudioPlayer;
        expect(identical(activeBefore, firstPlayer), isTrue);

        await handler.recoverPlayerInstance(
          recoverActive: true,
          expectedGeneration: 1,
        );
        expect(activeBefore.isDisposed, isFalse);
        expect(identical(handler.player, activeBefore), isTrue);
      },
    );

    test(
      'loadAndPlay with >1300ms setAudioSource preserves _expectingPlay and triggers _stallWatchdog when play() stalls',
      () async {
        final players = <_RecoveryFakeAudioPlayer>[];
        final handler = KhangAudioHandler(
          playerFactory: () {
            final p = _RecoveryFakeAudioPlayer(
              label: 'stall${players.length}',
              setAudioSourceDelay: const Duration(milliseconds: 1400),
              stallPlayWithoutPlayingFlag: true,
            );
            players.add(p);
            return p;
          },
        );
        addTearDown(handler.dispose);

        final failures = <String>[];
        handler.onPlaybackFailureCallback = (track, reason, {resumePosition}) {
          failures.add('${track.id}:$reason');
        };

        const t1 = Track(id: 'stall_t1', title: 'Stall', artist: 'A');
        final loadFuture = handler.loadAndPlay(
          track: t1,
          audioUrl: 'https://example.com/stall.m4a',
        );

        // At 1300ms (during setAudioSource while ProcessingState.loading), _expectingPlay / isPlaying must remain true
        await Future<void>.delayed(const Duration(milliseconds: 1300));
        expect(handler.isPlaying, isTrue);
        expect(failures, isEmpty);

        // Finish setAudioSource at 1400ms; play() starts and stalls without setting playing=true
        await loadFuture;
        expect(players.first.playCalls, 1);

        // Wait past 10s post-play stall watchdog -> triggers recovery & stall_at_zero failure once
        for (int i = 0; i < 48 && failures.isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
        expect(failures, ['stall_t1:stall_at_zero']);
        expect(handler.isPlaying, isFalse);
        expect(players.first.disposeCalls, 1);
      },
    );
  });

  group('LocalHybridAudioProxy recovery, probe abort & Range clamp', () {
    test(
      'Proxy transparently rebinds after server socket closure and clamps Range: bytes=0-1 even when upstream returns 200 OK with larger body',
      () async {
        final fullBody = Uint8List.fromList(
          List<int>.generate(4096, (i) => (i + 7) & 0xFF),
        );
        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => upstream.close(force: true));

        upstream.listen((req) async {
          // Intentionally ignore Range: bytes=0-1 and send 200 OK with 4096 bytes
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.set('Content-Type', 'audio/mp4');
          req.response.headers.set('Content-Length', '${fullBody.length}');
          req.response.add(fullBody);
          await req.response.close();
        });

        final proxy = LocalHybridAudioProxy.instance;
        final initialPort = await proxy.ensureStarted();
        expect(initialPort, greaterThan(0));
        expect(proxy.serverForTest, isNotNull);

        // Simulate OS/iOS closing the loopback server socket
        await proxy.serverForTest!.close(force: true);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(proxy.port, 0);

        // Next buildStreamUri transparently rebinds to a working port
        final proxyUri = await proxy.buildStreamUri(
          streamKey: 'ios_range_0_1_test',
          track: const Track(
            id: 'ios_range_0_1_test',
            title: 'iOS Probe',
            artist: 'Tester',
          ),
          upstreamUrl: 'http://127.0.0.1:${upstream.port}/audio?c=IOS',
          contentLength: fullBody.length,
          mimeType: 'audio/mp4',
        );
        expect(proxy.port, greaterThan(0));

        // Send AVPlayer-style Range: bytes=0-1 probe
        final res = await _rawHttpGet(
          proxyUri,
          headers: const {'Range': 'bytes=0-1'},
        );
        expect(res.statusCode, HttpStatus.partialContent);
        expect(res.headers['content-length'], '2');
        expect(res.headers['content-range'], 'bytes 0-1/${fullBody.length}');
        expect(res.body, equals(fullBody.sublist(0, 2)));
        expect(proxy.activeRequestCount, 0);
      },
    );

    test(
      'cancelAllExcept aborts in-flight _probeContentLength and mid-stream 403 refresh passes countForCircuit: false',
      () async {
        final heldProbeResponses = <HttpResponse>[];
        final probeArrived = Completer<void>();
        const totalSize = 300000;
        const chunk0 = 262144;
        final payload = Uint8List.fromList(
          List<int>.generate(totalSize, (i) => i & 0xFF),
        );

        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() async {
          for (final r in heldProbeResponses) {
            try {
              await r.close();
            } catch (_) {}
          }
          await upstream.close(force: true);
        });

        upstream.listen((req) async {
          if (req.uri.path == '/hang-probe') {
            if (!probeArrived.isCompleted) probeArrived.complete();
            req.response.bufferOutput = false;
            req.response.statusCode = HttpStatus.partialContent;
            await req.response.flush();
            heldProbeResponses.add(req.response);
            return;
          }
          final range = req.headers.value('range') ?? '';
          final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range);
          final start = m != null ? int.parse(m.group(1)!) : 0;
          final end = (m?.group(2)?.isNotEmpty ?? false)
              ? int.parse(m!.group(2)!).clamp(start, totalSize - 1)
              : totalSize - 1;
          if (req.uri.path == '/expire-403' && start >= chunk0) {
            req.response.statusCode = HttpStatus.forbidden;
            await req.response.close();
            return;
          }
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set('Content-Range', 'bytes $start-$end/$totalSize');
          req.response.add(payload.sublist(start, end + 1));
          await req.response.close();
        });

        final proxy = LocalHybridAudioProxy.instance;
        addTearDown(() => proxy.streamServiceOverride = null);

        // 1. Trigger _probeContentLength (contentLength == 0 & no clen query param)
        final probeUri = await proxy.buildStreamUri(
          streamKey: 'probe_abort_track',
          track: const Track(id: 'probe_abort_track', title: 'P', artist: 'A'),
          upstreamUrl: 'http://127.0.0.1:${upstream.port}/hang-probe',
          contentLength: 0,
        );
        final client = HttpClient();
        addTearDown(() => client.close(force: true));
        final reqFuture = client.getUrl(probeUri).then((r) => r.close());

        await probeArrived.future.timeout(const Duration(seconds: 3));
        expect(proxy.activeRequestCount, greaterThan(0));

        proxy.cancelAllExcept(null);
        final probeRes = await reqFuture.timeout(const Duration(seconds: 3));
        await probeRes.drain<void>();
        for (int i = 0; i < 20 && proxy.activeRequestCount > 0; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        expect(proxy.activeRequestCount, 0);

        // 2. Repeated mid-stream 403 refresh failures must NOT trip global circuit breaker
        final svc = YoutubeStreamService.forTesting(
          transport: _FakeYoutubeTransport(
            onPostPlayer: (clientName, body, headers) async =>
                const InnerTubeTransportResponse(statusCode: 403),
          ),
        );
        proxy.streamServiceOverride = svc;

        for (int i = 0; i < 4; i++) {
          final key = 'mid403NoCircuit$i';
          final uri = await proxy.buildStreamUri(
            streamKey: key,
            track: Track(id: key, title: 'T$i', artist: 'A'),
            upstreamUrl: 'http://127.0.0.1:${upstream.port}/expire-403?c=ANDROID_VR',
            contentLength: totalSize,
            mimeType: 'audio/mp4',
          );
          try {
            final res = await (await client.getUrl(uri)).close();
            await res.drain<void>();
          } catch (_) {}
        }
        expect(svc.isYtCircuitOpen, isFalse);
      },
    );
  });
}
