import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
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
import 'package:khangamnhac_mobile/services/hybrid_music_resolver.dart';
import 'package:khangamnhac_mobile/services/local_hybrid_audio_proxy.dart';
import 'package:khangamnhac_mobile/services/network_speed_estimator.dart';
import 'package:khangamnhac_mobile/services/progressive_audio_cache_service.dart';
import 'package:khangamnhac_mobile/services/soundcloud_service.dart';
import 'package:khangamnhac_mobile/services/youtube_stream_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' hide Playlist;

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
      rawText: '{"VISITOR_DATA":"CgtCoordinatorVisitor123"}',
      headers: {
        'set-cookie': ['YSC=coord123; Path=/'],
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

class _CoordinatorFakeAudioPlayer implements AudioPlayer {
  final Future<Duration?> Function(AudioSource source)? onSetAudioSource;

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

  _CoordinatorFakeAudioPlayer({this.onSetAudioSource});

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
    _position = position ?? Duration.zero;
    if (!_positionCtrl.isClosed) _positionCtrl.add(_position);
  }

  @override
  Future<void> play() async {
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

class _LoadCall {
  final String trackId;
  final String sourceLabel;
  final Uri? proxyUri;
  final String? audioUrl;

  const _LoadCall({
    required this.trackId,
    required this.sourceLabel,
    this.proxyUri,
    this.audioUrl,
  });
}

class _StubAudioHandler extends KhangAudioHandler {
  final List<_LoadCall> loadCalls = [];
  int stopCalls = 0;
  int stopForSwitchCalls = 0;
  int crossfadeCalls = 0;
  String? standbyTrackIdOverride;
  bool throwOnBeginCrossfade = false;
  bool returnFalseOnBeginCrossfade = false;

  Future<void> Function(_StubAudioHandler handler, Track track, String source)?
      onLoadAndPlay;

  bool _fakePlaying = false;
  bool _fakeBuffering = false;
  final _fakePlayingCtrl = StreamController<bool>.broadcast();
  final _fakeBufferingCtrl = StreamController<bool>.broadcast();

  _StubAudioHandler() : super(playerFactory: () => _CoordinatorFakeAudioPlayer());

  @override
  bool get isPlaying => _fakePlaying;
  @override
  bool get isBuffering => _fakeBuffering;
  @override
  Stream<bool> get playingStream => _fakePlayingCtrl.stream;
  @override
  Stream<bool> get bufferingStream => _fakeBufferingCtrl.stream;

  void setFakeState({required bool playing, required bool buffering}) {
    _fakePlaying = playing;
    _fakeBuffering = buffering;
    if (!_fakePlayingCtrl.isClosed) _fakePlayingCtrl.add(playing);
    if (!_fakeBufferingCtrl.isClosed) _fakeBufferingCtrl.add(buffering);
  }

  @override
  bool isStandbyReadyFor(String trackId) {
    if (standbyTrackIdOverride == trackId) return true;
    return super.isStandbyReadyFor(trackId);
  }

  @override
  Future<void> stopForSwitch({
    bool preserveForCrossfade = false,
    bool preserveStandbyForTrackId = false,
    bool quickFadeOut = false,
    bool keepPlayingState = false,
    String? nextTrackId,
    double restoreVolume = 1.0,
  }) async {
    stopForSwitchCalls++;
    setFakeState(playing: false, buffering: false);
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    setFakeState(playing: false, buffering: false);
  }

  @override
  Future<void> loadAndPlay({
    required Track track,
    String? audioUrl,
    Uri? proxyUri,
    String? localFilePath,
    Map<String, String>? headers,
    String sourceLabel = 'NETWORK',
    int resolvedMs = 0,
    bool crossfadeEnabled = false,
    int crossfadeSeconds = 3,
    bool normalizeVolume = false,
    bool isManualSwitch = false,
    Duration? initialPosition,
    int expectedDurationSeconds = 0,
  }) async {
    loadCalls.add(
      _LoadCall(
        trackId: track.id,
        sourceLabel: sourceLabel,
        proxyUri: proxyUri,
        audioUrl: audioUrl,
      ),
    );
    if (onLoadAndPlay != null) {
      await onLoadAndPlay!(this, track, sourceLabel);
      return;
    }
    setFakeState(playing: true, buffering: false);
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
  }) async {
    crossfadeCalls++;
    if (throwOnBeginCrossfade) {
      throw StateError('Simulated crossfade crash');
    }
    if (returnFalseOnBeginCrossfade) {
      return false;
    }
    setFakeState(playing: true, buffering: false);
    onAudibleSwap();
    return true;
  }

  @override
  Future<void> dispose() async {
    await _fakePlayingCtrl.close();
    await _fakeBufferingCtrl.close();
    await super.dispose();
  }
}

class _ScRoutingHttpOverrides extends HttpOverrides {
  int? targetPort;
  _ScRoutingHttpOverrides();

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return _ScRoutingHttpClient(super.createHttpClient(context), this);
  }
}

