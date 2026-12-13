import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import '../models/music_models.dart';
import 'encrypted_smart_cache_service.dart';
import 'head_cache_service.dart';
import 'hive_cache_service.dart';
import 'youtube_stream_service.dart';

class _RegisteredStreamMeta {
  final Track track;
  final String url;
  final int contentLength;
  final String mimeType;
  final Map<String, String> headers;

  const _RegisteredStreamMeta({
    required this.track,
    required this.url,
    required this.contentLength,
    required this.mimeType,
    required this.headers,
  });
}

class LocalHybridAudioProxy {
  LocalHybridAudioProxy._internal();

  static final LocalHybridAudioProxy instance =
      LocalHybridAudioProxy._internal();

  static const int _initialChunkSizeBytes = 262144;
  static const int _chunkSizeBytes = 1048576;
  static const int _maxRegistryEntries = 60;
  static const int _maxEpochEntries = 120;
  static const Duration _reqCloseTimeout = Duration(seconds: 8);
  static const Duration _probeTimeout = Duration(seconds: 6);
  static const Duration _drainTimeout = Duration(seconds: 4);
  static const Duration _chunkInactivityTimeout = Duration(seconds: 10);
  static const String androidYoutubeUserAgent =
      'com.google.android.youtube/20.10.38 (Linux; U; Android 14) gzip';

  static Map<String, String> get upstreamHeaders => const {
        'User-Agent': androidYoutubeUserAgent,
        'Accept': '*/*',
        'Connection': 'keep-alive',
      };

  final HttpClient _httpClient = HttpClient()
    ..idleTimeout = const Duration(seconds: 30)
    ..connectionTimeout = const Duration(seconds: 8)
    ..maxConnectionsPerHost = 6;

  HttpServer? _server;
  int _port = 0;
  Future<int>? _startFuture;
  final Map<String, _RegisteredStreamMeta> _registry = {};
  final Map<String, ({String m3u8Text, DateTime expiresAt})> _hlsPlaylists = {};
  final Map<
      String,
      ({
        List<({String url, bool isInit})> segments,
        Map<String, String> headers,
        DateTime expiresAt,
      })> _hlsSegments = {};
  final Map<String, String> _hlsTrackIds = {};
  final Map<String, Set<HttpClientRequest>> _activeRequests = {};
  final Map<String, Set<void Function()>> _activeCancels = {};
  final Map<String, int> _cancelledStreamEpoch = {};

  @visibleForTesting
  YoutubeStreamService? streamServiceOverride;

  YoutubeStreamService get _streamService =>
      streamServiceOverride ?? YoutubeStreamService.instance;

  int get port => _port;

  @visibleForTesting
  HttpServer? get serverForTest => _server;

  @visibleForTesting
  int get activeRequestCount =>
      _activeRequests.values.fold(0, (sum, set) => sum + set.length);

  void _pruneExpiredHlsPlaylists() {
    final now = DateTime.now();
    final expired = _hlsPlaylists.entries
        .where((e) => now.isAfter(e.value.expiresAt))
        .map((e) => e.key)
        .toList();
    for (final k in expired) {
      _hlsPlaylists.remove(k);
      _hlsSegments.remove(k);
      _hlsTrackIds.remove(k);
    }
    _hlsSegments.removeWhere((_, entry) => now.isAfter(entry.expiresAt));
    _hlsTrackIds.removeWhere((k, _) => !_hlsPlaylists.containsKey(k));
  }

  /// Strips ISO BMFF segment-index boxes (styp, sidx, prft, emsg) from HLS fMP4 (.m4s) segments.
  static Uint8List stripFmp4SegmentIndexBoxes(Uint8List bytes) {
    int offset = 0;
    bool strippedAny = false;
    final builder = BytesBuilder(copy: false);

    while (offset + 8 <= bytes.length) {
      final size = (bytes[offset] << 24) |
          (bytes[offset + 1] << 16) |
          (bytes[offset + 2] << 8) |
          bytes[offset + 3];
      if (size < 8 || offset + size > bytes.length) {
        if (strippedAny) {
          builder.add(Uint8List.sublistView(bytes, offset));
        }
        break;
      }
      final boxType = String.fromCharCodes(bytes, offset + 4, offset + 8);
      if (boxType == 'styp' ||
          boxType == 'sidx' ||
          boxType == 'prft' ||
          boxType == 'emsg') {
        if (!strippedAny) {
          if (offset > 0) {
            builder.add(Uint8List.sublistView(bytes, 0, offset));
          }
          strippedAny = true;
        }
      } else if (strippedAny) {
        builder.add(Uint8List.sublistView(bytes, offset, offset + size));
      }
      offset += size;
    }

    return strippedAny ? builder.takeBytes() : bytes;
  }

  void _bumpCancelledEpoch(String key) {
    _cancelledStreamEpoch.remove(key);
    _cancelledStreamEpoch[key] = (_cancelledStreamEpoch[key] ?? 0) + 1;
    if (_cancelledStreamEpoch.length > _maxEpochEntries) {
      final removable = _cancelledStreamEpoch.keys
          .where((k) => !_activeRequests.containsKey(k) && !_registry.containsKey(k))
          .take(_cancelledStreamEpoch.length - _maxEpochEntries)
          .toList();
      for (final k in removable) {
        _cancelledStreamEpoch.remove(k);
      }
      while (_cancelledStreamEpoch.length > _maxEpochEntries * 2) {
        final oldest = _cancelledStreamEpoch.keys.first;
        if (_activeRequests.containsKey(oldest)) break;
        _cancelledStreamEpoch.remove(oldest);
      }
    }
  }

