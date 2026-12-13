import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/providers/app_state.dart';
import 'package:khangamnhac_mobile/services/audio_handler.dart';
import 'package:khangamnhac_mobile/services/encrypted_smart_cache_service.dart';
import 'package:khangamnhac_mobile/services/head_cache_service.dart';
import 'package:khangamnhac_mobile/services/hybrid_music_resolver.dart';
import 'package:khangamnhac_mobile/services/local_hybrid_audio_proxy.dart';
import 'package:khangamnhac_mobile/services/network_speed_estimator.dart';
import 'package:khangamnhac_mobile/services/progressive_audio_cache_service.dart';
import 'package:khangamnhac_mobile/services/youtube_stream_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' hide Playlist;

/// Valid MP4/M4A header prefix so ProgressiveAudioCacheService magic-byte
/// validation accepts downloaded test payloads.
Uint8List _makeFakeM4aPayload(int length, int seed) {
  final bytes = Uint8List(length);
  for (var i = 0; i < length; i++) {
    bytes[i] = (i + seed) & 0xFF;
  }
  if (length >= 12) {
    // ISO BMFF 'ftypM4A ' box
    bytes[0] = 0x00;
    bytes[1] = 0x00;
    bytes[2] = 0x00;
    bytes[3] = 0x18;
    bytes[4] = 0x66; // f
    bytes[5] = 0x74; // t
    bytes[6] = 0x79; // y
    bytes[7] = 0x70; // p
    bytes[8] = 0x4D; // M
    bytes[9] = 0x34; // 4
    bytes[10] = 0x41; // A
    bytes[11] = 0x20; // ' '
  }
  return bytes;
}

class _GuardedHttpClient implements HttpClient {
  final HttpClient _inner;
  _GuardedHttpClient(this._inner);

  void _ensureLoopback(Uri url) {
    final host = url.host.toLowerCase();
    if (host != '127.0.0.1' && host != 'localhost' && host != '::1') {
      throw SocketException('Blocked external host in soak test: $host');
    }
  }

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    _ensureLoopback(url);
    return _inner.openUrl(method, url);
  }

  @override
  Future<HttpClientRequest> getUrl(Uri url) {
    _ensureLoopback(url);
    return _inner.getUrl(url);
  }

  @override
  Future<HttpClientRequest> postUrl(Uri url) {
    _ensureLoopback(url);
    return _inner.postUrl(url);
  }

  @override
  Future<HttpClientRequest> open(
    String method,
    String host,
    int port,
    String path,
  ) {
    final h = host.toLowerCase();
    if (h != '127.0.0.1' && h != 'localhost' && h != '::1') {
      throw SocketException('Blocked external host in soak test: $host');
    }
    return _inner.open(method, host, port, path);
  }

  @override
  Duration? get connectionTimeout => _inner.connectionTimeout;
  @override
  set connectionTimeout(Duration? value) => _inner.connectionTimeout = value;

  @override
  Duration get idleTimeout => _inner.idleTimeout;
  @override
  set idleTimeout(Duration value) => _inner.idleTimeout = value;

  @override
  int? get maxConnectionsPerHost => _inner.maxConnectionsPerHost;
  @override
  set maxConnectionsPerHost(int? value) => _inner.maxConnectionsPerHost = value;

  @override
  bool get autoUncompress => _inner.autoUncompress;
  @override
  set autoUncompress(bool value) => _inner.autoUncompress = value;

  @override
  String? get userAgent => _inner.userAgent;
  @override
  set userAgent(String? value) => _inner.userAgent = value;

  @override
  void close({bool force = false}) => _inner.close(force: force);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _LoopbackOnlyHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return _GuardedHttpClient(super.createHttpClient(context));
  }
}

class _FakeInnerTubeTransport implements InnerTubeTransport {
  final Future<InnerTubeTransportResponse?> Function(
    String clientName,
    Map<String, dynamic> body,
    Map<String, String> headers,
  ) onPostPlayer;

  _FakeInnerTubeTransport({required this.onPostPlayer});

