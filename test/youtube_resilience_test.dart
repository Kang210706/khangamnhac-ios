import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/services/audio_handler.dart';
import 'package:khangamnhac_mobile/services/encrypted_smart_cache_service.dart';
import 'package:khangamnhac_mobile/services/fast_stream_resolver.dart';
import 'package:khangamnhac_mobile/services/head_cache_service.dart';
import 'package:khangamnhac_mobile/services/hive_cache_service.dart';
import 'package:khangamnhac_mobile/services/hybrid_music_resolver.dart';
import 'package:khangamnhac_mobile/services/local_hybrid_audio_proxy.dart';
import 'package:khangamnhac_mobile/services/network_speed_estimator.dart';
import 'package:khangamnhac_mobile/services/progressive_audio_cache_service.dart';
import 'package:khangamnhac_mobile/services/remote_config_service.dart';
import 'package:khangamnhac_mobile/services/youtube_stream_service.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' hide Playlist;

typedef _PlayerHandler = Future<InnerTubeTransportResponse?> Function(
  String clientName,
  Map<String, dynamic> body,
  Map<String, String> headers,
);

class _FakeInnerTubeTransport implements InnerTubeTransport {
  final _PlayerHandler onPostPlayer;
  final Future<StreamManifest?> Function(
    String videoId,
    YoutubeApiClient client,
  )? onExplodeManifest;
  final List<String> playerCallLog = [];
  int webSessionCalls = 0;

  _FakeInnerTubeTransport({
    required this.onPostPlayer,
    this.onExplodeManifest,
  });