  Future<Uri> registerHlsPlaylist({
    required String key,
    required String m3u8Text,
    String? baseUrl,
    String? trackId,
    Map<String, String>? headers,
  }) async {
    final port = await ensureStarted();
    _pruneExpiredHlsPlaylists();
    final expiresAt = DateTime.now().add(const Duration(minutes: 45));
    final baseUri =
        (baseUrl != null && baseUrl.isNotEmpty) ? Uri.tryParse(baseUrl) : null;
    final segments = <({String url, bool isInit})>[];
    final rewrittenLines = <String>[];

    for (final line in m3u8Text.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        rewrittenLines.add(line);
        continue;
      }
      if (trimmed.startsWith('#EXT-X-MAP:')) {
        final match = RegExp(r'URI="([^"]+)"').firstMatch(line);
        if (match != null && match.group(1) != null) {
          final rawUri = match.group(1)!;
          final resolvedUrl =
              baseUri != null ? baseUri.resolve(rawUri).toString() : rawUri;
          final idx = segments.length;
          segments.add((url: resolvedUrl, isInit: true));
          final proxySegUrl =
              'http://127.0.0.1:$port/hls-seg/${Uri.encodeComponent(key)}/$idx';
          rewrittenLines.add(
            line.replaceRange(match.start, match.end, 'URI="$proxySegUrl"'),
          );
        } else {
          rewrittenLines.add(line);
        }
        continue;
      }
      if (trimmed.startsWith('#')) {
        rewrittenLines.add(line);
        continue;
      }
      final resolvedUrl =
          baseUri != null ? baseUri.resolve(trimmed).toString() : trimmed;
      final idx = segments.length;
      segments.add((url: resolvedUrl, isInit: false));
      rewrittenLines.add(
        'http://127.0.0.1:$port/hls-seg/${Uri.encodeComponent(key)}/$idx',
      );
    }

