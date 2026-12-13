import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/providers/app_state.dart';
import 'package:khangamnhac_mobile/services/audio_handler.dart';
import 'package:khangamnhac_mobile/theme/app_theme.dart';
import 'package:khangamnhac_mobile/widgets/scifi_cover_transition.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _BannerTestAudioHandler implements KhangAudioHandler {
  final StreamController<bool> playingCtrl = StreamController<bool>.broadcast();
  final StreamController<bool> bufferingCtrl = StreamController<bool>.broadcast();
  final StreamController<Duration> positionCtrl =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> durationCtrl =
      StreamController<Duration>.broadcast();

  bool _playing = false;
  Duration _duration = Duration.zero;
  String? standbyReadyId;
  bool crossfadeEnabledFlag = false;
  int beginTrueCrossfadeCalls = 0;

  @override
  Stream<bool> get playingStream => playingCtrl.stream;

  @override
  Stream<bool> get bufferingStream => bufferingCtrl.stream;

  @override
  Stream<Duration> get positionStream => positionCtrl.stream;

  @override
  Stream<Duration> get durationStream => durationCtrl.stream;

  @override
  bool get isPlaying => _playing;

  @override
  bool get isCrossfading => false;

  @override
  Duration get currentDuration => _duration;

  @override
  void setCrossfadeEnabled(bool enabled) {
    crossfadeEnabledFlag = enabled;
  }

  @override
  bool isStandbyReadyFor(String trackId) => standbyReadyId == trackId;

  @override
  bool isTrackInHardwareQueue(String trackId) => false;

  @override
  Future<bool> appendTrackToHardwareQueue({
    required Track track,
    String? localFilePath,
    Uri? proxyUri,
    String? audioUrl,
    Map<String, String>? headers,
  }) async =>
      false;

  @override
  void beginBackgroundTransition() {}

  @override
  void endBackgroundTransition() {}

  @override
  Future<void> stopForSwitch({
    bool preserveForCrossfade = false,
    bool preserveStandbyForTrackId = false,
    bool quickFadeOut = false,
    bool keepPlayingState = false,
    String? nextTrackId,
    double restoreVolume = 1.0,
  }) async {}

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
    _playing = true;
    _duration = Duration(
      seconds: expectedDurationSeconds > 0
          ? expectedDurationSeconds
          : (track.duration > 0 ? track.duration : 120),
    );
    playingCtrl.add(true);
    durationCtrl.add(_duration);
    positionCtrl.add(initialPosition ?? Duration.zero);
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
    beginTrueCrossfadeCalls++;
    return true;
  }

  @override
  Future<void> setNormalizedVolume(bool enabled) async {}

  @override
  Future<void> setNativeLoopMode(RepeatMode mode) async {}

  @override
  Future<void> stop() async {
    _playing = false;
    playingCtrl.add(false);
  }

  @override
  Future<void> dispose() async {
    await playingCtrl.close();
    await bufferingCtrl.close();
    await positionCtrl.close();
    await durationCtrl.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('khang_banner_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
      return tempDir.path;
    });
  });

  tearDownAll(() async {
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
  });

  Future<AppState> createReadyState(
    _BannerTestAudioHandler handler, {
    required Track track1,
    required Track track2,
    required bool crossfadeEnabled,
    required int crossfadeDuration,
  }) async {
    final state = AppState(audioHandler: handler);
    state.setAutoplayRadioEnabled(false);
    state.setSkipSponsorIntroEnabled(false);
    state.setCrossfadeDuration(crossfadeDuration);
    state.setCrossfadeEnabled(crossfadeEnabled);

    handler.standbyReadyId = track1.id;
    await state.playTrack(track1, contextQueue: [track1, track2]);
    // Allow stream listeners in AppState to process loadAndPlay events
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return state;
  }

  group('AppState R3 banner crossfade sync', () {
    const track1 = Track(
      id: 'trk_banner_01',
      title: 'First Song',
      artist: 'Artist A',
      duration: 120,
    );
    const track2 = Track(
      id: 'trk_banner_02',
      title: 'Next Song',
      artist: 'Artist B',
      duration: 120,
    );

    test(
      'triggers bannerTrack switch to nextTrack at remainingSec <= x + 2 (6.0s for x=4) with 6000ms duration and handles seek-back reset',
      () async {
        final handler = _BannerTestAudioHandler();
        final state = await createReadyState(
          handler,
          track1: track1,
          track2: track2,
          crossfadeEnabled: true,
          crossfadeDuration: 4,
        );
        addTearDown(() async {
          await handler.dispose();
        });

        // Before x + 2 window (113s / 120s => 7.0s remaining): still track1
        handler.positionCtrl.add(const Duration(seconds: 113));
        await Future<void>.delayed(Duration.zero);
        expect(state.bannerTrack?.id, track1.id);
        expect(state.isBannerCrossfadeSynced, isFalse);

        // At exact boundary remainingSec == 6.0 (114s / 120s => 6.0s remaining): switches to track2
        handler.positionCtrl.add(const Duration(seconds: 114));
        await Future<void>.delayed(Duration.zero);
        expect(state.bannerTrack?.id, track2.id);
        expect(state.bannerTransitionDurationMs, 6000);
        expect(state.isBannerCrossfadeSynced, isTrue);

        // Seek back past x + 2.75 (remainingSec = 10.0 > 6.75): resets cleanly to track1
        handler.positionCtrl.add(const Duration(seconds: 110));
        await Future<void>.delayed(Duration.zero);
        expect(state.bannerTrack?.id, track1.id);
        expect(state.isBannerCrossfadeSynced, isFalse);

        // Re-entering x + 2 window triggers again cleanly
        handler.positionCtrl.add(const Duration(milliseconds: 114500));
        await Future<void>.delayed(Duration.zero);
        expect(state.bannerTrack?.id, track2.id);
        expect(state.bannerTransitionDurationMs, 6000);
        expect(state.isBannerCrossfadeSynced, isTrue);
      },
    );

    test(
      'suppresses banner pre-trigger while app is in background and resumes when foregrounded',
      () async {
        final handler = _BannerTestAudioHandler();
        final state = await createReadyState(
          handler,
          track1: track1,
          track2: track2,
          crossfadeEnabled: true,
          crossfadeDuration: 4,
        );
        addTearDown(() async {
          await handler.dispose();
        });

        state.onAppLifecyclePaused();
        handler.positionCtrl.add(const Duration(seconds: 115));
        await Future<void>.delayed(Duration.zero);
        expect(state.bannerTrack?.id, track1.id);
        expect(state.isBannerCrossfadeSynced, isFalse);

        state.onAppLifecycleResumed();
        handler.positionCtrl.add(const Duration(milliseconds: 115200));
        await Future<void>.delayed(Duration.zero);
        expect(state.bannerTrack?.id, track2.id);
        expect(state.isBannerCrossfadeSynced, isTrue);
      },
    );

    test(
      'does NOT pre-trigger prematurely on short tracks (duration <= x + 4s)',
      () async {
        const shortTrack = Track(
          id: 'trk_short_01',
          title: 'Short Interlude',
          artist: 'Artist A',
          duration: 8,
        );
        final handler = _BannerTestAudioHandler();
        final state = await createReadyState(
          handler,
          track1: shortTrack,
          track2: track2,
          crossfadeEnabled: true,
          crossfadeDuration: 4,
        );
        addTearDown(() async {
          await handler.dispose();
        });

        // 3s into an 8s track => remaining = 5.0s <= 6.0s, but duration (8) <= x + 4 (8)
        handler.positionCtrl.add(const Duration(seconds: 3));
        await Future<void>.delayed(Duration.zero);
        expect(state.bannerTrack?.id, shortTrack.id);
        expect(state.isBannerCrossfadeSynced, isFalse);
      },
    );

    test(
      'does NOT pre-trigger when crossfadeEnabled is false',
      () async {
        final handler = _BannerTestAudioHandler();
        final state = await createReadyState(
          handler,
          track1: track1,
          track2: track2,
          crossfadeEnabled: false,
          crossfadeDuration: 4,
        );
        addTearDown(() async {
          await handler.dispose();
        });

        handler.positionCtrl.add(const Duration(seconds: 115));
        await Future<void>.delayed(Duration.zero);
        expect(state.bannerTrack?.id, track1.id);
        expect(state.isBannerCrossfadeSynced, isFalse);
      },
    );
  });

  group('SciFiCoverTransition R3 duration & curve pacing', () {
    testWidgets(
      'SciFiCoverTransition with honorFullDuration: true runs full 6000ms even in lowEndMode: true with smooth easeInOutCubic pacing',
      (tester) async {
        Widget buildCover(String key) {
          return MaterialApp(
            theme: AppTheme.buildTheme(false),
            home: Scaffold(
              body: Center(
                child: SciFiCoverTransition(
                  url: '',
                  trackKey: key,
                  size: 200,
                  lowEndMode: true,
                  honorFullDuration: true,
                  transitionDuration: const Duration(milliseconds: 6000),
                ),
              ),
            ),
          );
        }

        await tester.pumpWidget(buildCover('track-1'));
        await tester.pump();

        // Trigger transition to track-2
        await tester.pumpWidget(buildCover('track-2'));
        await tester.pump();

        // At 25% elapsed (1500ms of 6000ms): Curves.easeInOutCubic(0.25) == 0.15625
        // So the transition must NOT already be >75% done!
        await tester.pump(const Duration(milliseconds: 1500));

        // Incoming cover's Transform.translate sits inside SciFiCoverTransition
        final translates = tester.widgetList<Transform>(
          find.descendant(
            of: find.byType(SciFiCoverTransition),
            matching: find.byType(Transform),
          ),
        ).where((t) {
          // Filter Transform.translate widgets (m[12] = dx)
          final dx = t.transform.storage[12];
          return dx.abs() > 0.01;
        }).toList();

        // Both outgoing (negative dx) and incoming (positive dx) must still be present
        expect(translates.length, 2);
        final incomingDx = translates
            .map((t) => t.transform.storage[12])
            .firstWhere((dx) => dx > 0);
        // At t = Curves.easeInOutCubic(0.25) = 0.0625, inDxFactor ~ 0.873 => dx ~ 161-175px (< 25% of travel done!)
        expect(incomingDx, greaterThan(120.0));
        expect(incomingDx, lessThan(208.0));

        // At 5850ms (97.5% elapsed), animation must STILL be running (not cut off early!)
        await tester.pump(const Duration(milliseconds: 4350));
        final stillAnimatingTranslates = tester.widgetList<Transform>(
          find.descendant(
            of: find.byType(SciFiCoverTransition),
            matching: find.byType(Transform),
          ),
        ).where((t) => t.transform.storage[12].abs() > 0.01).toList();
        expect(stillAnimatingTranslates, isNotEmpty);

        // At 6100ms total (> 6000ms), transition completes cleanly
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pump();
        final finishedTranslates = tester.widgetList<Transform>(
          find.descendant(
            of: find.byType(SciFiCoverTransition),
            matching: find.byType(Transform),
          ),
        ).where((t) => t.transform.storage[12].abs() > 0.01).toList();
        expect(finishedTranslates, isEmpty);

        await tester.pump(const Duration(seconds: 11));
      },
    );

    testWidgets(
      'SciFiCoverTransition with honorFullDuration: false clamps in lowEndMode: true to 550ms',
      (tester) async {
        Widget buildCover(String key) {
          return MaterialApp(
            theme: AppTheme.buildTheme(false),
            home: Scaffold(
              body: Center(
                child: SciFiCoverTransition(
                  url: '',
                  trackKey: key,
                  size: 200,
                  lowEndMode: true,
                  honorFullDuration: false,
                  transitionDuration: const Duration(milliseconds: 6000),
                ),
              ),
            ),
          );
        }

        await tester.pumpWidget(buildCover('track-1'));
        await tester.pump();
        await tester.pumpWidget(buildCover('track-2'));
        await tester.pump();

        // After 600ms, clamped 550ms animation is already finished
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();
        final finishedTranslates = tester.widgetList<Transform>(
          find.descendant(
            of: find.byType(SciFiCoverTransition),
            matching: find.byType(Transform),
          ),
        ).where((t) => t.transform.storage[12].abs() > 0.01).toList();
        expect(finishedTranslates, isEmpty);

        await tester.pump(const Duration(seconds: 11));
      },
    );
  });
}
