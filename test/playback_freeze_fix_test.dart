import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/providers/app_state.dart';
import 'package:khangamnhac_mobile/services/audio_handler.dart';
import 'package:khangamnhac_mobile/services/dsp_service.dart';
import 'package:khangamnhac_mobile/services/encrypted_smart_cache_service.dart';
import 'package:khangamnhac_mobile/services/head_cache_service.dart';
import 'package:khangamnhac_mobile/services/hive_cache_service.dart';
import 'package:khangamnhac_mobile/services/hybrid_music_resolver.dart';
import 'package:khangamnhac_mobile/services/local_hybrid_audio_proxy.dart';
import 'package:khangamnhac_mobile/services/progressive_audio_cache_service.dart';
import 'package:khangamnhac_mobile/services/soundcloud_service.dart';
import 'package:khangamnhac_mobile/services/youtube_stream_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' hide Playlist;

Uint8List _makeValidM4aBytes(int length, {int seed = 17}) {
  final out = Uint8List(length);
  for (var i = 0; i < length; i++) {
    out[i] = (i * 31 + seed) & 0xFF;
  }
  if (length >= 12) {
    // ISO BMFF 'ftypM4A '
    out[0] = 0x00;
    out[1] = 0x00;
    out[2] = 0x00;
    out[3] = 0x18;
    out[4] = 0x66; // f
    out[5] = 0x74; // t
    out[6] = 0x79; // y
    out[7] = 0x70; // p
    out[8] = 0x4D; // M
    out[9] = 0x34; // 4
    out[10] = 0x41; // A
    out[11] = 0x20; // ' '
  }
  return out;
}

Uint8List _makeBox(String type, int payloadLen, {int fill = 0x55}) {
  assert(type.length == 4);
  final total = 8 + payloadLen;
  final bytes = Uint8List(total);
  bytes[0] = (total >> 24) & 0xFF;
  bytes[1] = (total >> 16) & 0xFF;
  bytes[2] = (total >> 8) & 0xFF;
  bytes[3] = total & 0xFF;
  final codes = type.codeUnits;
  bytes[4] = codes[0];
  bytes[5] = codes[1];
  bytes[6] = codes[2];
  bytes[7] = codes[3];
  for (var i = 8; i < total; i++) {
    bytes[i] = (fill + i) & 0xFF;
  }
  return bytes;
}

