import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import '../models/music_models.dart';
import 'hive_cache_service.dart';
import 'offline_download_service.dart';
import 'youtube_stream_service.dart';

class ProgressiveAudioCacheService {
  ProgressiveAudioCacheService._internal();

  static final ProgressiveAudioCacheService instance =
      ProgressiveAudioCacheService._internal();

  static const int maxCachedFiles = 40;
  static const int maxCacheBytes = 150 * 1024 * 1024;
  static const int maxConcurrentDownloads = 1;
  static const int _parallelChunks = 2;
  static const String androidYoutubeUserAgent =
      'com.google.android.youtube/20.10.38 (Linux; U; Android 14) gzip';

  static Map<String, String> _headersFor(String url) =>
      YoutubeStreamService.playbackHeadersForUrl(url);

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 12),
      followRedirects: true,
    ),
  );

  Directory? _cacheDir;
  bool _initialized = false;
  Future<void>? _initFuture;
  final Map<String, Future<File?>> _inflightDownloads = {};
  final Map<String, CancelToken> _activeTokens = {};
  final Map<String, String> _tokenTrackIds = {};
  int _activeDownloads = 0;
  final List<Completer<void>> _downloadQueue = [];

  bool get isInitialized => _initialized;

  Future<void> init() {
    if (_initialized) return Future.value();
    final inflight = _initFuture;
    if (inflight != null) return inflight;
    final task = () async {
      try {
        final tmp = await getTemporaryDirectory();
        final dir = Directory('${tmp.path}/audio_cache_v3');
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        await _cleanupLegacyCachesOnce(tmp);
        _cacheDir = dir;
        _initialized = true;
        unawaited(_enforceLruBudget());
      } catch (_) {
      } finally {
        _initFuture = null;
      }
    }();
    _initFuture = task;
    return task;
  }

  Future<void> _cleanupLegacyCachesOnce(Directory tmp) async {
    try {
      final marker = File('${tmp.path}/audio_cache_v3/.migrated_v3');
      if (await marker.exists()) return;
      for (final legacy in const [
        'audio_cache',
        'audio_cache_v2',
        'head_cache',
      ]) {
        final legacyDir = Directory('${tmp.path}/$legacy');
        if (await legacyDir.exists()) {
          await legacyDir.delete(recursive: true).catchError((_) => legacyDir);
        }
      }
      await HiveCacheService.clearStreamAndHeadUrlCaches();
      await marker.writeAsString('1');
    } catch (_) {}
  }

  Future<Directory?> _ensureDir() async {
    if (_cacheDir != null) return _cacheDir;
    await init();
    return _cacheDir;
  }

  String _safeId(String videoId) =>
      videoId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');

  static const List<String> _supportedExts = ['m4a', 'webm', 'ogg', 'mp3'];

  static String? detectContainerFromMagicBytes(List<int> head) {
    if (head.length >= 2 && head[0] == 0x1A && head[1] == 0x45) {
      return 'webm';
    }
    if (head.length >= 8 &&
        head[4] == 0x66 &&
        head[5] == 0x74 &&
        head[6] == 0x79 &&
        head[7] == 0x70) {
      return 'm4a';
    }
    if (head.length >= 4 &&
        head[0] == 0x4F &&
        head[1] == 0x67 &&
        head[2] == 0x67 &&
        head[3] == 0x53) {
      return 'ogg';
    }
    if (head.length >= 3 &&
        ((head[0] == 0x49 && head[1] == 0x44 && head[2] == 0x33) ||
            (head[0] == 0xFF && (head[1] & 0xE0) == 0xE0))) {
      return 'mp3';
    }
    return null;
  }

  static String _extForStream(String url, {String? container}) {
    final c = (container ?? '').toLowerCase();
    if (c == 'webm') return 'webm';
    if (c == 'ogg') return 'ogg';
    if (c == 'mp3') return 'mp3';
    if (c == 'mp4' || c == 'm4a') return 'm4a';
    final lower = url.toLowerCase();
    if (lower.contains('mime=audio%2fwebm') || lower.contains('mime=audio/webm')) {
      return 'webm';
    }
    final itag = Uri.tryParse(url)?.queryParameters['itag'];
    if (itag == '251' || itag == '250' || itag == '249') return 'webm';
    return 'm4a';
  }

  static String? _readMagicContainerSync(File file) {
    try {
      final raf = file.openSync(mode: FileMode.read);
      try {
        final head = raf.readSync(12);
        return detectContainerFromMagicBytes(head);
      } finally {
        raf.closeSync();
      }
    } catch (_) {
      return null;
    }
  }

  File? getCachedFileSync(
    String videoId, {
    int expectedContentLength = 0,
    String? expectedContainer,
  }) {
    final dir = _cacheDir;
    if (dir == null || videoId.isEmpty) return null;
    final safe = _safeId(videoId);
    final preferredExt = expectedContainer != null
        ? _extForStream('', container: expectedContainer)
        : null;
    final exts = preferredExt != null
        ? [preferredExt, ..._supportedExts.where((e) => e != preferredExt)]
        : _supportedExts;

    for (final ext in exts) {
      final file = File('${dir.path}/$safe.$ext');
      if (!file.existsSync()) continue;
      final len = file.lengthSync();
      if (expectedContentLength > 0) {
        if (len < (expectedContentLength * 0.98).floor() ||
            len > (expectedContentLength * 1.02).ceil()) {
          continue;
        }
      } else if (len < 65536) {
        continue;
      }
      final magic = _readMagicContainerSync(file);
      if (magic == null || magic != ext) {
        try {
          file.deleteSync();
        } catch (_) {}
        continue;
      }
      return file;
    }
    return null;
  }

  Future<void> invalidate(String videoId) async {
    final dir = _cacheDir;
    if (dir == null || videoId.isEmpty) return;
    final safe = _safeId(videoId);
    for (final ext in _supportedExts) {
      final file = File('${dir.path}/$safe.$ext');
      if (await file.exists()) {
        await file.delete().catchError((_) => file);
      }
    }
  }

  void cancelAllExcept(String? keepKey) {
    final keys = _activeTokens.keys
        .where(
          (k) =>
              keepKey == null ||
              (k != keepKey && _tokenTrackIds[k] != keepKey),
        )
        .toList();
    for (final k in keys) {
      _tokenTrackIds.remove(k);
      final token = _activeTokens.remove(k);
      if (token != null && !token.isCancelled) {
        token.cancel('track_switched');
      }
    }
    _wakeAllWaiters();
  }

  void _wakeNextWaiter() {
    while (_downloadQueue.isNotEmpty) {
      final next = _downloadQueue.removeAt(0);
      if (!next.isCompleted) {
        next.complete();
        break;
      }
    }
  }

  void _wakeAllWaiters() {
    while (_downloadQueue.isNotEmpty) {
      final next = _downloadQueue.removeAt(0);
      if (!next.isCompleted) {
        next.complete();
      }
    }
  }

  Future<bool> _acquireDownloadSlot(CancelToken token) async {
    while (_activeDownloads >= maxConcurrentDownloads) {
      if (token.isCancelled) return false;
      final waiter = Completer<void>();
      _downloadQueue.add(waiter);
      await waiter.future;
      if (token.isCancelled) {
        _wakeNextWaiter();
        return false;
      }
    }
    _activeDownloads++;
    return true;
  }

  void _releaseDownloadSlot() {
    if (_activeDownloads > 0) _activeDownloads--;
    _wakeNextWaiter();
  }

  Future<int> _resolveContentLength(
    String streamUrl,
    int expectedContentLength,
    CancelToken cancelToken,
  ) async {
    if (expectedContentLength > 0) return expectedContentLength;
    final clen = Uri.tryParse(streamUrl)?.queryParameters['clen'];
    final parsed = int.tryParse(clen ?? '') ?? 0;
    if (parsed > 0) return parsed;
    try {
      final res = await _dio.get<List<int>>(
        streamUrl,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.bytes,
          headers: {
            ..._headersFor(streamUrl),
            'Range': 'bytes=0-1',
          },
          validateStatus: (code) => code != null && code >= 200 && code < 400,
        ),
      );
      final cr = res.headers.value('content-range');
      if (cr != null) {
        final m = RegExp(r'/(\d+)').firstMatch(cr);
        if (m != null) {
          return int.tryParse(m.group(1) ?? '') ?? 0;
        }
      }
      final cl = res.headers.value('content-length');
      return int.tryParse(cl ?? '') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  Future<File?> getOrDownloadTrack(
    String videoId,
    String streamUrl,
    int expectedContentLength, {
    String? container,
    CancelToken? cancelToken,
    String? trackId,
  }) async {
    if (videoId.isEmpty ||
        streamUrl.isEmpty ||
        container == 'm3u8' ||
        streamUrl.contains('.m3u8') ||
        YoutubeStreamService.isLikelyVideoOnlyStreamUrl(streamUrl)) {
      return null;
    }
    final effectiveToken = cancelToken ?? CancelToken();
    if (effectiveToken.isCancelled) return null;

    final dir = await _ensureDir();
    if (dir == null || effectiveToken.isCancelled) return null;

    final existing = getCachedFileSync(
      videoId,
      expectedContentLength: expectedContentLength,
      expectedContainer: container,
    );
    if (existing != null) {
      unawaited(
        existing.setLastModified(DateTime.now()).catchError((_) => existing),
      );
      return existing;
    }

    final inflight = _inflightDownloads[videoId];
    if (inflight != null) return inflight;

    _activeTokens[videoId] = effectiveToken;
    if (trackId != null && trackId.isNotEmpty) {
      _tokenTrackIds[videoId] = trackId;
    }

    final future = () async {
      final acquired = await _acquireDownloadSlot(effectiveToken);
      if (!acquired) return null;
      try {
        return await _downloadWithIntegrity(
          dir: dir,
          videoId: videoId,
          streamUrl: streamUrl,
          expectedContentLength: expectedContentLength,
          container: container,
          cancelToken: effectiveToken,
        );
      } finally {
        _releaseDownloadSlot();
      }
    }();
    _inflightDownloads[videoId] = future;

    try {
      return await future;
    } finally {
      if (_inflightDownloads[videoId] == future) {
        _inflightDownloads.remove(videoId);
      }
      if (_activeTokens[videoId] == effectiveToken) {
        _activeTokens.remove(videoId);
        _tokenTrackIds.remove(videoId);
      }
    }
  }

  Future<File?> _downloadWithIntegrity({
    required Directory dir,
    required String videoId,
    required String streamUrl,
    required int expectedContentLength,
    String? container,
    required CancelToken cancelToken,
  }) async {
    final sw = Stopwatch()..start();
    final safe = _safeId(videoId);
    final initialExt = _extForStream(streamUrl, container: container);
    final tmpPath = '${dir.path}/$safe.$initialExt.tmp';
    final tmpFile = File(tmpPath);

    try {
      if (await tmpFile.exists()) {
        await tmpFile.delete().catchError((_) => tmpFile);
      }

      final totalSize = await _resolveContentLength(
        streamUrl,
        expectedContentLength,
        cancelToken,
      );
      if (cancelToken.isCancelled) return null;

      int effectiveTotalSize = totalSize;

      if (totalSize >= 524288) {
        final ok = await _downloadParallel4Chunks(
          streamUrl: streamUrl,
          totalSize: totalSize,
          tmpFile: tmpFile,
          cancelToken: cancelToken,
        );
        if (!ok && !cancelToken.isCancelled) {
          await _dio.download(
            streamUrl,
            tmpPath,
            cancelToken: cancelToken,
            deleteOnError: true,
            options: Options(
              headers: {
                ..._headersFor(streamUrl),
                'Range': 'bytes=0-${totalSize - 1}',
              },
            ),
          );
        }
      } else {
        final downloadRes = await _dio.download(
          streamUrl,
          tmpPath,
          cancelToken: cancelToken,
          deleteOnError: true,
          options: Options(
            headers: {
              ..._headersFor(streamUrl),
              'Range': 'bytes=0-',
            },
          ),
        );
        if (effectiveTotalSize <= 0) {
          final cr = downloadRes.headers.value('content-range');
          if (cr != null) {
            final m = RegExp(r'/(\d+)').firstMatch(cr);
            if (m != null) {
              effectiveTotalSize = int.tryParse(m.group(1) ?? '') ?? 0;
            }
          }
          if (effectiveTotalSize <= 0 &&
              (cr == null || downloadRes.statusCode == HttpStatus.ok)) {
            effectiveTotalSize =
                int.tryParse(downloadRes.headers.value('content-length') ?? '') ??
                    0;
          }
        }
      }

      if (cancelToken.isCancelled || !await tmpFile.exists()) {
        if (await tmpFile.exists()) {
          await tmpFile.delete().catchError((_) => tmpFile);
        }
        return null;
      }

      if (effectiveTotalSize > 0) {
        final minRequired = (effectiveTotalSize * 0.98).floor();
        for (int attempt = 0; attempt < 3; attempt++) {
          final currentSize = await tmpFile.length();
          if (currentSize >= minRequired) break;
          if (cancelToken.isCancelled) break;
          final appended = await _appendMissingRange(
            streamUrl: streamUrl,
            tmpFile: tmpFile,
            startByte: currentSize,
            endByte: effectiveTotalSize - 1,
            cancelToken: cancelToken,
          );
          if (!appended) break;
        }

        final verifiedSize = await tmpFile.length();
        final maxAllowed = (effectiveTotalSize * 1.02).ceil();
        if (verifiedSize < minRequired || verifiedSize > maxAllowed) {
          await tmpFile.delete().catchError((_) => tmpFile);
          return null;
        }
      } else {
        final verifiedSize = await tmpFile.length();
        if (verifiedSize < 32768) {
          await tmpFile.delete().catchError((_) => tmpFile);
          return null;
        }
      }

      final detectedExt = _readMagicContainerSync(tmpFile);
      if (detectedExt == null) {
        await tmpFile.delete().catchError((_) => tmpFile);
        return null;
      }

      final finalPath = '${dir.path}/$safe.$detectedExt';
      final finalFile = File(finalPath);
      if (await finalFile.exists()) {
        await finalFile.delete().catchError((_) => finalFile);
      }
      final saved = await tmpFile.rename(finalPath);
      sw.stop();
      debugPrint(
        '[AudioCache] Downloaded $videoId (${(await saved.length() / 1024).round()} KB) in ${sw.elapsedMilliseconds}ms',
      );
      unawaited(_enforceLruBudget());
      return saved;
    } catch (_) {
      if (await tmpFile.exists()) {
        await tmpFile.delete().catchError((_) => tmpFile);
      }
      return null;
    }
  }

  Future<bool> _downloadParallel4Chunks({
    required String streamUrl,
    required int totalSize,
    required File tmpFile,
    required CancelToken cancelToken,
  }) async {
    try {
      final chunkSize = (totalSize / _parallelChunks).ceil();
      final futures = <Future<List<int>>>[];

      for (int i = 0; i < _parallelChunks; i++) {
        final start = i * chunkSize;
        if (start >= totalSize) break;
        final end = min(totalSize - 1, start + chunkSize - 1);
        futures.add(_fetchRangeBytes(streamUrl, start, end, cancelToken));
      }

      final segments = await Future.wait(futures);
      if (cancelToken.isCancelled) return false;

      final sink = tmpFile.openWrite(mode: FileMode.writeOnly);
      try {
        for (final seg in segments) {
          if (seg.isEmpty) {
            await sink.close();
            return false;
          }
          sink.add(seg);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<List<int>> _fetchRangeBytes(
    String streamUrl,
    int start,
    int end,
    CancelToken cancelToken,
  ) async {
    final res = await _dio.get<List<int>>(
      streamUrl,
      cancelToken: cancelToken,
      options: Options(
        responseType: ResponseType.bytes,
        headers: {
          ..._headersFor(streamUrl),
          'Range': 'bytes=$start-$end',
        },
        validateStatus: (code) => code != null && code >= 200 && code < 400,
      ),
    );
    // Reject HTTP 200 full-body responses when a byte range was requested so
    // parallel chunk concatenation never duplicates the entire file.
    if (res.statusCode != HttpStatus.partialContent) {
      return const <int>[];
    }
    final data = res.data ?? const <int>[];
    final maxExpected = (end - start + 1) + 4096;
    if (data.length > maxExpected) {
      return const <int>[];
    }
    return data;
  }

  Future<bool> _appendMissingRange({
    required String streamUrl,
    required File tmpFile,
    required int startByte,
    required int endByte,
    required CancelToken cancelToken,
  }) async {
    if (startByte > endByte) return true;
    try {
      final bytes = await _fetchRangeBytes(
        streamUrl,
        startByte,
        endByte,
        cancelToken,
      );
      if (bytes.isEmpty || cancelToken.isCancelled) return false;
      final sink = tmpFile.openWrite(mode: FileMode.writeOnlyAppend);
      try {
        sink.add(bytes);
        await sink.flush();
      } finally {
        await sink.close();
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<File?> prefetchTrack(Track track) async {
    final offlinePath = OfflineDownloadService.getLocalPathIfExists(track.id);
    if (offlinePath != null) return File(offlinePath);

    final vid = await YoutubeStreamService.instance.resolveVideoId(track);
    if (vid == null || vid.isEmpty) return null;

    final existing = getCachedFileSync(vid);
    if (existing != null) return existing;

    final entry = await YoutubeStreamService.instance.resolveStreamEntry(
      track,
      countForCircuit: false,
    );
    if (entry == null || entry.url.isEmpty) return null;

    return getOrDownloadTrack(
      vid,
      entry.url,
      entry.contentLength,
      container: entry.container,
      trackId: track.id,
    );
  }

  Future<void> _enforceLruBudget() async {
    final dir = _cacheDir;
    if (dir == null || !await dir.exists()) return;
    try {
      final entities = await dir.list().toList();
      final files = <({File file, int size, DateTime modified})>[];
      int totalBytes = 0;

      for (final entity in entities) {
        if (entity is File &&
            _supportedExts.any((ext) => entity.path.endsWith('.$ext'))) {
          final stat = await entity.stat();
          totalBytes += stat.size;
          files.add((file: entity, size: stat.size, modified: stat.modified));
        }
      }

      if (files.length <= maxCachedFiles && totalBytes <= maxCacheBytes) {
        return;
      }

      files.sort((a, b) => a.modified.compareTo(b.modified));
      int count = files.length;
      for (final item in files) {
        if (count <= maxCachedFiles && totalBytes <= maxCacheBytes) break;
        await item.file.delete().catchError((_) => item.file);
        totalBytes -= item.size;
        count--;
      }
    } catch (_) {}
  }
}