class _ScRoutingHttpClient implements HttpClient {
  final HttpClient _inner;
  final _ScRoutingHttpOverrides _owner;
  _ScRoutingHttpClient(this._inner, this._owner);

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
  final prevHttpOverrides = HttpOverrides.current;
  final routingOverrides = _ScRoutingHttpOverrides();

  setUpAll(() async {
    HttpOverrides.global = routingOverrides;
    tempDir = await Directory.systemTemp.createTemp('khang_coord_test_');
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
    routingOverrides.targetPort = null;
    SharedPreferences.setMockInitialValues({});
    NetworkSpeedEstimator.instance.resetForTest();
    YoutubeStreamService.instance.resetHealthForTest();
    YoutubeStreamService.instance.setTransportForTest(null);
    BackupStreamService.enabled = true;
    SoundCloudService.invalidateClientId();
    LocalHybridAudioProxy.instance.cancelAllExcept(null);
  });

  List<int> makeValidM4a(int length, {int fill = 0x22}) {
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

  group('Milestone B: Playback Switching & Failure Recovery Coordinator', () {
    test(
      'Switching Song A -> Song B (normal, rapid-tap <250ms, and while Song A stalls in setAudioSource) cancels stalled proxy & plays cleanly',
      () async {
        const songA = Track(id: 'coordSongA1', title: 'Song A', artist: 'A', duration: 180);
        const songB = Track(id: 'coordSongB1', title: 'Song B', artist: 'B', duration: 180);
        const songC = Track(id: 'coordSongC1', title: 'Song C', artist: 'C', duration: 180);

        final openStalledUpstream = <HttpResponse>[];
        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() async {
          for (final r in openStalledUpstream) {
            try {
              await r.close();
            } catch (_) {}
          }
          await upstream.close(force: true);
        });

        final abortedSongA = Completer<void>();
        final validBytes = makeValidM4a(123456);
        upstream.listen((req) async {
          final vid = req.uri.queryParameters['vid'] ?? '';
          if (req.uri.path == '/stall' && vid == songA.id) {
            req.response.bufferOutput = false;
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set('Content-Type', 'audio/mp4');
            req.response.headers.set('Content-Range', 'bytes 0-262143/400000');
            req.response.headers.set('Content-Length', '262144');
            req.response.add(List<int>.filled(4096, 0x11));
            await req.response.flush();
            openStalledUpstream.add(req.response);
            unawaited(
              req.response.done.then((_) {
                if (!abortedSongA.isCompleted) abortedSongA.complete();
              }).catchError((_) {
                if (!abortedSongA.isCompleted) abortedSongA.complete();
              }),
            );
            return;
          }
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

        routingOverrides.targetPort = upstream.port;
        addTearDown(() => routingOverrides.targetPort = null);

        YoutubeStreamService.instance.setTransportForTest(
          _FakeYoutubeTransport(
            onPostPlayer: (clientName, body, headers) async {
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

        // 1. Normal switch A -> B & rapid-tap B -> C -> A with stub handler
        final stubHandler = _StubAudioHandler();
        final state = AppState(audioHandler: stubHandler);
        state.setAutoplayRadioEnabled(false);
        state.setSkipSponsorIntroEnabled(false);
        addTearDown(state.dispose);

        await state.playTrack(songA, contextQueue: [songA, songB, songC]);
        expect(state.currentTrack?.id, songA.id);
        expect(state.isPlaying, isTrue);

        await state.playTrack(songB, contextQueue: [songA, songB, songC]);
        expect(state.currentTrack?.id, songB.id);
        expect(state.isPlaying, isTrue);

        // Rapid taps (<250ms): C -> A
        final f1 = state.playTrack(songC, contextQueue: [songA, songB, songC]);
        await Future<void>.delayed(const Duration(milliseconds: 35));
        final f2 = state.playTrack(songA, contextQueue: [songA, songB, songC]);
        await Future.wait([f1, f2]).timeout(const Duration(seconds: 5));
        expect(state.currentTrack?.id, songA.id);
        expect(state.isPlaying, isTrue);
        expect(stubHandler.loadCalls.last.trackId, songA.id);

        // 2. Song A stalls inside setAudioSource reading LocalHybridAudioProxy;
        // calling playTrack(songB) synchronously aborts Song A's proxy stream immediately!
        final client = HttpClient();
        addTearDown(() => client.close(force: true));

        final setSourceStartedA = Completer<void>();
        final realHandler = KhangAudioHandler(
          playerFactory: () => _CoordinatorFakeAudioPlayer(
            onSetAudioSource: (source) async {
              if (source is ConcatenatingAudioSource &&
                  source.children.first is UriAudioSource) {
                final uri = (source.children.first as UriAudioSource).uri;
                if (uri.path.contains(songA.id)) {
                  final req = await client.getUrl(uri);
                  final res = await req.close();
                  try {
                    await for (final _ in res) {
                      if (!setSourceStartedA.isCompleted) {
                        setSourceStartedA.complete();
                      }
                    }
                  } catch (_) {}
                }
              }
              return null;
            },
          ),
        );
        final stateReal = AppState(audioHandler: realHandler);
        stateReal.setAutoplayRadioEnabled(false);
        stateReal.setSkipSponsorIntroEnabled(false);
        addTearDown(stateReal.dispose);

        final proxyUriA = await LocalHybridAudioProxy.instance.buildStreamUri(
          streamKey: songA.id,
          track: songA,
          upstreamUrl:
              'http://127.0.0.1:${upstream.port}/stall?vid=${songA.id}&itag=140&c=VISIONOS&clen=400000&expire=2000000000',
          contentLength: 400000,
          mimeType: 'audio/mp4',
        );
        final loadAFuture = realHandler.loadAndPlay(
          track: songA,
          proxyUri: proxyUriA,
          sourceLabel: 'YT_ANDROID_PROXY',
        );
        await setSourceStartedA.future.timeout(const Duration(seconds: 3));

        // Switch immediately to Song B while Song A is blocked inside setAudioSource
        await stateReal.playTrack(songB, contextQueue: [songA, songB]).timeout(
          const Duration(seconds: 4),
        );
        await loadAFuture.timeout(const Duration(seconds: 4));

        expect(stateReal.currentTrack?.id, songB.id);
        expect(stateReal.isPlaying, isTrue);
        expect(stateReal.isLoadingStream, isFalse);
        expect(stateReal.isBuffering, isFalse);
      },
    );

    test(
      'HybridMusicResolver.resolve aborts before registering proxy URI when CancelToken cancels during BackupStreamService or resolveStreamEntry',
      () async {
        const track = Track(
          id: 'cancelRes01',
          title: 'Cancelled Resolve',
          artist: 'Tester',
          duration: 180,
        );
        final cancelToken = CancelToken();

        YoutubeStreamService.instance.setTransportForTest(
          _FakeYoutubeTransport(
            onPostPlayer: (clientName, body, headers) async {
              if (clientName == 'VISIONOS') {
                // Cancel just before resolveStreamEntry returns
                cancelToken.cancel('switched');
                return _okYtResponse(
                  'https://rr1.googlevideo.com/videoplayback?itag=140&c=VISIONOS&clen=123456&expire=2000000000',
                );
              }
              return null;
            },
          ),
        );

        final res1 = await HybridMusicResolver.resolve(
          track: track,
          forceRefresh: true,
          cancelToken: cancelToken,
        );
        expect(res1, isNull);

        // Also test cancellation during BackupStreamService.resolveBackupStream
        final cancelBackup = CancelToken();
        final scServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => scServer.close(force: true));
        scServer.listen((req) async {
          cancelBackup.cancel('switched_during_backup');
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
        });

        routingOverrides.targetPort = scServer.port;
        addTearDown(() => routingOverrides.targetPort = null);

        YoutubeStreamService.instance.setTransportForTest(
          _FakeYoutubeTransport(
            onPostPlayer: (clientName, body, headers) async =>
                const InnerTubeTransportResponse(statusCode: 403),
          ),
        );
        final res2 = await HybridMusicResolver.resolve(
          track: track,
          forceRefresh: true,
          allowExplodeFallback: false,
          cancelToken: cancelBackup,
        );
        expect(res2, isNull);
      },
    );

    test(
      'Total failure across Stage 0 (Primary) -> Muxed retry -> Stage 1 (Backup callback failure!) -> Stage 2 terminal stop, then immediate Song C & skipNext() recovery',
      () async {
        const songB = Track(
          id: 'failAllB001',
          title: 'Failing Song B',
          artist: 'Artist B',
          duration: 180,
        );
        const songC = Track(
          id: 'recoverC001',
          title: 'Healthy Song C',
          artist: 'Artist C',
          duration: 180,
        );
        const songD = Track(
          id: 'recoverD001',
          title: 'Healthy Song D',
          artist: 'Artist D',
          duration: 180,
        );

        // Local SoundCloud mock server so Stage 1 BackupStreamService resolves a real backup stream!
        final scServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => scServer.close(force: true));
        scServer.listen((req) async {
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
          if (p == '/_host/api-v2.soundcloud.com/search/tracks') {
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'collection': [
                {
                  'id': 888999,
                  'title': songB.title,
                  'permalink_url': 'https://soundcloud.com/test/song-b',
                  'streamable': true,
                  'user': {'username': songB.artist},
                  'duration': 180000,
                },
              ],
            }));
            await req.response.close();
            return;
          }
          if (p == '/_host/api-v2.soundcloud.com/tracks/888999') {
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'id': 888999,
              'track_authorization': 'auth-backup',
              'media': {
                'transcodings': [
                  {
                    'url': 'https://api-v2.soundcloud.com/media/sc:888999/prog',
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
          if (p == '/_host/api-v2.soundcloud.com/media/sc:888999/prog') {
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'url': 'http://127.0.0.1:${scServer.port}/backup.mp3',
            }));
            await req.response.close();
            return;
          }
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
        });

        routingOverrides.targetPort = scServer.port;
        addTearDown(() => routingOverrides.targetPort = null);

        YoutubeStreamService.instance.setTransportForTest(
          _FakeYoutubeTransport(
            onPostPlayer: (clientName, body, headers) async {
              final vid = body['videoId'] as String;
              if (clientName == 'VISIONOS') {
                return _okYtResponse(
                  'http://127.0.0.1:${scServer.port}/yt?vid=$vid&c=VISIONOS&clen=123456&expire=2000000000',
                );
              }
              return null;
            },
          ),
        );

        final handler = _StubAudioHandler();
        handler.onLoadAndPlay = (h, track, source) async {
          if (track.id == songB.id) {
            // Every stage (Primary -> Muxed -> Backup Stage 1) fails via callback!
            h.setFakeState(playing: false, buffering: false);
            h.onPlaybackFailureCallback?.call(track, 'simulated_failure_$source');
            return;
          }
          h.setFakeState(playing: true, buffering: false);
        };

        final state = AppState(audioHandler: handler);
        state.setAutoplayRadioEnabled(false);
        state.setSkipSponsorIntroEnabled(false);
        addTearDown(state.dispose);

        await state.playTrack(songB, contextQueue: [songB, songC, songD]);
        // Wait for Stage 0 -> Stage 1 -> Stage 2 async chain to settle
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (DateTime.now().isBefore(deadline)) {
          if (!state.isPlaying &&
              !state.isBuffering &&
              !state.isLoadingStream &&
              (state.statusNotice?.contains('Không thể phát') ?? false)) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }

        // Verify all 3 attempts ran (Primary, Muxed retry, Stage 1 Backup) and terminated cleanly in Stage 2!
        final bCalls = handler.loadCalls.where((c) => c.trackId == songB.id).toList();
        expect(bCalls.length, 3);
        expect(bCalls.last.sourceLabel, 'BACKUP_SOUNDCLOUD_CDN');
        expect(handler.stopCalls, greaterThanOrEqualTo(1));
        expect(state.isPlaying, isFalse);
        expect(state.isBuffering, isFalse);
        expect(state.isLoadingStream, isFalse);
        expect(state.statusNotice, contains('Không thể phát'));

        // Immediately tap Song C -> must load and play cleanly without app restart!
        await state.playTrack(songC, contextQueue: [songB, songC, songD]);
        expect(state.currentTrack?.id, songC.id);
        expect(state.isPlaying, isTrue);
        expect(state.isBuffering, isFalse);
        expect(state.isLoadingStream, isFalse);

        // Immediately skipNext() -> Song D plays cleanly!
        await state.skipNext();
        expect(state.currentTrack?.id, songD.id);
        expect(state.isPlaying, isTrue);

        // Re-tapping previously failed Song B clears _retryStageByTrackId[songB.id]
        handler.loadCalls.clear();
        await state.playTrack(songB, contextQueue: [songB, songC, songD]);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(
          handler.loadCalls.where((c) => c.trackId == songB.id).length,
          3,
          reason: 'Re-tapping failed Song B must restart retry stages from 0',
        );
      },
    );

    test(
      'Stage 1 loadAndPlay direct throw reaches Stage 2 terminal stop, and null resolver stops handler cleanly',
      () async {
        const songFail = Track(
          id: 'throwStg1B1',
          title: 'Throw Stage 1',
          artist: 'Artist',
          duration: 180,
        );
        const songNull = Track(
          id: 'nullRes0001',
          title: 'Null Resolve',
          artist: 'Artist',
          duration: 180,
        );
        const songOk = Track(
          id: 'okAfterTh01',
          title: 'Healthy After Throw',
          artist: 'Artist',
          duration: 180,
        );

        final scServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => scServer.close(force: true));
        scServer.listen((req) async {
          final p = req.uri.path;
          if (p == '/_host/soundcloud.com' || p == '/_host/soundcloud.com/') {
            req.response.statusCode = HttpStatus.ok;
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
          if (p == '/_host/api-v2.soundcloud.com/search/tracks') {
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'collection': [
                {
                  'id': 555666,
                  'title': songFail.title,
                  'permalink_url': 'https://soundcloud.com/test/song-fail',
                  'streamable': true,
                  'user': {'username': songFail.artist},
                  'duration': 180000,
                },
              ],
            }));
            await req.response.close();
            return;
          }
          if (p == '/_host/api-v2.soundcloud.com/tracks/555666') {
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'id': 555666,
              'track_authorization': 'auth-t',
              'media': {
                'transcodings': [
                  {
                    'url': 'https://api-v2.soundcloud.com/media/sc:555666/prog',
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
          if (p == '/_host/api-v2.soundcloud.com/media/sc:555666/prog') {
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'url': 'http://127.0.0.1:${scServer.port}/backup.mp3',
            }));
            await req.response.close();
            return;
          }
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
        });

        routingOverrides.targetPort = scServer.port;
        addTearDown(() => routingOverrides.targetPort = null);

        YoutubeStreamService.instance.setTransportForTest(
          _FakeYoutubeTransport(
            onPostPlayer: (clientName, body, headers) async {
              final vid = body['videoId'] as String;
              if (vid == songNull.id) {
                return const InnerTubeTransportResponse(statusCode: 403);
              }
              if (clientName == 'VISIONOS') {
                return _okYtResponse(
                  'http://127.0.0.1:${scServer.port}/yt?vid=$vid&c=VISIONOS&clen=123456&expire=2000000000',
                );
              }
              return null;
            },
          ),
        );

        final handler = _StubAudioHandler();
        handler.onLoadAndPlay = (h, track, source) async {
          if (track.id == songFail.id) {
            if (source.startsWith('BACKUP_')) {
              // Direct throw in Stage 1 loadAndPlay
              throw StateError('Simulated Stage 1 native throw');
            }
            h.onPlaybackFailureCallback?.call(track, 'fail_$source');
            return;
          }
          h.setFakeState(playing: true, buffering: false);
        };

        final state = AppState(audioHandler: handler);
        state.setAutoplayRadioEnabled(false);
        state.setSkipSponsorIntroEnabled(false);
        addTearDown(state.dispose);

        await state.playTrack(songFail, contextQueue: [songFail, songOk]);
        final deadline = DateTime.now().add(const Duration(seconds: 5));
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
        expect(handler.stopCalls, greaterThanOrEqualTo(1));

        // Now test HybridMusicResolver returning null -> audioHandler.stop() called & flags reset
        BackupStreamService.enabled = false;
        final stopBefore = handler.stopCalls;
        await state.playTrack(songNull, contextQueue: [songNull, songOk]);
        expect(state.isPlaying, isFalse);
        expect(state.isBuffering, isFalse);
        expect(state.isLoadingStream, isFalse);
        expect(handler.stopCalls, greaterThan(stopBefore));
        expect(state.statusNotice, contains('Không tìm thấy luồng phát'));

        // Next track still works cleanly
        await state.playTrack(songOk, contextQueue: [songNull, songOk]);
        expect(state.currentTrack?.id, songOk.id);
        expect(state.isPlaying, isTrue);
      },
    );

    test(
      '_executeTrueCrossfade manual switch resets circuit & retry stage, and falls back to playTrack on crossfade error/false',
      () async {
        const songA = Track(id: 'xfdManualA1', title: 'Xfd A', artist: 'A', duration: 180);
        const songB = Track(id: 'xfdManualB1', title: 'Xfd B', artist: 'B', duration: 180);

        // Trip the YouTube circuit before manual skipNext crossfade!
        YoutubeStreamService.instance.setTransportForTest(
          _FakeYoutubeTransport(
            onPostPlayer: (clientName, body, headers) async =>
                const InnerTubeTransportResponse(statusCode: 403),
          ),
        );
        for (int i = 0; i < 3; i++) {
          await YoutubeStreamService.instance.resolveStreamEntry(
            songB,
            forceRefresh: true,
            allowExplodeFallback: false,
            countForCircuit: true,
          );
        }
        expect(YoutubeStreamService.instance.isYtCircuitOpen, isTrue);

        // Transport is now healthy, so resetCircuitForManualPlay() inside _executeTrueCrossfade is required!
        YoutubeStreamService.instance.setTransportForTest(
          _FakeYoutubeTransport(
            onPostPlayer: (clientName, body, headers) async {
              final vid = body['videoId'] as String;
              if (clientName == 'VISIONOS') {
                return _okYtResponse(
                  'https://rr1.googlevideo.com/videoplayback?vid=$vid&itag=140&c=VISIONOS&clen=123456&expire=2000000000',
                );
              }
              return null;
            },
          ),
        );

        final handler = _StubAudioHandler();
        final state = AppState(audioHandler: handler);
        state.setAutoplayRadioEnabled(false);
        state.setSkipSponsorIntroEnabled(false);
        addTearDown(state.dispose);

        await state.playTrack(songA, contextQueue: [songA, songB]);
        expect(state.isPlaying, isTrue);

        // Standby is ready for songB, and beginTrueCrossfade throws -> must fall back to playTrack!
        handler.standbyTrackIdOverride = songB.id;
        handler.throwOnBeginCrossfade = true;
        await state.skipNext(isManual: true);

        expect(YoutubeStreamService.instance.isYtCircuitOpen, isFalse);
        expect(handler.crossfadeCalls, 1);
        expect(state.currentTrack?.id, songB.id);
        expect(state.isPlaying, isTrue);
        expect(
          handler.loadCalls.any((c) => c.trackId == songB.id),
          isTrue,
          reason: 'Fallback to playTrack must load songB cleanly',
        );
      },
    );

    test(
      '_handleNativeQueueAdvanced cancels in-flight resolve tokens, advances _playRequestId, and clears _retryStageByTrackId',
      () async {
        const songA = Track(id: 'natAdvA0001', title: 'Native A', artist: 'A', duration: 180);
        const songB = Track(id: 'natAdvB0001', title: 'Native B', artist: 'B', duration: 180);
        const songC = Track(id: 'natAdvC0001', title: 'Native C', artist: 'C', duration: 180);

        final slowResolveStarted = Completer<void>();
        final slowResolveGate = Completer<void>();

        YoutubeStreamService.instance.setTransportForTest(
          _FakeYoutubeTransport(
            onPostPlayer: (clientName, body, headers) async {
              final vid = body['videoId'] as String;
              if (vid == songC.id && clientName == 'VISIONOS') {
                if (!slowResolveStarted.isCompleted) {
                  slowResolveStarted.complete();
                }
                await slowResolveGate.future;
                return _okYtResponse(
                  'https://rr1.googlevideo.com/videoplayback?vid=$vid&itag=140&c=VISIONOS&clen=123456&expire=2000000000',
                );
              }
              if (clientName == 'VISIONOS') {
                return _okYtResponse(
                  'https://rr1.googlevideo.com/videoplayback?vid=$vid&itag=140&c=VISIONOS&clen=123456&expire=2000000000',
                );
              }
              return null;
            },
          ),
        );

        final handler = _StubAudioHandler();
        final state = AppState(audioHandler: handler);
        state.setAutoplayRadioEnabled(false);
        state.setSkipSponsorIntroEnabled(false);
        addTearDown(state.dispose);

        // Fail songB until terminal Stage 2 so _retryStageByTrackId[songB.id] == 2
        BackupStreamService.enabled = false;
        handler.onLoadAndPlay = (h, track, source) async {
          if (track.id == songB.id) {
            h.onPlaybackFailureCallback?.call(track, 'fail_b');
            return;
          }
          h.setFakeState(playing: true, buffering: false);
        };
        await state.playTrack(songB, contextQueue: [songA, songB, songC]);
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(state.isPlaying, isFalse);

        // Start slow playTrack(songC), then fire native queue advance to songB mid-resolve!
        final slowPlay = state.playTrack(songC, contextQueue: [songA, songB, songC]);
        await slowResolveStarted.future.timeout(const Duration(seconds: 3));

        handler.loadCalls.clear();
        handler.onNativeQueueAdvancedCallback?.call(songB);
        expect(state.currentTrack?.id, songB.id);
        expect(state.isPlaying, isTrue);

        // Unblock slow songC resolve -> stale request must NOT overwrite songB!
        slowResolveGate.complete();
        await slowPlay;
        expect(state.currentTrack?.id, songB.id);
        expect(
          handler.loadCalls.where((c) => c.trackId == songC.id),
          isEmpty,
        );

        // Trigger failure on songB after native advance -> must enter Stage 0 retry
        // (proving _retryStageByTrackId[songB.id] was cleared by _handleNativeQueueAdvanced)
        var bRetries = 0;
        handler.onLoadAndPlay = (h, track, source) async {
          if (track.id == songB.id) {
            bRetries++;
          }
          h.setFakeState(playing: true, buffering: false);
        };
        handler.onPlaybackFailureCallback?.call(songB, 'transient_after_native');
        final retryDeadline = DateTime.now().add(const Duration(seconds: 5));
        while (DateTime.now().isBefore(retryDeadline)) {
          if (bRetries >= 1 && state.isPlaying && !state.isLoadingStream) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        expect(
          bRetries,
          1,
          reason: 'Stage 0 retry must run after _handleNativeQueueAdvanced cleared retry stage',
        );
        expect(state.currentTrack?.id, songB.id);
        expect(state.isPlaying, isTrue);
      },
    );
  });
}