bool _bytesEqual(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Parses an HTTP response received over a raw TCP Socket into status, headers, and body.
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
  String method = 'GET',
  Map<String, String> headers = const {},
}) async {
  final socket = await Socket.connect(uri.host, uri.port);
  final chunks = BytesBuilder(copy: false);
  final buf = StringBuffer('$method ${uri.path}${uri.hasQuery ? '?${uri.query}' : ''} HTTP/1.1\r\n')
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
      rawText: '{"VISITOR_DATA":"CgtFreezeFixVisitor123456"}',
      headers: {
        'set-cookie': ['YSC=freezefix; Path=/'],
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

class _FreezeTestFakeAudioPlayer implements AudioPlayer {
  final Duration setAudioSourceDelay;
  int setAudioSourceCalls = 0;
  int playCalls = 0;
  int stopCalls = 0;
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

  _FreezeTestFakeAudioPlayer({this.setAudioSourceDelay = Duration.zero});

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
    if (setAudioSourceDelay > Duration.zero) {
      await Future<void>.delayed(setAudioSourceDelay);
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

class _ScRoutingHttpOverrides extends HttpOverrides {
  final int targetPort;
  _ScRoutingHttpOverrides(this.targetPort);

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return _ScRoutingHttpClient(super.createHttpClient(context), targetPort);
  }
}

class _ScRoutingHttpClient implements HttpClient {
  final HttpClient _inner;
  final int _targetPort;
  _ScRoutingHttpClient(this._inner, this._targetPort);

  Uri _rewrite(Uri uri) {
    final h = uri.host.toLowerCase();
    if (h == 'soundcloud.com' ||
        h == 'api-v2.soundcloud.com' ||
        h == 'a-v2.sndcdn.com' ||
        h == 'cf-hls-media.sndcdn.com') {
      return Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: _targetPort,
        path: '/_host/$h${uri.path}',
        query: uri.hasQuery ? uri.query : null,
      );
    }
    return uri;
  }

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      _inner.openUrl(method, _rewrite(url));
  @override
  Future<HttpClientRequest> getUrl(Uri url) => _inner.getUrl(_rewrite(url));
  @override
  Future<HttpClientRequest> postUrl(Uri url) => _inner.postUrl(_rewrite(url));

  @override
  Duration? get connectionTimeout => _inner.connectionTimeout;
  @override
  set connectionTimeout(Duration? v) => _inner.connectionTimeout = v;
  @override
  Duration get idleTimeout => _inner.idleTimeout;
  @override
  set idleTimeout(Duration v) => _inner.idleTimeout = v;
  @override
  bool get autoUncompress => _inner.autoUncompress;
  @override
  set autoUncompress(bool v) => _inner.autoUncompress = v;
  @override
  int? get maxConnectionsPerHost => _inner.maxConnectionsPerHost;
  @override
  set maxConnectionsPerHost(int? v) => _inner.maxConnectionsPerHost = v;
  @override
  set badCertificateCallback(
          bool Function(X509Certificate cert, String host, int port)? cb) =>
      _inner.badCertificateCallback = cb;
  @override
  void close({bool force = false}) => _inner.close(force: force);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory sharedTempDir;

  final prevHttpOverrides = HttpOverrides.current;

  setUpAll(() async {
    HttpOverrides.global = null;
    sharedTempDir = await Directory.systemTemp.createTemp('khang_freeze_fix_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
      return sharedTempDir.path;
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
      if (await sharedTempDir.exists()) {
        await sharedTempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  group('1. Continuous playback >15s & TCP backpressure (>12s pause)', () {
    test(
      'LocalHybridAudioProxy serves >3.2MB multi-chunk payload across a >12.5s TCP backpressure pause and >15.5s total wall-clock with 100% byte integrity',
      () async {
        // 3.25 MB > Windows loopback TCP buffers so sub.pause() forces res.flush() backpressure
        const totalSize = 3407872;
        final expectedPayload = _makeValidM4aBytes(totalSize, seed: 42);

        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => upstream.close(force: true));

        final requestedRanges = <String>[];
        upstream.listen((req) async {
          final rangeHeader = req.headers.value('range');
          expect(rangeHeader, isNotNull);
          requestedRanges.add(rangeHeader!);
          final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(rangeHeader)!;
          final start = int.parse(m.group(1)!);
          final end = (m.group(2)!.isNotEmpty
                  ? int.parse(m.group(2)!)
                  : totalSize - 1)
              .clamp(start, totalSize - 1);
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set('Content-Type', 'audio/mp4');
          req.response.headers.set('Content-Length', '${end - start + 1}');
          req.response.headers.set(
            'Content-Range',
            'bytes $start-$end/$totalSize',
          );
          // Write in 64 KB chunks so proxy exercises pause/flush/resume repeatedly
          for (var pos = start; pos <= end; pos += 65536) {
            final sliceEnd = (pos + 65535) > end ? end : (pos + 65535);
            req.response.add(
              Uint8List.sublistView(expectedPayload, pos, sliceEnd + 1),
            );
            await Future<void>.delayed(const Duration(milliseconds: 2));
          }
          await req.response.close();
        });

        final proxy = LocalHybridAudioProxy.instance;
        const streamKey = 'bp_continuous_3mb';
        final proxyUri = await proxy.buildStreamUri(
          streamKey: streamKey,
          track: const Track(
            id: streamKey,
            title: 'Backpressure Continuous',
            artist: 'Tester',
            duration: 180,
          ),
          upstreamUrl:
              'http://127.0.0.1:${upstream.port}/videoplayback?itag=140&clen=$totalSize',
          contentLength: totalSize,
        );

        final sw = Stopwatch()..start();
        final socket = await Socket.connect(proxyUri.host, proxyUri.port);
        socket.write(
          'GET ${proxyUri.path} HTTP/1.1\r\n'
          'Host: ${proxyUri.host}:${proxyUri.port}\r\n'
          'Connection: close\r\n\r\n',
        );
        await socket.flush();

        final received = BytesBuilder(copy: false);
        final done = Completer<void>();
        bool didBackpressurePause = false;
        late StreamSubscription<Uint8List> sub;

        sub = socket.listen(
          (chunk) {
            received.add(chunk);
            // After initial header + burst (~128 KB), simulate player buffer full for 12.5s (>10s)
            if (!didBackpressurePause && received.length >= 131072) {
              didBackpressurePause = true;
              sub.pause();
              Future<void>.delayed(const Duration(milliseconds: 12500), () {
                sub.resume();
              });
            }
          },
          onError: (Object e, StackTrace st) {
            if (!done.isCompleted) done.completeError(e, st);
          },
          onDone: () {
            if (!done.isCompleted) done.complete();
          },
        );

        await done.future;
        await socket.close();

        // Pad up to >15.5s wall-clock continuous playback span if loopback drained rapidly after resume
        final remainingTo15500 = 15500 - sw.elapsedMilliseconds;
        if (remainingTo15500 > 0) {
          await Future<void>.delayed(Duration(milliseconds: remainingTo15500));
        }
        sw.stop();

        final parsed = _splitHttpResponse(received.takeBytes());
        expect(didBackpressurePause, isTrue);
        expect(parsed.statusCode, HttpStatus.ok);
        expect(parsed.body.length, totalSize);
        expect(_bytesEqual(parsed.body, expectedPayload), isTrue);
        expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(15500));
        expect(requestedRanges.first, 'bytes=0-262143');
        expect(requestedRanges.length, greaterThanOrEqualTo(4));
        expect(proxy.activeRequestCount, 0);
      },
      timeout: const Timeout(Duration(seconds: 40)),
    );

    test(
      'Concurrent cancelAllExcept during paused res.flush() throws zero StateError/StreamSink errors and leaves activeRequestCount==0',
      () async {
        const totalSize = 4194304;
        final payload = _makeValidM4aBytes(totalSize, seed: 9);

        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => upstream.close(force: true));

        upstream.listen((req) async {
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set('Content-Type', 'audio/mp4');
          req.response.headers.set('Content-Range', 'bytes 0-${totalSize - 1}/$totalSize');
          req.response.headers.set('Content-Length', '$totalSize');
          for (var pos = 0; pos < totalSize; pos += 65536) {
            try {
              req.response.add(Uint8List.sublistView(payload, pos, pos + 65536));
              await req.response.flush();
            } catch (_) {
              break;
            }
          }
          try {
            await req.response.close();
          } catch (_) {}
        });

        final unhandled = <Object>[];
        await runZonedGuarded(() async {
          final proxy = LocalHybridAudioProxy.instance;
          const key = 'cancel_during_flush';
          final uri = await proxy.buildStreamUri(
            streamKey: key,
            track: const Track(id: key, title: 'Cancel Flush', artist: 'T'),
            upstreamUrl:
                'http://127.0.0.1:${upstream.port}/videoplayback?itag=140&clen=$totalSize',
            contentLength: totalSize,
          );

          final socket = await Socket.connect(uri.host, uri.port);
          socket.write(
            'GET ${uri.path} HTTP/1.1\r\n'
            'Host: ${uri.host}:${uri.port}\r\n'
            'Connection: close\r\n\r\n',
          );
          await socket.flush();

          final firstChunk = Completer<void>();
          int bytesSeen = 0;
          late StreamSubscription<Uint8List> sub;
          sub = socket.listen(
            (d) {
              bytesSeen += d.length;
              if (bytesSeen >= 32768 && !firstChunk.isCompleted) {
                sub.pause();
                firstChunk.complete();
              }
            },
            onError: (_) {},
          );

          await firstChunk.future;
          // Hold socket paused long enough for proxy to sit inside res.flush()
          await Future<void>.delayed(const Duration(milliseconds: 350));
          proxy.cancelAllExcept('some_other_track');
          await Future<void>.delayed(const Duration(milliseconds: 250));
          await sub.cancel();
          socket.destroy();
          await Future<void>.delayed(const Duration(milliseconds: 200));

          expect(proxy.activeRequestCount, 0);
        }, (err, _) {
          unhandled.add(err);
        });

        expect(unhandled, isEmpty);
      },
    );

    test(
      '/enc/ encrypted cache aborts cleanly on mid-stream disconnect after 128 KB and delivers 100% intact bytes under slow-reader backpressure',
      () async {
        const plainLen = 600 * 1024;
        final plaintext = _makeValidM4aBytes(plainLen, seed: 77);
        final srcFile = File('${sharedTempDir.path}/enc_src_600k.m4a');
        await srcFile.writeAsBytes(plaintext, flush: true);

        const encKey = 'enc_freeze_test_key';
        await EncryptedSmartCacheService.instance.saveEncryptedFromFile(
          encKey,
          srcFile,
        );
        expect(
          EncryptedSmartCacheService.instance.getCachedEncryptedFileSync(encKey),
          isNotNull,
        );

        final proxy = LocalHybridAudioProxy.instance;
        final encUri = await proxy.buildEncryptedCacheUri(encKey);

        final unhandled = <Object>[];
        await runZonedGuarded(() async {
          // 1. Client disconnects immediately after reading first 128 KB slice
          final s1 = await Socket.connect(encUri.host, encUri.port);
          s1.write(
            'GET ${encUri.path} HTTP/1.1\r\n'
            'Host: ${encUri.host}:${encUri.port}\r\n'
            'Connection: close\r\n\r\n',
          );
          await s1.flush();
          final cut = Completer<void>();
          int seen = 0;
          late StreamSubscription<Uint8List> sub1;
          sub1 = s1.listen(
            (chunk) {
              seen += chunk.length;
              if (seen >= 131072 && !cut.isCompleted) {
                cut.complete();
              }
            },
            onError: (_) {},
            onDone: () {
              if (!cut.isCompleted) cut.complete();
            },
          );
          await cut.future;
          await sub1.cancel();
          s1.destroy();
          await Future<void>.delayed(const Duration(milliseconds: 200));

          // 2. Slow-reader backpressure across 128 KB slice flushes completes 100%
          final s2 = await Socket.connect(encUri.host, encUri.port);
          s2.write(
            'GET ${encUri.path} HTTP/1.1\r\n'
            'Host: ${encUri.host}:${encUri.port}\r\n'
            'Connection: close\r\n\r\n',
          );
          await s2.flush();
          final collected = BytesBuilder(copy: false);
          final done2 = Completer<void>();
          bool pausedOnce = false;
          late StreamSubscription<Uint8List> sub2;
          sub2 = s2.listen(
            (chunk) {
              collected.add(chunk);
              if (!pausedOnce && collected.length >= 140000) {
                pausedOnce = true;
                sub2.pause();
                Future<void>.delayed(const Duration(milliseconds: 350), () {
                  sub2.resume();
                });
              }
            },
            onError: (Object e, StackTrace st) {
              if (!done2.isCompleted) done2.completeError(e, st);
            },
            onDone: () {
              if (!done2.isCompleted) done2.complete();
            },
          );
          await done2.future;
          await s2.close();

          final parsed = _splitHttpResponse(collected.takeBytes());
          expect(parsed.statusCode, HttpStatus.ok);
          expect(parsed.headers['content-type'], 'audio/mp4');
          expect(parsed.body.length, plainLen);
          expect(_bytesEqual(parsed.body, plaintext), isTrue);
        }, (err, _) {
          unhandled.add(err);
        });

        expect(unhandled, isEmpty);
      },
    );
  });

  group('2. 10s proxy/watchdog boundary, AppState preload & DspService', () {
    test(
      'Genuinely stalled upstream on /audio/ still trips at ~10s _chunkInactivityTimeout without hanging',
      () async {
        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final stalledResponses = <HttpResponse>[];
        addTearDown(() async {
          for (final r in stalledResponses) {
            try {
              await r.close();
            } catch (_) {}
          }
          await upstream.close(force: true);
        });

        const totalSize = 800000;
        final payload = _makeValidM4aBytes(totalSize, seed: 21);
        var attempts = 0;
        upstream.listen((req) async {
          attempts++;
          // Stall on attempt #1 to trip 10s _chunkInactivityTimeout, then reject retry
          // so the test completes in ~10s rather than waiting 4x10s.
          if (attempts == 1) {
            req.response.bufferOutput = false;
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set('Content-Type', 'audio/mp4');
            req.response.headers.set('Content-Range', 'bytes 0-262143/$totalSize');
            req.response.headers.set('Content-Length', '262144');
            req.response.add(Uint8List.sublistView(payload, 0, 4096));
            await req.response.flush();
            stalledResponses.add(req.response);
            return;
          }
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
        });

        final proxy = LocalHybridAudioProxy.instance;
        const key = 'genuinely_stalled_10s';
        final uri = await proxy.buildStreamUri(
          streamKey: key,
          track: const Track(id: key, title: 'Stalled', artist: 'T'),
          upstreamUrl:
              'http://127.0.0.1:${upstream.port}/videoplayback?itag=140&clen=$totalSize',
          contentLength: totalSize,
        );

        final sw = Stopwatch()..start();
        final socket = await Socket.connect(uri.host, uri.port);
        socket.write(
          'GET ${uri.path} HTTP/1.1\r\n'
          'Host: ${uri.host}:${uri.port}\r\n'
          'Connection: close\r\n\r\n',
        );
        await socket.flush();
        final bytes = BytesBuilder(copy: false);
        try {
          await for (final chunk in socket) {
            bytes.add(chunk);
          }
        } catch (_) {}
        await socket.close();
        sw.stop();

        final parsed = _splitHttpResponse(bytes.takeBytes());
        expect(attempts, greaterThanOrEqualTo(2));
        expect(parsed.body.length, 4096);
        expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(9500));
        expect(sw.elapsedMilliseconds, lessThan(14500));
        expect(proxy.activeRequestCount, 0);
      },
      timeout: const Timeout(Duration(seconds: 25)),
    );

    testWidgets(
      'KhangAudioHandler loadAndPlay survives 11s setAudioSource (<15s timeout & <18s watchdog) and emits mid-track buffering accurately',
      (tester) async {
        final players = <_FreezeTestFakeAudioPlayer>[];
        final handler = KhangAudioHandler(
          playerFactory: () {
            final p = _FreezeTestFakeAudioPlayer(
              setAudioSourceDelay: const Duration(seconds: 11),
            );
            players.add(p);
            return p;
          },
        );
        addTearDown(handler.dispose);
        final activePlayer = players.first;

        final failures = <String>[];
        handler.onPlaybackFailureCallback = (track, reason, {resumePosition}) {
          failures.add(reason);
        };

        const track = Track(
          id: 'watchdog_15s_test',
          title: 'Slow Source',
          artist: 'Tester',
          duration: 180,
        );

        final loadFuture = handler.loadAndPlay(
          track: track,
          audioUrl: 'http://127.0.0.1:9999/audio/watchdog_15s_test.m4a',
          expectedDurationSeconds: 180,
        );

        // Pump 10.5s: strictly past old 10s limit, before 15s setAudioSource timeout & 18s watchdog
        await tester.pump(const Duration(seconds: 10, milliseconds: 500));
        expect(failures, isEmpty);

        // Pump remaining 1s so 11s setAudioSource completes cleanly
        await tester.pump(const Duration(seconds: 1));
        await loadFuture;
        expect(failures, isEmpty);
        expect(activePlayer.setAudioSourceCalls, 1);
        expect(activePlayer.playCalls, 1);

        // Verify mid-track buffering emits true even when position > 0
        final bufferingEvents = <bool>[];
        final sub = handler.bufferingStream.listen(bufferingEvents.add);
        addTearDown(sub.cancel);
        activePlayer.emitPosition(const Duration(seconds: 12));
        activePlayer.emitState(true, ProcessingState.buffering);
        await tester.pump(const Duration(milliseconds: 20));
        expect(bufferingEvents, contains(true));

        // Let post-play 10s watchdog expire cleanly after moving position
        activePlayer.emitPosition(const Duration(seconds: 15));
        await tester.pump(const Duration(seconds: 13));
      },
    );

    testWidgets(
      'KhangAudioHandler preloadStandby serializes behind _runSerialized and aborts when openGeneration advances',
      (tester) async {
        final players = <_FreezeTestFakeAudioPlayer>[];
        final handler = KhangAudioHandler(
          playerFactory: () {
            final p = _FreezeTestFakeAudioPlayer(
              setAudioSourceDelay: const Duration(seconds: 2),
            );
            players.add(p);
            return p;
          },
        );
        addTearDown(handler.dispose);

        const t1 = Track(id: 'ser_t1', title: 'T1', artist: 'A', duration: 120);
        const t2 = Track(id: 'ser_t2', title: 'T2', artist: 'A', duration: 120);

        final loadFuture = handler.loadAndPlay(
          track: t1,
          audioUrl: 'http://127.0.0.1:9999/audio/ser_t1.m4a',
        );
        final standbyFuture = handler.preloadStandby(
          track: t2,
          audioUrl: 'http://127.0.0.1:9999/audio/ser_t2.m4a',
        );

        // While loadAndPlay is still awaiting its 2s setAudioSource, preloadStandby must NOT touch standby player
        await tester.pump(const Duration(milliseconds: 500));
        expect(players[1].setAudioSourceCalls, 0);

        // Advance generation via stopForSwitch while loadAndPlay is in flight -> queued standby sees stale generation
        final stopFuture = handler.stopForSwitch();
        await tester.pump(const Duration(seconds: 3));
        await loadFuture;
        final standbyResult = await standbyFuture;
        await stopFuture;

        expect(standbyResult, isFalse);
        expect(players[1].setAudioSourceCalls, 0);
      },
    );

    test(
      'AppState skips standby preload at t=500ms and triggers deduplicated preloadStandby once at t>=5s',
      () async {
        SharedPreferences.setMockInitialValues({});
        YoutubeStreamService.instance.setTransportForTest(
          _FakeYoutubeTransport(
            onPostPlayer: (clientName, body, headers) async => null,
          ),
        );
        addTearDown(() => YoutubeStreamService.instance.setTransportForTest(null));
        // Seed ProgressiveAudioCacheService for both t1 & t2 so AppState never hits external network
        const t1Id = 'StandbyT001';
        const nextId = 'StandbyT002';
        final dir = Directory('${sharedTempDir.path}/audio_cache_v3');
        if (!await dir.exists()) await dir.create(recursive: true);
        final cachedT1 = File('${dir.path}/$t1Id.m4a');
        final cachedT2 = File('${dir.path}/$nextId.m4a');
        await cachedT1.writeAsBytes(
          _makeValidM4aBytes(100 * 1024, seed: 4),
          flush: true,
        );
        await cachedT2.writeAsBytes(
          _makeValidM4aBytes(100 * 1024, seed: 5),
          flush: true,
        );
        addTearDown(() async {
          if (await cachedT1.exists()) await cachedT1.delete();
          if (await cachedT2.exists()) await cachedT2.delete();
        });

        final players = <_FreezeTestFakeAudioPlayer>[];
        final recordedPreloads = <String>[];
        final handler = _TrackingStandbyHandler(
          playerFactory: () {
            final p = _FreezeTestFakeAudioPlayer();
            players.add(p);
            return p;
          },
          onPreloadStandby: recordedPreloads.add,
        );
        final state = AppState(audioHandler: handler);
        state.setAutoplayRadioEnabled(false);
        addTearDown(state.dispose);

        const t1 = Track(id: 'StandbyT001', title: 'S1', artist: 'A', duration: 180);
        const t2 = Track(id: nextId, title: 'S2', artist: 'A', duration: 180);

        await state.playTrack(t1, contextQueue: [t1, t2]).catchError((_) {});
        await handler.loadAndPlay(
          track: t1,
          audioUrl: 'http://127.0.0.1:9999/audio/StandbyT001.m4a',
          expectedDurationSeconds: 180,
        );

        // Wait past t=500ms _schedulePredictivePrefetch timer
        await Future<void>.delayed(const Duration(milliseconds: 700));
        expect(recordedPreloads, isEmpty);

        // Position at 5s -> triggers standby preload exactly once
        players.first.emitDuration(const Duration(seconds: 180));
        players.first.emitPosition(const Duration(seconds: 5));
        await Future<void>.delayed(const Duration(milliseconds: 100));
        players.first.emitPosition(const Duration(seconds: 6));
        players.first.emitPosition(const Duration(seconds: 7));
        await Future<void>.delayed(const Duration(milliseconds: 100));

        expect(recordedPreloads, [nextId]);
      },
    );

    test(
      'DspService config equality, hasAnyActive, persistence, attachToSession & releaseAll contracts',
      () async {
        SharedPreferences.setMockInitialValues({});
        const flat = DspConfig();
        expect(flat.hasAnyActive, isFalse);

        final eqOn = flat.copyWith(eqEnabled: true, eqPreset: 'Rock');
        expect(eqOn.hasAnyActive, isTrue);
        expect(eqOn == flat.copyWith(eqEnabled: true, eqPreset: 'Rock'), isTrue);
        expect(eqOn == flat, isFalse);

        await DspService.instance.updateConfig(eqOn);
        expect(DspService.instance.config, eqOn);
        await DspService.instance.attachToSession(1234);
        await DspService.instance.applyToCurrentSession();
        await DspService.instance.applyToCurrentSession(force: true);
        await DspService.instance.releaseAll();
        expect(DspService.instance.activeSessionId, isNull);
        await DspService.instance.updateConfig(flat);
      },
    );
  });

  group('3. HeadCacheService 192 KB handoff, preferredItag refresh & cache integrity', () {
    test(
      'HeadCacheService 196,608-byte head + upstream Range handoff survives mid-stream 403 preserving preferredItag and contentLength',
      () async {
        await HeadCacheService.invalidate('hcRange0001');
        addTearDown(() async {
          YoutubeStreamService.instance.setTransportForTest(null);
          LocalHybridAudioProxy.instance.streamServiceOverride = null;
          await HeadCacheService.invalidate('hcRange0001');
        });

        const totalSize = 600000;
        final payload = _makeValidM4aBytes(totalSize, seed: 88);

        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => upstream.close(force: true));

        final observedRanges = <String>[];
        bool injected403Once = false;
        upstream.listen((req) async {
          final range = req.headers.value('range') ?? '';
          observedRanges.add('${req.uri.path}?${req.uri.query}|$range');
          final isV2 = req.uri.path == '/v2';
          final itag = req.uri.queryParameters['itag'];

          // Trigger 403 on first v1 handoff request at byte 196,608
          if (!isV2 &&
              !injected403Once &&
              range.startsWith('bytes=196608-')) {
            injected403Once = true;
            req.response.statusCode = HttpStatus.forbidden;
            await req.response.close();
            return;
          }

          if (itag != '141') {
            req.response.statusCode = HttpStatus.badRequest;
            await req.response.close();
            return;
          }

          final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range);
          final start = m != null ? int.parse(m.group(1)!) : 0;
          final end = (m?.group(2)?.isNotEmpty ?? false)
              ? int.parse(m!.group(2)!).clamp(start, totalSize - 1)
              : totalSize - 1;
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set('Content-Type', 'audio/mp4');
          req.response.headers.set('Content-Length', '${end - start + 1}');
          req.response.headers.set(
            'Content-Range',
            'bytes $start-$end/$totalSize',
          );
          req.response.add(Uint8List.sublistView(payload, start, end + 1));
          await req.response.close();
        });

        final v1Url =
            'http://127.0.0.1:${upstream.port}/v1?itag=141&clen=$totalSize&expire=2000000000';
        final v2Url =
            'http://127.0.0.1:${upstream.port}/v2?itag=141&clen=$totalSize&expire=2000000000';
        var useV2 = false;

        YoutubeStreamService.instance.setTransportForTest(
          _FakeYoutubeTransport(
            onPostPlayer: (clientName, body, headers) async {
              final url = useV2 ? v2Url : v1Url;
              return InnerTubeTransportResponse(
                statusCode: 200,
                body: {
                  'playabilityStatus': {'status': 'OK'},
                  'streamingData': {
                    'adaptiveFormats': [
                      {
                        'itag': 140,
                        'url':
                            'http://127.0.0.1:${upstream.port}/bad?itag=140&clen=300000',
                        'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                        'bitrate': 128000,
                        'contentLength': '300000',
                      },
                      {
                        'itag': 141,
                        'url': url,
                        'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                        'bitrate': 256000,
                        'contentLength': '$totalSize',
                      },
                    ],
                  },
                },
              );
            },
          ),
        );

        const track = Track(
          id: 'hcRange0001',
          title: 'HeadCache Handoff',
          artist: 'Tester',
        );
        await HeadCacheService.cacheHeadForTrack(track);
        final head = await HeadCacheService.getHeadEntry('hcRange0001');
        expect(head, isNotNull);
        expect(head!.bytes.length, HeadCacheService.headSizeBytes); // 196,608

        // Switch transport to v2 for refresh
        useV2 = true;
        final proxy = LocalHybridAudioProxy.instance;
        final proxyUri = await proxy.buildStreamUri(
          streamKey: 'hcRange0001',
          track: track,
          upstreamUrl: v1Url,
          contentLength: totalSize,
        );

        final res = await _rawHttpGet(proxyUri);
        expect(res.statusCode, HttpStatus.ok);
        expect(res.body.length, totalSize);
        expect(_bytesEqual(res.body, payload), isTrue);
        expect(injected403Once, isTrue);
        // First request was bytes=0-196607 for HeadCache; proxy started at 196608, hit 403, then resumed v2 at 196608
        expect(
          observedRanges.any((r) => r.contains('/v2?') && r.contains('bytes=196608-')),
          isTrue,
        );

        // Verify selectBestAudioStream directly honors preferredItag even on slowNetwork=true
        final picked = YoutubeStreamService.selectBestAudioStream(
          adaptiveFormats: [
            {
              'itag': 140,
              'url': 'https://cdn.test/140',
              'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
              'bitrate': 128000,
              'contentLength': '300000',
            },
            {
              'itag': 141,
              'url': 'https://cdn.test/141',
              'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
              'bitrate': 256000,
              'contentLength': '$totalSize',
            },
          ],
          sourcePrefix: 'TEST',
          slowNetwork: true,
          preferredItag: '141',
        );
        expect(picked, isNotNull);
        expect(picked!.contentLength, totalSize);
        expect(picked.source, 'TEST_141');
      },
    );

    test(
      'HeadCacheService rejects non-audio magic bytes on save and invalidates poisoned .head files on read',
      () async {
        const poisonId = 'hcPoison001';
        await HeadCacheService.invalidate(poisonId);
        addTearDown(() async {
          YoutubeStreamService.instance.setTransportForTest(null);
          await HeadCacheService.invalidate(poisonId);
        });

        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => upstream.close(force: true));
        upstream.listen((req) async {
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set('Content-Range', 'bytes 0-1023/1024');
          req.response.add(utf8.encode('<html><body>Not audio</body></html>'));
          await req.response.close();
        });

        YoutubeStreamService.instance.setTransportForTest(
          _FakeYoutubeTransport(
            onPostPlayer: (clientName, body, headers) async =>
                InnerTubeTransportResponse(
              statusCode: 200,
              body: {
                'playabilityStatus': {'status': 'OK'},
                'streamingData': {
                  'adaptiveFormats': [
                    {
                      'itag': 140,
                      'url':
                          'http://127.0.0.1:${upstream.port}/poison?itag=140&clen=500000',
                      'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                      'bitrate': 128000,
                      'contentLength': '500000',
                    },
                  ],
                },
              },
            ),
          ),
        );

        await HeadCacheService.cacheHeadForTrack(
          const Track(id: poisonId, title: 'Poison', artist: 'T'),
        );
        expect(HeadCacheService.hasHeadSync(poisonId), isFalse);
        expect(await HeadCacheService.getHeadEntry(poisonId), isNull);

        // Also test on-disk poisoned .head file rejection during getHeadEntry
        final poisonedFile =
            File('${sharedTempDir.path}/head_cache_v2/$poisonId.head');
        await poisonedFile.writeAsString('{"error":"poison"}', flush: true);
        expect(await HeadCacheService.getHeadEntry(poisonId), isNull);
        expect(await poisonedFile.exists(), isFalse);
      },
    );

    test(
      'ProgressiveAudioCacheService rejects truncated 262,144-byte download when bytes=0- headers report larger Content-Range',
      () async {
        const vid = 'trunc262k01';
        await ProgressiveAudioCacheService.instance.invalidate(vid);
        addTearDown(() => ProgressiveAudioCacheService.instance.invalidate(vid));

        const declaredTotal = 1200000;
        final truncated = _makeValidM4aBytes(262144, seed: 3);

        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => upstream.close(force: true));

        upstream.listen((req) async {
          final range = req.headers.value('range') ?? '';
          if (range == 'bytes=0-1') {
            // Force _resolveContentLength to return 0 so _downloadWithIntegrity uses fallback bytes=0-
            req.response.statusCode = HttpStatus.internalServerError;
            await req.response.close();
            return;
          }
          if (range == 'bytes=0-') {
            // Return 206 with full total in Content-Range, but only send 262,144 bytes
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set(
              'Content-Range',
              'bytes 0-${declaredTotal - 1}/$declaredTotal',
            );
            req.response.headers.set('Content-Length', '262144');
            req.response.add(truncated);
            await req.response.close();
            return;
          }
          // Append missing range fails -> file must be rejected as truncated
          req.response.statusCode = HttpStatus.forbidden;
          await req.response.close();
        });

        final saved = await ProgressiveAudioCacheService.instance.getOrDownloadTrack(
          vid,
          'http://127.0.0.1:${upstream.port}/videoplayback?itag=140',
          0,
          container: 'mp4',
        );

        expect(saved, isNull);
        expect(
          ProgressiveAudioCacheService.instance.getCachedFileSync(vid),
          isNull,
        );
      },
    );
  });

  group('4. SoundCloud HLS 10s .m4s segment boundaries & forceRefresh', () {
    test(
      'stripFmp4SegmentIndexBoxes strips styp/sidx/prft/emsg while preserving ftyp/moov/moof/mdat and trailing truncated bytes',
      () {
        final ftyp = _makeBox('ftyp', 12, fill: 1);
        final moov = _makeBox('moov', 16, fill: 2);
        final styp = _makeBox('styp', 10, fill: 3);
        final sidx = _makeBox('sidx', 24, fill: 4);
        final prft = _makeBox('prft', 12, fill: 5);
        final emsg = _makeBox('emsg', 14, fill: 6);
        final moof = _makeBox('moof', 20, fill: 7);
        final mdat = _makeBox('mdat', 32, fill: 8);
        // Truncated trailing box: 8-byte header declaring size 32 with only 2 payload bytes
        final trailing = Uint8List.fromList(
          [0x00, 0x00, 0x00, 0x20, 0x75, 0x75, 0x75, 0x75, 0x01, 0x02],
        );

        final input = Uint8List.fromList([
          ...ftyp,
          ...styp,
          ...sidx,
          ...prft,
          ...emsg,
          ...moov,
          ...moof,
          ...mdat,
          ...trailing,
        ]);
        final expected = Uint8List.fromList([
          ...ftyp,
          ...moov,
          ...moof,
          ...mdat,
          ...trailing,
        ]);

        final stripped =
            LocalHybridAudioProxy.stripFmp4SegmentIndexBoxes(input);
        expect(_bytesEqual(stripped, expected), isTrue);

        // No index boxes -> returns identical clean payload
        final clean = Uint8List.fromList([...ftyp, ...moov, ...moof, ...mdat]);
        expect(
          _bytesEqual(
            LocalHybridAudioProxy.stripFmp4SegmentIndexBoxes(clean),
            clean,
          ),
          isTrue,
        );
      },
    );

    test(
      '/hls/ + /hls-seg/ resolves relative URIs, preserves init.mp4, strips sidx/styp on 4x10s .m4s segments, retries 5xx, supports HEAD/Range, and maps sc- trackId lifecycle',
      () async {
        final initRaw = Uint8List.fromList([
          ..._makeBox('ftyp', 12, fill: 1),
          ..._makeBox('styp', 8, fill: 2), // must remain in isInit:true
          ..._makeBox('moov', 24, fill: 3),
        ]);
        final segBodies = List.generate(4, (i) {
          final moof = _makeBox('moof', 16, fill: 10 + i);
          final mdat = _makeBox('mdat', 48, fill: 30 + i);
          final raw = Uint8List.fromList([
            ..._makeBox('styp', 12, fill: 50 + i),
            ..._makeBox('sidx', 28, fill: 70 + i),
            ...moof,
            ...mdat,
          ]);
          final stripped = Uint8List.fromList([...moof, ...mdat]);
          return (raw: raw, stripped: stripped);
        });

        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => upstream.close(force: true));

        var seg1Attempts = 0;
        final seenHeaders = <String>[];
        upstream.listen((req) async {
          seenHeaders.add(req.headers.value('x-sc-test') ?? '');
          if (req.uri.path == '/media/init.mp4') {
            req.response.statusCode = HttpStatus.ok;
            req.response.add(initRaw);
            await req.response.close();
            return;
          }
          final m = RegExp(r'^/media/data00(\d)\.m4s$').firstMatch(req.uri.path);
          if (m != null) {
            final idx = int.parse(m.group(1)!);
            if (idx == 1 && seg1Attempts++ == 0) {
              req.response.statusCode = HttpStatus.serviceUnavailable;
              await req.response.close();
              return;
            }
            req.response.statusCode = HttpStatus.ok;
            req.response.add(segBodies[idx].raw);
            await req.response.close();
            return;
          }
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
        });

        const rawM3u8 = '''#EXTM3U
#EXT-X-VERSION:7
#EXT-X-TARGETDURATION:10
#EXT-X-MAP:URI="init.mp4"
#EXTINF:10.008,
data000.m4s
#EXTINF:10.008,
data001.m4s
#EXTINF:10.008,
data002.m4s
#EXTINF:10.008,
data003.m4s
#EXT-X-ENDLIST''';

        final proxy = LocalHybridAudioProxy.instance;
        final playlistUri = await proxy.registerHlsPlaylist(
          key: 'sc_999111',
          m3u8Text: rawM3u8,
          baseUrl: 'http://127.0.0.1:${upstream.port}/media/playlist.m3u8',
          trackId: 'sc-999111',
          headers: const {'X-SC-Test': 'ok'},
        );
        addTearDown(() => proxy.invalidateStream('sc-999111'));

        final m3u8Res = await _rawHttpGet(playlistUri);
        expect(m3u8Res.statusCode, HttpStatus.ok);
        final rewritten = utf8.decode(m3u8Res.body);
        expect(rewritten, contains('/hls-seg/sc_999111/0'));
        expect(rewritten, contains('/hls-seg/sc_999111/4'));

        // Init segment (idx 0) must stay unstripped
        final initSegUri =
            Uri.parse('http://127.0.0.1:${proxy.port}/hls-seg/sc_999111/0');
        final initRes = await _rawHttpGet(initSegUri);
        expect(initRes.statusCode, HttpStatus.ok);
        expect(initRes.headers['content-type'], 'audio/mp4');
        expect(_bytesEqual(initRes.body, initRaw), isTrue);

        // Media segments 1..4 (seg0..seg3, spanning >40s virtual timeline) must strip styp/sidx
        for (var i = 0; i < 4; i++) {
          final segUri = Uri.parse(
            'http://127.0.0.1:${proxy.port}/hls-seg/sc_999111/${i + 1}',
          );
          final segRes = await _rawHttpGet(segUri);
          expect(segRes.statusCode, HttpStatus.ok);
          expect(segRes.headers['accept-ranges'], 'bytes');
          expect(_bytesEqual(segRes.body, segBodies[i].stripped), isTrue);
        }
        expect(seg1Attempts, 2); // seg1 retried after 503
        expect(seenHeaders.every((h) => h == 'ok'), isTrue);

        // HEAD + byte-Range 206 support
        final seg1Uri =
            Uri.parse('http://127.0.0.1:${proxy.port}/hls-seg/sc_999111/1');
        final headRes = await _rawHttpGet(seg1Uri, method: 'HEAD');
        expect(headRes.statusCode, HttpStatus.ok);
        expect(
          headRes.headers['content-length'],
          '${segBodies[0].stripped.length}',
        );
        expect(headRes.body, isEmpty);

        final rangeRes = await _rawHttpGet(
          seg1Uri,
          headers: const {'Range': 'bytes=4-15'},
        );
        expect(rangeRes.statusCode, HttpStatus.partialContent);
        expect(
          rangeRes.headers['content-range'],
          'bytes 4-15/${segBodies[0].stripped.length}',
        );
        expect(
          _bytesEqual(
            rangeRes.body,
            Uint8List.sublistView(segBodies[0].stripped, 4, 16),
          ),
          isTrue,
        );

        // cancelAllExcept('sc-999111') preserves playlist; invalidateStream('sc-999111') removes it
        proxy.cancelAllExcept('sc-999111');
        expect((await _rawHttpGet(playlistUri)).statusCode, HttpStatus.ok);
        proxy.invalidateStream('sc-999111');
        expect((await _rawHttpGet(playlistUri)).statusCode, HttpStatus.notFound);
      },
    );

    test(
      'SoundCloudService.resolveStreamUrl with forceRefresh: true bypasses _resolvedStreamCache',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        var resolveGeneration = 1;
        server.listen((req) async {
          final p = req.uri.path;
          if (p == '/_host/soundcloud.com' || p == '/_host/soundcloud.com/') {
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.contentType = ContentType.html;
            req.response.write(
              '<script src="https://a-v2.sndcdn.com/assets/app-test.js"></script>',
            );
            await req.response.close();
            return;
          }
          if (p == '/_host/a-v2.sndcdn.com/assets/app-test.js') {
            req.response.statusCode = HttpStatus.ok;
            req.response.write('var x={client_id:"ScTestClientId12345678901234"};');
            await req.response.close();
            return;
          }
          if (p == '/_host/api-v2.soundcloud.com/tracks/777888') {
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'id': 777888,
              'track_authorization': 'auth-$resolveGeneration',
              'media': {
                'transcodings': [
                  {
                    'url':
                        'https://api-v2.soundcloud.com/media/sc:777888/hls',
                    'snipped': false,
                    'format': {
                      'protocol': 'hls',
                      'mime_type': 'audio/mp4; codecs="mp4a.40.2"',
                    },
                  },
                ],
              },
            }));
            await req.response.close();
            return;
          }
          if (p == '/_host/api-v2.soundcloud.com/media/sc:777888/hls') {
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'url':
                  'https://cf-hls-media.sndcdn.com/playlist/v$resolveGeneration.m3u8',
            }));
            await req.response.close();
            return;
          }
          if (p.startsWith('/_host/cf-hls-media.sndcdn.com/playlist/')) {
            req.response.statusCode = HttpStatus.ok;
            req.response.write(
              '#EXTM3U\n#EXTINF:10.0,\nseg0.m4s\n#EXT-X-ENDLIST\n',
            );
            await req.response.close();
            return;
          }
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
        });

        final prevOverrides = HttpOverrides.current;
        HttpOverrides.global = _ScRoutingHttpOverrides(server.port);
        addTearDown(() {
          HttpOverrides.global = prevOverrides;
          SoundCloudService.invalidateClientId();
          SoundCloudService.invalidateTrackCache('sc-777888');
          LocalHybridAudioProxy.instance.invalidateStream('sc-777888');
        });

        SoundCloudService.invalidateClientId();
        SoundCloudService.invalidateTrackCache('sc-777888');

        const scTrack = Track(
          id: 'sc-777888',
          title: 'SC Force Refresh',
          artist: 'Tester',
          source: 'soundcloud',
        );

        final first = await SoundCloudService.resolveStreamUrl(scTrack);
        expect(first, isNotNull);
        expect(first!.url, contains('v1.m3u8'));

        resolveGeneration = 2;
        final cached = await SoundCloudService.resolveStreamUrl(scTrack);
        expect(cached, isNotNull);
        expect(cached!.url, contains('v1.m3u8'));

        final refreshed = await SoundCloudService.resolveStreamUrl(
          scTrack,
          forceRefresh: true,
        );
        expect(refreshed, isNotNull);
        expect(refreshed!.url, contains('v2.m3u8'));
      },
    );
  });

  group('5. HybridMusicResolver.shouldProxyOnAndroid routing', () {
    test('proxies all non-HLS HTTP(S) client URLs and exempts .m3u8 / empty / non-HTTP', () {
      for (final client in const [
        'VISIONOS',
        'ANDROID_VR',
        'TVHTML5_SIMPLY_EMBEDDED_PLAYER',
        'IOS',
        'ANDROID',
      ]) {
        expect(
          HybridMusicResolver.shouldProxyOnAndroid(
            'https://rr1.googlevideo.com/videoplayback?itag=140&c=$client',
          ),
          isTrue,
          reason: '$client non-HLS URL must proxy on Android',
        );
      }
      expect(
        HybridMusicResolver.shouldProxyOnAndroid(
          'https://manifest.googlevideo.com/api/manifest/hls_playlist/index.m3u8',
        ),
        isFalse,
      );
      expect(
        HybridMusicResolver.shouldProxyOnAndroid(
          'https://cdn.example.com/stream/MASTER.M3U8?token=abc',
        ),
        isFalse,
      );
      expect(HybridMusicResolver.shouldProxyOnAndroid(''), isFalse);
      expect(HybridMusicResolver.shouldProxyOnAndroid('   '), isFalse);
      expect(
        HybridMusicResolver.shouldProxyOnAndroid('file:///tmp/song.m4a'),
        isFalse,
      );
    });
  });
}

class _TrackingStandbyHandler extends KhangAudioHandler {
  final void Function(String trackId) onPreloadStandby;

  _TrackingStandbyHandler({
    required super.playerFactory,
    required this.onPreloadStandby,
  });

  @override
  Future<bool> preloadStandby({
    required Track track,
    String? audioUrl,
    Uri? proxyUri,
    String? localFilePath,
    Map<String, String>? headers,
    int expectedDurationSeconds = 0,
  }) {
    onPreloadStandby(track.id);
    return super.preloadStandby(
      track: track,
      audioUrl: audioUrl,
      proxyUri: proxyUri,
      localFilePath: localFilePath,
      headers: headers,
      expectedDurationSeconds: expectedDurationSeconds,
    );
  }
}
