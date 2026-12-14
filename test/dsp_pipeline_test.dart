import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/services/backup_stream_service.dart';
import 'package:khangamnhac_mobile/services/dsp_service.dart';
import 'package:khangamnhac_mobile/services/encrypted_smart_cache_service.dart';
import 'package:khangamnhac_mobile/services/head_cache_service.dart';
import 'package:khangamnhac_mobile/services/hive_cache_service.dart';
import 'package:khangamnhac_mobile/services/hybrid_music_resolver.dart';
import 'package:khangamnhac_mobile/services/progressive_audio_cache_service.dart';
import 'package:khangamnhac_mobile/services/soundcloud_service.dart';
import 'package:khangamnhac_mobile/services/youtube_stream_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' hide Playlist;

class _HlsOnlyFakeTransport implements InnerTubeTransport {
  @override
  Future<InnerTubeTransportResponse?> fetchWebSession(
    String url, {
    required Map<String, String> headers,
    Duration timeout = const Duration(seconds: 5),
  }) async =>
      null;

  @override
  Future<InnerTubeTransportResponse?> postPlayer({
    required String clientName,
    required String url,
    required Map<String, String> headers,
    required Map<String, dynamic> body,
    Duration timeout = const Duration(seconds: 4),
  }) async {
    if (clientName == 'IOS') {
      return const InnerTubeTransportResponse(
        statusCode: 200,
        body: {
          'playabilityStatus': {'status': 'OK'},
          'videoDetails': {'lengthSeconds': '180'},
          'streamingData': {
            'hlsManifestUrl':
                'https://manifest.googlevideo.com/api/manifest/hls_playlist/id/dsp_hls_only.m3u8',
          },
        },
      );
    }
    return null;
  }

  @override
  Future<StreamManifest?> getExplodeManifest(
    String videoId,
    YoutubeApiClient client,
  ) async =>
      null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const dspChannel = MethodChannel('khang_music/dsp');

