import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:khangamnhac_mobile/models/music_models.dart';
import 'package:khangamnhac_mobile/services/fast_stream_resolver.dart';
import 'package:khangamnhac_mobile/services/hybrid_music_resolver.dart';
import 'package:khangamnhac_mobile/services/local_hybrid_audio_proxy.dart';
import 'package:khangamnhac_mobile/services/network_speed_estimator.dart';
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
                    'formats': [
                      {
                        'itag': 18,
                        'url':
                            'https://rr1.googlevideo.com/videoplayback?itag=18&c=IOS',
                        'mimeType': 'video/mp4',
                        'bitrate': 192000,
                      },
                    ],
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
        expect(
          HybridMusicResolver.shouldProxyOnAndroid(
            'https://rr1.googlevideo.com/videoplayback?itag=140&c=ANDROID',
          ),
          isTrue,
        );
        expect(
          HybridMusicResolver.shouldProxyOnAndroid(
            'https://rr1.googlevideo.com/videoplayback?itag=140&c=ANDROID_VR',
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
        // 1.5 MB payload (> 1 MB chunk size so proxy issues at least 2 range requests).
        final totalOldBytes = 1300000;
        final totalNewBytes = 1305000; // Intentionally differs from totalOldBytes.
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
}
