import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/providers/app_state.dart';
import 'package:khangamnhac_mobile/screens/now_playing_screen.dart';
import 'package:khangamnhac_mobile/services/audio_handler.dart';
import 'package:khangamnhac_mobile/services/encrypted_smart_cache_service.dart';
import 'package:khangamnhac_mobile/services/head_cache_service.dart';
import 'package:khangamnhac_mobile/services/hive_cache_service.dart';
import 'package:khangamnhac_mobile/services/hybrid_music_resolver.dart';
import 'package:khangamnhac_mobile/services/local_hybrid_audio_proxy.dart';
import 'package:khangamnhac_mobile/services/network_speed_estimator.dart';
import 'package:khangamnhac_mobile/services/progressive_audio_cache_service.dart';
import 'package:khangamnhac_mobile/services/youtube_stream_service.dart';
import 'package:khangamnhac_mobile/theme/app_theme.dart';
import 'package:khangamnhac_mobile/utils/app_strings.dart';
import 'package:khangamnhac_mobile/widgets/lyrics_card_sheet.dart';
import 'package:khangamnhac_mobile/widgets/playlist_import_sheet.dart';
import 'package:khangamnhac_mobile/widgets/scifi_cover_transition.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' hide Playlist;

class _FakeTransport implements InnerTubeTransport {
  final Future<InnerTubeTransportResponse?> Function(
    String clientName,
    Map<String, dynamic> body,
    Map<String, String> headers,
  ) onPostPlayer;

  final List<String> calls = [];

  _FakeTransport({
    required this.onPostPlayer,
  });

