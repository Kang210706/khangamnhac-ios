import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/providers/app_state.dart';
import 'package:khangamnhac_mobile/screens/now_playing_screen.dart';
import 'package:khangamnhac_mobile/services/audio_handler.dart';
import 'package:khangamnhac_mobile/services/rust_core_bridge.dart';
import 'package:khangamnhac_mobile/services/rust_music_engine.dart';
import 'package:khangamnhac_mobile/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ScrubberStubAudioHandler implements KhangAudioHandler {
  final StreamController<Duration> _posCtrl =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _durCtrl =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _bufCtrl =
      StreamController<Duration>.broadcast();
  Duration? lastSeek;

  @override
  Stream<bool> get playingStream => const Stream<bool>.empty();

  @override
  Stream<bool> get bufferingStream => const Stream<bool>.empty();

  @override
  Stream<Duration> get positionStream => _posCtrl.stream;

  @override
  Stream<Duration> get durationStream => _durCtrl.stream;

  @override
  Stream<Duration> get bufferedPositionStream => _bufCtrl.stream;

  @override
  bool get isPlaying => false;

  @override
  Duration get currentDuration => const Duration(seconds: 200);

  @override
  Future<void> seek(Duration position) async {
    lastSeek = position;
  }

  @override
  Future<void> dispose() async {
    await _posCtrl.close();
    await _durCtrl.close();
    await _bufCtrl.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeSeekAppState extends AppState {
  _FakeSeekAppState(KhangAudioHandler handler) : super(audioHandler: handler);

  @override
  int get expectedDurationSeconds => 200;

  @override
  Future<void> seekTo(Duration position) async {
    await audioHandler.seek(position);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    RustCoreBridge.instance.configureForTest(
      baseUrl: 'http://127.0.0.1:41234',
      token: 'test-token',
      port: 41234,
    );
  });

  tearDown(() {
    RustCoreBridge.instance.resetForTest();
  });

  testWidgets(
      'TrackScrubberWidget has 44px hit area, toggles remaining time, and locks pending seek',
      (tester) async {
    final handler = _ScrubberStubAudioHandler();
    final state = _FakeSeekAppState(handler);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appStateProvider.overrideWith((ref) => state)],
        child: MaterialApp(
          theme: AppTheme.buildTheme(false),
          home: const Scaffold(
            body: Padding(
              padding: EdgeInsets.all(24),
              child: TrackScrubberWidget(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final gestureSize =
        tester.getSize(find.byKey(const Key('track_scrubber_gesture')));
    expect(gestureSize.height, greaterThanOrEqualTo(44.0));

    expect(find.text('3:20'), findsOneWidget);
    await tester.tap(find.byKey(const Key('scrubber_duration_toggle')));
    await tester.pump();
    expect(find.text('-3:20'), findsOneWidget);

    // Tap halfway across the scrubber (~100s = 1:40) and confirm no snap-back to 0:00.
    final center =
        tester.getCenter(find.byKey(const Key('track_scrubber_gesture')));
    await tester.tapAt(center);
    await tester.pump();
    expect(handler.lastSeek?.inSeconds, closeTo(100, 2));
    final elapsedText =
        tester.widget<Text>(find.byKey(const Key('scrubber_elapsed_text')));
    expect(elapsedText.data, isNot('0:00'));

    // Advance past the 450ms pending-seek lock timer so no pending timer remains.
    await tester.pump(const Duration(milliseconds: 500));
  });

  test(
      'RustMusicEngine.resolveStream passes mode=direct, retries once on connection error, and parses localFilePath/m3u8Url/headers',
      () async {
    final requestedUrls = <String>[];
    var callCount = 0;
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requestedUrls.add(options.uri.toString());
          callCount++;
          if (callCount == 1) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.connectionError,
                error: 'socket closed',
              ),
            );
            return;
          }
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: {
                'streamUrl':
                    'http://127.0.0.1:41234/stream/yt-PnGk00MuNM4.m4a?tok=test-token',
                'mimeType': 'audio/mp4',
                'expiresAt': 9999999999999,
                'source': 'visionos_direct_adaptive',
                'localFilePath': '/tmp/yt-PnGk00MuNM4.m4a',
                'm3u8Url': 'https://manifest.googlevideo.com/test.m3u8',
                'headers': {'User-Agent': 'VISIONOS_TEST'},
              },
            ),
          );
        },
      ),
    );
    RustMusicEngine.instance.setDioForTest(dio);

    const track = Track(id: 'PnGk00MuNM4', title: 'Tìm Em', artist: 'Hngle');
    final meta = await RustMusicEngine.instance.resolveStream(
      track,
      forceRefresh: true,
      preferDirectAdaptive: true,
    );

    expect(callCount, 2);
    expect(requestedUrls[0], contains('force=1'));
    expect(requestedUrls[0], contains('mode=direct'));
    expect(requestedUrls[1], contains('mode=direct'));
    expect(meta, isNotNull);
    expect(meta!.localFilePath, '/tmp/yt-PnGk00MuNM4.m4a');
    expect(meta.m3u8Url, 'https://manifest.googlevideo.com/test.m3u8');
    expect(meta.headers['User-Agent'], 'VISIONOS_TEST');
    expect(meta.source, 'visionos_direct_adaptive');
  });

  test('KhangAudioHandler exposes bufferedPositionStream and closes cleanly',
      () async {
    final handler = KhangAudioHandler();
    expect(handler.bufferedPositionStream, isA<Stream<Duration>>());
    expect(handler.currentBuffered, Duration.zero);
    await handler.dispose();
  });
}
