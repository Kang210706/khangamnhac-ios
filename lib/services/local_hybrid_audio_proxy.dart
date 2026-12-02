import 'dart:async';
import 'dart:io';
import '../models/music_models.dart';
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

  final HttpClient _httpClient = HttpClient()
    ..idleTimeout = const Duration(seconds: 30)
    ..connectionTimeout = const Duration(seconds: 8)
    ..maxConnectionsPerHost = 6;

  HttpServer? _server;
  int _port = 0;
  final Map<String, _RegisteredStreamMeta> _registry = {};

  int get port => _port;

  Future<int> ensureStarted() async {
    if (_server != null && _port > 0) return _port;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    _port = server.port;
    server.listen(_handleRequest);
    return _port;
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
      headers: headers ?? YoutubeStreamService.iosPlaybackHeaders,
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
    return Uri.parse(
      'http://127.0.0.1:$port/stream?id=${Uri.encodeQueryComponent(streamKey)}',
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

      if (req.uri.path != '/stream') {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }

      final streamKey = req.uri.queryParameters['id'] ?? '';
      if (streamKey.isEmpty) {
        res.statusCode = HttpStatus.badRequest;
        await res.close();
        return;
      }

      final range = _parseRange(req.headers.value(HttpHeaders.rangeHeader));
      final hasRangeHeader = req.headers.value(HttpHeaders.rangeHeader) != null;

      _RegisteredStreamMeta? meta = _registry[streamKey];
      final head = await HeadCacheService.getHeadEntry(streamKey);

      String upstreamUrl = meta?.url ?? '';
      int totalLen = meta?.contentLength ?? 0;
      String mimeType = meta?.mimeType ?? 'audio/mp4';
      Map<String, String> upstreamHeaders =
          meta?.headers ?? YoutubeStreamService.iosPlaybackHeaders;

      if (upstreamUrl.isEmpty && head != null && head.isUrlValid) {
        upstreamUrl = head.upstreamUrl;
        if (totalLen <= 0) totalLen = head.contentLength;
        mimeType = head.mimeType;
      }

      if (upstreamUrl.isEmpty) {
        final CachedStreamEntry? resolved = meta != null
            ? await YoutubeStreamService.instance.resolveStreamEntry(meta.track)
            : await YoutubeStreamService.instance.resolveStreamEntry(
                Track(
                  id: streamKey,
                  title: streamKey,
                  artist: 'YouTube Music',
                ),
              );
        if (resolved == null || resolved.url.isEmpty) {
          res.statusCode = HttpStatus.notFound;
          await res.close();
          return;
        }
        upstreamUrl = resolved.url;
        if (totalLen <= 0) totalLen = resolved.contentLength;
        mimeType = resolved.container == 'webm' ? 'audio/webm' : 'audio/mp4';
      }

      if (head != null && range.start < head.bytes.length) {
        final headBytes = head.bytes;
        if (totalLen <= 0 && head.contentLength > 0) {
          totalLen = head.contentLength;
        }
        if (range.end != null && range.end! < headBytes.length) {
          final actualEnd = range.end!.clamp(range.start, headBytes.length - 1);
          final slice = headBytes.sublist(range.start, actualEnd + 1);
          res.statusCode = HttpStatus.partialContent;
          res.headers.set('Content-Type', mimeType);
          res.headers.set('Accept-Ranges', 'bytes');
          res.headers.set('Cache-Control', 'no-transform');
          res.headers.set('Access-Control-Allow-Origin', '*');
          final totalLabel = totalLen > 0 ? '$totalLen' : '*';
          res.headers.set(
            'Content-Range',
            'bytes ${range.start}-$actualEnd/$totalLabel',
          );
          res.headers.set('Content-Length', '${slice.length}');
          if (req.method != 'HEAD') {
            res.add(slice);
          }
          await res.close();
          return;
        }

        await _serveHeadPlusUpstreamTail(
          req: req,
          res: res,
          headBytes: headBytes,
          start: range.start,
          requestedEnd: range.end,
          hasRangeHeader: hasRangeHeader,
          totalLen: totalLen,
          mimeType: mimeType,
          upstreamUrl: upstreamUrl,
          upstreamHeaders: upstreamHeaders,
        );
        return;
      }

      await _proxyDirectRange(
        req: req,
        res: res,
        start: range.start,
        requestedEnd: range.end,
        hasRangeHeader: hasRangeHeader,
        knownTotalLen: totalLen,
        mimeType: mimeType,
        upstreamUrl: upstreamUrl,
        upstreamHeaders: upstreamHeaders,
      );
    } catch (_) {
      try {
        await res.close();
      } catch (_) {}
    }
  }

  Future<void> _serveHeadPlusUpstreamTail({
    required HttpRequest req,
    required HttpResponse res,
    required List<int> headBytes,
    required int start,
    required int? requestedEnd,
    required bool hasRangeHeader,
    required int totalLen,
    required String mimeType,
    required String upstreamUrl,
    required Map<String, String> upstreamHeaders,
  }) async {
    final headSlice = headBytes.sublist(start);
    final tailStart = headBytes.length;

    if (totalLen > 0 && tailStart >= totalLen) {
      final actualEnd = totalLen - 1;
      res.statusCode =
          hasRangeHeader ? HttpStatus.partialContent : HttpStatus.ok;
      res.headers.set('Content-Type', mimeType);
      res.headers.set('Accept-Ranges', 'bytes');
      res.headers.set('Cache-Control', 'no-transform');
      res.headers.set('Access-Control-Allow-Origin', '*');
      if (hasRangeHeader) {
        res.headers.set('Content-Range', 'bytes $start-$actualEnd/$totalLen');
      }
      res.headers.set('Content-Length', '${headSlice.length}');
      if (req.method != 'HEAD') {
        res.add(headSlice);
      }
      await res.close();
      return;
    }

    final upstreamReq = await _httpClient.getUrl(Uri.parse(upstreamUrl));
    upstreamHeaders.forEach((k, v) => upstreamReq.headers.set(k, v));
    final tailEndStr = requestedEnd != null ? '$requestedEnd' : '';
    upstreamReq.headers.set('Range', 'bytes=$tailStart-$tailEndStr');
    if (req.method == 'HEAD') {
      final upstreamRes = await upstreamReq.close();
      final parsedTotal = _parseTotalFromContentRange(
        upstreamRes.headers.value('content-range'),
      );
      final finalTotal = parsedTotal > 0 ? parsedTotal : totalLen;
      await upstreamRes.drain<void>();

      res.statusCode =
          hasRangeHeader ? HttpStatus.partialContent : HttpStatus.ok;
      res.headers.set('Content-Type', mimeType);
      res.headers.set('Accept-Ranges', 'bytes');
      res.headers.set('Access-Control-Allow-Origin', '*');
      if (finalTotal > 0) {
        final end = requestedEnd ?? (finalTotal - 1);
        if (hasRangeHeader) {
          res.headers.set('Content-Range', 'bytes $start-$end/$finalTotal');
        }
        res.headers.set('Content-Length', '${end - start + 1}');
      }
      await res.close();
      return;
    }

    final upstreamRes = await upstreamReq.close();
    final parsedTotal = _parseTotalFromContentRange(
      upstreamRes.headers.value('content-range'),
    );
    final finalTotal = parsedTotal > 0 ? parsedTotal : totalLen;
    final actualEnd = requestedEnd ?? (finalTotal > 0 ? finalTotal - 1 : null);

    res.statusCode = hasRangeHeader ? HttpStatus.partialContent : HttpStatus.ok;
    res.headers.set('Content-Type', mimeType);
    res.headers.set('Accept-Ranges', 'bytes');
    res.headers.set('Cache-Control', 'no-transform');
    res.headers.set('Access-Control-Allow-Origin', '*');
    if (hasRangeHeader && actualEnd != null && finalTotal > 0) {
      res.headers.set('Content-Range', 'bytes $start-$actualEnd/$finalTotal');
    }
    if (actualEnd != null) {
      res.headers.set('Content-Length', '${actualEnd - start + 1}');
    } else if (finalTotal > 0) {
      res.headers.set('Content-Length', '${finalTotal - start}');
    }

    res.add(headSlice);
    await res.flush();
    await upstreamRes.pipe(res);
  }

  Future<void> _proxyDirectRange({
    required HttpRequest req,
    required HttpResponse res,
    required int start,
    required int? requestedEnd,
    required bool hasRangeHeader,
    required int knownTotalLen,
    required String mimeType,
    required String upstreamUrl,
    required Map<String, String> upstreamHeaders,
  }) async {
    final upstreamReq = req.method == 'HEAD'
        ? await _httpClient.headUrl(Uri.parse(upstreamUrl))
        : await _httpClient.getUrl(Uri.parse(upstreamUrl));
    upstreamHeaders.forEach((k, v) => upstreamReq.headers.set(k, v));
    if (hasRangeHeader) {
      final endStr = requestedEnd != null ? '$requestedEnd' : '';
      upstreamReq.headers.set('Range', 'bytes=$start-$endStr');
    }

    final upstreamRes = await upstreamReq.close();
    final contentRange = upstreamRes.headers.value('content-range');
    final parsedTotal = _parseTotalFromContentRange(contentRange);
    final finalTotal = parsedTotal > 0 ? parsedTotal : knownTotalLen;
    final contentLen = upstreamRes.contentLength;

    res.statusCode = upstreamRes.statusCode;
    res.headers.set('Content-Type', mimeType);
    res.headers.set('Accept-Ranges', 'bytes');
    res.headers.set('Cache-Control', 'no-transform');
    res.headers.set('Access-Control-Allow-Origin', '*');

    if (contentRange != null) {
      res.headers.set('Content-Range', contentRange);
    } else if (hasRangeHeader && finalTotal > 0) {
      final end = requestedEnd ?? (finalTotal - 1);
      res.headers.set('Content-Range', 'bytes $start-$end/$finalTotal');
    }

    if (contentLen > 0) {
      res.headers.set('Content-Length', '$contentLen');
    }

    if (req.method == 'HEAD') {
      await upstreamRes.drain<void>();
      await res.close();
      return;
    }

    await upstreamRes.pipe(res);
  }

  Future<void> dispose() async {
    _httpClient.close(force: true);
    await _server?.close(force: true);
    _server = null;
    _port = 0;
  }
}