  @override
  Future<InnerTubeTransportResponse?> fetchWebSession(
    String url, {
    required Map<String, String> headers,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    webSessionCalls++;
    return const InnerTubeTransportResponse(
      statusCode: 200,
      rawText: '{"VISITOR_DATA":"CgtTestVisitorData1234567890"}',
      headers: {
        'set-cookie': ['YSC=abc123; Path=/; HttpOnly'],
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
    playerCallLog.add(clientName);
    return onPostPlayer(clientName, body, headers);
  }

  @override
  Future<StreamManifest?> getExplodeManifest(
    String videoId,
    YoutubeApiClient client,
  ) {
    if (onExplodeManifest != null) {
      return onExplodeManifest!(videoId, client);
    }
    return Future.value(null);
  }
}

InnerTubeTransportResponse _okAdaptiveResponse({
  required String clientTag,
  int itag = 140,
  int bitrate = 128000,
  String mimeType = 'audio/mp4; codecs="mp4a.40.2"',
  int contentLength = 4000000,
}) {
  return InnerTubeTransportResponse(
    statusCode: 200,
    body: {
      'playabilityStatus': {'status': 'OK'},
      'streamingData': {
        'adaptiveFormats': [
          {
            'itag': itag,
            'url':
                'https://rr1.googlevideo.com/videoplayback?itag=$itag&c=$clientTag&clen=$contentLength&expire=2000000000',
            'mimeType': mimeType,
            'bitrate': bitrate,
            'contentLength': '$contentLength',
          },
        ],
      },
    },
  );
}

void main() {
  const testTrack = Track(
    id: 'dQw4w9WgXcQ',
    title: 'Resilience Test Track',
    artist: 'Test Artist',
    duration: 210,
  );

  setUp(() {
    NetworkSpeedEstimator.instance.resetForTest();
    YoutubeStreamService.lowEndMode = false;
  });

  group('Multi-client YouTube fallback chain', () {
    test('falls back to ANDROID_VR when VISIONOS returns HTTP 403', () async {
      final transport = _FakeInnerTubeTransport(
        onPostPlayer: (clientName, body, headers) async {
          if (clientName == 'VISIONOS') {
            return const InnerTubeTransportResponse(statusCode: 403);
          }
          if (clientName == 'ANDROID_VR') {
            expect(
              body['context']['client']['clientVersion'],
              RemoteConfigService.current.androidVrClientVersion,
            );
            return _okAdaptiveResponse(clientTag: 'ANDROID_VR', itag: 140);
          }
          return null;
        },
      );

      final svc = YoutubeStreamService.forTesting(transport: transport);
      final entry = await svc.resolveStreamEntry(testTrack, forceRefresh: true);

      expect(entry, isNotNull);
      expect(entry!.url, contains('c=ANDROID_VR'));
      expect(transport.playerCallLog, ['VISIONOS', 'ANDROID_VR']);
    });

    test(
      'falls back to TVHTML5_SIMPLY_EMBEDDED_PLAYER when VISIONOS is LOGIN_REQUIRED and ANDROID_VR is UNPLAYABLE',
      () async {
        final transport = _FakeInnerTubeTransport(
          onPostPlayer: (clientName, body, headers) async {
            if (clientName == 'VISIONOS') {
              return const InnerTubeTransportResponse(
                statusCode: 200,
                body: {
                  'playabilityStatus': {'status': 'LOGIN_REQUIRED'},
                },
              );
            }
            if (clientName == 'ANDROID_VR') {
              return const InnerTubeTransportResponse(
                statusCode: 200,
                body: {
                  'playabilityStatus': {'status': 'UNPLAYABLE'},
                },
              );
            }
            if (clientName == 'TVHTML5_SIMPLY_EMBEDDED_PLAYER') {
              expect(
                body['thirdParty']?['embedUrl'],
                'https://www.youtube.com/',
              );
              return _okAdaptiveResponse(
                clientTag: 'TVHTML5_SIMPLY_EMBEDDED_PLAYER',
                itag: 140,
              );
            }
            return null;
          },
        );

        final svc = YoutubeStreamService.forTesting(transport: transport);
        final entry = await svc.resolveStreamEntry(
          testTrack,
          forceRefresh: true,
        );

        expect(entry, isNotNull);
        expect(entry!.url, contains('c=TVHTML5_SIMPLY_EMBEDDED_PLAYER'));
        // VISIONOS retries once on LOGIN_REQUIRED after web session refresh.
        expect(transport.playerCallLog, [
          'VISIONOS',
          'VISIONOS',
          'ANDROID_VR',
          'TVHTML5_SIMPLY_EMBEDDED_PLAYER',
        ]);
      },
    );

    test(
      'falls back to IOS HLS and ANDROID progressive itag=18 when higher tiers fail or timeout',
      () async {
        final iosTransport = _FakeInnerTubeTransport(
          onPostPlayer: (clientName, body, headers) async {
            if (clientName == 'VISIONOS') {
              throw TimeoutException('VISIONOS timed out');
            }
            if (clientName == 'ANDROID_VR' ||
                clientName == 'TVHTML5_SIMPLY_EMBEDDED_PLAYER') {
              return const InnerTubeTransportResponse(statusCode: 403);
            }
            if (clientName == 'IOS') {
              return const InnerTubeTransportResponse(
                statusCode: 200,
                body: {
                  'playabilityStatus': {'status': 'OK'},
                  'streamingData': {
                    'hlsManifestUrl':
                        'https://manifest.googlevideo.com/api/manifest/hls_playlist/c/IOS/index.m3u8',
                  },
                },
              );
            }
            return null;
          },
        );

        final svcIos = YoutubeStreamService.forTesting(transport: iosTransport);
        final iosEntry = await svcIos.resolveStreamEntry(
          testTrack,
          forceRefresh: true,
        );
        expect(iosEntry, isNotNull);
        expect(iosEntry!.container, 'm3u8');
        expect(iosEntry.url, contains('.m3u8'));

        final androidTransport = _FakeInnerTubeTransport(
          onPostPlayer: (clientName, body, headers) async {
            if (clientName == 'ANDROID') {
              return const InnerTubeTransportResponse(
                statusCode: 200,
                body: {
                  'playabilityStatus': {'status': 'OK'},
                  'streamingData': {
                    'formats': [
                      {
                        'itag': 18,
                        'url':
                            'https://rr2.googlevideo.com/videoplayback?itag=18&c=ANDROID&clen=5500000',
                        'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
                        'bitrate': 192000,
                        'contentLength': '5500000',
                      },
                    ],
                    'adaptiveFormats': [
                      {
                        'itag': 140,
                        'url':
                            'https://rr2.googlevideo.com/videoplayback?itag=140&c=ANDROID&clen=3000000',
                        'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                        'bitrate': 128000,
                      },
                    ],
                  },
                },
              );
            }
            return const InnerTubeTransportResponse(statusCode: 403);
          },
        );

        final svcAndroid = YoutubeStreamService.forTesting(
          transport: androidTransport,
        );
        final androidEntry = await svcAndroid.resolveStreamEntry(
          testTrack,
          forceRefresh: true,
        );
        expect(androidEntry, isNotNull);
        expect(androidEntry!.url, contains('itag=18'));
      },
    );

    test(
      'falls back to YoutubeExplode tier when all direct InnerTube clients fail',
      () async {
        final fakeStreamInfo = AudioOnlyStreamInfo.fromJson({
          'videoId': {'value': 'dQw4w9WgXcQ'},
          'tag': 140,
          'url':
              'https://rr4.googlevideo.com/videoplayback?itag=140&c=ANDROID_SDKLESS&clen=2100000',
          'container': {'name': 'mp4'},
          'size': {'totalBytes': 2100000},
          'bitrate': {'bitsPerSecond': 128000},
          'audioCodec': 'mp4a.40.2',
          'qualityLabel': 'medium',
          'fragments': <dynamic>[],
          'codec': 'audio/mp4; codecs="mp4a.40.2"',
          'audioTrack': null,
        });

        final explodeClientsTried = <YoutubeApiClient>[];
        final transport = _FakeInnerTubeTransport(
          onPostPlayer: (_, __, ___) async =>
              const InnerTubeTransportResponse(statusCode: 403),
          onExplodeManifest: (videoId, client) async {
            explodeClientsTried.add(client);
            if (client == YoutubeApiClient.tv) {
              return StreamManifest([fakeStreamInfo]);
            }
            return null;
          },
        );

        final svc = YoutubeStreamService.forTesting(transport: transport);
        final entry = await svc.resolveStreamEntry(
          testTrack,
          forceRefresh: true,
        );

        expect(entry, isNotNull);
        expect(entry!.url, contains('c=ANDROID_SDKLESS'));
        expect(
          explodeClientsTried,
          [YoutubeApiClient.androidSdkless, YoutubeApiClient.tv],
        );

        // When allowExplodeFallback is false, Explode tier is skipped.
        explodeClientsTried.clear();
        final noExplode = await svc.resolveStreamEntry(
          testTrack,
          forceRefresh: true,
          allowExplodeFallback: false,
        );
        expect(noExplode, isNull);
        expect(explodeClientsTried, isEmpty);
      },
    );
  });

  group('Per-client cooldown & global circuit breaker', () {
    test(
      'VISIONOS enters 3-minute cooldown after 3 failures and auto-recovers after 3 minutes',
      () async {
        var fakeNow = DateTime(2026, 12, 13, 12, 0, 0);
        final transport = _FakeInnerTubeTransport(
          onPostPlayer: (clientName, body, headers) async {
            if (clientName == 'VISIONOS') {
              return const InnerTubeTransportResponse(statusCode: 403);
            }
            if (clientName == 'ANDROID_VR') {
              return _okAdaptiveResponse(clientTag: 'ANDROID_VR');
            }
            return null;
          },
        );

        final svc = YoutubeStreamService.forTesting(
          transport: transport,
          clock: () => fakeNow,
        );

        for (int i = 0; i < 3; i++) {
          final res = await svc.resolveStreamEntry(testTrack, forceRefresh: true);
          expect(res, isNotNull);
        }
        expect(svc.isClientInCooldown('VISIONOS'), isTrue);

        transport.playerCallLog.clear();
        // 4th attempt within cooldown skips VISIONOS immediately.
        await svc.resolveStreamEntry(testTrack, forceRefresh: true);
        expect(transport.playerCallLog, ['ANDROID_VR']);

        // Advance past 3-minute client cooldown.
        fakeNow = fakeNow.add(const Duration(minutes: 3, seconds: 1));
        expect(svc.isClientInCooldown('VISIONOS'), isFalse);

        transport.playerCallLog.clear();
        await svc.resolveStreamEntry(testTrack, forceRefresh: true);
        expect(transport.playerCallLog.first, 'VISIONOS');
      },
    );

    test(
      'global isYtCircuitOpen trips after 3 full failures and auto-resets after bounded window',
      () async {
        var fakeNow = DateTime(2026, 12, 13, 12, 0, 0);
        var shouldSucceed = false;

        final transport = _FakeInnerTubeTransport(
          onPostPlayer: (clientName, body, headers) async {
            if (shouldSucceed && clientName == 'VISIONOS') {
              return _okAdaptiveResponse(clientTag: 'VISIONOS');
            }
            return const InnerTubeTransportResponse(statusCode: 403);
          },
        );

        final svc = YoutubeStreamService.forTesting(
          transport: transport,
          clock: () => fakeNow,
        );

        expect(svc.isYtCircuitOpen, isFalse);
        for (int i = 0; i < 3; i++) {
          final res = await svc.resolveStreamEntry(testTrack, forceRefresh: true);
          expect(res, isNull);
        }
        expect(svc.isYtCircuitOpen, isTrue);

        // While open, resolveStreamEntry short-circuits without hitting network.
        transport.playerCallLog.clear();
        expect(
          await svc.resolveStreamEntry(testTrack, forceRefresh: true),
          isNull,
        );
        expect(transport.playerCallLog, isEmpty);

        // Advance 2m31s -> circuit auto-resets to half-open.
        fakeNow = fakeNow.add(const Duration(minutes: 2, seconds: 31));
        expect(svc.isYtCircuitOpen, isFalse);

        // Half-open probe fails -> immediately re-opens circuit.
        expect(
          await svc.resolveStreamEntry(testTrack, forceRefresh: true),
          isNull,
        );
        expect(svc.isYtCircuitOpen, isTrue);

        // Advance another 2m31s, allow VISIONOS to succeed -> closes circuit.
        fakeNow = fakeNow.add(const Duration(minutes: 2, seconds: 31));
        shouldSucceed = true;
        final recovered = await svc.resolveStreamEntry(
          testTrack,
          forceRefresh: true,
        );
        expect(recovered, isNotNull);
        expect(svc.isYtCircuitOpen, isFalse);
      },
    );
  });

  group('Cutoff detection, headers & adaptive quality selection', () {
    test(
      'isAdaptiveCutoffUrl allows safe full-session clients and rejects raw ANDROID/IOS adaptive URLs',
      () {
        expect(
          YoutubeStreamService.isAdaptiveCutoffUrl(
            'https://rr1.googlevideo.com/videoplayback?itag=140&c=VISIONOS',
          ),
          isFalse,
        );
        expect(
          YoutubeStreamService.isAdaptiveCutoffUrl(
            'https://rr1.googlevideo.com/videoplayback?itag=251&c=ANDROID_VR',
          ),
          isFalse,
        );
        expect(
          YoutubeStreamService.isAdaptiveCutoffUrl(
            'https://rr1.googlevideo.com/videoplayback?itag=140&c=TVHTML5_SIMPLY_EMBEDDED_PLAYER',
          ),
          isFalse,
        );
        expect(
          YoutubeStreamService.isAdaptiveCutoffUrl(
            'https://rr1.googlevideo.com/videoplayback?itag=18&c=ANDROID',
          ),
          isFalse,
        );
        expect(
          YoutubeStreamService.isAdaptiveCutoffUrl(
            'https://rr1.googlevideo.com/videoplayback?itag=140&c=ANDROID',
          ),
          isTrue,
        );
        expect(
          YoutubeStreamService.isAdaptiveCutoffUrl(
            'https://rr1.googlevideo.com/videoplayback?itag=251&c=IOS',
          ),
          isTrue,
        );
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
            reason: 'Expected $client non-HLS URL to be proxied on Android',
          );
        }
        expect(
          HybridMusicResolver.shouldProxyOnAndroid(
            'https://manifest.googlevideo.com/api/manifest/hls_playlist/index.m3u8',
          ),
          isFalse,
        );
      },
    );

    test('playbackHeadersForUrl provides explicit ANDROID_VR headers', () {
      final vrHeaders = YoutubeStreamService.playbackHeadersForUrl(
        'https://rr1.googlevideo.com/videoplayback?itag=140&c=ANDROID_VR',
      );
      expect(vrHeaders['User-Agent'], contains('youtube.vr.oculus'));

      final tvHeaders = YoutubeStreamService.playbackHeadersForUrl(
        'https://rr1.googlevideo.com/videoplayback?itag=140&c=TVHTML5_SIMPLY_EMBEDDED_PLAYER',
      );
      expect(tvHeaders['Origin'], 'https://www.youtube.com');
    });

    test(
      'selectBestAudioStream optimizes highest safe bitrate and enforces lowEnd/slow cap + iOS WebM exclusion',
      () {
        final formats = [
          {
            'itag': 139,
            'url': 'https://cdn.test/139',
            'mimeType': 'audio/mp4; codecs="mp4a.40.5"',
            'bitrate': 49000,
          },
          {
            'itag': 140,
            'url': 'https://cdn.test/140',
            'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
            'bitrate': 129000,
          },
          {
            'itag': 251,
            'url': 'https://cdn.test/251',
            'mimeType': 'audio/webm; codecs="opus"',
            'bitrate': 160000,
          },
          {
            'itag': 141,
            'url': 'https://cdn.test/141',
            'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
            'bitrate': 256000,
          },
          {
            'itag': 774,
            'url': 'https://cdn.test/774',
            'mimeType': 'audio/webm; codecs="opus"',
            'bitrate': 350000,
          },
        ];

        // Healthy Android: picks highest <= 280000 (itag 141 @ 256kbps).
        final healthyAndroid = YoutubeStreamService.selectBestAudioStream(
          adaptiveFormats: formats,
          sourcePrefix: 'VISIONOS',
          isIos: false,
          lowEnd: false,
          slowNetwork: false,
        );
        expect(healthyAndroid?.source, 'VISIONOS_141');
        expect(healthyAndroid?.bitrate, 256000);

        // Android without itag 141 picks Opus 251 @ 160kbps over AAC 140 @ 129kbps.
        final healthyOpus = YoutubeStreamService.selectBestAudioStream(
          adaptiveFormats: formats.where((f) => f['itag'] != 141).toList(),
          sourcePrefix: 'VISIONOS',
          isIos: false,
          lowEnd: false,
          slowNetwork: false,
        );
        expect(healthyOpus?.source, 'VISIONOS_251');
        expect(healthyOpus?.container, 'webm');

        // iOS excludes WebM/Opus even when Opus has higher bitrate than 140.
        final iosPick = YoutubeStreamService.selectBestAudioStream(
          adaptiveFormats: formats.where((f) => f['itag'] != 141).toList(),
          sourcePrefix: 'VISIONOS',
          isIos: true,
          lowEnd: false,
          slowNetwork: false,
        );
        expect(iosPick?.source, 'VISIONOS_140');
        expect(iosPick?.container, 'mp4');

        // Low-end mode caps bitrate at <= 140000 bps.
        final lowEndPick = YoutubeStreamService.selectBestAudioStream(
          adaptiveFormats: formats,
          sourcePrefix: 'VISIONOS',
          isIos: false,
          lowEnd: true,
          slowNetwork: false,
        );
        expect(lowEndPick?.source, 'VISIONOS_140');
        expect(lowEndPick!.bitrate, lessThanOrEqualTo(140000));

        // Slow network via NetworkSpeedEstimator caps bitrate at <= 140000 bps.
        NetworkSpeedEstimator.instance.recordSample(
          bytes: 12000,
          elapsedMs: 1000, // 96 kbps < 280 kbps
        );
        expect(NetworkSpeedEstimator.instance.isSlowNetwork, isTrue);
        final slowNetPick = YoutubeStreamService.selectBestAudioStream(
          adaptiveFormats: formats,
          sourcePrefix: 'ANDROID_VR',
          isIos: false,
        );
        expect(slowNetPick?.source, 'ANDROID_VR_140');
        expect(slowNetPick!.bitrate, lessThanOrEqualTo(140000));
      },
    );

    test('FastStreamResolver excludes audio/webm on iOS', () {
      final streams = [
        {
          'url': 'https://piped.test/opus.webm',
          'mimeType': 'audio/webm; codecs="opus"',
          'bitrate': 160000,
        },
        {
          'url': 'https://piped.test/aac.m4a',
          'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
          'bitrate': 128000,
        },
      ];
      final iosCand = FastStreamResolver.selectBestFastStreamCandidate(
        streams,
        source: 'PIPED',
        isIos: true,
      );
      expect(iosCand?.url, 'https://piped.test/aac.m4a');

      final webmOnly = FastStreamResolver.selectBestFastStreamCandidate(
        [streams.first],
        source: 'PIPED',
        isIos: true,
      );
      expect(webmOnly, isNull);
    });
  });

  group('LocalHybridAudioProxy mid-stream 403 refresh', () {
    test(
      'continues streaming cleanly when client fallback returns a different contentLength',
      () async {
        // 1.5 MB payload (> 256 KB initial + 1 MB chunk so proxy issues at least 3 range requests).
        final totalOldBytes = 1500000;
        final totalNewBytes = 1505000; // Intentionally differs from totalOldBytes.
        final payloadOld = Uint8List.fromList(
          List<int>.generate(totalOldBytes, (i) => i & 0xFF),
        );
        final payloadNew = Uint8List.fromList(
          List<int>.generate(totalNewBytes, (i) => i & 0xFF),
        );

        final upstreamServer = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() => upstreamServer.close(force: true));

        var hitOldAfterChunk1 = false;
        upstreamServer.listen((req) async {
          final rangeHeader = req.headers.value('range') ?? 'bytes=0-';
          final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(rangeHeader);
          final start = int.parse(m!.group(1)!);
          final endParsed =
              (m.group(2) != null && m.group(2)!.isNotEmpty)
                  ? int.parse(m.group(2)!)
                  : null;

          if (req.uri.path == '/old') {
            if (start >= 1048576) {
              hitOldAfterChunk1 = true;
              req.response.statusCode = HttpStatus.forbidden;
              await req.response.close();
              return;
            }
            final end = (endParsed ?? (totalOldBytes - 1)).clamp(
              start,
              totalOldBytes - 1,
            );
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set(
              'Content-Range',
              'bytes $start-$end/$totalOldBytes',
            );
            req.response.add(payloadOld.sublist(start, end + 1));
            await req.response.close();
            return;
          }

          if (req.uri.path == '/new') {
            final end = (endParsed ?? (totalNewBytes - 1)).clamp(
              start,
              totalNewBytes - 1,
            );
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set(
              'Content-Range',
              'bytes $start-$end/$totalNewBytes',
            );
            req.response.add(payloadNew.sublist(start, end + 1));
            await req.response.close();
            return;
          }

          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
        });

        final oldUrl = 'http://127.0.0.1:${upstreamServer.port}/old?c=VISIONOS';
        final newUrl =
            'http://127.0.0.1:${upstreamServer.port}/new?c=ANDROID_VR';

        final transport = _FakeInnerTubeTransport(
          onPostPlayer: (clientName, body, headers) async {
            if (clientName == 'ANDROID_VR') {
              return InnerTubeTransportResponse(
                statusCode: 200,
                body: {
                  'playabilityStatus': {'status': 'OK'},
                  'streamingData': {
                    'adaptiveFormats': [
                      {
                        'itag': 140,
                        'url': newUrl,
                        'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                        'bitrate': 128000,
                        'contentLength': '$totalNewBytes',
                      },
                    ],
                  },
                },
              );
            }
            return const InnerTubeTransportResponse(statusCode: 403);
          },
        );

        final fakeStreamSvc = YoutubeStreamService.forTesting(
          transport: transport,
        );
        final proxy = LocalHybridAudioProxy.instance;
        proxy.streamServiceOverride = fakeStreamSvc;
        addTearDown(() => proxy.streamServiceOverride = null);

        final proxyUri = await proxy.buildStreamUri(
          streamKey: testTrack.id,
          track: testTrack,
          upstreamUrl: oldUrl,
          contentLength: totalOldBytes,
          mimeType: 'audio/mp4',
        );

        final client = HttpClient();
        addTearDown(() => client.close(force: true));
        final req = await client.getUrl(proxyUri);
        final res = await req.close();
        final chunks = await res.toList();
        final received = BytesBuilder(copy: false);
        for (final c in chunks) {
          received.add(c);
        }
        final bytes = received.takeBytes();

        expect(res.statusCode, HttpStatus.ok);
        expect(hitOldAfterChunk1, isTrue);
        expect(bytes.length, totalOldBytes);
        expect(utf8.decode(bytes.sublist(0, 16), allowMalformed: true).length, 16);
        expect(bytes, equals(payloadOld));
      },
    );
  });

