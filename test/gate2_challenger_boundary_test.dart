import 'dart:async';
import 'dart:io';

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
import 'package:khangamnhac_mobile/services/network_speed_estimator.dart';
import 'package:khangamnhac_mobile/services/progressive_audio_cache_service.dart';
import 'package:khangamnhac_mobile/services/youtube_stream_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' hide Playlist;

class _BoundaryFakeTransport implements InnerTubeTransport {
  final Future<InnerTubeTransportResponse?> Function(
    String clientName,
    Map<String, dynamic> body,
  ) onPostPlayer;

  _BoundaryFakeTransport({required this.onPostPlayer});

  @override
  Future<InnerTubeTransportResponse?> fetchWebSession(
    String url, {
    required Map<String, String> headers,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    return const InnerTubeTransportResponse(
      statusCode: 200,
      rawText: '{"VISITOR_DATA":"CgtBoundaryVisitor1234"}',
      headers: {
        'set-cookie': ['YSC=boundary; Path=/'],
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
      onPostPlayer(clientName, body);

  @override
  Future<StreamManifest?> getExplodeManifest(
    String videoId,
    YoutubeApiClient client,
  ) async =>
      null;
}

class _BoundaryFakePlayer implements AudioPlayer {
  final String label;
  final Future<Duration?> Function(AudioSource source)? onSetAudioSource;
  final Duration seekDelay;

  bool _disposed = false;
  bool _playing = false;
  ProcessingState _processingState = ProcessingState.idle;
  Duration _position = Duration.zero;
  Duration? _duration = const Duration(seconds: 180);
  double _volume = 1.0;
  int? _currentIndex = 0;
  int playCalls = 0;
  int stopCalls = 0;

  final _playbackEventCtrl = StreamController<PlaybackEvent>.broadcast();
  final _playerStateCtrl = StreamController<PlayerState>.broadcast();
  final _currentIndexCtrl = StreamController<int?>.broadcast();
  final _positionCtrl = StreamController<Duration>.broadcast();
  final _bufferedCtrl = StreamController<Duration>.broadcast();
  final _durationCtrl = StreamController<Duration?>.broadcast();
  final _sidCtrl = StreamController<int?>.broadcast();

  _BoundaryFakePlayer({
    this.label = 'bnd',
    this.onSetAudioSource,
    this.seekDelay = Duration.zero,
  });

  void emitCurrentIndex(int? idx) {
    _currentIndex = idx;
    if (!_currentIndexCtrl.isClosed) _currentIndexCtrl.add(idx);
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
  int? get currentIndex => _currentIndex;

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
    _processingState = ProcessingState.loading;
    if (!_playerStateCtrl.isClosed) {
      _playerStateCtrl.add(PlayerState(_playing, _processingState));
    }
    if (onSetAudioSource != null) {
      await onSetAudioSource!(source);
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
    if (seekDelay > Duration.zero) {
      await Future<void>.delayed(seekDelay);
    }
    _position = position ?? Duration.zero;
    if (!_positionCtrl.isClosed) _positionCtrl.add(_position);
  }

  @override
  Future<void> play() async {
    playCalls++;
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
    _playing = false;
    _processingState = ProcessingState.idle;
    if (!_playerStateCtrl.isClosed) {
      _playerStateCtrl.add(PlayerState(false, ProcessingState.idle));
    }
  }

  @override
  Future<void> dispose() async {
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory tempDir;
  final prevHttpOverrides = HttpOverrides.current;

  setUpAll(() async {
    HttpOverrides.global = null;
    tempDir = await Directory.systemTemp.createTemp('khang_gate2_bnd_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
      return tempDir.path;
    });
    await HiveCacheService.init();
    await HeadCacheService.init();
    await ProgressiveAudioCacheService.instance.init();
    await EncryptedSmartCacheService.instance.init();
  });

  tearDownAll(() async {
    await LocalHybridAudioProxy.instance.dispose();
    HttpOverrides.global = prevHttpOverrides;
    await Future<void>.delayed(const Duration(milliseconds: 50));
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
    NetworkSpeedEstimator.instance.resetForTest();
    YoutubeStreamService.instance.resetHealthForTest();
    YoutubeStreamService.instance.setTransportForTest(null);
    LocalHybridAudioProxy.instance.cancelAllExcept(null);
  });

  group('Gate 2 Challenger Boundary Probes', () {
    test(
      'Proxy HTTP edge cases: OPTIONS, HEAD, 0-byte upstream body, and concurrent /audio/ requests for same & different tracks',
      () async {
        const totalSize = 32768;
        final payload = Uint8List.fromList(
          List<int>.generate(totalSize, (i) => (i * 11) & 0xFF),
        );

        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => upstream.close(force: true));

        upstream.listen((req) async {
          if (req.uri.path == '/zero') {
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.set('Content-Length', '0');
            await req.response.close();
            return;
          }
          final range = req.headers.value('range') ?? '';
          final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range);
          final start = m != null ? int.parse(m.group(1)!) : 0;
          final end = (m?.group(2)?.isNotEmpty ?? false)
              ? int.parse(m!.group(2)!).clamp(start, totalSize - 1)
              : totalSize - 1;
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(
            'Content-Range',
            'bytes $start-$end/$totalSize',
          );
          req.response.headers.set('Content-Length', '${end - start + 1}');
          req.response.add(payload.sublist(start, end + 1));
          await req.response.close();
        });

        final proxy = LocalHybridAudioProxy.instance;
        final client = HttpClient()..maxConnectionsPerHost = 12;
        addTearDown(() => client.close(force: true));

        final uriA = await proxy.buildStreamUri(
          streamKey: 'bndTrackA01',
          track: const Track(id: 'bndTrackA01', title: 'A', artist: 'T'),
          upstreamUrl:
              'http://127.0.0.1:${upstream.port}/ok-a?c=IOS&clen=$totalSize',
          contentLength: totalSize,
          mimeType: 'audio/mp4',
        );
        final uriB = await proxy.buildStreamUri(
          streamKey: 'bndTrackB01',
          track: const Track(id: 'bndTrackB01', title: 'B', artist: 'T'),
          upstreamUrl:
              'http://127.0.0.1:${upstream.port}/ok-b?c=IOS&clen=$totalSize',
          contentLength: totalSize,
          mimeType: 'audio/mp4',
        );
        final uriZero = await proxy.buildStreamUri(
          streamKey: 'bndZero0001',
          track: const Track(id: 'bndZero0001', title: 'Z', artist: 'T'),
          upstreamUrl: 'http://127.0.0.1:${upstream.port}/zero?c=IOS',
          contentLength: 1024,
          mimeType: 'audio/mp4',
        );

        // 1. OPTIONS
        final optReq = await client.openUrl('OPTIONS', uriA);
        final optRes = await optReq.close();
        await optRes.drain<void>();
        expect(optRes.statusCode, HttpStatus.noContent);
        expect(optRes.headers.value('access-control-allow-origin'), '*');

        // 2. HEAD with Range
        final headReq = await client.openUrl('HEAD', uriA);
        headReq.headers.set('Range', 'bytes=0-1');
        final headRes = await headReq.close();
        final headBody = (await headRes.toList()).expand((e) => e).toList();
        expect(headRes.statusCode, HttpStatus.partialContent);
        expect(headRes.headers.value('content-length'), '2');
        expect(headBody, isEmpty);

        // 3. 0-byte upstream body when contentLength > 0 -> fails fast cleanly (502 or closed connection) without hanging
        try {
          final zeroRes = await (await client.getUrl(uriZero))
              .close()
              .timeout(const Duration(seconds: 3));
          await zeroRes.drain<void>();
          expect(zeroRes.statusCode, HttpStatus.badGateway);
        } on HttpException {
          // Immediate socket close before headers is also clean fail-fast without hang.
        }
        expect(proxy.activeRequestCount, 0);

        // 4. Concurrent /audio/ requests for same track (AVPlayer 0-1 + full) and different track
        final fProbe = () async {
          final r = await client.getUrl(uriA);
          r.headers.set('Range', 'bytes=0-1');
          final res = await r.close();
          final b = (await res.toList()).expand((e) => e).toList();
          expect(b, equals(payload.sublist(0, 2)));
        }();
        final fFullA = () async {
          final r = await client.getUrl(uriA);
          final res = await r.close();
          final b = (await res.toList()).expand((e) => e).toList();
          expect(b, equals(payload));
        }();
        final fFullB = () async {
          final r = await client.getUrl(uriB);
          final res = await r.close();
          final b = (await res.toList()).expand((e) => e).toList();
          expect(b, equals(payload));
        }();

        await Future.wait([fProbe, fFullA, fFullB])
            .timeout(const Duration(seconds: 5));
        expect(proxy.activeRequestCount, 0);
      },
    );

    test(
      'Standby preload stalled on proxy is aborted immediately by stopForSwitch + loadAndPlay for next track',
      () async {
        final held = <HttpResponse>[];
        final standbyProxyConnected = Completer<void>();
        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() async {
          for (final r in held) {
            try {
              await r.close();
            } catch (_) {}
          }
          await upstream.close(force: true);
        });

        upstream.listen((req) async {
          req.response.bufferOutput = false;
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set('Content-Type', 'audio/mp4');
          req.response.headers.set('Content-Range', 'bytes 0-262143/400000');
          req.response.headers.set('Content-Length', '262144');
          req.response.add(Uint8List.fromList([1, 2, 3, 4]));
          await req.response.flush();
          if (!standbyProxyConnected.isCompleted) {
            standbyProxyConnected.complete();
          }
          held.add(req.response);
        });

        final client = HttpClient();
        addTearDown(() => client.close(force: true));

        final players = <_BoundaryFakePlayer>[];
        final handler = KhangAudioHandler(
          playerFactory: () {
            final p = _BoundaryFakePlayer(
              label: 'sb_race_${players.length}',
              onSetAudioSource: (source) async {
                if (source is ConcatenatingAudioSource &&
                    source.children.first is UriAudioSource) {
                  final uri = (source.children.first as UriAudioSource).uri;
                  if (uri.host == '127.0.0.1') {
                    final res = await (await client.getUrl(uri)).close();
                    try {
                      await res.drain<void>();
                    } catch (_) {}
                  }
                }
                return const Duration(seconds: 180);
              },
            );
            players.add(p);
            return p;
          },
        );
        addTearDown(handler.dispose);

        const t1 = Track(id: 'sbRaceT1', title: 'T1', artist: 'A', duration: 180);
        const t2 = Track(id: 'sbRaceT2', title: 'T2', artist: 'A', duration: 180);
        const t3 = Track(id: 'sbRaceT3', title: 'T3', artist: 'A', duration: 180);

        await handler.loadAndPlay(
          track: t1,
          audioUrl: 'https://example.com/t1.m4a',
        );

        final stalledProxyUri = await LocalHybridAudioProxy.instance.buildStreamUri(
          streamKey: t2.id,
          track: t2,
          upstreamUrl: 'http://127.0.0.1:${upstream.port}/stall?c=ANDROID_VR',
          contentLength: 400000,
          mimeType: 'audio/mp4',
        );
        final preloadFuture = handler.preloadStandby(
          track: t2,
          proxyUri: stalledProxyUri,
        );
        await standbyProxyConnected.future.timeout(const Duration(seconds: 3));

        final sw = Stopwatch()..start();
        await handler.stopForSwitch(nextTrackId: t3.id);
        await handler.loadAndPlay(
          track: t3,
          audioUrl: 'https://example.com/t3.m4a',
        );
        sw.stop();

        expect(await preloadFuture, isFalse);
        expect(
          sw.elapsedMilliseconds,
          lessThan(2000),
          reason: 'stopForSwitch must abort stalled standby proxy immediately without waiting 6s timeout',
        );
        expect(handler.isPlaying, isTrue);
      },
    );

    test(
      'Concurrent playTrack + pause + play + seek + skipNext + skipPrevious races never deadlock or stick state',
      () async {
        YoutubeStreamService.instance.setTransportForTest(
          _BoundaryFakeTransport(
            onPostPlayer: (clientName, body) async {
              final vid = body['videoId'] as String;
              if (clientName == 'VISIONOS') {
                await Future<void>.delayed(const Duration(milliseconds: 20));
                return InnerTubeTransportResponse(
                  statusCode: 200,
                  body: {
                    'playabilityStatus': {'status': 'OK'},
                    'videoDetails': {'lengthSeconds': '180'},
                    'streamingData': {
                      'adaptiveFormats': [
                        {
                          'itag': 140,
                          'url':
                              'https://rr1.googlevideo.com/videoplayback?vid=$vid&itag=140&c=VISIONOS&clen=123456&expire=2000000000',
                          'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                          'bitrate': 128000,
                          'contentLength': '123456',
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

        final handler = KhangAudioHandler(
          playerFactory: () => _BoundaryFakePlayer(
            seekDelay: const Duration(milliseconds: 10),
          ),
        );
        final state = AppState(audioHandler: handler);
        state.setAutoplayRadioEnabled(false);
        state.setSkipSponsorIntroEnabled(false);
        addTearDown(state.dispose);

        const q = [
          Track(id: 'raceTrack01', title: 'R1', artist: 'A', duration: 180),
          Track(id: 'raceTrack02', title: 'R2', artist: 'A', duration: 180),
          Track(id: 'raceTrack03', title: 'R3', artist: 'A', duration: 180),
        ];

        await state.playTrack(q[0], contextQueue: q);
        expect(state.isPlaying, isTrue);

        // Concurrent storm of playTrack, pause, seekTo, skipNext, skipPrevious, togglePlayPause
        await Future.wait([
          state.playTrack(q[1], contextQueue: q),
          handler.pause(),
          state.seekTo(const Duration(seconds: 30)),
          state.skipNext(),
          state.skipPrevious(),
          state.playTrack(q[2], contextQueue: q),
        ]).timeout(const Duration(seconds: 5));

        // Final clean switch must succeed cleanly
        await state.playTrack(q[1], contextQueue: q).timeout(
          const Duration(seconds: 5),
        );
        expect(state.currentTrack?.id, q[1].id);
        expect(state.isPlaying, isTrue);
        expect(state.isLoadingStream, isFalse);
        expect(state.isBuffering, isFalse);
      },
    );
  });
}