  group('DspConfig clamping & validation', () {
    test('clamps eqBands [-12, 12], bassBoost [0, 1000], loudnessGainMb [0, 600]', () {
      final cfg = DspConfig.fromJson({
        'eqEnabled': true,
        'eqPreset': 'Custom',
        'eqBands': [-24, -12, -5.5, 0, 3.25, 6, 12, 18, 99, -99],
        'reverbEnabled': true,
        'reverbMode': 'unknown_mode',
        'bassBoost': 1500,
        'audio8DEnabled': true,
        'loudnessGainMb': 1200,
      });

      expect(cfg.eqBands, [-12.0, -12.0, -5.5, 0.0, 3.25, 6.0, 12.0, 12.0, 12.0, -12.0]);
      expect(cfg.reverbMode, 'room');
      expect(cfg.bassBoost, 1000);
      expect(cfg.loudnessGainMb, 600);
      expect(cfg.hasAnyActive, isTrue);

      final lowClamp = DspConfig.fromJson({
        'eqBands': [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        'reverbMode': 'plate',
        'bassBoost': -200,
        'loudnessGainMb': -50,
      });
      expect(lowClamp.reverbMode, 'plate');
      expect(lowClamp.bassBoost, 0);
      expect(lowClamp.loudnessGainMb, 0);
      expect(lowClamp.hasAnyActive, isFalse);
    });
  });

  group('DspService MethodChannel contract & dual-deck Android/iOS tracking', () {
    late List<MethodCall> calls;
    dynamic Function(MethodCall call)? handlerOverride;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      calls = <MethodCall>[];
      handlerOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(dspChannel, (call) async {
        calls.add(call);
        if (handlerOverride != null) {
          return handlerOverride!(call);
        }
        if (call.method == 'applyDsp') {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          return {
            'ok': true,
            'sessionId': args['sessionId'],
            'offloadDisabled': true,
            'eqActive': args['eqEnabled'],
            'reverbActive': args['reverbEnabled'],
            'audio8DLfoActive': args['audio8DEnabled'],
            'attached': true,
            'hlsSkipped': false,
          };
        }
        return true;
      });
      await DspService.instance.releaseAll();
      await DspService.instance.updateConfig(const DspConfig());
      calls.clear();
    });

    tearDown(() async {
      DspService.instance.setPlatformForTest();
      await DspService.instance.releaseAll();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(dspChannel, null);
    });

    test('forwards EQ, Reverb (room/hall/plate), 8D, BassBoost, LoudnessGain on Android', () async {
      DspService.instance.setPlatformForTest(isAndroid: true, isIos: false);
      await DspService.instance.attachToSession(101);
      expect(DspService.instance.activeSessionId, 101);

      for (final mode in const ['room', 'hall', 'plate']) {
        final cfg = DspConfig(
          eqEnabled: true,
          eqPreset: 'Rock',
          eqBands: const [5, 4, 2, 1, -1, -1, 2, 4, 5, 5],
          reverbEnabled: true,
          reverbMode: mode,
          bassBoost: 650,
          audio8DEnabled: true,
          loudnessGainMb: 350,
        );
        await DspService.instance.updateConfig(cfg);
        final last = calls.lastWhere((c) => c.method == 'applyDsp');
        final args = Map<String, dynamic>.from(last.arguments as Map);
        expect(args['sessionId'], 101);
        expect(args['eqEnabled'], isTrue);
        expect(args['eqBands'], [5.0, 4.0, 2.0, 1.0, -1.0, -1.0, 2.0, 4.0, 5.0, 5.0]);
        expect(args['reverbEnabled'], isTrue);
        expect(args['reverbMode'], mode);
        expect(args['bassBoost'], 650);
        expect(args['audio8DEnabled'], isTrue);
        expect(args['loudnessGainMb'], 350);
        expect(DspService.instance.lastStatus?['offloadDisabled'], isTrue);
      }
    });

    test('dispatches clean bypass applyDsp(all false) when transitioning active -> off even if _lastStatus is null', () async {
      DspService.instance.setPlatformForTest(isAndroid: true, isIos: false);
      // Simulate platform returning null (so _lastStatus stays null, only _lastAppliedConfig is active)
      handlerOverride = (call) async => null;

      await DspService.instance.attachToSession(77);
      await DspService.instance.updateConfig(
        const DspConfig(
          eqEnabled: true,
          eqBands: [4, 3, 2, 0, 0, 0, 1, 2, 3, 4],
          reverbEnabled: true,
          reverbMode: 'hall',
          bassBoost: 400,
          audio8DEnabled: true,
          loudnessGainMb: 250,
        ),
      );
      expect(calls.where((c) => c.method == 'applyDsp').length, 1);

      // Transition active -> all off: MUST still dispatch applyDsp with all flags false!
      await DspService.instance.updateConfig(const DspConfig());
      final applyCalls = calls.where((c) => c.method == 'applyDsp').toList();
      expect(applyCalls.length, 2);
      final offArgs = Map<String, dynamic>.from(applyCalls.last.arguments as Map);
      expect(offArgs['sessionId'], 77);
      expect(offArgs['eqEnabled'], isFalse);
      expect(offArgs['reverbEnabled'], isFalse);
      expect(offArgs['bassBoost'], 0);
      expect(offArgs['audio8DEnabled'], isFalse);
      expect(offArgs['loudnessGainMb'], 0);

      // Subsequent redundant off update with no prior active state does not spam channel
      calls.clear();
      handlerOverride = null;
      await DspService.instance.releaseAll();
      calls.clear();
      await DspService.instance.attachToSession(78);
      await DspService.instance.updateConfig(const DspConfig());
      expect(calls.where((c) => c.method == 'applyDsp'), isEmpty);
    });

    test('tracks Android dual-deck session attach (sessionA -> sessionB) and re-applies cleanly', () async {
      DspService.instance.setPlatformForTest(isAndroid: true, isIos: false);
      const activeCfg = DspConfig(
        eqEnabled: true,
        eqBands: [3, 2, 1, 0, 0, 0, 1, 2, 3, 4],
        audio8DEnabled: true,
      );
      await DspService.instance.updateConfig(activeCfg);

      await DspService.instance.attachToSession(201);
      expect(DspService.instance.activeSessionId, 201);
      expect(DspService.instance.knownSessionIds, [201]);

      // Attaching second crossfade deck (sessionB = 202) tracks both & dispatches for 202
      await DspService.instance.attachToSession(202);
      expect(DspService.instance.activeSessionId, 202);
      expect(DspService.instance.knownSessionIds, [201, 202]);

      final applySessionIds = calls
          .where((c) => c.method == 'applyDsp')
          .map((c) => (c.arguments as Map)['sessionId'])
          .toList();
      expect(applySessionIds, [201, 202]);

      // Re-attaching same sessionB with unchanged config deduplicates
      await DspService.instance.attachToSession(202);
      expect(calls.where((c) => c.method == 'applyDsp').length, 2);

      // Swapping back to sessionA re-applies because sessionId != _lastAppliedSessionId
      await DspService.instance.attachToSession(201);
      expect(DspService.instance.activeSessionId, 201);
      expect(calls.where((c) => c.method == 'applyDsp').length, 3);
      expect(
        (calls.last.arguments as Map)['sessionId'],
        201,
      );

      await DspService.instance.releaseAll();
      expect(DspService.instance.activeSessionId, isNull);
      expect(DspService.instance.knownSessionIds, isEmpty);
    });

    test('dispatches applyDsp on iOS with sessionId=1 without requiring Android sessionId', () async {
      DspService.instance.setPlatformForTest(isAndroid: false, isIos: true);
      await DspService.instance.updateConfig(
        const DspConfig(reverbEnabled: true, reverbMode: 'plate'),
      );
      final applyCalls = calls.where((c) => c.method == 'applyDsp').toList();
      expect(applyCalls.length, 1);
      final args = Map<String, dynamic>.from(applyCalls.first.arguments as Map);
      expect(args['sessionId'], 1);
      expect(args['reverbEnabled'], isTrue);
      expect(args['reverbMode'], 'plate');
    });
  });

  group('iOS DSP progressive preference over HLS', () {
    test('HybridMusicResolver.shouldPreferProgressiveOverHls is true only when iOS and DSP active', () {
      expect(
        HybridMusicResolver.shouldPreferProgressiveOverHls(
          isIosOverride: true,
          dspActiveOverride: true,
        ),
        isTrue,
      );
      expect(
        HybridMusicResolver.shouldPreferProgressiveOverHls(
          isIosOverride: true,
          dspActiveOverride: false,
        ),
        isFalse,
      );
      expect(
        HybridMusicResolver.shouldPreferProgressiveOverHls(
          isIosOverride: false,
          dspActiveOverride: true,
        ),
        isFalse,
      );
    });

    test('SoundCloudService.prioritizeTranscodings prefers progressive MP3/M4A over HLS and skips Ogg on iOS', () {
      final raw = <Map<dynamic, dynamic>>[
        {
          'url': 'https://api-v2.soundcloud.com/media/hls-mp3',
          'snipped': false,
          'format': {'protocol': 'hls', 'mime_type': 'audio/mpeg'},
        },
        {
          'url': 'https://api-v2.soundcloud.com/media/prog-ogg',
          'snipped': false,
          'format': {'protocol': 'progressive', 'mime_type': 'audio/ogg; codecs="opus"'},
        },
        {
          'url': 'https://api-v2.soundcloud.com/media/prog-m4a',
          'snipped': false,
          'format': {'protocol': 'progressive', 'mime_type': 'audio/mp4; codecs="mp4a.40.2"'},
        },
        {
          'url': 'https://api-v2.soundcloud.com/media/prog-mp3',
          'snipped': false,
          'format': {'protocol': 'progressive', 'mime_type': 'audio/mpeg'},
        },
      ];

      final iosPrioritized = SoundCloudService.prioritizeTranscodings(
        raw,
        isIosOverride: true,
        dspActiveOverride: true,
      );
      expect(
        iosPrioritized.map((t) => t['url']).toList(),
        [
          'https://api-v2.soundcloud.com/media/prog-mp3',
          'https://api-v2.soundcloud.com/media/prog-m4a',
          'https://api-v2.soundcloud.com/media/hls-mp3',
        ],
      );

      // When only HLS is available on iOS, it still returns HLS so playback never breaks
      final hlsOnly = SoundCloudService.prioritizeTranscodings(
        [raw.first],
        isIosOverride: true,
        dspActiveOverride: true,
      );
      expect(hlsOnly.length, 1);
      expect(hlsOnly.first['url'], 'https://api-v2.soundcloud.com/media/hls-mp3');
    });

    test('HybridMusicResolver.resolve falls back to YouTube HLS on iOS with DSP active when progressive MP4 is absent', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('khang_dsp_hls_fb_');
      const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathChannel, (call) async => tempDir.path);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(dspChannel, (call) async => {'ok': true});

      final prevBackup = BackupStreamService.enabled;
      BackupStreamService.enabled = false;
      await HiveCacheService.init();
      await ProgressiveAudioCacheService.instance.init();
      await HeadCacheService.init();
      await EncryptedSmartCacheService.instance.init();
      YoutubeStreamService.instance.resetHealthForTest();
      YoutubeStreamService.instance.setTransportForTest(_HlsOnlyFakeTransport());

      try {
        DspService.instance.setPlatformForTest(isAndroid: false, isIos: true);
        HybridMusicResolver.debugIsIosOverride = true;
        await DspService.instance.updateConfig(
          const DspConfig(eqEnabled: true, eqBands: [3, 2, 0, 0, 0, 0, 0, 0, 2, 3]),
        );

        const track = Track(
          id: 'dspHlsFb001',
          title: 'HLS Fallback Track',
          artist: 'Artist',
          duration: 180,
        );
        final resolved = await HybridMusicResolver.resolve(track: track);
        expect(resolved, isNotNull);
        expect(resolved!.url, contains('.m3u8'));
        expect(resolved.source, 'YT_HLS');
      } finally {
        BackupStreamService.enabled = prevBackup;
        HybridMusicResolver.debugIsIosOverride = null;
        DspService.instance.setPlatformForTest();
        await DspService.instance.releaseAll();
        await DspService.instance.updateConfig(const DspConfig());
        YoutubeStreamService.instance.setTransportForTest(null);
        YoutubeStreamService.instance.resetHealthForTest();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(dspChannel, null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pathChannel, null);
        try {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        } catch (_) {}
      }
    });
  });
}