    _hlsPlaylists[key] = (
      m3u8Text: rewrittenLines.join('\n'),
      expiresAt: expiresAt,
    );
    _hlsSegments[key] = (
      segments: segments,
      headers: Map<String, String>.from(headers ?? const {}),
      expiresAt: expiresAt,
    );
    if (trackId != null && trackId.isNotEmpty) {
      _hlsTrackIds[key] = trackId;
    } else {
      _hlsTrackIds.remove(key);
    }
    return Uri.parse(
      'http://127.0.0.1:$port/hls/${Uri.encodeComponent(key)}.m3u8',
    );
  }

  Future<int> ensureStarted() async {
    if (_server != null && _port > 0) return _port;
    final inflight = _startFuture;
    if (inflight != null) return inflight;
    final task = () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _server = server;
      _port = server.port;
      server.listen(
        _handleRequest,
        onDone: () {
          if (identical(_server, server)) {
            _server = null;
            _port = 0;
          }
        },
        onError: (Object _, StackTrace __) {
          if (identical(_server, server)) {
            _server = null;
            _port = 0;
          }
        },
      );
      return _port;
    }();
    _startFuture = task;
    try {
      return await task;
    } finally {
      if (identical(_startFuture, task)) {
        _startFuture = null;
      }
    }
  }

  void cancelAllExcept(String? keepKey) {
    final keysToCancel = <String>{
      ..._activeRequests.keys,
      ..._activeCancels.keys,
    }.where(
      (k) =>
          keepKey == null ||
          (k != keepKey &&
              _registry[k]?.track.id != keepKey &&
              _hlsTrackIds[k] != keepKey),
    ).toList();
    for (final key in keysToCancel) {
      _bumpCancelledEpoch(key);
      final cancels = _activeCancels.remove(key);
      if (cancels != null) {
        for (final cancel in cancels.toList()) {
          try {
            cancel();
          } catch (_) {}
        }
      }
      final reqs = _activeRequests.remove(key);
      if (reqs != null) {
        for (final r in reqs) {
          try {
            r.abort();
          } catch (_) {}
        }
      }
    }
  }

  void invalidateStream(String keyOrTrackId) {
    if (keyOrTrackId.isEmpty) return;
    bool matches(String k) =>
        k == keyOrTrackId ||
        _registry[k]?.track.id == keyOrTrackId ||
        _hlsTrackIds[k] == keyOrTrackId;
    final matchedKeys = <String>{
      ..._activeRequests.keys.where(matches),
      ..._activeCancels.keys.where(matches),
      ..._registry.keys.where(matches),
      ..._hlsPlaylists.keys.where(matches),
      ..._hlsSegments.keys.where(matches),
    };
    for (final key in matchedKeys) {
      _bumpCancelledEpoch(key);
      final cancels = _activeCancels.remove(key);
      if (cancels != null) {
        for (final cancel in cancels.toList()) {
          try {
            cancel();
          } catch (_) {}
        }
      }
      final reqs = _activeRequests.remove(key);
      if (reqs != null) {
        for (final r in reqs) {
          try {
            r.abort();
          } catch (_) {}
        }
      }
      _registry.remove(key);
      _hlsPlaylists.remove(key);
      _hlsSegments.remove(key);
      _hlsTrackIds.remove(key);
    }
  }

  Map<String, String> _buildUpstreamHeaders(
    String url, [
    Map<String, String>? baseHeaders,
  ]) {
    final defaultHeaders = YoutubeStreamService.playbackHeadersForUrl(url);
    return {
      ...defaultHeaders,
      if (baseHeaders != null) ...baseHeaders,
    };
  }

  void registerStream({
    required String streamKey,
    required Track track,
    required String url,
    int contentLength = 0,
    String mimeType = 'audio/mp4',
    Map<String, String>? headers,
  }) {
    _registry.remove(streamKey);
    _registry[streamKey] = _RegisteredStreamMeta(
      track: track,
      url: url,
      contentLength: contentLength,
      mimeType: mimeType,
      headers: _buildUpstreamHeaders(url, headers),
    );
    while (_registry.length > _maxRegistryEntries) {
      final oldestKey = _registry.keys.first;
      _registry.remove(oldestKey);
      if (!_activeRequests.containsKey(oldestKey)) {
        _cancelledStreamEpoch.remove(oldestKey);
      }
    }
  }

  Future<Uri> buildEncryptedCacheUri(String key) async {
    final port = await ensureStarted();
    return Uri.parse(
      'http://127.0.0.1:$port/enc/${Uri.encodeComponent(key)}',
    );
  }

  Future<Uri> buildStreamUri({
    required String streamKey,
    required Track track,
    required String upstreamUrl,
    int contentLength = 0,
    String mimeType = 'audio/mp4',
    Map<String, String>? headers,
  }) async {
    final port = await ensureStarted();
    registerStream(
      streamKey: streamKey,
      track: track,
      url: upstreamUrl,
      contentLength: contentLength,
      mimeType: mimeType,
      headers: headers,
    );
    final ext = mimeType.contains('webm') ? 'webm' : 'm4a';
    return Uri.parse(
      'http://127.0.0.1:$port/audio/${Uri.encodeComponent(streamKey)}.$ext',
    );
  }

  ({int start, int? end}) _parseRange(String? header) {
    if (header == null || header.isEmpty) return (start: 0, end: null);
    final m = RegExp(r'bytes=(\d+)-(\d*)', caseSensitive: false)
        .firstMatch(header);
    if (m == null) return (start: 0, end: null);
    final start = int.tryParse(m.group(1) ?? '0') ?? 0;
    final endStr = m.group(2);
    final end = (endStr != null && endStr.isNotEmpty)
        ? int.tryParse(endStr)
        : null;
    return (start: start < 0 ? 0 : start, end: end);
  }

  int _parseTotalFromContentRange(String? header) {
    if (header == null) return 0;
    final m = RegExp(r'bytes\s+\d+-\d+/(\d+)', caseSensitive: false)
        .firstMatch(header);
    if (m == null) return 0;
    return int.tryParse(m.group(1) ?? '') ?? 0;
  }

  String _extractStreamKey(Uri uri) {
    if (uri.path == '/stream') {
      return uri.queryParameters['id'] ?? '';
    }
    if (uri.path.startsWith('/audio/')) {
      var seg = Uri.decodeComponent(uri.path.substring('/audio/'.length));
      if (seg.endsWith('.m4a')) {
        seg = seg.substring(0, seg.length - 4);
      } else if (seg.endsWith('.webm')) {
        seg = seg.substring(0, seg.length - 5);
      }
      return seg;
    }
    return '';
  }

  Future<HttpClientRequest> _openGetWithTimeout(Uri uri, Duration timeout) {
    final getFuture = _httpClient.getUrl(uri);
    bool abandoned = false;
    unawaited(
      getFuture.then((r) {
        if (abandoned) {
          try {
            r.abort();
          } catch (_) {}
        }
      }).catchError((_) {}),
    );
    return getFuture.timeout(
      timeout,
      onTimeout: () {
        abandoned = true;
        throw TimeoutException('HTTP getUrl timed out', timeout);
      },
    ).then(
      (r) {
        if (abandoned) {
          try {
            r.abort();
          } catch (_) {}
          throw TimeoutException('HTTP getUrl timed out', timeout);
        }
        return r;
      },
      onError: (Object e, StackTrace st) {
        abandoned = true;
        Error.throwWithStackTrace(e, st);
      },
    );
  }

  Future<int> _probeContentLength(
    String streamKey,
    int requestEpoch,
    String upstreamUrl,
    Map<String, String> headers,
  ) async {
    if ((_cancelledStreamEpoch[streamKey] ?? 0) != requestEpoch) return 0;
    HttpClientRequest? req;
    bool completedCleanly = false;
    try {
      req = await _openGetWithTimeout(Uri.parse(upstreamUrl), _probeTimeout);
      if ((_cancelledStreamEpoch[streamKey] ?? 0) != requestEpoch) {
        try {
          req.abort();
        } catch (_) {}
        return 0;
      }
      _activeRequests
          .putIfAbsent(streamKey, () => <HttpClientRequest>{})
          .add(req);
      _buildUpstreamHeaders(upstreamUrl, headers)
          .forEach((k, v) => req!.headers.set(k, v));
      req.headers.set('Range', 'bytes=0-1');
      final res = await req.close().timeout(_probeTimeout);
      if ((_cancelledStreamEpoch[streamKey] ?? 0) != requestEpoch) {
        try {
          req.abort();
        } catch (_) {}
        return 0;
      }
      int total =
          _parseTotalFromContentRange(res.headers.value('content-range'));
      if (total <= 0 && res.statusCode == HttpStatus.ok) {
        total = int.tryParse(res.headers.value('content-length') ?? '') ?? 0;
      }
      if (res.statusCode == HttpStatus.ok) {
        // Server ignored Range and began full body; abort instead of draining.
        req.abort();
      } else {
        await res.drain<void>().timeout(_probeTimeout);
        completedCleanly = true;
      }
      return total;
    } catch (_) {
      try {
        req?.abort();
      } catch (_) {}
      return 0;
    } finally {
      if (req != null) {
        if (!completedCleanly ||
            (_cancelledStreamEpoch[streamKey] ?? 0) != requestEpoch) {
          try {
            req.abort();
          } catch (_) {}
        }
        final activeSet = _activeRequests[streamKey];
        activeSet?.remove(req);
        if (activeSet != null && activeSet.isEmpty) {
          _activeRequests.remove(streamKey);
        }
      }
    }
  }

  String _hlsSegmentContentType(String segPath) {
    if (segPath.endsWith('.aac')) return 'audio/aac';
    if (segPath.endsWith('.ogg') || segPath.endsWith('.opus')) {
      return 'audio/ogg';
    }
    if (segPath.endsWith('.ts')) return 'video/mp2t';
    if (segPath.endsWith('.m4s') ||
        segPath.endsWith('.mp4') ||
        segPath.endsWith('.m4a')) {
      return 'audio/mp4';
    }
    if (segPath.endsWith('.mp3')) return 'audio/mpeg';
    return 'application/octet-stream';
  }

  Future<void> _handleRequest(HttpRequest req) async {
    final res = req.response;
    bool clientClosed = false;
    bool socketDetached = false;
    Future<void>? pendingFlush;
    try {
      if (req.method == 'OPTIONS') {
        res.statusCode = HttpStatus.noContent;
        res.headers.set('Access-Control-Allow-Origin', '*');
        res.headers.set('Access-Control-Allow-Methods', 'GET, HEAD, OPTIONS');
        res.headers.set('Access-Control-Allow-Headers', 'Range');
        await res.close();
        return;
      }

      if (req.uri.path.startsWith('/enc/')) {
        if (!EncryptedSmartCacheService.instance.isInitialized) {
          await EncryptedSmartCacheService.instance.init();
        }
        final key = Uri.decodeComponent(req.uri.path.substring('/enc/'.length));
        final encFile =
            EncryptedSmartCacheService.instance.getCachedEncryptedFileSync(key);
        final plainLen = encFile == null
            ? null
            : EncryptedSmartCacheService.instance.getPlaintextLengthSync(encFile);
        if (encFile == null || plainLen == null || plainLen <= 0) {
          res.statusCode = HttpStatus.notFound;
          await res.close();
          return;
        }

        final rangeHeader = req.headers.value('range');
        final parsed = _parseRange(rangeHeader);
        final start = parsed.start.clamp(0, plainLen - 1);
        final end = (parsed.end ?? (plainLen - 1)).clamp(start, plainLen - 1);
        final contentLen = end - start + 1;

        final raf = await encFile.open(mode: FileMode.read);
        try {
          final hdr = await raf.read(EncryptedSmartCacheService.headerSize);
          final salt16 = EncryptedSmartCacheService.extractSaltFromHeader(hdr);
          if (salt16 == null) {
            res.statusCode = HttpStatus.notFound;
            await res.close();
            return;
          }

          await raf.setPosition(EncryptedSmartCacheService.headerSize);
          final headCipher = await raf.read(plainLen > 16 ? 16 : plainLen);
          final headBytes = EncryptedSmartCacheService.xorTransformAtOffset(
            headCipher,
            salt16,
            0,
          );
          String mime = 'audio/mp4';
          if (headBytes.length >= 3) {
            if ((headBytes[0] == 0x49 && headBytes[1] == 0x44 && headBytes[2] == 0x33) ||
                (headBytes[0] == 0xFF && (headBytes[1] & 0xE0) == 0xE0)) {
              mime = 'audio/mpeg';
            } else if (headBytes[0] == 0x1A && headBytes[1] == 0x45) {
              mime = 'audio/webm';
            } else if (headBytes.length >= 4 &&
                headBytes[0] == 0x4F &&
                headBytes[1] == 0x67 &&
                headBytes[2] == 0x67 &&
                headBytes[3] == 0x53) {
              mime = 'audio/ogg';
            }
          }

          res.headers.set('Accept-Ranges', 'bytes');
          res.headers.set('Content-Type', mime);
          res.headers.set('Content-Length', contentLen.toString());
          if (rangeHeader != null && rangeHeader.isNotEmpty) {
            res.statusCode = HttpStatus.partialContent;
            res.headers.set('Content-Range', 'bytes $start-$end/$plainLen');
          } else {
            res.statusCode = HttpStatus.ok;
          }

          if (req.method == 'HEAD') {
            await res.close();
            return;
          }

          unawaited(res.done.whenComplete(() {
            clientClosed = true;
          }).catchError((_) {
            clientClosed = true;
          }));

          res.bufferOutput = false;
          await raf.setPosition(EncryptedSmartCacheService.headerSize + start);
          const sliceSize = 131072; // 128 KB streaming decryption
          int pos = start;
          while (pos <= end && !clientClosed) {
            final sliceEnd =
                (pos + sliceSize - 1) > end ? end : (pos + sliceSize - 1);
            final toRead = sliceEnd - pos + 1;
            final cipher = await raf.read(toRead);
            if (cipher.isEmpty || clientClosed) break;
            final dec = EncryptedSmartCacheService.xorTransformAtOffset(
              cipher,
              salt16,
              pos,
            );
            if (clientClosed) break;
            res.add(dec);
            await res.flush();
            if (clientClosed) break;
            pos += cipher.length;
          }
          if (!clientClosed) {
            await res.close();
          }
          return;
        } finally {
          await raf.close();
        }
      }

      if (req.uri.path.startsWith('/hls/') &&
          req.uri.path.endsWith('.m3u8')) {
        _pruneExpiredHlsPlaylists();
        var key = Uri.decodeComponent(req.uri.path.substring('/hls/'.length));
        key = key.substring(0, key.length - '.m3u8'.length);
        final entry = _hlsPlaylists[key];
        if (entry == null || DateTime.now().isAfter(entry.expiresAt)) {
          _hlsPlaylists.remove(key);
          res.statusCode = HttpStatus.notFound;
          await res.close();
          return;
        }
        res.statusCode = HttpStatus.ok;
        res.headers.set('Content-Type', 'application/vnd.apple.mpegurl; charset=utf-8');
        res.headers.set('Cache-Control', 'no-cache');
        res.write(entry.m3u8Text);
        await res.close();
        return;
      }

      if (req.uri.path.startsWith('/hls-seg/')) {
        _pruneExpiredHlsPlaylists();
        final rest = req.uri.path.substring('/hls-seg/'.length);
        final parts = rest.split('/');
        final idx = parts.length == 2 ? int.tryParse(parts[1]) : null;
        final key =
            (parts.length == 2 && parts[0].isNotEmpty)
                ? Uri.decodeComponent(parts[0])
                : '';
        final segEntry = key.isNotEmpty ? _hlsSegments[key] : null;
        if (segEntry == null ||
            DateTime.now().isAfter(segEntry.expiresAt) ||
            idx == null ||
            idx < 0 ||
            idx >= segEntry.segments.length) {
          res.statusCode = HttpStatus.notFound;
          await res.close();
          return;
        }

        final seg = segEntry.segments[idx];
        final segPath = (Uri.tryParse(seg.url)?.path ?? seg.url).toLowerCase();
        final contentType = _hlsSegmentContentType(segPath);
        final int requestEpoch = _cancelledStreamEpoch[key] ?? 0;

        void Function()? abortOnClientClose;
        unawaited(res.done.whenComplete(() {
          clientClosed = true;
          abortOnClientClose?.call();
        }).catchError((_) {
          clientClosed = true;
          abortOnClientClose?.call();
        }));

        Uint8List? segBytes;
        int lastHttpError = HttpStatus.badGateway;
        for (int attempt = 0; attempt < 3; attempt++) {
          if (clientClosed || (_cancelledStreamEpoch[key] ?? 0) != requestEpoch) {
            break;
          }
          HttpClientRequest? upstreamReq;
          StreamSubscription<List<int>>? upstreamSub;
          Timer? segInactivityTimer;
          void Function()? cancelSeg;
          bool segCompletedCleanly = false;
          try {
            upstreamReq =
                await _openGetWithTimeout(Uri.parse(seg.url), _reqCloseTimeout);
            segEntry.headers.forEach((k, v) => upstreamReq!.headers.set(k, v));
            if (upstreamReq.headers.value(HttpHeaders.acceptHeader) == null) {
              upstreamReq.headers.set(HttpHeaders.acceptHeader, '*/*');
            }
            upstreamReq.headers.set(HttpHeaders.connectionHeader, 'keep-alive');

            _activeRequests
                .putIfAbsent(key, () => <HttpClientRequest>{})
                .add(upstreamReq);

            final upstreamRes =
                await upstreamReq.close().timeout(_reqCloseTimeout);
            if (upstreamRes.statusCode >= 400) {
              final statusCode = upstreamRes.statusCode;
              lastHttpError = statusCode;
              try {
                await upstreamRes.drain<void>().timeout(_drainTimeout);
                segCompletedCleanly = true;
              } catch (_) {
                try {
                  await upstreamRes.listen((_) {}).cancel();
                } catch (_) {}
              }
              if (statusCode >= 500 && attempt < 2) {
                await Future<void>.delayed(const Duration(milliseconds: 200));
                continue;
              }
              if (!clientClosed) {
                res.statusCode = statusCode == HttpStatus.notFound
                    ? HttpStatus.notFound
                    : HttpStatus.badGateway;
                await res.close();
              }
              return;
            }

            final builder = BytesBuilder(copy: false);
            final segDone = Completer<void>();

            void disarmSegTimer() {
              segInactivityTimer?.cancel();
              segInactivityTimer = null;
            }

            void armSegTimer() {
              segInactivityTimer?.cancel();
              segInactivityTimer = Timer(_chunkInactivityTimeout, () {
                segInactivityTimer = null;
                if (!segDone.isCompleted) {
                  segDone.completeError(
                    TimeoutException(
                      'HLS segment inactivity timeout',
                      _chunkInactivityTimeout,
                    ),
                  );
                }
                unawaited(upstreamSub?.cancel().catchError((_) {}));
              });
            }

            void abortSeg() {
              disarmSegTimer();
              unawaited(upstreamSub?.cancel().catchError((_) {}));
              if (!segDone.isCompleted) {
                segDone.complete();
              }
            }

            cancelSeg = abortSeg;
            abortOnClientClose = abortSeg;
            _activeCancels
                .putIfAbsent(key, () => <void Function()>{})
                .add(cancelSeg);

            armSegTimer();
            upstreamSub = upstreamRes.listen(
              (data) {
                if (clientClosed ||
                    (_cancelledStreamEpoch[key] ?? 0) != requestEpoch) {
                  abortSeg();
                  return;
                }
                armSegTimer();
                builder.add(data);
              },
              onError: (Object e, StackTrace st) {
                disarmSegTimer();
                if (!segDone.isCompleted) {
                  segDone.completeError(e, st);
                }
              },
              onDone: () {
                disarmSegTimer();
                if (!segDone.isCompleted) {
                  segDone.complete();
                }
              },
              cancelOnError: true,
            );

            if (clientClosed ||
                (_cancelledStreamEpoch[key] ?? 0) != requestEpoch) {
              abortSeg();
            }

            await segDone.future;
            if (clientClosed ||
                (_cancelledStreamEpoch[key] ?? 0) != requestEpoch) {
              break;
            }
            segCompletedCleanly = true;
            segBytes = builder.takeBytes();
            break;
          } catch (_) {
            if (clientClosed ||
                (_cancelledStreamEpoch[key] ?? 0) != requestEpoch) {
              break;
            }
            if (attempt < 2) {
              await Future<void>.delayed(const Duration(milliseconds: 200));
            }
          } finally {
            segInactivityTimer?.cancel();
            abortOnClientClose = null;
            if (cancelSeg != null) {
              final cancelSet = _activeCancels[key];
              cancelSet?.remove(cancelSeg);
              if (cancelSet != null && cancelSet.isEmpty) {
                _activeCancels.remove(key);
              }
            }
            if (upstreamSub != null &&
                (!segCompletedCleanly ||
                    clientClosed ||
                    (_cancelledStreamEpoch[key] ?? 0) != requestEpoch)) {
              try {
                await upstreamSub.cancel();
              } catch (_) {}
            }
            if (upstreamReq != null) {
              if (!segCompletedCleanly ||
                  clientClosed ||
                  (_cancelledStreamEpoch[key] ?? 0) != requestEpoch) {
                try {
                  upstreamReq.abort();
                } catch (_) {}
              }
              final activeSet = _activeRequests[key];
              activeSet?.remove(upstreamReq);
              if (activeSet != null && activeSet.isEmpty) {
                _activeRequests.remove(key);
              }
            }
          }
        }

        if (clientClosed || (_cancelledStreamEpoch[key] ?? 0) != requestEpoch) {
          if (!clientClosed) {
            await res.close();
          }
          return;
        }
        if (segBytes == null || segBytes.isEmpty) {
          res.statusCode = lastHttpError >= 500
              ? HttpStatus.badGateway
              : HttpStatus.badGateway;
          await res.close();
          return;
        }

        final shouldStrip = !seg.isInit &&
            (segPath.endsWith('.m4s') || segPath.endsWith('.mp4'));
        final payload =
            shouldStrip ? stripFmp4SegmentIndexBoxes(segBytes) : segBytes;
        final totalLen = payload.length;
        final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
        final hasRange = rangeHeader != null && rangeHeader.isNotEmpty;
        final parsed = _parseRange(rangeHeader);
        final start = parsed.start;

        if (totalLen <= 0 || start >= totalLen) {
          res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          res.headers.set('Content-Range', 'bytes */$totalLen');
          await res.close();
          return;
        }

        final end = (parsed.end ?? (totalLen - 1)).clamp(start, totalLen - 1);
        final sliceLen = end - start + 1;

        res.statusCode =
            hasRange ? HttpStatus.partialContent : HttpStatus.ok;
        res.headers.set('Content-Type', contentType);
        res.headers.set('Accept-Ranges', 'bytes');
        res.headers.set('Cache-Control', 'no-cache');
        res.headers.set('Access-Control-Allow-Origin', '*');
        res.headers.set('Content-Length', '$sliceLen');
        if (hasRange) {
          res.headers.set('Content-Range', 'bytes $start-$end/$totalLen');
        }

        if (req.method == 'HEAD') {
          await res.close();
          return;
        }

        res.add(hasRange ? Uint8List.sublistView(payload, start, end + 1) : payload);
        await res.close();
        return;
      }

      final streamKey = _extractStreamKey(req.uri);
      if (streamKey.isEmpty) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }

      final int requestEpoch = _cancelledStreamEpoch[streamKey] ?? 0;
      final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
      final hasRangeHeader = rangeHeader != null;
      final range = _parseRange(rangeHeader);

      _RegisteredStreamMeta? meta = _registry[streamKey];
      if (meta != null) {
        _registry.remove(streamKey);
        _registry[streamKey] = meta;
      }
      final rawHead = await HeadCacheService.getHeadEntry(streamKey);
      final head = (rawHead != null &&
              !rawHead.mimeType.toLowerCase().startsWith('video/') &&
              !YoutubeStreamService.isLikelyVideoOnlyStreamUrl(
                rawHead.upstreamUrl,
              ))
          ? rawHead
          : null;

      String upstreamUrl = meta?.url ?? '';
      int totalLen = meta?.contentLength ?? 0;
      String mimeType = meta?.mimeType ?? 'audio/mp4';
      if (meta != null &&
          (meta.mimeType.toLowerCase().startsWith('video/') ||
              YoutubeStreamService.isLikelyVideoOnlyStreamUrl(meta.url))) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }

      if (upstreamUrl.isEmpty &&
          head != null &&
          head.isUrlValid &&
          !head.upstreamUrl.toLowerCase().contains('.m3u8')) {
        upstreamUrl = head.upstreamUrl;
        if (totalLen <= 0) totalLen = head.contentLength;
        if (head.mimeType.isNotEmpty) mimeType = head.mimeType;
      }

      if (upstreamUrl.isEmpty) {
        if (clientClosed ||
            (_cancelledStreamEpoch[streamKey] ?? 0) != requestEpoch) {
          await res.close();
          return;
        }
        final CachedStreamEntry? resolved = meta != null
            ? await _streamService
                .resolveStreamEntry(meta.track, preferMuxed: true)
            : await _streamService.resolveStreamEntry(
                Track(
                  id: streamKey,
                  title: streamKey,
                  artist: 'YouTube Music',
                ),
                preferMuxed: true,
              );
        if (clientClosed ||
            (_cancelledStreamEpoch[streamKey] ?? 0) != requestEpoch) {
          await res.close();
          return;
        }
        if (resolved == null ||
            resolved.url.isEmpty ||
            resolved.container == 'm3u8' ||
            resolved.url.toLowerCase().contains('.m3u8') ||
            YoutubeStreamService.isLikelyVideoOnlyStreamUrl(resolved.url)) {
          res.statusCode = HttpStatus.notFound;
          await res.close();
          return;
        }
        upstreamUrl = resolved.url;
        if (totalLen <= 0) totalLen = resolved.contentLength;
        mimeType = resolved.container == 'webm' ? 'audio/webm' : 'audio/mp4';
      }

      if (upstreamUrl.toLowerCase().contains('.m3u8') ||
          YoutubeStreamService.isLikelyVideoOnlyStreamUrl(upstreamUrl)) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }

      Map<String, String> reqHeaders =
          _buildUpstreamHeaders(upstreamUrl, meta?.headers);

      final headMatchesStream = head != null &&
          head.bytes.isNotEmpty &&
          head.mimeType.isNotEmpty &&
          head.mimeType == mimeType &&
          head.upstreamUrl.isNotEmpty &&
          head.upstreamUrl == upstreamUrl;

      if (totalLen <= 0 && headMatchesStream && head.contentLength > 0) {
        totalLen = head.contentLength;
      }

      if (totalLen <= 0) {
        final clenParam = Uri.tryParse(upstreamUrl)?.queryParameters['clen'];
        totalLen = int.tryParse(clenParam ?? '') ?? 0;
      }

      if (totalLen <= 0) {
        totalLen = await _probeContentLength(
          streamKey,
          requestEpoch,
          upstreamUrl,
          reqHeaders,
        );
        if (clientClosed ||
            (_cancelledStreamEpoch[streamKey] ?? 0) != requestEpoch) {
          await res.close();
          return;
        }
      }

      final int start = range.start;
      final int? requestedEnd = range.end;
      int targetEnd = requestedEnd != null
          ? (totalLen > 0 ? min(requestedEnd, totalLen - 1) : requestedEnd)
          : (totalLen > 0 ? totalLen - 1 : -1);

      if (totalLen > 0 && start >= totalLen) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        res.headers.set('Content-Range', 'bytes */$totalLen');
        await res.close();
        return;
      }

      res.bufferOutput = false;
      res.statusCode =
          hasRangeHeader ? HttpStatus.partialContent : HttpStatus.ok;
      res.headers.set('Content-Type', mimeType);
      res.headers.set('Accept-Ranges', 'bytes');
      res.headers.set('Cache-Control', 'no-transform');
      res.headers.set('Access-Control-Allow-Origin', '*');

      if (targetEnd >= start) {
        final contentLength = targetEnd - start + 1;
        res.headers.set('Content-Length', '$contentLength');
        if (hasRangeHeader) {
          final totalStr = totalLen > 0 ? '$totalLen' : '*';
          res.headers.set('Content-Range', 'bytes $start-$targetEnd/$totalStr');
        }
      }

      if (req.method == 'HEAD') {
        await res.close();
        return;
      }

      void Function()? abortOnClientClose;
      unawaited(res.done.whenComplete(() {
        clientClosed = true;
        abortOnClientClose?.call();
      }).catchError((_) {
        clientClosed = true;
        abortOnClientClose?.call();
      }));

      int cursor = start;
      int refreshAttempts = 0;
      int transientErrors = 0;
      bool flushedFirstBytes = false;
      bool unrecoverableFailure = false;

      if (headMatchesStream && cursor < head.bytes.length) {
        final headEnd = targetEnd >= 0
            ? min(targetEnd, head.bytes.length - 1)
            : head.bytes.length - 1;
        if (headEnd >= cursor) {
          res.add(head.bytes.sublist(cursor, headEnd + 1));
          final flushFuture = res.flush();
          pendingFlush = flushFuture;
          await flushFuture;
          if (identical(pendingFlush, flushFuture)) {
            pendingFlush = null;
          }
          flushedFirstBytes = true;
          cursor = headEnd + 1;
        }
      }

      while (!clientClosed &&
          (_cancelledStreamEpoch[streamKey] ?? 0) == requestEpoch &&
          (targetEnd < 0 || cursor <= targetEnd)) {
        final int chunkStart = cursor;
        final int chunkSize =
            chunkStart == 0 ? _initialChunkSizeBytes : _chunkSizeBytes;
        final int chunkEnd = targetEnd >= 0
            ? min(chunkStart + chunkSize - 1, targetEnd)
            : chunkStart + chunkSize - 1;

        HttpClientRequest? upstreamReq;
        StreamSubscription<List<int>>? upstreamSub;
        Timer? inactivityTimer;
        void Function()? cancelChunk;
        bool chunkCompletedCleanly = false;
        bool upstreamDone = false;
        try {
          upstreamReq = await _openGetWithTimeout(
            Uri.parse(upstreamUrl),
            _reqCloseTimeout,
          );
          reqHeaders.forEach((k, v) => upstreamReq!.headers.set(k, v));
          upstreamReq.headers.set('Connection', 'keep-alive');
          upstreamReq.headers.set('Range', 'bytes=$chunkStart-$chunkEnd');

          _activeRequests
              .putIfAbsent(streamKey, () => <HttpClientRequest>{})
              .add(upstreamReq);

          final upstreamRes =
              await upstreamReq.close().timeout(_reqCloseTimeout);
          if (chunkStart > 0 && upstreamRes.statusCode == HttpStatus.ok) {
            // Upstream ignored Range and restarted at byte 0; abort cleanly instead of splicing wrong offset.
            try {
              await upstreamRes.listen((_) {}).cancel();
            } catch (_) {}
            upstreamReq.abort();
            unrecoverableFailure = true;
            break;
          }
          if (upstreamRes.statusCode >= 400) {
            final statusCode = upstreamRes.statusCode;
            try {
              await upstreamRes.drain<void>().timeout(_drainTimeout);
              chunkCompletedCleanly = true;
              upstreamDone = true;
            } catch (_) {
              try {
                await upstreamRes.listen((_) {}).cancel();
              } catch (_) {}
            }
            if (refreshAttempts < 2 &&
                (statusCode == 403 || statusCode == 410 || statusCode == 429)) {
              if (clientClosed ||
                  (_cancelledStreamEpoch[streamKey] ?? 0) != requestEpoch) {
                break;
              }
              refreshAttempts++;
              final expectedContainer =
                  mimeType.contains('webm') ? 'webm' : 'mp4';
              final trackForRefresh = meta?.track ??
                  Track(
                    id: streamKey,
                    title: streamKey,
                    artist: 'YouTube Music',
                  );
              final currentItag =
                  Uri.tryParse(upstreamUrl)?.queryParameters['itag'];
              final refreshed = await _streamService.resolveStreamEntry(
                trackForRefresh,
                forceRefresh: true,
                countForCircuit: false,
                requiredContainer: expectedContainer,
                preferredItag:
                    (currentItag != null && currentItag.isNotEmpty)
                        ? currentItag
                        : null,
              );
              if (clientClosed ||
                  (_cancelledStreamEpoch[streamKey] ?? 0) != requestEpoch) {
                break;
              }
              final isHls = refreshed != null &&
                  (refreshed.container == 'm3u8' ||
                      refreshed.url.contains('.m3u8'));
              final refreshedContainer = refreshed == null
                  ? ''
                  : (refreshed.container == 'webm'
                      ? 'webm'
                      : (refreshed.container == 'mp4' ||
                              refreshed.container == 'm4a'
                          ? 'mp4'
                          : ''));
              final containerMatches = refreshedContainer == expectedContainer;
              final lengthMatches = refreshed != null &&
                  (totalLen <= 0 ||
                      refreshed.contentLength <= 0 ||
                      refreshed.contentLength >= totalLen) &&
                  (refreshed.contentLength <= 0 ||
                      cursor < refreshed.contentLength);
              final canContinue = refreshed != null &&
                  refreshed.url.isNotEmpty &&
                  !isHls &&
                  containerMatches &&
                  lengthMatches &&
                  !YoutubeStreamService.isLikelyVideoOnlyStreamUrl(
                    refreshed.url,
                  );
              if (canContinue) {
                upstreamUrl = refreshed.url;
                reqHeaders = _buildUpstreamHeaders(upstreamUrl);
                final updatedLen = refreshed.contentLength > 0
                    ? refreshed.contentLength
                    : totalLen;
                if (refreshed.contentLength > 0 && totalLen <= 0) {
                  totalLen = refreshed.contentLength;
                  if (targetEnd >= totalLen) {
                    targetEnd = totalLen - 1;
                  }
                }
                registerStream(
                  streamKey: streamKey,
                  track: trackForRefresh,
                  url: upstreamUrl,
                  contentLength: updatedLen,
                  mimeType: mimeType,
                  headers: reqHeaders,
                );
                continue;
              }
            }
            if (statusCode >= 500 && transientErrors < 3) {
              transientErrors++;
              await Future<void>.delayed(const Duration(milliseconds: 250));
              continue;
            }
            unrecoverableFailure = true;
            break;
          }

          int receivedInChunk = 0;
          final chunkDone = Completer<void>();

          void disarmInactivityTimer() {
            inactivityTimer?.cancel();
            inactivityTimer = null;
          }

          void armInactivityTimer() {
            inactivityTimer?.cancel();
            inactivityTimer = Timer(_chunkInactivityTimeout, () {
              inactivityTimer = null;
              if (!chunkDone.isCompleted) {
                chunkDone.completeError(
                  TimeoutException(
                    'Upstream chunk inactivity timeout',
                    _chunkInactivityTimeout,
                  ),
                );
              }
              unawaited(upstreamSub?.cancel().catchError((_) {}));
            });
          }

          void abortChunk() {
            disarmInactivityTimer();
            unawaited(upstreamSub?.cancel().catchError((_) {}));
            if (!chunkDone.isCompleted) {
              chunkDone.complete();
            }
          }

          cancelChunk = abortChunk;
          abortOnClientClose = abortChunk;
          _activeCancels
              .putIfAbsent(streamKey, () => <void Function()>{})
              .add(cancelChunk);

          armInactivityTimer();
          upstreamSub = upstreamRes.listen(
            (data) {
              if (clientClosed ||
                  (_cancelledStreamEpoch[streamKey] ?? 0) != requestEpoch) {
                abortChunk();
                return;
              }
              if (data.isEmpty) return;
              disarmInactivityTimer();
              upstreamSub?.pause();
              try {
                final int remaining = targetEnd >= 0
                    ? (targetEnd - cursor - receivedInChunk + 1)
                    : data.length;
                if (targetEnd >= 0 && remaining <= 0) {
                  chunkCompletedCleanly = true;
                  abortChunk();
                  return;
                }
                final List<int> chunkToSend =
                    (targetEnd >= 0 && data.length > remaining)
                        ? (data is Uint8List
                            ? Uint8List.sublistView(data, 0, remaining)
                            : data.sublist(0, remaining))
                        : data;
                final newReceived = receivedInChunk + chunkToSend.length;
                final reachedTarget =
                    targetEnd >= 0 && cursor + newReceived > targetEnd;
                if (reachedTarget) {
                  // Clear active tracking before writing the final bytes to the
                  // unbuffered socket so callers observing Content-Length EOF
                  // immediately see activeRequestCount == 0.
                  chunkCompletedCleanly = true;
                  final activeSet = _activeRequests[streamKey];
                  activeSet?.remove(upstreamReq);
                  if (activeSet != null && activeSet.isEmpty) {
                    _activeRequests.remove(streamKey);
                  }
                }
                res.add(chunkToSend);
                receivedInChunk = newReceived;
                if (!flushedFirstBytes) {
                  flushedFirstBytes = true;
                }
                final flushFuture = res.flush();
                pendingFlush = flushFuture;
                flushFuture.then(
                  (_) {
                    if (identical(pendingFlush, flushFuture)) {
                      pendingFlush = null;
                    }
                    if (clientClosed ||
                        (_cancelledStreamEpoch[streamKey] ?? 0) !=
                            requestEpoch ||
                        chunkDone.isCompleted ||
                        reachedTarget) {
                      abortChunk();
                      return;
                    }
                    if (!upstreamDone) {
                      armInactivityTimer();
                      upstreamSub?.resume();
                    }
                  },
                  onError: (Object _, StackTrace __) {
                    if (identical(pendingFlush, flushFuture)) {
                      pendingFlush = null;
                    }
                    clientClosed = true;
                    abortChunk();
                  },
                );
              } catch (_) {
                clientClosed = true;
                abortChunk();
              }
            },
            onError: (Object e, StackTrace st) {
              disarmInactivityTimer();
              if (!chunkDone.isCompleted) {
                chunkDone.completeError(e, st);
              }
            },
            onDone: () {
              disarmInactivityTimer();
              upstreamDone = true;
              final inflight = pendingFlush;
              if (inflight != null) {
                inflight.whenComplete(() {
                  if (!chunkDone.isCompleted) {
                    chunkDone.complete();
                  }
                });
              } else if (!chunkDone.isCompleted) {
                chunkDone.complete();
              }
            },
            cancelOnError: true,
          );

          if (clientClosed ||
              (_cancelledStreamEpoch[streamKey] ?? 0) != requestEpoch) {
            abortChunk();
          }

          await chunkDone.future;

          if (!clientClosed &&
              (_cancelledStreamEpoch[streamKey] ?? 0) == requestEpoch) {
            chunkCompletedCleanly = true;
          }

          if (receivedInChunk <= 0) {
            if (targetEnd >= 0 && cursor <= targetEnd) {
              unrecoverableFailure = true;
            }
            break;
          }
          transientErrors = 0;
          cursor += receivedInChunk;

          if (chunkStart == 0 && upstreamRes.statusCode == HttpStatus.ok) {
            break;
          }
          if (targetEnd < 0 &&
              receivedInChunk < (chunkEnd - chunkStart + 1)) {
            break;
          }
        } catch (_) {
          if (clientClosed ||
              (_cancelledStreamEpoch[streamKey] ?? 0) != requestEpoch) {
            break;
          }
          if (transientErrors >= 3) {
            unrecoverableFailure = true;
            break;
          }
          transientErrors++;
          await Future<void>.delayed(const Duration(milliseconds: 250));
        } finally {
          inactivityTimer?.cancel();
          abortOnClientClose = null;
          if (cancelChunk != null) {
            final cancelSet = _activeCancels[streamKey];
            cancelSet?.remove(cancelChunk);
            if (cancelSet != null && cancelSet.isEmpty) {
              _activeCancels.remove(streamKey);
            }
          }
          if (upstreamSub != null) {
            if (!chunkCompletedCleanly ||
                !upstreamDone ||
                clientClosed ||
                (_cancelledStreamEpoch[streamKey] ?? 0) != requestEpoch) {
              try {
                await upstreamSub.cancel();
              } catch (_) {}
            }
          }
          if (upstreamReq != null) {
            if (!chunkCompletedCleanly ||
                !upstreamDone ||
                clientClosed ||
                (_cancelledStreamEpoch[streamKey] ?? 0) != requestEpoch) {
              try {
                upstreamReq.abort();
              } catch (_) {}
            }
            final activeSet = _activeRequests[streamKey];
            activeSet?.remove(upstreamReq);
            if (activeSet != null && activeSet.isEmpty) {
              _activeRequests.remove(streamKey);
            }
          }
          final inflight = pendingFlush;
          if (inflight != null) {
            try {
              await inflight;
            } catch (_) {}
            if (identical(pendingFlush, inflight)) {
              pendingFlush = null;
            }
          }
        }
      }

      final inflight = pendingFlush;
      if (inflight != null) {
        try {
          await inflight;
        } catch (_) {}
        if (identical(pendingFlush, inflight)) {
          pendingFlush = null;
        }
      }

      final incompleteBody =
          targetEnd >= start && cursor <= targetEnd && cursor > start;
      final abortedMidBody = (flushedFirstBytes || cursor > start) &&
          (unrecoverableFailure ||
              incompleteBody ||
              (_cancelledStreamEpoch[streamKey] ?? 0) != requestEpoch);
      if (!clientClosed && abortedMidBody) {
        try {
          final sock = await res.detachSocket(writeHeaders: false);
          socketDetached = true;
          sock.destroy();
        } catch (_) {
          // Headers were already flushed on the wire; signal stream abort so
          // res.close() terminates the TCP connection instead of cleanly ending.
          try {
            res.addError(const HttpException('Upstream stream aborted'));
          } catch (_) {}
        }
      } else if (!clientClosed && unrecoverableFailure && !flushedFirstBytes) {
        res.statusCode = HttpStatus.badGateway;
        res.headers.removeAll(HttpHeaders.contentLengthHeader);
        res.headers.removeAll(HttpHeaders.contentRangeHeader);
      }

      if (!clientClosed && !socketDetached) {
        try {
          await res.close();
        } catch (_) {}
      }
    } catch (_) {
      final inflight = pendingFlush;
      if (inflight != null) {
        try {
          await inflight;
        } catch (_) {}
      }
      if (!clientClosed && !socketDetached) {
        try {
          await res.close();
        } catch (_) {}
      }
    }
  }

  Future<void> dispose() async {
    cancelAllExcept(null);
    _startFuture = null;
    _httpClient.close(force: true);
    await _server?.close(force: true);
    _server = null;
    _port = 0;
  }
}
