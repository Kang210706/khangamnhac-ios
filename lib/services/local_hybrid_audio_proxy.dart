import 'dart:async';
import 'dart:io';
import 'dart:math';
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
  final Map<String, _RegisteredStreamMeta> _registry = {};
  final Map<String, ({String m3u8Text, DateTime expiresAt})> _hlsPlaylists = {};
  final Map<String, Set<HttpClientRequest>> _activeRequests = {};
  final Map<String, int> _cancelledStreamEpoch = {};

  @visibleForTesting
  YoutubeStreamService? streamServiceOverride;

  YoutubeStreamService get _streamService =>
      streamServiceOverride ?? YoutubeStreamService.instance;

  int get port => _port;

  Future<Uri> registerHlsPlaylist({
    required String key,
    required String m3u8Text,
  }) async {
    final port = await ensureStarted();
    _hlsPlaylists[key] = (
      m3u8Text: m3u8Text,
      expiresAt: DateTime.now().add(const Duration(minutes: 45)),
    );
    return Uri.parse(
      'http://127.0.0.1:$port/hls/${Uri.encodeComponent(key)}.m3u8',
    );
  }

  Future<int> ensureStarted() async {
    if (_server != null && _port > 0) return _port;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    _port = server.port;
    server.listen(_handleRequest);
    return _port;
  }

  void cancelAllExcept(String? keepStreamKey) {
    final keysToCancel = _activeRequests.keys
        .where((k) => keepStreamKey == null || k != keepStreamKey)
        .toList();
    for (final key in keysToCancel) {
      _cancelledStreamEpoch[key] = (_cancelledStreamEpoch[key] ?? 0) + 1;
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
    _registry[streamKey] = _RegisteredStreamMeta(
      track: track,
      url: url,
      contentLength: contentLength,
      mimeType: mimeType,
      headers: _buildUpstreamHeaders(url, headers),
    );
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

  Future<int> _probeContentLength(
    String upstreamUrl,
    Map<String, String> headers,
  ) async {
    HttpClientRequest? req;
    try {
      req = await _httpClient.getUrl(Uri.parse(upstreamUrl));
      _buildUpstreamHeaders(upstreamUrl, headers)
          .forEach((k, v) => req!.headers.set(k, v));
      req.headers.set('Range', 'bytes=0-1');
      final res = await req.close();
      int total =
          _parseTotalFromContentRange(res.headers.value('content-range'));
      if (total <= 0 && res.statusCode == HttpStatus.ok) {
        total = int.tryParse(res.headers.value('content-length') ?? '') ?? 0;
      }
      if (res.statusCode == HttpStatus.ok) {
        // Server ignored Range and began full body; abort instead of draining.
        req.abort();
      } else {
        await res.drain<void>();
      }
      return total;
    } catch (_) {
      try {
        req?.abort();
      } catch (_) {}
      return 0;
    }
  }

  Future<void> _handleRequest(HttpRequest req) async {
    final res = req.response;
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

          await raf.setPosition(EncryptedSmartCacheService.headerSize + start);
          const sliceSize = 131072; // 128 KB streaming decryption
          int pos = start;
          bool isFirstSlice = true;
          while (pos <= end) {
            final sliceEnd =
                (pos + sliceSize - 1) > end ? end : (pos + sliceSize - 1);
            final toRead = sliceEnd - pos + 1;
            final cipher = await raf.read(toRead);
            if (cipher.isEmpty) break;
            final dec = EncryptedSmartCacheService.xorTransformAtOffset(
              cipher,
              salt16,
              pos,
            );
            res.add(dec);
            if (isFirstSlice) {
              await res.flush();
              isFirstSlice = false;
            }
            pos += cipher.length;
          }
          await res.close();
          return;
        } finally {
          await raf.close();
        }
      }

      if (req.uri.path.startsWith('/hls/') &&
          req.uri.path.endsWith('.m3u8')) {
        var key = Uri.decodeComponent(req.uri.path.substring('/hls/'.length));
        key = key.substring(0, key.length - '.m3u8'.length);
        final entry = _hlsPlaylists[key];
        if (entry == null || DateTime.now().isAfter(entry.expiresAt)) {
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
        totalLen = await _probeContentLength(upstreamUrl, reqHeaders);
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

      bool clientClosed = false;
      unawaited(res.done.whenComplete(() => clientClosed = true).catchError((_) {
        clientClosed = true;
      }));

      int cursor = start;
      int refreshAttempts = 0;
      int transientErrors = 0;
      bool flushedFirstBytes = false;

      if (headMatchesStream && cursor < head.bytes.length) {
        final headEnd = targetEnd >= 0
            ? min(targetEnd, head.bytes.length - 1)
            : head.bytes.length - 1;
        if (headEnd >= cursor) {
          res.add(head.bytes.sublist(cursor, headEnd + 1));
          await res.flush();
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
        try {
          upstreamReq = await _httpClient.getUrl(Uri.parse(upstreamUrl));
          reqHeaders.forEach((k, v) => upstreamReq!.headers.set(k, v));
          upstreamReq.headers.set('Connection', 'keep-alive');
          upstreamReq.headers.set('Range', 'bytes=$chunkStart-$chunkEnd');

          _activeRequests
              .putIfAbsent(streamKey, () => <HttpClientRequest>{})
              .add(upstreamReq);

          final upstreamRes = await upstreamReq.close();
          if (chunkStart > 0 && upstreamRes.statusCode == HttpStatus.ok) {
            // Upstream ignored Range and restarted at byte 0; abort cleanly instead of splicing wrong offset.
            upstreamReq.abort();
            break;
          }
          if (upstreamRes.statusCode >= 400) {
            final statusCode = upstreamRes.statusCode;
            await upstreamRes.drain<void>();
            if (refreshAttempts < 2 &&
                (statusCode == 403 || statusCode == 410)) {
              refreshAttempts++;
              final trackForRefresh = meta?.track ??
                  Track(
                    id: streamKey,
                    title: streamKey,
                    artist: 'YouTube Music',
                  );
              final refreshed = await _streamService.resolveStreamEntry(
                trackForRefresh,
                forceRefresh: true,
              );
              final isHls = refreshed != null &&
                  (refreshed.container == 'm3u8' ||
                      refreshed.url.contains('.m3u8'));
              final canContinue = refreshed != null &&
                  refreshed.url.isNotEmpty &&
                  !isHls &&
                  !YoutubeStreamService.isLikelyVideoOnlyStreamUrl(
                    refreshed.url,
                  ) &&
                  (refreshed.contentLength <= 0 ||
                      cursor < refreshed.contentLength);
              if (canContinue) {
                upstreamUrl = refreshed.url;
                reqHeaders = _buildUpstreamHeaders(upstreamUrl);
                final updatedLen = refreshed.contentLength > 0
                    ? refreshed.contentLength
                    : totalLen;
                if (refreshed.contentLength > 0) {
                  totalLen = refreshed.contentLength;
                  if (targetEnd >= totalLen) {
                    targetEnd = totalLen - 1;
                  }
                }
                final updatedMime = refreshed.container == 'webm'
                    ? 'audio/webm'
                    : (refreshed.container == 'mp4' ? 'audio/mp4' : mimeType);
                mimeType = updatedMime;
                _registry[streamKey] = _RegisteredStreamMeta(
                  track: trackForRefresh,
                  url: upstreamUrl,
                  contentLength: updatedLen,
                  mimeType: updatedMime,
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
            break;
          }

          int receivedInChunk = 0;
          await for (final data in upstreamRes) {
            if (clientClosed ||
                (_cancelledStreamEpoch[streamKey] ?? 0) != requestEpoch) {
              break;
            }
            res.add(data);
            receivedInChunk += data.length;
            if (!flushedFirstBytes && data.isNotEmpty) {
              flushedFirstBytes = true;
              await res.flush();
            }
          }

          if (!clientClosed &&
              (_cancelledStreamEpoch[streamKey] ?? 0) == requestEpoch) {
            await res.flush();
          }

          if (receivedInChunk <= 0) break;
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
              (_cancelledStreamEpoch[streamKey] ?? 0) != requestEpoch ||
              transientErrors >= 3) {
            break;
          }
          transientErrors++;
          await Future<void>.delayed(const Duration(milliseconds: 250));
        } finally {
          if (upstreamReq != null) {
            _activeRequests[streamKey]?.remove(upstreamReq);
          }
        }
      }

      if (!clientClosed) {
        await res.close();
      }
    } catch (_) {
      try {
        await res.close();
      } catch (_) {}
    }
  }

  Future<void> dispose() async {
    cancelAllExcept(null);
    _httpClient.close(force: true);
    await _server?.close(force: true);
    _server = null;
    _port = 0;
  }
}