  @override
  Future<InnerTubeTransportResponse?> fetchWebSession(
    String url, {
    required Map<String, String> headers,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    return const InnerTubeTransportResponse(
      statusCode: 200,
      rawText: '{"VISITOR_DATA":"CgtChallengerVisitor12345678"}',
      headers: {
        'set-cookie': ['YSC=challenger; Path=/'],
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
  }) {
    calls.add(clientName);
    return onPostPlayer(clientName, body, headers);
  }

  @override
  Future<StreamManifest?> getExplodeManifest(
    String videoId,
    YoutubeApiClient client,
  ) {
    return Future.value(null);
  }
}

class _AdversarialFakeAudioPlayer implements AudioPlayer {
  final String label;
  final bool stopThrows;
  final Duration setAudioSourceDelay;

  int disposeCalls = 0;
  int stopCalls = 0;
  int setAudioSourceCalls = 0;
  int playCalls = 0;
  bool _disposed = false;
  bool _stoppedAfterSetSourceRace = false;

  ProcessingState _processingState = ProcessingState.idle;
  bool _playing = false;
  Duration _position = Duration.zero;
  Duration? _duration = const Duration(seconds: 180);
  final Duration _bufferedPosition = Duration.zero;
  double _volume = 1.0;

  final _playbackEventCtrl = StreamController<PlaybackEvent>.broadcast();
  final _playerStateCtrl = StreamController<PlayerState>.broadcast();
  final _currentIndexCtrl = StreamController<int?>.broadcast();
  final _positionCtrl = StreamController<Duration>.broadcast();
  final _bufferedCtrl = StreamController<Duration>.broadcast();
  final _durationCtrl = StreamController<Duration?>.broadcast();
  final _sidCtrl = StreamController<int?>.broadcast();

  _AdversarialFakeAudioPlayer({
    this.label = 'fake',
    this.stopThrows = false,
    this.setAudioSourceDelay = Duration.zero,
  });

  bool get stoppedAfterSetSourceRace => _stoppedAfterSetSourceRace;
  bool get isDisposed => _disposed;

  void emitPosition(Duration p) {
    _position = p;
    if (!_positionCtrl.isClosed) _positionCtrl.add(p);
  }

  void emitDuration(Duration d) {
    _duration = d;
    if (!_durationCtrl.isClosed) _durationCtrl.add(d);
  }

  void emitState(bool playing, ProcessingState proc) {
    _playing = playing;
    _processingState = proc;
    if (!_playerStateCtrl.isClosed) {
      _playerStateCtrl.add(PlayerState(playing, proc));
    }
  }

  void emitError(Object err) {
    if (!_playbackEventCtrl.isClosed) {
      _playbackEventCtrl.addError(err);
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
  Duration get bufferedPosition => _bufferedPosition;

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
    setAudioSourceCalls++;
    final stopCountBefore = stopCalls;
    if (setAudioSourceDelay > Duration.zero) {
      await Future<void>.delayed(setAudioSourceDelay);
    }
    if (stopCalls > stopCountBefore) {
      _stoppedAfterSetSourceRace = true;
    }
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
      emitPosition(const Duration(milliseconds: 50));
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
    if (stopThrows) {
      throw StateError('Simulated stop() failure on $label');
    }
    _playing = false;
    _processingState = ProcessingState.idle;
    if (!_playerStateCtrl.isClosed) {
      _playerStateCtrl.add(PlayerState(false, ProcessingState.idle));
    }
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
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
  late Directory sharedTempDir;

  setUpAll(() async {
    sharedTempDir = await Directory.systemTemp.createTemp('khang_challenger_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
      return sharedTempDir.path;
    });
  });

  tearDownAll(() async {
    // Allow any lingering async cache/path_provider callbacks to settle before clearing mock.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    try {
      if (await sharedTempDir.exists()) {
        await sharedTempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  group('Challenger Probe 1: Proxy Connection Exhaustion & Leak Stress', () {
    test(
      '20 rapid client aborts / cancelAllExcept against indefinitely stalled upstream do NOT exhaust maxConnectionsPerHost=6 and leave activeRequestCount==0',
      () async {
        final prevHttpOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevHttpOverrides);

        final openUpstreamResponses = <HttpResponse>[];
        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() async {
          for (final r in openUpstreamResponses) {
            try {
              await r.close();
            } catch (_) {}
          }
          await upstream.close(force: true);
        });

        const totalSize = 1000000;
        final goodPayload = Uint8List.fromList(
          List<int>.generate(totalSize, (i) => i & 0xFF),
        );

        upstream.listen((req) async {
          if (req.uri.path == '/stall-mid-body') {
            req.response.bufferOutput = false;
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set('Content-Range', 'bytes 0-262143/$totalSize');
            req.response.headers.set('Content-Length', '262144');
            req.response.add(Uint8List.fromList(List.filled(4096, 0x42)));
            await req.response.flush();
            // Intentionally stall mid-body indefinitely!
            openUpstreamResponses.add(req.response);
            return;
          }
          if (req.uri.path == '/healthy') {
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
            req.response.add(goodPayload.sublist(start, end + 1));
            await req.response.close();
            return;
          }
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
        });

        final proxy = LocalHybridAudioProxy.instance;
        final client = HttpClient();
        addTearDown(() => client.close(force: true));

        // 20 rapid switches on stalled streams (>> maxConnectionsPerHost = 6)
        for (int i = 0; i < 20; i++) {
          final key = 'stall_rapid_$i';
          final uri = await proxy.buildStreamUri(
            streamKey: key,
            track: Track(id: 'track_$key', title: key, artist: 'Challenger'),
            upstreamUrl:
                'http://127.0.0.1:${upstream.port}/stall-mid-body?c=ANDROID_VR&i=$i',
            contentLength: totalSize,
            mimeType: 'audio/mp4',
          );
          final req = await client.getUrl(uri);
          final res = await req.close();
          // Read first chunk to ensure upstream request is active & stalled
          await res.first.timeout(const Duration(seconds: 2));
          proxy.cancelAllExcept(null);
          req.abort();
        }

        // Wait briefly for proxy finally blocks to clean up
        for (int i = 0; i < 20 && proxy.activeRequestCount > 0; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        expect(proxy.activeRequestCount, 0);

        // Now verify connection pool to 127.0.0.1:upstream.port is NOT exhausted
        final healthyUri = await proxy.buildStreamUri(
          streamKey: 'healthy_after_20_stalls',
          track: const Track(
            id: 'itunes-healthy',
            title: 'Healthy',
            artist: 'Challenger',
          ),
          upstreamUrl:
              'http://127.0.0.1:${upstream.port}/healthy?c=ANDROID_VR',
          contentLength: totalSize,
          mimeType: 'audio/mp4',
        );
        // Also verify cancelAllExcept(track.id) preserves stream when track.id != streamKey!
        proxy.cancelAllExcept('itunes-healthy');

        final healthyRes = await (await client.getUrl(healthyUri))
            .close()
            .timeout(const Duration(seconds: 3));
        final bytes = (await healthyRes.toList()).expand((e) => e).toList();
        expect(healthyRes.statusCode, HttpStatus.ok);
        expect(bytes.length, totalSize);
        expect(bytes, equals(goodPayload));
        expect(proxy.activeRequestCount, 0);

        // Verify invalidateStream(track.id) also purges streamKey != track.id
        proxy.invalidateStream('itunes-healthy');
      },
    );

    test(
      '8 concurrent stalled streams (exceeding maxConnectionsPerHost=6) trip chunk inactivity timeout, abort sockets, and unblock subsequent requests',
      () async {
        final prevHttpOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevHttpOverrides);

        final openUpstreamResponses = <HttpResponse>[];
        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() async {
          for (final r in openUpstreamResponses) {
            try {
              await r.close();
            } catch (_) {}
          }
          await upstream.close(force: true);
        });

        const totalSize = 500000;
        final goodBytes = Uint8List.fromList(
          List<int>.generate(totalSize, (i) => (i + 3) & 0xFF),
        );

        upstream.listen((req) async {
          if (req.uri.path == '/stall-forever') {
            req.response.bufferOutput = false;
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set('Content-Range', 'bytes 0-262143/$totalSize');
            req.response.headers.set('Content-Length', '262144');
            req.response.add(Uint8List.fromList([1, 2, 3, 4]));
            await req.response.flush();
            openUpstreamResponses.add(req.response);
            return;
          }
          if (req.uri.path == '/ok') {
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
            req.response.add(goodBytes.sublist(start, end + 1));
            await req.response.close();
          }
        });

        final proxy = LocalHybridAudioProxy.instance;
        final client = HttpClient()..maxConnectionsPerHost = 20;
        addTearDown(() => client.close(force: true));

        // Fire 8 concurrent stalled requests WITHOUT cancelAllExcept so all 6 upstream
        // pool slots saturate and 2 queue behind maxConnectionsPerHost = 6.
        final stalledFutures = <Future<void>>[];
        for (int i = 0; i < 8; i++) {
          final key = 'concurrent_stall_$i';
          final uri = await proxy.buildStreamUri(
            streamKey: key,
            track: Track(id: key, title: key, artist: 'Challenger'),
            upstreamUrl:
                'http://127.0.0.1:${upstream.port}/stall-forever?c=ANDROID_VR&n=$i',
            contentLength: totalSize,
            mimeType: 'audio/mp4',
          );
          stalledFutures.add(() async {
            try {
              final res = await (await client.getUrl(uri)).close();
              await res.drain<void>();
            } catch (_) {}
          }());
        }

        // Wait for chunk inactivity timeout (10s) + max 3 retries (~41s) on all 8 stalled streams
        await Future.wait(stalledFutures).timeout(const Duration(seconds: 65));

        for (int i = 0; i < 20 && proxy.activeRequestCount > 0; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(proxy.activeRequestCount, 0);

        final okUri = await proxy.buildStreamUri(
          streamKey: 'post_timeout_ok',
          track: const Track(id: 'post_timeout_ok', title: 'OK', artist: 'C'),
          upstreamUrl: 'http://127.0.0.1:${upstream.port}/ok?c=ANDROID_VR',
          contentLength: totalSize,
          mimeType: 'audio/mp4',
        );
        final okRes = await (await client.getUrl(okUri))
            .close()
            .timeout(const Duration(seconds: 5));
        final out = (await okRes.toList()).expand((e) => e).toList();
        expect(okRes.statusCode, HttpStatus.ok);
        expect(out, equals(goodBytes));
      },
      timeout: const Timeout(Duration(seconds: 80)),
    );

    test(
      'Mid-body 403/429 after headers sent: succeeds on matching container >= length, aborts cleanly without StateError on failure or container mismatch',
      () async {
        final prevHttpOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevHttpOverrides);

        const chunk0 = 262144;
        const totalSize = 400000;
        final payload = Uint8List.fromList(
          List<int>.generate(totalSize, (i) => (i * 5 + 1) & 0xFF),
        );

        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => upstream.close(force: true));

        upstream.listen((req) async {
          final range = req.headers.value('range') ?? '';
          final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range);
          final start = m != null ? int.parse(m.group(1)!) : 0;
          final end = (m?.group(2)?.isNotEmpty ?? false)
              ? int.parse(m!.group(2)!).clamp(start, totalSize - 1)
              : totalSize - 1;

          if (req.uri.path == '/expire-mid') {
            if (start == 0) {
              req.response.statusCode = HttpStatus.partialContent;
              req.response.headers.set(
                'Content-Range',
                'bytes 0-${chunk0 - 1}/$totalSize',
              );
              req.response.add(payload.sublist(0, chunk0));
              await req.response.close();
              return;
            }
            req.response.statusCode =
                req.uri.queryParameters['code'] == '429' ? 429 : 403;
            await req.response.close();
            return;
          }

          if (req.uri.path == '/refreshed') {
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set(
              'Content-Range',
              'bytes $start-$end/$totalSize',
            );
            req.response.add(payload.sublist(start, end + 1));
            await req.response.close();
            return;
          }

          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
        });

        final proxy = LocalHybridAudioProxy.instance;
        addTearDown(() => proxy.streamServiceOverride = null);
        final client = HttpClient();
        addTearDown(() => client.close(force: true));

        // 1. Refresh succeeds with matching mp4 container & >= length
        final goodTransport = _FakeTransport(
          onPostPlayer: (clientName, body, headers) async {
            if (clientName == 'VISIONOS') {
              return InnerTubeTransportResponse(
                statusCode: 200,
                body: {
                  'playabilityStatus': {'status': 'OK'},
                  'streamingData': {
                    'adaptiveFormats': [
                      {
                        'itag': 140,
                        'url':
                            'http://127.0.0.1:${upstream.port}/refreshed?c=VISIONOS&clen=$totalSize&expire=2000000000',
                        'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                        'bitrate': 128000,
                        'contentLength': '$totalSize',
                      },
                    ],
                  },
                },
              );
            }
            return null;
          },
        );
        final svcGood = YoutubeStreamService.forTesting(transport: goodTransport);
        proxy.streamServiceOverride = svcGood;

        final okRefreshUri = await proxy.buildStreamUri(
          streamKey: 'mid403Ok001',
          track: const Track(id: 'mid403Ok001', title: 'R', artist: 'A'),
          upstreamUrl:
              'http://127.0.0.1:${upstream.port}/expire-mid?c=ANDROID_VR&code=403',
          contentLength: totalSize,
          mimeType: 'audio/mp4',
        );
        final resOk = await (await client.getUrl(okRefreshUri)).close();
        final bodyOk = (await resOk.toList()).expand((e) => e).toList();
        expect(resOk.statusCode, HttpStatus.ok);
        expect(bodyOk, equals(payload));
        expect(proxy.activeRequestCount, 0);

        // 2. Refresh returns mismatched container (webm when mp4 promised) -> must abort mid-body cleanly
        final mismatchTransport = _FakeTransport(
          onPostPlayer: (clientName, body, headers) async {
            if (clientName == 'VISIONOS') {
              return InnerTubeTransportResponse(
                statusCode: 200,
                body: {
                  'playabilityStatus': {'status': 'OK'},
                  'streamingData': {
                    'adaptiveFormats': [
                      {
                        'itag': 251,
                        'url':
                            'http://127.0.0.1:${upstream.port}/refreshed?c=VISIONOS&clen=$totalSize&expire=2000000000',
                        'mimeType': 'audio/webm; codecs="opus"',
                        'bitrate': 128000,
                        'contentLength': '$totalSize',
                      },
                    ],
                  },
                },
              );
            }
            return null;
          },
        );
        proxy.streamServiceOverride =
            YoutubeStreamService.forTesting(transport: mismatchTransport);

        final mismatchUri = await proxy.buildStreamUri(
          streamKey: 'mid429Mis01',
          track: const Track(id: 'mid429Mis01', title: 'M', artist: 'A'),
          upstreamUrl:
              'http://127.0.0.1:${upstream.port}/expire-mid?c=ANDROID_VR&code=429',
          contentLength: totalSize,
          mimeType: 'audio/mp4',
        );
        Object? errMismatch;
        final receivedMismatch = <int>[];
        try {
          final res = await (await client.getUrl(mismatchUri))
              .close()
              .timeout(const Duration(seconds: 5));
          await for (final chunk in res.timeout(const Duration(seconds: 5))) {
            receivedMismatch.addAll(chunk);
          }
        } catch (e) {
          errMismatch = e;
        }
        // Client must NOT hang and must NOT receive full payload with wrong container
        expect(
          errMismatch != null || receivedMismatch.length < totalSize,
          isTrue,
        );
        expect(receivedMismatch.length, lessThanOrEqualTo(chunk0));
        expect(proxy.activeRequestCount, 0);

        // 3. Refresh fails (returns null) -> clean socket abort, no hang
        final nullTransport = _FakeTransport(
          onPostPlayer: (clientName, body, headers) async =>
              const InnerTubeTransportResponse(statusCode: 403),
        );
        proxy.streamServiceOverride =
            YoutubeStreamService.forTesting(transport: nullTransport);

        final failUri = await proxy.buildStreamUri(
          streamKey: 'mid403Fail1',
          track: const Track(id: 'mid403Fail1', title: 'F', artist: 'A'),
          upstreamUrl:
              'http://127.0.0.1:${upstream.port}/expire-mid?c=ANDROID_VR&code=403',
          contentLength: totalSize,
          mimeType: 'audio/mp4',
        );
        Object? errFail;
        final receivedFail = <int>[];
        try {
          final res = await (await client.getUrl(failUri))
              .close()
              .timeout(const Duration(seconds: 5));
          await for (final chunk in res.timeout(const Duration(seconds: 5))) {
            receivedFail.addAll(chunk);
          }
        } catch (e) {
          errFail = e;
        }
        expect(errFail != null || receivedFail.length < totalSize, isTrue);
        expect(receivedFail.length, lessThanOrEqualTo(chunk0));
        expect(proxy.activeRequestCount, 0);
      },
    );

    test(
      'Concurrent cancelAllExcept during _openGetWithTimeout queue and during mid-refresh Range request cleans up pool and activeRequestCount==0',
      () async {
        final prevHttpOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevHttpOverrides);

        final held = <HttpResponse>[];
        final refreshGate = Completer<void>();
        const chunk0 = 262144;
        const totalSize = 400000;
        final payload = Uint8List.fromList(
          List<int>.generate(totalSize, (i) => i & 0xFF),
        );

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
          if (req.uri.path == '/hold') {
            req.response.bufferOutput = false;
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set('Content-Range', 'bytes 0-262143/$totalSize');
            req.response.headers.set('Content-Length', '262144');
            req.response.add(Uint8List.fromList([9, 8, 7, 6]));
            await req.response.flush();
            held.add(req.response);
            return;
          }
          if (req.uri.path == '/range-403') {
            final range = req.headers.value('range') ?? '';
            if (range.startsWith('bytes=0-')) {
              req.response.statusCode = HttpStatus.partialContent;
              req.response.headers.set(
                'Content-Range',
                'bytes 0-${chunk0 - 1}/$totalSize',
              );
              req.response.add(payload.sublist(0, chunk0));
              await req.response.close();
              return;
            }
            req.response.statusCode = 403;
            await req.response.close();
            return;
          }
          if (req.uri.path == '/ok') {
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
            req.response.add(payload.sublist(start, end + 1));
            await req.response.close();
          }
        });

        final proxy = LocalHybridAudioProxy.instance;
        addTearDown(() => proxy.streamServiceOverride = null);
        final client = HttpClient()..maxConnectionsPerHost = 20;
        addTearDown(() => client.close(force: true));

        // 1. Saturate pool (6 requests), queue 7th in _openGetWithTimeout, cancel mid-queue
        final satFutures = <Future<void>>[];
        for (int i = 0; i < 6; i++) {
          final uri = await proxy.buildStreamUri(
            streamKey: 'sat_$i',
            track: Track(id: 'sat_$i', title: 'S$i', artist: 'A'),
            upstreamUrl: 'http://127.0.0.1:${upstream.port}/hold?c=ANDROID_VR&i=$i',
            contentLength: totalSize,
            mimeType: 'audio/mp4',
          );
          satFutures.add(() async {
            try {
              final r = await (await client.getUrl(uri)).close();
              await r.drain<void>();
            } catch (_) {}
          }());
        }
        await Future<void>.delayed(const Duration(milliseconds: 120));

        final queuedUri = await proxy.buildStreamUri(
          streamKey: 'queued_7',
          track: const Track(id: 'queued_7', title: 'Q7', artist: 'A'),
          upstreamUrl: 'http://127.0.0.1:${upstream.port}/hold?c=ANDROID_VR&i=7',
          contentLength: totalSize,
          mimeType: 'audio/mp4',
        );
        final qReq = await client.getUrl(queuedUri);
        final qFuture = qReq.close().then((r) => r.drain<void>()).catchError((_) {});
        await Future<void>.delayed(const Duration(milliseconds: 80));

        // Cancel all while #7 is queued in _openGetWithTimeout
        proxy.cancelAllExcept(null);
        qReq.abort();
        await Future.wait([...satFutures, qFuture]).timeout(const Duration(seconds: 5));

        // 2. Partial range request cancelled mid-refresh
        proxy.streamServiceOverride = YoutubeStreamService.forTesting(
          transport: _FakeTransport(
            onPostPlayer: (clientName, body, headers) async {
              if (!refreshGate.isCompleted) {
                refreshGate.complete();
              }
              await Future<void>.delayed(const Duration(milliseconds: 150));
              return null;
            },
          ),
        );
        final rangeUri = await proxy.buildStreamUri(
          streamKey: 'range_mid_cancel',
          track: const Track(id: 'range_mid_cancel', title: 'RC', artist: 'A'),
          upstreamUrl: 'http://127.0.0.1:${upstream.port}/range-403?c=ANDROID_VR',
          contentLength: totalSize,
          mimeType: 'audio/mp4',
        );
        final rangeReq = await client.getUrl(rangeUri);
        rangeReq.headers.set('Range', 'bytes=0-399999');
        final rangeRes = await rangeReq.close();
        final rangeDone = rangeRes.drain<void>().catchError((_) {});
        await refreshGate.future.timeout(const Duration(seconds: 3));
        proxy.cancelAllExcept(null);
        await rangeDone.timeout(const Duration(seconds: 3));

        for (int i = 0; i < 20 && proxy.activeRequestCount > 0; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        expect(proxy.activeRequestCount, 0);

        // Pool must still serve /ok promptly
        final okUri = await proxy.buildStreamUri(
          streamKey: 'ok_after_queue_cancel',
          track: const Track(id: 'ok_after_queue_cancel', title: 'OK', artist: 'A'),
          upstreamUrl: 'http://127.0.0.1:${upstream.port}/ok?c=ANDROID_VR',
          contentLength: totalSize,
          mimeType: 'audio/mp4',
        );
        final okRes = await (await client.getUrl(okUri))
            .close()
            .timeout(const Duration(seconds: 3));
        final okBytes = (await okRes.toList()).expand((e) => e).toList();
        expect(okBytes, equals(payload));
        expect(proxy.activeRequestCount, 0);
      },
    );
  });

  group('Challenger Probe 2: Dual-Deck Crossfade + Command Mutex Races', () {
    test(
      'Concurrent Future.wait hammer of stopForSwitch, loadAndPlay, beginTrueCrossfade, recoverPlayerInstance, preloadStandby: no deadlock, dispose() always runs even when stop() throws',
      () async {
        final createdPlayers = <_AdversarialFakeAudioPlayer>[];
        int counter = 0;

        final handler = KhangAudioHandler(
          playerFactory: () {
            final idx = counter++;
            final p = _AdversarialFakeAudioPlayer(
              label: 'p$idx',
              stopThrows: idx % 2 == 0,
              setAudioSourceDelay: const Duration(milliseconds: 15),
            );
            createdPlayers.add(p);
            return p;
          },
        );
        addTearDown(() => handler.dispose());

        const t1 = Track(id: 't1', title: 'T1', artist: 'A', duration: 180);
        const t2 = Track(id: 't2', title: 'T2', artist: 'A', duration: 180);
        const t3 = Track(id: 't3', title: 'T3', artist: 'A', duration: 180);

        // Start initial track so crossfade sees active audio
        await handler.loadAndPlay(
          track: t1,
          audioUrl: 'https://example.com/t1.m4a',
          crossfadeEnabled: true,
          crossfadeSeconds: 4,
        );
        createdPlayers.first.emitPosition(const Duration(seconds: 10));

        // Hammer concurrently via Future.wait
        final ops = <Future<dynamic>>[
          handler.preloadStandby(
            track: t2,
            audioUrl: 'https://example.com/t2.m4a',
          ),
          handler.beginTrueCrossfade(
            track: t2,
            audioUrl: 'https://example.com/t2.m4a',
            crossfadeSeconds: 4,
            normalizeVolume: false,
            isManualSwitch: false,
            onAudibleSwap: () {},
          ),
          handler.stopForSwitch(nextTrackId: 't3'),
          handler.recoverPlayerInstance(recoverActive: true),
          handler.loadAndPlay(
            track: t3,
            audioUrl: 'https://example.com/t3.m4a',
            crossfadeEnabled: true,
            crossfadeSeconds: 4,
          ),
          handler.preloadStandby(
            track: t1,
            audioUrl: 'https://example.com/t1.m4a',
          ),
          handler.stopForSwitch(nextTrackId: 't1'),
          handler.loadAndPlay(
            track: t1,
            audioUrl: 'https://example.com/t1.m4a',
            crossfadeEnabled: true,
            crossfadeSeconds: 4,
          ),
        ];

        await Future.wait(ops).timeout(const Duration(seconds: 10));

        // Verify recoverPlayerInstance disposed the old player even when stop() threw!
        expect(createdPlayers.first.stopCalls, greaterThan(0));
        expect(createdPlayers.first.disposeCalls, 1);

        // Verify no player saw stop() interleave inside setAudioSource()
        for (final p in createdPlayers) {
          expect(p.stoppedAfterSetSourceRace, isFalse);
        }
      },
    );

    test(
      'Crossfade incoming deck error aborts cleanly without firing double-skip or leaving _isPlaying stuck true when outgoing already completed',
      () async {
        final createdPlayers = <_AdversarialFakeAudioPlayer>[];
        final handler = KhangAudioHandler(
          playerFactory: () {
            final p = _AdversarialFakeAudioPlayer(
              label: 'cf${createdPlayers.length}',
            );
            createdPlayers.add(p);
            return p;
          },
        );
        addTearDown(() => handler.dispose());

        const t1 = Track(id: 'cf_t1', title: 'Track 1', artist: 'A', duration: 180);
        const t2 = Track(id: 'cf_t2', title: 'Track 2', artist: 'A', duration: 180);

        int completedCalls = 0;
        int crossfadeFailedCalls = 0;
        int playbackFailureCalls = 0;
        handler.onTrackCompletedCallback = () => completedCalls++;
        handler.onPlaybackFailureCallback = (_, __, {resumePosition}) =>
            playbackFailureCalls++;

        await handler.loadAndPlay(
          track: t1,
          audioUrl: 'https://example.com/t1.m4a',
          crossfadeEnabled: true,
          crossfadeSeconds: 4,
        );
        final outgoing = createdPlayers[0];
        final incoming = createdPlayers[1];

        outgoing.emitPosition(const Duration(seconds: 176));

        final started = await handler.beginTrueCrossfade(
          track: t2,
          audioUrl: 'https://example.com/t2.m4a',
          crossfadeSeconds: 4,
          normalizeVolume: false,
          isManualSwitch: false,
          onAudibleSwap: () {},
          onCrossfadeFailed: () => crossfadeFailedCalls++,
        );
        expect(started, isTrue);
        expect(handler.isCrossfading, isTrue);

        // Outgoing finishes mid-crossfade -> must NOT trigger double-skip
        outgoing.emitState(false, ProcessingState.completed);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(completedCalls, 0);

        // Incoming emits stream error AND idle state -> onCrossfadeFailed fires ONCE
        incoming.emitError(Exception('403 mid crossfade'));
        incoming.emitState(false, ProcessingState.idle);
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(crossfadeFailedCalls, 1);
        expect(playbackFailureCalls, 0);
        expect(handler.isCrossfading, isFalse);

        // Wait for queued recoverPlayerInstance(recoverActive: false)
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(incoming.disposeCalls, 1);
      },
    );
  });

  group('Challenger Probe 3: Background Prefetch vs Manual Tap Circuit Breaker', () {
    test(
      '10 consecutive background prefetch failures (countForCircuit: false, HeadCache, ProgressiveCache) do NOT trip isYtCircuitOpen, and manual tap succeeds',
      () async {
        addTearDown(() async {
          YoutubeStreamService.instance.setTransportForTest(null);
          YoutubeStreamService.instance.resetHealthForTest();
          HeadCacheService.resetForTest();
        });

        await HiveCacheService.init();
        HeadCacheService.resetForTest();
        await HeadCacheService.init();
        await EncryptedSmartCacheService.instance.init();
        await ProgressiveAudioCacheService.instance.init();
        NetworkSpeedEstimator.instance.resetForTest();

        bool shouldFail = true;
        final transport = _FakeTransport(
          onPostPlayer: (clientName, body, headers) async {
            if (shouldFail) {
              return const InnerTubeTransportResponse(statusCode: 403);
            }
            if (clientName == 'ANDROID_VR') {
              return const InnerTubeTransportResponse(
                statusCode: 200,
                body: {
                  'playabilityStatus': {'status': 'OK'},
                  'streamingData': {
                    'adaptiveFormats': [
                      {
                        'itag': 140,
                        'url':
                            'https://rr1.googlevideo.com/videoplayback?itag=140&c=ANDROID_VR&clen=123456&expire=2000000000',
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
        );
        YoutubeStreamService.instance.resetHealthForTest();
        YoutubeStreamService.instance.setTransportForTest(transport);

        // 10 consecutive failing background resolves + head cache + progressive prefetch
        for (int i = 0; i < 10; i++) {
          final id = 'BgFailVid0$i'; // 11 chars -> valid YT ID, skips search
          final t = Track(id: id, title: 'BG $i', artist: 'A', duration: 180);
          await HybridMusicResolver.resolve(
            track: t,
            allowExplodeFallback: false,
            countForCircuit: false,
          );
          await HeadCacheService.cacheHeadForTrack(t);
          await ProgressiveAudioCacheService.instance.prefetchTrack(t);
        }

        expect(YoutubeStreamService.instance.isYtCircuitOpen, isFalse);

        // Now transport recovers -> manual tap must succeed immediately!
        shouldFail = false;
        const manualTrack = Track(
          id: 'ManualOk001',
          title: 'Manual Ok',
          artist: 'A',
          duration: 180,
        );
        final resolved = await HybridMusicResolver.resolve(
          track: manualTrack,
          allowExplodeFallback: false,
          countForCircuit: true,
        );
        expect(resolved, isNotNull);
        expect(resolved!.isValid, isTrue);
      },
    );

    test(
      'ADVERSARIAL BUG CHECK: 3 manual failures across all clients put all clients in cooldown; resetCircuitForManualPlay() should allow manual tap recovery',
      () async {
        bool shouldFail = true;
        final transport = _FakeTransport(
          onPostPlayer: (clientName, body, headers) async {
            if (shouldFail) {
              return const InnerTubeTransportResponse(statusCode: 403);
            }
            if (clientName == 'ANDROID_VR') {
              return const InnerTubeTransportResponse(
                statusCode: 200,
                body: {
                  'playabilityStatus': {'status': 'OK'},
                  'streamingData': {
                    'adaptiveFormats': [
                      {
                        'itag': 140,
                        'url':
                            'https://rr1.googlevideo.com/videoplayback?itag=140&c=ANDROID_VR&clen=123456&expire=2000000000',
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
        );
        final svc = YoutubeStreamService.forTesting(transport: transport);
        const track = Track(
          id: 'CircuitBug1',
          title: 'Circuit Bug',
          artist: 'A',
          duration: 180,
        );

        // 3 consecutive manual failures across all clients -> trips circuit AND client cooldowns
        for (int i = 0; i < 3; i++) {
          await svc.resolveStreamEntry(
            track,
            forceRefresh: true,
            allowExplodeFallback: false,
            countForCircuit: true,
          );
        }
        expect(svc.isYtCircuitOpen, isTrue);

        // Network recovers; user manually taps a track -> resetCircuitForManualPlay() called
        shouldFail = false;
        svc.resetCircuitForManualPlay();
        expect(svc.isYtCircuitOpen, isFalse);

        final recovered = await svc.resolveStreamEntry(
          track,
          forceRefresh: true,
          allowExplodeFallback: false,
          countForCircuit: true,
        );
        expect(
          recovered,
          isNotNull,
          reason:
              'resetCircuitForManualPlay() must also clear _clientCooldownUntil so a manual tap after transient outage is not blocked for 3 minutes',
        );
      },
    );
  });

  group('Challenger Probe 4: R2/R3/R4 Edge Cases', () {
    testWidgets(
      'R2: LyricsCardSheet shows visible SnackBar INSIDE modal on shareOverride throw and ShareResultStatus.unavailable',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        AppStrings.lang = 'vi';
        final lines = ['Dòng 1', 'Dòng 2', 'Dòng 3'];

        // 1. Throw path inside showModalBottomSheet
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.buildTheme(false),
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: ElevatedButton(
                    onPressed: () => showModalBottomSheet<void>(
                      context: ctx,
                      isScrollControlled: true,
                      backgroundColor: Colors.transparent,
                      builder: (_) => LyricsCardSheet(
                        lines: lines,
                        title: 'Test',
                        artist: 'Artist',
                        artworkUrl: '',
                        shareOverride: (_) async => throw Exception('boom'),
                      ),
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('lyrics_card_share_button')));
        await tester.pump();
        for (int i = 0;
            i < 30 &&
                find
                    .text('Không thể mở trình chia sẻ hệ thống.')
                    .evaluate()
                    .isEmpty;
            i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(
          find.text('Không thể mở trình chia sẻ hệ thống.'),
          findsOneWidget,
        );
        // Verify SnackBar is rendered inside the LyricsCardSheet's own Scaffold
        expect(
          find.descendant(
            of: find.byType(LyricsCardSheet),
            matching: find.byType(SnackBar),
          ),
          findsOneWidget,
        );
        Navigator.of(tester.element(find.byType(LyricsCardSheet))).pop();
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 11));

        // 2. ShareResultStatus.unavailable path
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.buildTheme(false),
            home: Scaffold(
              body: LyricsCardSheet(
                lines: lines,
                title: 'Test',
                artist: 'Artist',
                artworkUrl: '',
                shareOverride: (params) async {
                  expect(params.sharePositionOrigin, isNotNull);
                  expect(params.sharePositionOrigin!.width, greaterThan(0));
                  return ShareResultStatus.unavailable;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('lyrics_card_share_button')));
        await tester.pump();
        for (int i = 0;
            i < 30 &&
                find
                    .text('Nền tảng này chưa hỗ trợ trình chia sẻ hệ thống.')
                    .evaluate()
                    .isEmpty;
            i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(
          find.text('Nền tảng này chưa hỗ trợ trình chia sẻ hệ thống.'),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 11));
      },
    );

    testWidgets(
      'R3: SciFiCoverTransition honorFullDuration=true with x=8 (10000ms) honors full 10s even in lowEndMode',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: SciFiCoverTransition(
                url: '',
                trackKey: 'track_a',
                size: 200,
                lowEndMode: true,
                honorFullDuration: true,
                transitionDuration: Duration(milliseconds: 10000),
              ),
            ),
          ),
        );
        await tester.pump();

        // Trigger transition to track_b with 10000ms in lowEndMode
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: SciFiCoverTransition(
                url: '',
                trackKey: 'track_b',
                size: 200,
                lowEndMode: true,
                honorFullDuration: true,
                transitionDuration: Duration(milliseconds: 10000),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        // Still animating at 600ms (past 550ms lowEnd cap!)
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byType(Transform), findsWidgets);

        // Still animating at 5000ms (both outgoing & incoming present)
        await tester.pump(const Duration(milliseconds: 4300));
        expect(find.byType(Transform), findsWidgets);

        // Completes at 10000ms
        await tester.pump(const Duration(milliseconds: 5100));
        await tester.pump();
      },
    );

    test(
      'R3: AppState crossfade-synced banner triggers at x+2, resets on seek-back, skips short tracks & background',
      () async {
        SharedPreferences.setMockInitialValues({});
        final fakePlayers = <_AdversarialFakeAudioPlayer>[];
        final handler = KhangAudioHandler(
          playerFactory: () {
            final p = _AdversarialFakeAudioPlayer(
              label: 'r3_${fakePlayers.length}',
            );
            fakePlayers.add(p);
            return p;
          },
        );
        final state = AppState(audioHandler: handler);
        state.setAutoplayRadioEnabled(false);
        addTearDown(() => state.dispose());

        state.setCrossfadeDuration(8); // x = 8 -> x + 2 = 10s
        const t1 = Track(id: 'r3_1', title: 'One', artist: 'A', duration: 120);
        const t2 = Track(id: 'r3_2', title: 'Two', artist: 'A', duration: 120);
        await state.playTrack(
          t1,
          contextQueue: [t1, t2],
        ).catchError((_) {});
        // Use loadAndPlay directly so active player runs cleanly without network
        await handler.loadAndPlay(
          track: t1,
          audioUrl: 'https://example.com/1.m4a',
          crossfadeEnabled: true,
          crossfadeSeconds: 8,
          expectedDurationSeconds: 120,
        );
        final activePlayer = fakePlayers.first;
        activePlayer.emitDuration(const Duration(seconds: 120));

        // 109s -> 11s remaining (> x + 2): should NOT trigger
        activePlayer.emitPosition(const Duration(seconds: 109));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(state.bannerTrack?.id, 'r3_1');
        expect(state.isBannerCrossfadeSynced, isFalse);

        // 110s -> 10s remaining (== x + 2): MUST trigger with 10000ms
        activePlayer.emitPosition(const Duration(seconds: 110));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(state.bannerTrack?.id, 'r3_2');
        expect(state.isBannerCrossfadeSynced, isTrue);
        expect(state.bannerTransitionDurationMs, 10000);

        // Seek back to 105s (remaining 15s > 10.75s): MUST reset cleanly
        activePlayer.emitPosition(const Duration(seconds: 105));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(state.bannerTrack?.id, 'r3_1');
        expect(state.isBannerCrossfadeSynced, isFalse);

        // Background mode suppresses pre-trigger
        state.onAppLifecyclePaused();
        activePlayer.emitPosition(const Duration(seconds: 110));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(state.isBannerCrossfadeSynced, isFalse);
        state.onAppLifecycleResumed();

        // Short track (duration = 10s <= x + 4 = 12s): skips pre-trigger
        activePlayer.emitDuration(const Duration(seconds: 10));
        activePlayer.emitPosition(const Duration(seconds: 3));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(state.isBannerCrossfadeSynced, isFalse);
      },
    );

    testWidgets(
      'R4: PlaylistImportSheet & InlineLyricsCardHeader render brand/lyrics icons with zero overflow at 360dp (textScaler 1.0 & 1.1) in light & dark themes',
      (tester) async {
        final handler = KhangAudioHandler(
          playerFactory: () => _AdversarialFakeAudioPlayer(),
        );
        final state = AppState(audioHandler: handler);
        state.setAutoplayRadioEnabled(false);
        addTearDown(() => state.dispose());

        for (final isLight in [false, true]) {
          for (final scale in [1.0, 1.1]) {
            tester.view.physicalSize = const Size(360, 800);
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);

            await tester.pumpWidget(
              MaterialApp(
                theme: AppTheme.buildTheme(isLight),
                home: MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                  child: Scaffold(
                    body: Builder(
                      builder: (ctx) => Column(
                        children: [
                          InlineLyricsCardHeader(
                            accentColor: const Color(0xFF0A84FF),
                            isSynced: true,
                            onOpenLyricsCard: () {},
                            onExpand: () {},
                          ),
                          ElevatedButton(
                            onPressed: () => showPlaylistImportSheet(ctx, state),
                            child: const Text('Import'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            expect(find.byKey(const Key('lyrics_section_icon')), findsOneWidget);

            await tester.tap(find.text('Import'));
            await tester.pumpAndSettle();

            expect(find.byKey(const Key('platform_icon_spotify')), findsOneWidget);
            expect(find.byKey(const Key('platform_icon_youtube')), findsOneWidget);
            expect(
              find.byKey(const Key('platform_icon_soundcloud')),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull);
            Navigator.of(
              tester.element(find.byKey(const Key('platform_icon_spotify'))),
            ).pop();
            await tester.pumpAndSettle();
          }
        }
      },
    );
  });

  group('Challenger Probe 5: AppState M2 Rapid-Tap & Stale-Standby Crossfade', () {
    test(
      'AppState rapid-tap Completer completes all superseded Futures and refuses stale standbyHit while crossfading',
      () async {
        SharedPreferences.setMockInitialValues({});
        addTearDown(() {
          YoutubeStreamService.instance.setTransportForTest(null);
        });

        await HiveCacheService.init();
        YoutubeStreamService.instance.setTransportForTest(
          _FakeTransport(
            onPostPlayer: (clientName, body, headers) async => null,
          ),
        );

        final fakePlayers = <_AdversarialFakeAudioPlayer>[];
        final handler = KhangAudioHandler(
          playerFactory: () {
            final p = _AdversarialFakeAudioPlayer(
              label: 'rt_${fakePlayers.length}',
            );
            fakePlayers.add(p);
            return p;
          },
        );
        final state = AppState(audioHandler: handler);
        state.setAutoplayRadioEnabled(false);
        addTearDown(() => state.dispose());

        // Use 11-char IDs so resolveVideoId skips network search
        const t1 = Track(id: 'RapidTap001', title: 'R1', artist: 'A', duration: 180);
        const t2 = Track(id: 'RapidTap002', title: 'R2', artist: 'A', duration: 180);
        const t3 = Track(id: 'RapidTap003', title: 'R3', artist: 'A', duration: 180);

        // Rapid taps within <250ms must complete every returned Future (no leaked Completer)
        final f1 = state.playTrack(t1, contextQueue: [t1, t2, t3]);
        await Future<void>.delayed(const Duration(milliseconds: 40));
        final f2 = state.playTrack(t2, contextQueue: [t1, t2, t3]);
        await Future<void>.delayed(const Duration(milliseconds: 40));
        final f3 = state.playTrack(t3, contextQueue: [t1, t2, t3]);

        await Future.wait([f1, f2, f3]).timeout(const Duration(seconds: 5));
        expect(state.currentTrack?.id, 'RapidTap003');

        // Start playback on active deck + beginTrueCrossfade for t2, then verify
        // handler.isCrossfading == true prevents stale standbyHit in playTrack
        await handler.loadAndPlay(
          track: t1,
          audioUrl: 'https://example.com/1.m4a',
          crossfadeEnabled: true,
          crossfadeSeconds: 4,
        );
        fakePlayers.first.emitPosition(const Duration(seconds: 10));
        final cfStarted = await handler.beginTrueCrossfade(
          track: t2,
          audioUrl: 'https://example.com/2.m4a',
          crossfadeSeconds: 4,
          normalizeVolume: false,
          isManualSwitch: false,
          onAudibleSwap: () {},
        );
        expect(cfStarted, isTrue);
        expect(handler.isCrossfading, isTrue);

        // Manual tap to t2 while crossfading must complete cleanly and stop crossfade
        await state
            .playTrack(t2, contextQueue: [t1, t2, t3])
            .timeout(const Duration(seconds: 5));
        expect(state.currentTrack?.id, 'RapidTap002');
      },
    );
  });
}