  @override
  Future<InnerTubeTransportResponse?> fetchWebSession(
    String url, {
    required Map<String, String> headers,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    return const InnerTubeTransportResponse(
      statusCode: 200,
      rawText: '{"VISITOR_DATA":"CgtSoakVisitorData123456"}',
      headers: {
        'set-cookie': ['YSC=soak123; Path=/; HttpOnly'],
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
    return onPostPlayer(clientName, body, headers);
  }

  @override
  Future<StreamManifest?> getExplodeManifest(
    String videoId,
    YoutubeApiClient client,
  ) async =>
      null;
}

class _SoakAudioPlayer implements AudioPlayer {
  final List<_SoakAudioPlayer> registry;
  final void Function(_SoakAudioPlayer player)? onPlayCheck;
  final bool Function(String? trackId)? shouldFailSetAudioSourceOnce;

  _SoakAudioPlayer({
    required this.registry,
    this.onPlayCheck,
    this.shouldFailSetAudioSourceOnce,
  }) {
    registry.add(this);
  }

  final StreamController<PlaybackEvent> _playbackEventCtrl =
      StreamController<PlaybackEvent>.broadcast();
  final StreamController<PlayerState> _playerStateCtrl =
      StreamController<PlayerState>.broadcast();
  final StreamController<int?> _currentIndexCtrl =
      StreamController<int?>.broadcast();
  final StreamController<Duration> _positionCtrl =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _bufferedCtrl =
      StreamController<Duration>.broadcast();
  final StreamController<Duration?> _durationCtrl =
      StreamController<Duration?>.broadcast();
  final StreamController<int?> _androidAudioSessionCtrl =
      StreamController<int?>.broadcast();

  bool _playing = false;
  ProcessingState _processingState = ProcessingState.idle;
  Duration? _duration = const Duration(seconds: 10);
  Duration _position = Duration.zero;
  Duration _buffered = Duration.zero;
  double _volume = 1.0;
  int? _currentIndex = 0;
  String? currentSourceTrackId;
  bool disposed = false;

  @override
  int? get androidAudioSessionId => null;
  @override
  Stream<int?> get androidAudioSessionIdStream =>
      _androidAudioSessionCtrl.stream;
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
  bool get playing => _playing;
  @override
  ProcessingState get processingState => _processingState;
  @override
  Duration? get duration => _duration;
  @override
  Duration get position => _position;
  @override
  Duration get bufferedPosition => _buffered;
  @override
  double get volume => _volume;
  @override
  int? get currentIndex => _currentIndex;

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
      final uri = source.uri;
      if (uri.scheme == 'file') {
        final seg = uri.pathSegments.isNotEmpty ? uri.pathSegments.last : '';
        return seg.split('.').first;
      }
      final seg = uri.pathSegments.isNotEmpty ? uri.pathSegments.last : '';
      return seg.split('.').first;
    }
    return null;
  }

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    if (disposed) throw StateError('Player disposed');
    currentSourceTrackId = _extractTrackId(source);
    if (shouldFailSetAudioSourceOnce?.call(currentSourceTrackId) ?? false) {
      _processingState = ProcessingState.idle;
      _playerStateCtrl.add(PlayerState(_playing, _processingState));
      throw PlayerException(999, 'Simulated transient source error', null);
    }
    _currentIndex = initialIndex ?? 0;
    _position = initialPosition ?? Duration.zero;
    _duration = const Duration(seconds: 10);
    _buffered = _duration!;
    _processingState = ProcessingState.ready;
    if (!disposed) {
      _durationCtrl.add(_duration);
      _bufferedCtrl.add(_buffered);
      _positionCtrl.add(_position);
      _playerStateCtrl.add(PlayerState(_playing, _processingState));
    }
    return _duration;
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume;
  }