  group('R2 Duration guard, search matching & proxy/cache integrity', () {
    test(
      'extractDurationSeconds and resolveStreamEntry capture authoritative duration from approxDurationMs / videoDetails',
      () async {
        expect(
          YoutubeStreamService.extractDurationSeconds(
            playerData: {
              'videoDetails': {'lengthSeconds': '215'},
              'streamingData': {
                'adaptiveFormats': [
                  {
                    'url': 'https://cdn.test/a',
                    'approxDurationMs': '214600',
                  },
                ],
              },
            },
            chosenUrl: 'https://cdn.test/a',
          ),
          215,
        );

        final transport = _FakeInnerTubeTransport(
          onPostPlayer: (clientName, body, headers) async {
            if (clientName == 'VISIONOS') {
              return const InnerTubeTransportResponse(
                statusCode: 200,
                body: {
                  'playabilityStatus': {'status': 'OK'},
                  'videoDetails': {'lengthSeconds': '248'},
                  'streamingData': {
                    'adaptiveFormats': [
                      {
                        'itag': 140,
                        'url':
                            'https://rr1.googlevideo.com/videoplayback?itag=140&c=VISIONOS&clen=3900000&expire=2000000000',
                        'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                        'bitrate': 128000,
                        'contentLength': '3900000',
                        'approxDurationMs': '248200',
                      },
                    ],
                  },
                },
              );
            }
            return const InnerTubeTransportResponse(statusCode: 403);
          },
        );
        final svc = YoutubeStreamService.forTesting(transport: transport);
        final entry = await svc.resolveStreamEntry(
          testTrack,
          forceRefresh: true,
        );
        expect(entry, isNotNull);
        expect(svc.getCachedDurationSecondsSync(testTrack.id), 248);
      },
    );

    test(
      'KhangAudioHandler.sanitizeDuration clamps anomalous ExoPlayer spikes while preserving legitimate MV length variance',
      () {
        // Normal official MV slightly longer than iTunes track duration (210 -> 240 <= 210*1.35+20 = 303.5)
        expect(
          KhangAudioHandler.sanitizeDuration(
            const Duration(seconds: 240),
            expectedSec: 210,
          ),
          const Duration(seconds: 240),
        );
        // Anomalous spike from missing Content-Length / VBR estimation -> clamped
        expect(
          KhangAudioHandler.sanitizeDuration(
            const Duration(seconds: 1850),
            expectedSec: 210,
          ),
          const Duration(seconds: 210),
        );
        // Zero / null falls back to expectedSec
        expect(
          KhangAudioHandler.sanitizeDuration(Duration.zero, expectedSec: 195),
          const Duration(seconds: 195),
        );
      },
    );

    test(
      'pickBestSearchCandidate rejects <45s Shorts and >900s loops unless target > 900, and prefers closest duration',
      () {
        final candidates = [
          (id: 'short', dur: 30),
          (id: 'loop', dur: 3600),
          (id: 'live_or_mv', dur: 270),
          (id: 'exact_audio', dur: 212),
        ];

        final picked = YoutubeStreamService.pickBestSearchCandidate(
          candidates,
          durationOf: (c) => c.dur,
          targetDurationSeconds: 210,
        );
        expect(picked?.id, 'exact_audio');

        final rejectedOnly = YoutubeStreamService.pickBestSearchCandidate(
          [(id: 'short', dur: 28), (id: 'loop', dur: 1800)],
          durationOf: (c) => c.dur,
          targetDurationSeconds: 210,
        );
        expect(rejectedOnly, isNull);

        final longAllowed = YoutubeStreamService.pickBestSearchCandidate(
          [(id: 'short', dur: 28), (id: 'mix', dur: 1800)],
          durationOf: (c) => c.dur,
          targetDurationSeconds: 1805,
        );
        expect(longAllowed?.id, 'mix');
      },
    );

    test(
      'LocalHybridAudioProxy reads 200 OK Content-Length in probe and rejects .m3u8 on /audio/',
      () async {
        const totalSize = 524288;
        final payload = Uint8List.fromList(
          List<int>.generate(totalSize, (i) => i & 0xFF),
        );

        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => upstream.close(force: true));

        upstream.listen((req) async {
          if (req.uri.path == '/no-range') {
            final rangeHeader = req.headers.value('range');
            if (rangeHeader == 'bytes=0-1') {
              // Simulate CDN ignoring Range on probe and sending 200 + Content-Length.
              req.response.statusCode = HttpStatus.ok;
              req.response.headers.set('Content-Length', '$totalSize');
              req.response.add(payload);
              await req.response.close();
              return;
            }
            final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(rangeHeader ?? '');
            final start = m != null ? int.parse(m.group(1)!) : 0;
            final end = (m?.group(2)?.isNotEmpty ?? false)
                ? int.parse(m!.group(2)!)
                : totalSize - 1;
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
        final client = HttpClient();
        addTearDown(() => client.close(force: true));

        // 1. /audio/ should resolve totalLen from 200 OK Content-Length during probe.
        final audioUri = await proxy.buildStreamUri(
          streamKey: 'probe200_key',
          track: testTrack,
          upstreamUrl:
              'http://127.0.0.1:${upstream.port}/no-range?c=ANDROID_VR',
          contentLength: 0,
          mimeType: 'audio/mp4',
        );
        final headReq = await client.headUrl(audioUri);
        final headRes = await headReq.close();
        await headRes.drain<void>();
        expect(headRes.statusCode, HttpStatus.ok);
        expect(headRes.headers.value('content-length'), '$totalSize');

        // 2. /audio/ must reject .m3u8 URLs with 404.
        final hlsBlockedUri = await proxy.buildStreamUri(
          streamKey: 'hls_blocked_key',
          track: testTrack,
          upstreamUrl: 'https://manifest.googlevideo.com/api/index.m3u8',
          mimeType: 'audio/mp4',
        );
        final hlsReq = await client.getUrl(hlsBlockedUri);
        final hlsRes = await hlsReq.close();
        await hlsRes.drain<void>();
        expect(hlsRes.statusCode, HttpStatus.notFound);
      },
    );

    test(
      'ProgressiveAudioCacheService detects magic bytes and EncryptedSmartCacheService disables raw HLS concat',
      () async {
        expect(
          ProgressiveAudioCacheService.detectContainerFromMagicBytes(
            [0x1A, 0x45, 0xDF, 0xA3, 0x00, 0x00, 0x00, 0x00],
          ),
          'webm',
        );
        expect(
          ProgressiveAudioCacheService.detectContainerFromMagicBytes(
            [0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70],
          ),
          'm4a',
        );
        expect(
          ProgressiveAudioCacheService.detectContainerFromMagicBytes(
            [0x4F, 0x67, 0x67, 0x53, 0x00, 0x02],
          ),
          'ogg',
        );
        expect(
          ProgressiveAudioCacheService.detectContainerFromMagicBytes(
            utf8.encode('<html>403 Forbidden</html>'),
          ),
          isNull,
        );

        // cacheHlsInBackground must be a safe no-op.
        await EncryptedSmartCacheService.instance.cacheHlsInBackground(
          key: 'test_hls_noop',
          m3u8Url: 'https://invalid.example/playlist.m3u8',
        );
        expect(
          EncryptedSmartCacheService.instance
              .getCachedEncryptedFileSync('test_hls_noop'),
          isNull,
        );
      },
    );

    test(
      'KhangAudioHandler.sanitizeDuration enforces exact 1.35x+20s boundary and handles negative/null values',
      () {
        expect(
          KhangAudioHandler.sanitizeDuration(null, expectedSec: 0),
          Duration.zero,
        );
        expect(
          KhangAudioHandler.sanitizeDuration(
            const Duration(seconds: -5),
            expectedSec: 120,
          ),
          const Duration(seconds: 120),
        );
        // 200 * 1.35 + 20 = 290: <= 290 preserved, 291 clamped to 200
        expect(
          KhangAudioHandler.sanitizeDuration(
            const Duration(seconds: 290),
            expectedSec: 200,
          ),
          const Duration(seconds: 290),
        );
        expect(
          KhangAudioHandler.sanitizeDuration(
            const Duration(seconds: 291),
            expectedSec: 200,
          ),
          const Duration(seconds: 200),
        );
      },
    );

    test(
      'LocalHybridAudioProxy does not splice mismatched HeadCache and serves OggS /enc/ as audio/ogg; ProgressiveAudioCacheService rejects HTTP 200 bloat and renames by magic bytes',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        final prevHttpOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        const pathProviderChannel =
            MethodChannel('plugins.flutter.io/path_provider');
        final tempDir =
            await Directory.systemTemp.createTemp('khang_r2_boundary_');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          pathProviderChannel,
          (call) async => tempDir.path,
        );
        addTearDown(() async {
          HttpOverrides.global = prevHttpOverrides;
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(pathProviderChannel, null);
          try {
            if (await tempDir.exists()) await tempDir.delete(recursive: true);
          } catch (_) {}
        });

        await HiveCacheService.init();
        HeadCacheService.resetForTest();
        await HeadCacheService.init();
        await EncryptedSmartCacheService.instance.init();
        await ProgressiveAudioCacheService.instance.init();

        const totalSize = 300000;
        final upstreamBytes = Uint8List.fromList(
          List<int>.generate(totalSize, (i) => (i + 7) & 0xFF),
        );
        final poisonedHeadBytes = Uint8List.fromList(
          List<int>.generate(196608, (i) => 0xAA),
        );

        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => upstream.close(force: true));
        upstream.listen((req) async {
          if (req.uri.path == '/http200-exact-webm') {
            final webm = Uint8List.fromList(
              List<int>.generate(600000, (i) => i & 0xFF),
            );
            webm[0] = 0x1A;
            webm[1] = 0x45;
            webm[2] = 0xDF;
            webm[3] = 0xA3;
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.set('Content-Length', '${webm.length}');
            req.response.add(webm);
            await req.response.close();
            return;
          }
          if (req.uri.path == '/http200-bloated') {
            if (req.headers.value('range') == 'bytes=0-1') {
              req.response.statusCode = HttpStatus.ok;
              req.response.headers.set('Content-Length', '600000');
              await req.response.close();
              return;
            }
            req.response.statusCode = HttpStatus.ok;
            req.response.add(Uint8List(900000));
            await req.response.close();
            return;
          }
          final rangeHeader = req.headers.value('range');
          if (rangeHeader == 'bytes=0-1') {
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.set('Content-Length', '$totalSize');
            req.response.add(upstreamBytes);
            await req.response.close();
            return;
          }
          final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(rangeHeader ?? '');
          final start = m != null ? int.parse(m.group(1)!) : 0;
          final end = (m?.group(2)?.isNotEmpty ?? false)
              ? int.parse(m!.group(2)!).clamp(start, totalSize - 1)
              : totalSize - 1;
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(
            'Content-Range',
            'bytes $start-$end/$totalSize',
          );
          req.response.add(upstreamBytes.sublist(start, end + 1));
          await req.response.close();
        });

        // 1. Mismatched HeadCache (different url & mimeType) is NOT spliced
        const keyMismatch = 'r2_head_mismatch_vid';
        final headDir = Directory('${tempDir.path}/head_cache_v2');
        await headDir.create(recursive: true);
        await File('${headDir.path}/$keyMismatch.head')
            .writeAsBytes(poisonedHeadBytes, flush: true);
        await HiveCacheService.saveHeadCacheMeta(keyMismatch, {
          'url': 'http://127.0.0.1:${upstream.port}/old_m4a?c=VISIONOS',
          'contentLength': totalSize,
          'mimeType': 'audio/mp4',
          'expireEpochSeconds': 2000000000,
        });

        final proxy = LocalHybridAudioProxy.instance;
        final client = HttpClient();
        addTearDown(() => client.close(force: true));

        final uriMismatch = await proxy.buildStreamUri(
          streamKey: keyMismatch,
          track: const Track(id: keyMismatch, title: 'Mismatch', artist: 'A'),
          upstreamUrl:
              'http://127.0.0.1:${upstream.port}/new_webm?c=ANDROID_VR',
          contentLength: 0,
          mimeType: 'audio/webm',
        );
        final res1 = await (await client.getUrl(uriMismatch)).close();
        final body1 = (await res1.toList()).expand((e) => e).toList();
        expect(res1.statusCode, HttpStatus.ok);
        expect(body1, equals(upstreamBytes));

        // 2. OggS encrypted cache served via /enc/ as audio/ogg
        final oggPlain =
            Uint8List.fromList(List<int>.generate(600000, (i) => i & 0xFF));
        oggPlain[0] = 0x4F;
        oggPlain[1] = 0x67;
        oggPlain[2] = 0x67;
        oggPlain[3] = 0x53;
        await EncryptedSmartCacheService.instance
            .saveEncryptedBytes('r2_ogg_key', oggPlain);
        final encUri = await proxy.buildEncryptedCacheUri('r2_ogg_key');
        final reqOgg = await client.getUrl(encUri);
        reqOgg.headers.set('Range', 'bytes=0-1023');
        final resOgg = await reqOgg.close();
        final bodyOgg = (await resOgg.toList()).expand((e) => e).toList();
        expect(resOgg.statusCode, HttpStatus.partialContent);
        expect(resOgg.headers.value('content-type'), 'audio/ogg');
        expect(bodyOgg, equals(oggPlain.sublist(0, 1024)));

        // 3. ProgressiveAudioCacheService saves webm magic as .webm & rejects bloated 200
        final savedWebm =
            await ProgressiveAudioCacheService.instance.getOrDownloadTrack(
          'r2_prog_webm',
          'http://127.0.0.1:${upstream.port}/http200-exact-webm',
          600000,
          container: 'mp4',
        );
        expect(savedWebm, isNotNull);
        expect(savedWebm!.path, endsWith('.webm'));

        final rejectedBloated =
            await ProgressiveAudioCacheService.instance.getOrDownloadTrack(
          'r2_prog_bloated',
          'http://127.0.0.1:${upstream.port}/http200-bloated',
          600000,
          container: 'webm',
        );
        expect(rejectedBloated, isNull);
      },
    );
  });

  group('R1 Strict audio-only filtering, preferMuxed priority & poison rejection', () {
    test(
      'selectBestAudioStream rejects VP9 video/webm and video/mp4 even at higher bitrate <= 280000',
      () {
        final formats = [
          {
            'itag': 244,
            'url': 'https://rr1.googlevideo.com/videoplayback?itag=244&mime=video%2Fwebm',
            'mimeType': 'video/webm; codecs="vp9"',
            'bitrate': 231320,
          },
          {
            'itag': 243,
            'url': 'https://rr1.googlevideo.com/videoplayback?itag=243&mime=video%2Fwebm',
            'mimeType': 'video/webm; codecs="vp9"',
            'bitrate': 259737,
          },
          {
            'itag': 136,
            'url': 'https://rr1.googlevideo.com/videoplayback?itag=136&mime=video%2Fmp4',
            'mimeType': 'video/mp4; codecs="avc1.4d401f"',
            'bitrate': 270000,
          },
          {
            'itag': 251,
            'url': 'https://rr1.googlevideo.com/videoplayback?itag=251&mime=audio%2Fwebm',
            'mimeType': 'audio/webm; codecs="opus"',
            'bitrate': 153315,
          },
          {
            'itag': 140,
            'url': 'https://rr1.googlevideo.com/videoplayback?itag=140&mime=audio%2Fmp4',
            'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
            'bitrate': 129800,
          },
        ];

        final androidPick = YoutubeStreamService.selectBestAudioStream(
          adaptiveFormats: formats,
          sourcePrefix: 'VISIONOS',
          isIos: false,
          lowEnd: false,
          slowNetwork: false,
        );
        expect(androidPick, isNotNull);
        expect(androidPick!.source, 'VISIONOS_251');
        expect(androidPick.container, 'webm');

        final iosPick = YoutubeStreamService.selectBestAudioStream(
          adaptiveFormats: formats,
          sourcePrefix: 'VISIONOS',
          isIos: true,
          lowEnd: false,
          slowNetwork: false,
        );
        expect(iosPick, isNotNull);
        expect(iosPick!.source, 'VISIONOS_140');
        expect(iosPick.container, 'mp4');

        // Video-only formats alone must return null, never pick VP9/H264.
        final videoOnly = YoutubeStreamService.selectBestAudioStream(
          adaptiveFormats: formats.take(3).toList(),
          sourcePrefix: 'VISIONOS',
          isIos: false,
        );
        expect(videoOnly, isNull);

        // FastStreamResolver also rejects video/* candidates.
        final fastCand = FastStreamResolver.selectBestFastStreamCandidate(
          [
            {
              'url': 'https://rr1.googlevideo.com/videoplayback?itag=244&mime=video%2Fwebm',
              'mimeType': 'video/webm; codecs="vp9"',
              'bitrate': 260000,
            },
            {
              'url': 'https://rr1.googlevideo.com/videoplayback?itag=140&mime=audio%2Fmp4',
              'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
              'bitrate': 128000,
            },
          ],
          source: 'PIPED',
          isIos: false,
        );
        expect(fastCand?.url, contains('itag=140'));
      },
    );

    test(
      'preferMuxed: true chooses adaptive audio over hlsManifestUrl when formats is empty, and IOS prefers adaptive 140 over HLS',
      () async {
        final picked = YoutubeStreamService.selectBestAudioStream(
          adaptiveFormats: [
            {
              'itag': 140,
              'url': 'https://rr1.googlevideo.com/videoplayback?itag=140&c=VISIONOS',
              'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
              'bitrate': 129000,
            },
          ],
          formats: const [],
          hlsManifestUrl:
              'https://manifest.googlevideo.com/api/manifest/hls_playlist/index.m3u8',
          sourcePrefix: 'VISIONOS',
          isIos: false,
          preferMuxed: true,
        );
        expect(picked, isNotNull);
        expect(picked!.source, 'VISIONOS_140');
        expect(picked.container, 'mp4');

        // _queryIos also picks adaptive 140 over hlsManifestUrl (preferHls: false).
        final transport = _FakeInnerTubeTransport(
          onPostPlayer: (clientName, body, headers) async {
            if (clientName == 'IOS') {
              return const InnerTubeTransportResponse(
                statusCode: 200,
                body: {
                  'playabilityStatus': {'status': 'OK'},
                  'streamingData': {
                    'hlsManifestUrl':
                        'https://manifest.googlevideo.com/api/manifest/hls_playlist/c/IOS/index.m3u8',
                    'adaptiveFormats': [
                      {
                        'itag': 140,
                        'url':
                            'https://rr1.googlevideo.com/videoplayback?itag=140&c=IOS&clen=3500000',
                        'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                        'bitrate': 129000,
                        'contentLength': '3500000',
                      },
                    ],
                  },
                },
              );
            }
            return const InnerTubeTransportResponse(statusCode: 403);
          },
        );
        final svc = YoutubeStreamService.forTesting(transport: transport);
        final entry = await svc.resolveStreamEntry(
          testTrack,
          forceRefresh: true,
        );
        expect(entry, isNotNull);
        expect(entry!.container, 'mp4');
        expect(entry.url, contains('itag=140'));
      },
    );

    test(
      'isLikelyVideoOnlyStreamUrl rejects VP9/video URLs and HeadCacheService.getHeadEntry rejects poisoned entries',
      () async {
        expect(
          YoutubeStreamService.isLikelyVideoOnlyStreamUrl(
            'https://rr1.googlevideo.com/videoplayback?itag=244&mime=video%2Fwebm',
          ),
          isTrue,
        );
        expect(
          YoutubeStreamService.isLikelyVideoOnlyStreamUrl(
            'https://rr1.googlevideo.com/videoplayback?mime=video/mp4',
          ),
          isTrue,
        );
        expect(
          YoutubeStreamService.isLikelyVideoOnlyStreamUrl(
            'https://rr1.googlevideo.com/videoplayback?itag=251&mime=audio%2Fwebm',
          ),
          isFalse,
        );
        expect(
          YoutubeStreamService.isLikelyVideoOnlyStreamUrl(
            'https://rr1.googlevideo.com/videoplayback?itag=18&c=ANDROID',
          ),
          isFalse,
        );

        TestWidgetsFlutterBinding.ensureInitialized();
        const pathProviderChannel =
            MethodChannel('plugins.flutter.io/path_provider');
        final tempDir =
            await Directory.systemTemp.createTemp('khang_r1_head_poison_');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          pathProviderChannel,
          (call) async => tempDir.path,
        );
        addTearDown(() async {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(pathProviderChannel, null);
          try {
            if (await tempDir.exists()) await tempDir.delete(recursive: true);
          } catch (_) {}
        });

        await HiveCacheService.init();
        HeadCacheService.resetForTest();
        await HeadCacheService.init();

        const poisonedId = 'r1_poisoned_vp9';
        final headDir = Directory('${tempDir.path}/head_cache_v2');
        await headDir.create(recursive: true);
        await File('${headDir.path}/$poisonedId.head')
            .writeAsBytes(Uint8List(1024), flush: true);
        await HiveCacheService.saveHeadCacheMeta(poisonedId, {
          'url':
              'https://rr1.googlevideo.com/videoplayback?itag=244&mime=video%2Fwebm',
          'contentLength': 5641957,
          'mimeType': 'audio/webm',
          'expireEpochSeconds': 2000000000,
        });

        final rejected = await HeadCacheService.getHeadEntry(poisonedId);
        expect(rejected, isNull);
        expect(HiveCacheService.getHeadCacheMetaSync(poisonedId), isNull);
      },
    );

    test(
      'LocalHybridAudioProxy aborts cleanly on 200 OK when cursor > 0 and rejects video-only URLs on /audio/',
      () async {
        final prevHttpOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prevHttpOverrides);

        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => upstream.close(force: true));

        const chunk0Size = 262144;
        const totalSize = 400000;
        final payload = Uint8List.fromList(
          List<int>.generate(totalSize, (i) => i & 0xFF),
        );

        upstream.listen((req) async {
          final rangeHeader = req.headers.value('range') ?? '';
          if (rangeHeader.startsWith('bytes=0-')) {
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set(
              'Content-Range',
              'bytes 0-${chunk0Size - 1}/$totalSize',
            );
            req.response.add(payload.sublist(0, chunk0Size));
            await req.response.close();
            return;
          }
          // Subsequent Range with cursor > 0 illegally returns 200 OK from byte 0.
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.set('Content-Length', '$totalSize');
          req.response.add(payload);
          await req.response.close();
        });

        final proxy = LocalHybridAudioProxy.instance;
        final client = HttpClient();
        addTearDown(() => client.close(force: true));

        final blockedVideoUri = await proxy.buildStreamUri(
          streamKey: 'r1_video_blocked',
          track: const Track(id: 'r1_video_blocked', title: 'V', artist: 'A'),
          upstreamUrl:
              'http://127.0.0.1:${upstream.port}/video?itag=244&mime=video%2Fwebm',
          mimeType: 'audio/webm',
        );
        final blockedRes = await (await client.getUrl(blockedVideoUri)).close();
        await blockedRes.drain<void>();
        expect(blockedRes.statusCode, HttpStatus.notFound);

        final badRangeUri = await proxy.buildStreamUri(
          streamKey: 'r1_bad_200_mid',
          track: const Track(id: 'r1_bad_200_mid', title: 'M', artist: 'A'),
          upstreamUrl: 'http://127.0.0.1:${upstream.port}/audio?c=ANDROID_VR',
          contentLength: totalSize,
          mimeType: 'audio/mp4',
        );
        // Should abort cleanly without splicing byte 0 at offset 262144.
        Object? clientErr;
        final received = <int>[];
        try {
          final res = await (await client.getUrl(badRangeUri)).close();
          await for (final chunk in res) {
            received.addAll(chunk);
          }
        } catch (e) {
          clientErr = e;
        }
        expect(
          clientErr != null || received.length <= chunk0Size,
          isTrue,
        );
        expect(received.length, lessThanOrEqualTo(chunk0Size));
      },
    );
  });
}
