import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/providers/app_state.dart';
import 'package:khangamnhac_mobile/services/audio_handler.dart';
import 'package:khangamnhac_mobile/services/backup_stream_service.dart';
import 'package:khangamnhac_mobile/services/encrypted_smart_cache_service.dart';
import 'package:khangamnhac_mobile/services/head_cache_service.dart';
import 'package:khangamnhac_mobile/services/hive_cache_service.dart';
import 'package:khangamnhac_mobile/services/local_hybrid_audio_proxy.dart';
import 'package:khangamnhac_mobile/services/network_speed_estimator.dart';
import 'package:khangamnhac_mobile/services/progressive_audio_cache_service.dart';
import 'package:khangamnhac_mobile/services/soundcloud_service.dart';
import 'package:khangamnhac_mobile/services/youtube_stream_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' hide Playlist;

class _E2eYoutubeTransport implements InnerTubeTransport {
  final Future<InnerTubeTransportResponse?> Function(
    String clientName,
    Map<String, dynamic> body,
  ) onPostPlayer;

  _E2eYoutubeTransport({required this.onPostPlayer});

  @override
  Future<InnerTubeTransportResponse?> fetchWebSession(
    String url, {
    required Map<String, String> headers,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    return const InnerTubeTransportResponse(
      statusCode: 200,
      rawText: '{"VISITOR_DATA":"CgtE2eVisitor12345678"}',
      headers: {
        'set-cookie': ['YSC=e2etest; Path=/'],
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

class _E2eHttpOverrides extends HttpOverrides {
  int? targetPort;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return _E2eHttpClient(super.createHttpClient(context), this);
  }
}

class _E2eHttpClient implements HttpClient {
  final HttpClient _inner;
  final _E2eHttpOverrides _owner;
  _E2eHttpClient(this._inner, this._owner);

  Uri _rewrite(Uri uri) {
    final port = _owner.targetPort;
    if (port == null) return uri;
    final h = uri.host.toLowerCase();
    if (h != '127.0.0.1' && h != 'localhost' && h != '::1') {
      return Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: port,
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

/// Real HTTP-reading AudioPlayer double that fetches stream bytes through
/// `LocalHybridAudioProxy` (or direct URI) so proxy caching, range clamping,
/// cancellation, and HTTP error propagation are exercised end-to-end.
class _E2eStreamingAudioPlayer implements AudioPlayer {
  final HttpClient _http;
  final List<Uri> loadedUris;
  final List<String> playedTracks;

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

  _E2eStreamingAudioPlayer({
    required HttpClient httpClient,
    required this.loadedUris,
    required this.playedTracks,
  }) : _http = httpClient;

  Uri? _extractUri(AudioSource source) {
    if (source is UriAudioSource) return source.uri;
    if (source is ConcatenatingAudioSource && source.children.isNotEmpty) {
      final first = source.children.first;
      if (first is UriAudioSource) return first.uri;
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

    final uri = _extractUri(source);
    if (uri != null) {
      loadedUris.add(uri);
      if (uri.scheme == 'file') {
        final file = File.fromUri(uri);
        if (!await file.exists() || await file.length() == 0) {
          _processingState = ProcessingState.idle;
          throw PlayerException(404, 'Local file missing or empty', null);
        }
      } else {
        final req = await _http.getUrl(uri);
        req.headers.set('Range', 'bytes=0-8191');
        final res = await req.close();
        var totalBytes = 0;
        try {
          await for (final chunk in res) {
            totalBytes += chunk.length;
          }
        } catch (e) {
          _processingState = ProcessingState.idle;
          throw PlayerException(502, 'Proxy stream interrupted: $e', null);
        }
        if (res.statusCode >= 400 || totalBytes == 0) {
          _processingState = ProcessingState.idle;
          final code = res.statusCode >= 400 ? res.statusCode : 502;
          throw PlayerException(code, 'HTTP $code ($totalBytes bytes)', null);
        }
      }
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
    _playing = true;
    _processingState = ProcessingState.ready;
    if (loadedUris.isNotEmpty) {
      final last = loadedUris.last;
      final trackId = last.queryParameters['vid'] ??
          last.queryParameters['k'] ??
          last.pathSegments.lastOrNull ??
          last.toString();
      playedTracks.add(trackId);
    }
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

List<int> _makeValidM4a(int length, {int fill = 0x2A}) {
  final bytes = List<int>.filled(length, fill);
  if (length >= 12) {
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

InnerTubeTransportResponse _okYtResponse(String url) => InnerTubeTransportResponse(
      statusCode: 200,
      body: {
        'playabilityStatus': {'status': 'OK'},
        'videoDetails': {'lengthSeconds': '180'},
        'streamingData': {
          'adaptiveFormats': [
            {
              'itag': 140,
              'url': url,
              'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
              'bitrate': 128000,
              'contentLength': '123456',
            },
          ],
          'formats': [
            {
              'itag': 18,
              'url': '$url&muxed=1',
              'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
              'bitrate': 128000,
              'contentLength': '123456',
            },
          ],
        },
      },
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory tempDir;
  final prevOverrides = HttpOverrides.current;
  final httpOverrides = _E2eHttpOverrides();

  setUpAll(() async {
    HttpOverrides.global = httpOverrides;
    tempDir = await Directory.systemTemp.createTemp('khang_e2e_switch_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (_) async => tempDir.path);
    await HiveCacheService.init();
    await HeadCacheService.init();
    await ProgressiveAudioCacheService.instance.init();
    await EncryptedSmartCacheService.instance.init();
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

  setUp(() {
    httpOverrides.targetPort = null;
    SharedPreferences.setMockInitialValues({});
    NetworkSpeedEstimator.instance.resetForTest();
    YoutubeStreamService.instance.resetHealthForTest();
    YoutubeStreamService.instance.setTransportForTest(null);
    BackupStreamService.enabled = true;
    SoundCloudService.invalidateClientId();
    LocalHybridAudioProxy.instance.cancelAllExcept(null);
  });

  group('E2E Playback Switch & Recovery (AppState + KhangAudioHandler + LocalHybridAudioProxy)', () {
    test(
      'Track A playing -> rapid switch Track B -> Track C -> Track D completes cleanly without lockup',
      () async {
        const trackA = Track(id: 'e2eSwA00001', title: 'Track A', artist: 'Artist', duration: 180);
        const trackB = Track(id: 'e2eSwB00001', title: 'Track B', artist: 'Artist', duration: 180);
        const trackC = Track(id: 'e2eSwC00001', title: 'Track C', artist: 'Artist', duration: 180);
        const trackD = Track(id: 'e2eSwD00001', title: 'Track D', artist: 'Artist', duration: 180);
        final queue = [trackA, trackB, trackC, trackD];

        final validBytes = _makeValidM4a(123456);
        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => upstream.close(force: true));

        upstream.listen((req) async {
          final range = req.headers.value('range') ?? '';
          final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range);
          final start = m != null ? int.parse(m.group(1)!) : 0;
          final end = (m?.group(2)?.isNotEmpty ?? false)
              ? int.parse(m!.group(2)!).clamp(start, validBytes.length - 1)
              : validBytes.length - 1;
          req.response.statusCode =
              range.isNotEmpty ? HttpStatus.partialContent : HttpStatus.ok;
          if (range.isNotEmpty) {
            req.response.headers.set(
              'Content-Range',
              'bytes $start-$end/${validBytes.length}',
            );
          }
          req.response.headers.set('Content-Type', 'audio/mp4');
          req.response.headers.set('Content-Length', '${end - start + 1}');
          req.response.add(validBytes.sublist(start, end + 1));
          await req.response.close();
        });

        httpOverrides.targetPort = upstream.port;
        addTearDown(() => httpOverrides.targetPort = null);

        YoutubeStreamService.instance.setTransportForTest(
          _E2eYoutubeTransport(
            onPostPlayer: (clientName, body) async {
              final vid = body['videoId'] as String;
              if (clientName == 'VISIONOS') {
                return _okYtResponse(
                  'http://127.0.0.1:${upstream.port}/stream?vid=$vid&itag=140&c=VISIONOS&clen=123456&expire=2000000000',
                );
              }
              return null;
            },
          ),
        );

        final httpClient = HttpClient();
        addTearDown(() => httpClient.close(force: true));
        final loadedUris = <Uri>[];
        final playedTracks = <String>[];

        final handler = KhangAudioHandler(
          playerFactory: () => _E2eStreamingAudioPlayer(
            httpClient: httpClient,
            loadedUris: loadedUris,
            playedTracks: playedTracks,
          ),
        );
        final state = AppState(audioHandler: handler);
        state.setAutoplayRadioEnabled(false);
        state.setSkipSponsorIntroEnabled(false);
        addTearDown(state.dispose);

        // Start Track A via AppState, then also verify active LocalHybridAudioProxy streaming
        await state.playTrack(trackA, contextQueue: queue);
        expect(state.currentTrack?.id, trackA.id);
        expect(state.isPlaying, isTrue);
        expect(handler.isPlaying, isTrue);

        final proxyUriA = await LocalHybridAudioProxy.instance.buildStreamUri(
          streamKey: trackA.id,
          track: trackA,
          upstreamUrl:
              'http://127.0.0.1:${upstream.port}/stream?vid=${trackA.id}&itag=140&c=VISIONOS&clen=123456&expire=2000000000',
          contentLength: 123456,
          mimeType: 'audio/mp4',
        );
        await handler.loadAndPlay(
          track: trackA,
          proxyUri: proxyUriA,
          sourceLabel: 'YT_ANDROID_PROXY',
        );
        expect(loadedUris.last.host, '127.0.0.1');
        expect(handler.isPlaying, isTrue);

        // Rapidly switch Track B -> Track C -> Track D (<250ms rapid taps)
        final tapB = state.playTrack(trackB, contextQueue: queue);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        final tapC = state.playTrack(trackC, contextQueue: queue);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        final tapD = state.playTrack(trackD, contextQueue: queue);

        await Future.wait([tapB, tapC, tapD]).timeout(
          const Duration(seconds: 6),
        );

        expect(state.currentTrack?.id, trackD.id);
        expect(state.isPlaying, isTrue);
        expect(state.isBuffering, isFalse);
        expect(state.isLoadingStream, isFalse);
        expect(handler.isPlaying, isTrue);
        expect(handler.isBuffering, isFalse);
        expect(playedTracks.last, contains(trackD.id));
      },
    );

    test(
      'Track B total failure (Primary -> Stage 1 Backup -> Stage 2 stop) recovers cleanly, then immediate Track C & skipNext() play without force-quit',
      () async {
        const trackB = Track(id: 'e2eFailB001', title: 'Failing B', artist: 'Artist B', duration: 180);
        const trackC = Track(id: 'e2eGoodC001', title: 'Healthy C', artist: 'Artist C', duration: 180);
        const trackD = Track(id: 'e2eGoodD001', title: 'Healthy D', artist: 'Artist D', duration: 180);
        final queue = [trackB, trackC, trackD];

        final validBytes = _makeValidM4a(123456);
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        server.listen((req) async {
          final p = req.uri.path;
          if (p == '/_host/soundcloud.com' || p == '/_host/soundcloud.com/') {
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.contentType = ContentType.html;
            req.response.write(
              '<script src="https://a-v2.sndcdn.com/assets/app-e2e.js"></script>',
            );
            await req.response.close();
            return;
          }
          if (p == '/_host/a-v2.sndcdn.com/assets/app-e2e.js') {
            req.response.statusCode = HttpStatus.ok;
            req.response.write('var x={client_id:"ScE2eClientId12345678901234"};');
            await req.response.close();
            return;
          }
          if (p == '/_host/api-v2.soundcloud.com/search/tracks') {
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'collection': [
                {
                  'id': 777888,
                  'title': trackB.title,
                  'permalink_url': 'https://soundcloud.com/test/failing-b',
                  'streamable': true,
                  'user': {'username': trackB.artist},
                  'duration': 180000,
                },
              ],
            }));
            await req.response.close();
            return;
          }
          if (p == '/_host/api-v2.soundcloud.com/tracks/777888') {
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'id': 777888,
              'track_authorization': 'auth-e2e',
              'media': {
                'transcodings': [
                  {
                    'url': 'https://api-v2.soundcloud.com/media/sc:777888/prog',
                    'snipped': false,
                    'format': {
                      'protocol': 'progressive',
                      'mime_type': 'audio/mpeg',
                    },
                  },
                ],
              },
            }));
            await req.response.close();
            return;
          }
          if (p == '/_host/api-v2.soundcloud.com/media/sc:777888/prog') {
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'url': 'http://127.0.0.1:${server.port}/backup_fail.mp3',
            }));
            await req.response.close();
            return;
          }
          // Track B's Primary, Muxed, and Stage 1 Backup streams all fail with HTTP 403
          final vid = req.uri.queryParameters['vid'] ?? '';
          if (p == '/backup_fail.mp3' || vid == trackB.id) {
            req.response.statusCode = HttpStatus.forbidden;
            await req.response.close();
            return;
          }
          if (p == '/stream') {
            final range = req.headers.value('range') ?? '';
            final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range);
            final start = m != null ? int.parse(m.group(1)!) : 0;
            final end = (m?.group(2)?.isNotEmpty ?? false)
                ? int.parse(m!.group(2)!).clamp(start, validBytes.length - 1)
                : validBytes.length - 1;
            req.response.statusCode =
                range.isNotEmpty ? HttpStatus.partialContent : HttpStatus.ok;
            if (range.isNotEmpty) {
              req.response.headers.set(
                'Content-Range',
                'bytes $start-$end/${validBytes.length}',
              );
            }
            req.response.headers.set('Content-Type', 'audio/mp4');
            req.response.headers.set('Content-Length', '${end - start + 1}');
            req.response.add(validBytes.sublist(start, end + 1));
            await req.response.close();
            return;
          }
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
        });

        httpOverrides.targetPort = server.port;
        addTearDown(() => httpOverrides.targetPort = null);

        YoutubeStreamService.instance.setTransportForTest(
          _E2eYoutubeTransport(
            onPostPlayer: (clientName, body) async {
              final vid = body['videoId'] as String;
              if (clientName == 'VISIONOS') {
                return _okYtResponse(
                  'http://127.0.0.1:${server.port}/stream?vid=$vid&itag=140&c=VISIONOS&clen=123456&expire=2000000000',
                );
              }
              return null;
            },
          ),
        );

        final httpClient = HttpClient();
        addTearDown(() => httpClient.close(force: true));
        final loadedUris = <Uri>[];
        final playedTracks = <String>[];

        final handler = KhangAudioHandler(
          playerFactory: () => _E2eStreamingAudioPlayer(
            httpClient: httpClient,
            loadedUris: loadedUris,
            playedTracks: playedTracks,
          ),
        );
        final state = AppState(audioHandler: handler);
        state.setAutoplayRadioEnabled(false);
        state.setSkipSponsorIntroEnabled(false);
        addTearDown(state.dispose);

        // Trigger Track B -> fails Primary -> Muxed -> Stage 1 Backup -> Stage 2 terminal stop
        await state.playTrack(trackB, contextQueue: queue);
        final deadline = DateTime.now().add(const Duration(seconds: 8));
        while (DateTime.now().isBefore(deadline)) {
          if (!state.isPlaying &&
              !state.isBuffering &&
              !state.isLoadingStream &&
              (state.statusNotice?.contains('Không thể phát') ?? false)) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }

        expect(state.isPlaying, isFalse);
        expect(state.isBuffering, isFalse);
        expect(state.isLoadingStream, isFalse);
        expect(handler.isPlaying, isFalse);
        expect(handler.isBuffering, isFalse);
        expect(state.statusNotice, contains('Không thể phát'));
        expect(
          loadedUris.any((u) => u.path == '/backup_fail.mp3'),
          isTrue,
          reason: 'Stage 1 Backup stream must have been attempted before Stage 2 stop',
        );

        // Immediately select Track C -> must play cleanly without force-quit
        await state.playTrack(trackC, contextQueue: queue).timeout(
          const Duration(seconds: 6),
        );
        expect(state.currentTrack?.id, trackC.id);
        expect(state.isPlaying, isTrue);
        expect(state.isBuffering, isFalse);
        expect(state.isLoadingStream, isFalse);
        expect(handler.isPlaying, isTrue);
        expect(playedTracks.last, contains(trackC.id));

        // Immediately skipNext() -> Track D must play cleanly
        await state.skipNext(isManual: true).timeout(
          const Duration(seconds: 6),
        );
        expect(state.currentTrack?.id, trackD.id);
        expect(state.isPlaying, isTrue);
        expect(state.isBuffering, isFalse);
        expect(handler.isPlaying, isTrue);
        expect(playedTracks.last, contains(trackD.id));
      },
    );
  });
}