  @override
  Future<void> setLoopMode(LoopMode mode) async {}

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    if (disposed) return;
    _position = position ?? Duration.zero;
    if (index != null) _currentIndex = index;
    _positionCtrl.add(_position);
  }

  @override
  Future<void> play() async {
    if (disposed) return;
    _playing = true;
    _processingState = ProcessingState.ready;
    onPlayCheck?.call(this);
    _playerStateCtrl.add(PlayerState(true, ProcessingState.ready));
    // Emit initial forward audio frame so beginTrueCrossfade / stall watchdogs see progress
    Future<void>.delayed(const Duration(milliseconds: 10), () {
      if (disposed || !_playing) return;
      if (_position == Duration.zero) {
        _position = const Duration(milliseconds: 50);
        _positionCtrl.add(_position);
      }
    });
  }

  @override
  Future<void> pause() async {
    if (disposed) return;
    _playing = false;
    _playerStateCtrl.add(PlayerState(false, _processingState));
  }

  @override
  Future<void> stop() async {
    if (disposed) return;
    _playing = false;
    _processingState = ProcessingState.idle;
    _playerStateCtrl.add(PlayerState(false, ProcessingState.idle));
  }

  void emitPosition(Duration pos) {
    if (disposed) return;
    _position = pos;
    _positionCtrl.add(pos);
  }

  void emitCompleted() {
    if (disposed) return;
    _playing = false;
    _processingState = ProcessingState.completed;
    _playerStateCtrl.add(PlayerState(false, ProcessingState.completed));
  }

  @override
  Future<void> dispose() async {
    if (disposed) return;
    disposed = true;
    _playing = false;
    await _playbackEventCtrl.close();
    await _playerStateCtrl.close();
    await _currentIndexCtrl.close();
    await _positionCtrl.close();
    await _bufferedCtrl.close();
    await _durationCtrl.close();
    await _androidAudioSessionCtrl.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Future<Uint8List> _readAllFromUri(Uri uri) async {
  final client = HttpClient();
  try {
    final req = await client.getUrl(uri);
    final res = await req.close();
    if (res.statusCode != HttpStatus.ok &&
        res.statusCode != HttpStatus.partialContent) {
      await res.drain<void>();
      throw HttpException('Unexpected proxy status ${res.statusCode}', uri: uri);
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in res) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  } finally {
    client.close(force: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = _LoopbackOnlyHttpOverrides();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('khang_soak_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
      return tempDir.path;
    });
    await ProgressiveAudioCacheService.instance.init();
    await HeadCacheService.init();
    await EncryptedSmartCacheService.instance.init();
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    YoutubeStreamService.instance.setTransportForTest(null);
    YoutubeStreamService.instance.resetHealthForTest();
    LocalHybridAudioProxy.instance.cancelAllExcept(null);
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NetworkSpeedEstimator.instance.resetForTest();
    YoutubeStreamService.lowEndMode = false;
    YoutubeStreamService.instance.resetHealthForTest();
    LocalHybridAudioProxy.instance.cancelAllExcept(null);
  });

  test(
    'Test A: 15 consecutive full songs played to completion with crossfade, mid-stream 403/429 refresh, stalled socket timeout recovery, and zero leaks',
    () async {
      // 15 tracks with valid 11-char YouTube IDs
      final tracks = List<Track>.generate(
        15,
        (i) => Track(
          id: 'soakTrk00${(i + 1).toString().padLeft(2, '0')}',
          title: 'Soak Song ${i + 1}',
          artist: 'Soak Artist ${i + 1}',
          duration: 10,
        ),
      );

      // 384 KB payload per track (> 256 KB initial proxy chunk, forcing multi-range requests)
      const payloadSize = 384 * 1024;
      final payloads = {
        for (var i = 0; i < tracks.length; i++)
          tracks[i].id: _makeFakeM4aPayload(payloadSize, i + 1),
      };

      var stallTriggeredOnce = false;
      var hit403MidStream = false;
      var hit429MidStream = false;

      final upstreamServer = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => upstreamServer.close(force: true));

      final stalledResponseSockets = <HttpResponse>[];
      addTearDown(() async {
        for (final r in stalledResponseSockets) {
          try {
            final sock = await r.detachSocket(writeHeaders: false);
            sock.destroy();
          } catch (_) {}
        }
      });

      upstreamServer.listen((req) async {
        final path = req.uri.path;
        final vid = req.uri.queryParameters['vid'] ?? '';
        final data = payloads[vid];
        if (data == null) {
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
          return;
        }

        final rangeHeader = req.headers.value('range') ?? 'bytes=0-';
        final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(rangeHeader);
        final start = m != null ? int.parse(m.group(1)!) : 0;
        final endParsed =
            (m != null && m.group(2) != null && m.group(2)!.isNotEmpty)
                ? int.parse(m.group(2)!)
                : null;
        final end = (endParsed ?? (data.length - 1)).clamp(start, data.length - 1);

        // Track 4 (index 3): mid-stream 403 on chunk >= 262144 for /primary
        if (path == '/primary' && vid == tracks[3].id && start >= 262144) {
          hit403MidStream = true;
          req.response.statusCode = HttpStatus.forbidden;
          await req.response.close();
          return;
        }

        // Track 7 (index 6): mid-stream 429 on chunk >= 262144 for /primary
        if (path == '/primary' && vid == tracks[6].id && start >= 262144) {
          hit429MidStream = true;
          req.response.statusCode = HttpStatus.tooManyRequests;
          await req.response.close();
          return;
        }

        // Track 10 (index 9): simulate stalled upstream socket on first chunk >= 262144
        if (path == '/primary' &&
            vid == tracks[9].id &&
            start >= 262144 &&
            !stallTriggeredOnce) {
          stallTriggeredOnce = true;
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(
            'Content-Range',
            'bytes $start-$end/${data.length}',
          );
          req.response.headers.set('Content-Length', '${end - start + 1}');
          await req.response.flush();
          stalledResponseSockets.add(req.response);
          // Intentionally hold socket open with zero body bytes until proxy's 10s inactivity timeout aborts it
          return;
        }

        req.response.statusCode =
            req.headers.value('range') != null
                ? HttpStatus.partialContent
                : HttpStatus.ok;
        if (req.headers.value('range') != null) {
          req.response.headers.set(
            'Content-Range',
            'bytes $start-$end/${data.length}',
          );
        }
        req.response.headers.set('Content-Length', '${end - start + 1}');
        req.response.add(data.sublist(start, end + 1));
        await req.response.close();
      });

      final transport = _FakeInnerTubeTransport(
        onPostPlayer: (clientName, body, headers) async {
          final vid = body['videoId'] as String;
          // After 403/429 refresh on /primary, ANDROID_VR returns /refreshed
          final useRefreshed = clientName == 'ANDROID_VR';
          final path = useRefreshed ? '/refreshed' : '/primary';
          if (clientName == 'VISIONOS' &&
              ((vid == tracks[3].id && hit403MidStream) ||
                  (vid == tracks[6].id && hit429MidStream))) {
            return const InnerTubeTransportResponse(statusCode: 403);
          }
          if (clientName == 'VISIONOS' || clientName == 'ANDROID_VR') {
            return InnerTubeTransportResponse(
              statusCode: 200,
              body: {
                'playabilityStatus': {'status': 'OK'},
                'videoDetails': {'lengthSeconds': '10'},
                'streamingData': {
                  'adaptiveFormats': [
                    {
                      'itag': 140,
                      'url':
                          'http://127.0.0.1:${upstreamServer.port}$path?vid=$vid&itag=140&c=$clientName&clen=$payloadSize&expire=2000000000',
                      'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                      'bitrate': 128000,
                      'contentLength': '$payloadSize',
                    },
                  ],
                },
              },
            );
          }
          return null;
        },
      );
      YoutubeStreamService.instance.setTransportForTest(transport);

      final createdPlayers = <_SoakAudioPlayer>[];
      var failedPlayerOnceForTrack12 = false;
      var dualDeckSameTrackViolation = false;

      void checkDualDeckInvariant(_SoakAudioPlayer _) {
        final playingDecks =
            createdPlayers.where((p) => !p.disposed && p.playing).toList();
        if (playingDecks.length >= 2) {
          final ids = playingDecks
              .map((p) => p.currentSourceTrackId)
              .whereType<String>()
              .toList();
          if (ids.length >= 2 && ids.toSet().length < ids.length) {
            dualDeckSameTrackViolation = true;
          }
        }
      }

      final handler = KhangAudioHandler(
        playerFactory: () => _SoakAudioPlayer(
          registry: createdPlayers,
          onPlayCheck: checkDualDeckInvariant,
          shouldFailSetAudioSourceOnce: (id) {
            // Simulate one PlayerException recovery on Track 12
            if (id == tracks[11].id && !failedPlayerOnceForTrack12) {
              failedPlayerOnceForTrack12 = true;
              return true;
            }
            return false;
          },
        ),
      );
      addTearDown(() async {
        await handler.dispose();
      });

      final state = AppState(audioHandler: handler);
      state.setAutoplayRadioEnabled(false);
      state.setSkipSponsorIntroEnabled(false);
      state.setCrossfadeDuration(1);
      state.setCrossfadeEnabled(true);

      final completedOrStartedTracks = <String>[];

      // Start song 1
      await state.playTrack(tracks.first, contextQueue: tracks);
      expect(state.currentTrack?.id, tracks.first.id);
      expect(state.isPlaying, isTrue);
      expect(state.isLoadingStream, isFalse);
      completedOrStartedTracks.add(tracks.first.id);

      for (var i = 0; i < tracks.length; i++) {
        final track = tracks[i];

        // Wait until Track i is active & playing cleanly (handles any recovery on Track 12)
        final deadline = DateTime.now().add(const Duration(seconds: 6));
        while (DateTime.now().isBefore(deadline)) {
          if (state.currentTrack?.id == track.id &&
              state.isPlaying &&
              !state.isLoadingStream &&
              !state.isBuffering) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        expect(state.currentTrack?.id, track.id);
        expect(state.isPlaying, isTrue);
        expect(state.isLoadingStream, isFalse);
        expect(state.isBuffering, isFalse);
        if (!completedOrStartedTracks.contains(track.id)) {
          completedOrStartedTracks.add(track.id);
        }

        // Verify hardware queue is disabled while crossfade is active
        if (i + 1 < tracks.length) {
          expect(
            handler.isTrackInHardwareQueue(tracks[i + 1].id),
            isFalse,
            reason: 'Hardware queue must stay disabled during crossfade',
          );
        }

        // Exercise real LocalHybridAudioProxy loopback HttpServer for this track
        final proxyUri = await LocalHybridAudioProxy.instance.buildStreamUri(
          streamKey: track.id,
          track: track,
          upstreamUrl:
              'http://127.0.0.1:${upstreamServer.port}/primary?vid=${track.id}&itag=140&c=VISIONOS&clen=$payloadSize&expire=2000000000',
          contentLength: payloadSize,
          mimeType: 'audio/mp4',
        );
        final streamedBytes = await _readAllFromUri(proxyUri);
        expect(
          streamedBytes,
          equals(payloads[track.id]),
          reason: 'Proxy bytes corrupted or incomplete for ${track.id}',
        );

        final activePlayer = handler.player as _SoakAudioPlayer;
        // Advance through track playback
        activePlayer.emitPosition(const Duration(seconds: 3));
        await Future<void>.delayed(const Duration(milliseconds: 20));

        if (i + 1 < tracks.length) {
          // Enter crossfade trigger window (remaining = 1.0s <= crossfadeDuration = 1s)
          activePlayer.emitPosition(const Duration(seconds: 9));
          // Wait for _executeTrueCrossfade + 1s dual-deck crossfade swap to next track
          final swapDeadline = DateTime.now().add(const Duration(seconds: 6));
          while (DateTime.now().isBefore(swapDeadline)) {
            if (state.currentTrack?.id == tracks[i + 1].id && state.isPlaying) {
              break;
            }
            await Future<void>.delayed(const Duration(milliseconds: 30));
          }
          expect(
            state.currentTrack?.id,
            tracks[i + 1].id,
            reason: 'Crossfade did not advance cleanly to track ${i + 2}',
          );
        } else {
          // Final 15th song plays cleanly to completion
          activePlayer.emitPosition(const Duration(seconds: 10));
          activePlayer.emitCompleted();
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }

      expect(completedOrStartedTracks.length, 15);
      expect(hit403MidStream, isTrue);
      expect(hit429MidStream, isTrue);
      expect(stallTriggeredOnce, isTrue);
      expect(failedPlayerOnceForTrack12, isTrue);
      expect(dualDeckSameTrackViolation, isFalse);
      expect(LocalHybridAudioProxy.instance.activeRequestCount, 0);
      expect(state.isPlaying, isFalse);
      expect(state.isLoadingStream, isFalse);
      expect(state.isBuffering, isFalse);
      expect(YoutubeStreamService.instance.isYtCircuitOpen, isFalse);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'Test B: 30 random rapid track switches with concurrent background prefetches, failure/recovery re-tap, and zero circuit lockout',
    () async {
      final playlist = List<Track>.generate(
        10,
        (i) => Track(
          id: 'rapidTrk0${(i + 1).toString().padLeft(2, '0')}',
          title: 'Rapid Song ${i + 1}',
          artist: 'Rapid Artist ${i + 1}',
          duration: 120,
        ),
      );

      const payloadSize = 128 * 1024;
      final payloads = {
        for (var i = 0; i < playlist.length; i++)
          playlist[i].id: _makeFakeM4aPayload(payloadSize, i + 50),
      };

      final upstreamServer = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => upstreamServer.close(force: true));

      upstreamServer.listen((req) async {
        final vid = req.uri.queryParameters['vid'] ?? '';
        final data = payloads[vid];
        if (data == null) {
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
          return;
        }
        final rangeHeader = req.headers.value('range') ?? 'bytes=0-';
        final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(rangeHeader);
        final start = m != null ? int.parse(m.group(1)!) : 0;
        final endParsed =
            (m != null && m.group(2) != null && m.group(2)!.isNotEmpty)
                ? int.parse(m.group(2)!)
                : null;
        final end =
            (endParsed ?? (data.length - 1)).clamp(start, data.length - 1);

        req.response.statusCode =
            req.headers.value('range') != null
                ? HttpStatus.partialContent
                : HttpStatus.ok;
        if (req.headers.value('range') != null) {
          req.response.headers.set(
            'Content-Range',
            'bytes $start-$end/${data.length}',
          );
        }
        req.response.headers.set('Content-Length', '${end - start + 1}');
        req.response.add(data.sublist(start, end + 1));
        await req.response.close();
      });

      var failTrack4Count = 0;
      const bgFailId = 'bgFail00001';
      final transport = _FakeInnerTubeTransport(
        onPostPlayer: (clientName, body, headers) async {
          final vid = body['videoId'] as String;
          // Background prefetch failures must NEVER trip global isYtCircuitOpen
          if (vid == bgFailId) {
            return const InnerTubeTransportResponse(statusCode: 403);
          }
          // Track 4 fails its very first resolution attempt, then succeeds on re-tap/retry
          if (vid == playlist[3].id && failTrack4Count < 5) {
            failTrack4Count++;
            return const InnerTubeTransportResponse(statusCode: 403);
          }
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
                      'url':
                          'http://127.0.0.1:${upstreamServer.port}/stream?vid=$vid&itag=140&c=VISIONOS&clen=$payloadSize&expire=2000000000',
                      'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                      'bitrate': 128000,
                      'contentLength': '$payloadSize',
                    },
                  ],
                },
              },
            );
          }
          return null;
        },
      );
      YoutubeStreamService.instance.setTransportForTest(transport);

      final createdPlayers = <_SoakAudioPlayer>[];
      var dualDeckSameTrackViolation = false;
      final handler = KhangAudioHandler(
        playerFactory: () => _SoakAudioPlayer(
          registry: createdPlayers,
          onPlayCheck: (_) {
            final playingDecks =
                createdPlayers.where((p) => !p.disposed && p.playing).toList();
            if (playingDecks.length >= 2) {
              final ids = playingDecks
                  .map((p) => p.currentSourceTrackId)
                  .whereType<String>()
                  .toList();
              if (ids.length >= 2 && ids.toSet().length < ids.length) {
                dualDeckSameTrackViolation = true;
              }
            }
          },
        ),
      );
      addTearDown(() async {
        await handler.dispose();
      });

      final state = AppState(audioHandler: handler);
      state.setAutoplayRadioEnabled(false);
      state.setSkipSponsorIntroEnabled(false);
      state.setCrossfadeDuration(2);
      state.setCrossfadeEnabled(true);

      // Fire 4 failing background prefetches concurrently (exceeds circuit threshold 3 if not isolated!)
      const failingPrefetchTrack = Track(
        id: bgFailId,
        title: 'Failing Background Prefetch',
        artist: 'BG',
        duration: 120,
      );
      await Future.wait([
        for (var i = 0; i < 4; i++)
          HybridMusicResolver.resolve(
            track: failingPrefetchTrack,
            countForCircuit: false,
          ),
      ]);
      expect(YoutubeStreamService.instance.isYtCircuitOpen, isFalse);

      // Execute 30 random rapid track switches across the playlist (explicitly hitting & re-tapping track 4)
      final rng = Random(42);
      final switchFutures = <Future<void>>[];
      for (var step = 0; step < 30; step++) {
        final target = switch (step) {
          3 => playlist[3], // First tap on track 4 (transient failure)
          10 => playlist[3], // Re-tap track 4 (recovered!)
          29 => playlist[8], // Deterministic penultimate track
          _ => playlist[rng.nextInt(playlist.length)],
        };
        switchFutures.add(
          state.playTrack(target, contextQueue: playlist, isManualSwitch: true),
        );
        if (step % 5 == 0) {
          // Concurrent background predictive prefetch + head cache during rapid switching
          unawaited(
            YoutubeStreamService.instance.prefetchTrackStream(
              playlist[(step + 1) % playlist.length],
            ),
          );
          unawaited(
            HeadCacheService.cacheHeadForTrack(
              playlist[(step + 2) % playlist.length],
            ),
          );
        }
        // Mix sub-250ms debounce taps and >250ms switches
        await Future<void>.delayed(Duration(milliseconds: rng.nextInt(45)));
      }

      await Future.wait(switchFutures);
      // Wait for any 250ms rapid-tap debounce + serialized handler queue to settle
      await Future<void>.delayed(const Duration(milliseconds: 450));

      // Final tap on a clean track must play cleanly
      final finalTarget = playlist[8];
      await state.playTrack(
        finalTarget,
        contextQueue: playlist,
        isManualSwitch: true,
      );
      final settleDeadline = DateTime.now().add(const Duration(seconds: 5));
      while (DateTime.now().isBefore(settleDeadline)) {
        if (state.currentTrack?.id == finalTarget.id &&
            state.isPlaying &&
            !state.isLoadingStream &&
            !state.isBuffering) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }

      expect(state.currentTrack?.id, finalTarget.id);
      expect(state.isPlaying, isTrue);
      expect(state.isLoadingStream, isFalse);
      expect(state.isBuffering, isFalse);
      expect(dualDeckSameTrackViolation, isFalse);
      expect(LocalHybridAudioProxy.instance.activeRequestCount, 0);
      expect(YoutubeStreamService.instance.isYtCircuitOpen, isFalse);

      // Verify clean proxy stream for final track too
      final finalProxyUri = await LocalHybridAudioProxy.instance.buildStreamUri(
        streamKey: finalTarget.id,
        track: finalTarget,
        upstreamUrl:
            'http://127.0.0.1:${upstreamServer.port}/stream?vid=${finalTarget.id}&itag=140&c=VISIONOS&clen=$payloadSize&expire=2000000000',
        contentLength: payloadSize,
        mimeType: 'audio/mp4',
      );
      final finalBytes = await _readAllFromUri(finalProxyUri);
      expect(finalBytes, equals(payloads[finalTarget.id]));
      expect(LocalHybridAudioProxy.instance.activeRequestCount, 0);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );

  test(
    'Test C: Tapping a track during active dual-deck crossfade (or cancelling crossfade with stale standby) never silently no-ops',
    () async {
      final track1 = const Track(
        id: 'xfdTapTrk01',
        title: 'Crossfade Outgoing',
        artist: 'Artist 1',
        duration: 120,
      );
      final track2 = const Track(
        id: 'xfdTapTrk02',
        title: 'Crossfade Incoming',
        artist: 'Artist 2',
        duration: 120,
      );
      final track3 = const Track(
        id: 'xfdTapTrk03',
        title: 'Interrupted Tap',
        artist: 'Artist 3',
        duration: 120,
      );

      const payloadSize = 96 * 1024;
      final payloads = {
        track1.id: _makeFakeM4aPayload(payloadSize, 11),
        track2.id: _makeFakeM4aPayload(payloadSize, 22),
        track3.id: _makeFakeM4aPayload(payloadSize, 33),
      };

      final upstreamServer = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => upstreamServer.close(force: true));

      upstreamServer.listen((req) async {
        final vid = req.uri.queryParameters['vid'] ?? '';
        final data = payloads[vid];
        if (data == null) {
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
          return;
        }
        final rangeHeader = req.headers.value('range') ?? 'bytes=0-';
        final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(rangeHeader);
        final start = m != null ? int.parse(m.group(1)!) : 0;
        final endParsed =
            (m != null && m.group(2) != null && m.group(2)!.isNotEmpty)
                ? int.parse(m.group(2)!)
                : null;
        final end =
            (endParsed ?? (data.length - 1)).clamp(start, data.length - 1);

        req.response.statusCode =
            req.headers.value('range') != null
                ? HttpStatus.partialContent
                : HttpStatus.ok;
        if (req.headers.value('range') != null) {
          req.response.headers.set(
            'Content-Range',
            'bytes $start-$end/${data.length}',
          );
        }
        req.response.headers.set('Content-Length', '${end - start + 1}');
        req.response.add(data.sublist(start, end + 1));
        await req.response.close();
      });

      YoutubeStreamService.instance.setTransportForTest(
        _FakeInnerTubeTransport(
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
                        'url':
                            'http://127.0.0.1:${upstreamServer.port}/stream?vid=$vid&itag=140&c=VISIONOS&clen=$payloadSize&expire=2000000000',
                        'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                        'bitrate': 128000,
                        'contentLength': '$payloadSize',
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

      // Part 1: Direct handler verification — cancelling active crossfade clears
      // standby and missing source fires onPlaybackFailureCallback('missing_audio_source')
      final directPlayers = <_SoakAudioPlayer>[];
      final directHandler = KhangAudioHandler(
        playerFactory: () => _SoakAudioPlayer(registry: directPlayers),
      );
      addTearDown(() async {
        await directHandler.dispose();
      });

      final failures = <({String trackId, String reason})>[];
      directHandler.onPlaybackFailureCallback = (track, reason, {resumePosition}) {
        failures.add((trackId: track.id, reason: reason));
      };

      final tempAudio1 = File('${tempDir.path}/xfd_direct_1.m4a');
      final tempAudio2 = File('${tempDir.path}/xfd_direct_2.m4a');
      await tempAudio1.writeAsBytes(payloads[track1.id]!, flush: true);
      await tempAudio2.writeAsBytes(payloads[track2.id]!, flush: true);

      await directHandler.loadAndPlay(
        track: track1,
        localFilePath: tempAudio1.path,
        crossfadeEnabled: true,
        crossfadeSeconds: 4,
      );
      await Future<void>.delayed(const Duration(milliseconds: 25));

      final standbyOk = await directHandler.preloadStandby(
        track: track2,
        localFilePath: tempAudio2.path,
      );
      expect(standbyOk, isTrue);

      final crossfadeStarted = await directHandler.beginTrueCrossfade(
        track: track2,
        localFilePath: tempAudio2.path,
        crossfadeSeconds: 4,
        normalizeVolume: false,
        isManualSwitch: false,
        onAudibleSwap: () {},
      );
      expect(crossfadeStarted, isTrue);
      expect(directHandler.isCrossfading, isTrue);

      // Calling loadAndPlay for track2 without a fallback source during active crossfade
      // must NOT silently no-op: _cancelActiveCrossfade clears standby and fires missing_audio_source.
      await directHandler.loadAndPlay(
        track: track2,
        crossfadeEnabled: true,
        crossfadeSeconds: 4,
      );
      expect(directHandler.isCrossfading, isFalse);
      expect(directHandler.isPlaying, isFalse);
      expect(
        failures.any((f) => f.trackId == track2.id && f.reason == 'missing_audio_source'),
        isTrue,
      );

      // Part 2: AppState integration — tapping track2 (or track3) during active crossfade
      // cancels crossfade, resolves/plays the tapped track cleanly, and leaves no stale state.
      final appPlayers = <_SoakAudioPlayer>[];
      final appHandler = KhangAudioHandler(
        playerFactory: () => _SoakAudioPlayer(registry: appPlayers),
      );
      addTearDown(() async {
        await appHandler.dispose();
      });

      final state = AppState(audioHandler: appHandler);
      state.setAutoplayRadioEnabled(false);
      state.setSkipSponsorIntroEnabled(false);
      state.setCrossfadeDuration(4);
      state.setCrossfadeEnabled(true);

      await state.playTrack(track1, contextQueue: [track1, track2, track3]);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(state.currentTrack?.id, track1.id);
      expect(state.isPlaying, isTrue);

      // Trigger active 4s crossfade into track2 via position reaching remaining <= 4s
      // (Note: _SoakAudioPlayer reports a 10s track duration, so 7s => 3s remaining <= 4s)
      (appHandler.player as _SoakAudioPlayer).emitPosition(
        const Duration(seconds: 7),
      );
      final cfDeadline = DateTime.now().add(const Duration(seconds: 3));
      while (DateTime.now().isBefore(cfDeadline) && !appHandler.isCrossfading) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(appHandler.isCrossfading, isTrue);

      // Rapidly tap track2 (incoming) then track3 mid-crossfade (forcing debounce + active crossfade cancel)
      await Future.wait([
        state.playTrack(track2, contextQueue: [track1, track2, track3], isManualSwitch: true),
        Future<void>.delayed(const Duration(milliseconds: 20)).then(
          (_) => state.playTrack(
            track3,
            contextQueue: [track1, track2, track3],
            isManualSwitch: true,
          ),
        ),
      ]);

      final doneDeadline = DateTime.now().add(const Duration(seconds: 5));
      while (DateTime.now().isBefore(doneDeadline)) {
        if (state.currentTrack?.id == track3.id &&
            state.isPlaying &&
            !state.isLoadingStream &&
            !state.isBuffering &&
            !appHandler.isCrossfading) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }

      expect(state.currentTrack?.id, track3.id);
      expect(state.isPlaying, isTrue);
      expect(state.isLoadingStream, isFalse);
      expect(state.isBuffering, isFalse);
      expect(appHandler.isCrossfading, isFalse);
      expect(LocalHybridAudioProxy.instance.activeRequestCount, 0);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );
}
