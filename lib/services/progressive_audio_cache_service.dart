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
  final Map<String, Future<File?>> _inflightDownloads = {};
  final Map<String, CancelToken> _activeTokens = {};

  Future<void> init() async {
    if (_initialized) return;
    try {
      final tmp = await getTemporaryDirectory();
      final dir = Directory('${tmp.path}/audio_cache_v2');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      _cacheDir = dir;
      _initialized = true;
      unawaited(_cleanupLegacyCachesOnce(tmp));
      unawaited(_enforceLruBudget());
    } catch (_) {}
  }

  Future<void> _cleanupLegacyCachesOnce(Directory tmp) async {
    try {
      final marker = File('${tmp.path}/audio_cache_v2/.migrated_v2');
      if (await marker.exists()) return;
      for (final legacy in const ['audio_cache', 'head_cache']) {
        final legacyDir = Directory('${tmp.path}/$legacy');
        if (await legacyDir.exists()) {
          await legacyDir.delete(recursive: true).catchError((_) => legacyDir);
        }
      }
      await HiveCacheService.pruneStreamUrlCache(maxEntries: 0);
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

  File? getCachedFileSync(String videoId, {int expectedContentLength = 0}) {
    final dir = _cacheDir;
    if (dir == null || videoId.isEmpty) return null;
    final file = File('${dir.path}/${_safeId(videoId)}.m4a');
    if (!file.existsSync()) return null;
    final len = file.lengthSync();
    if (expectedContentLength > 0) {
      if (len < (expectedContentLength * 0.98).floor()) return null;
    } else if (len < 65536) {
      return null;
    }
    return file;
  }

  Future<void> invalidate(String videoId) async {
    final dir = _cacheDir;
    if (dir == null || videoId.isEmpty) return;
    final file = File('${dir.path}/${_safeId(videoId)}.m4a');
    if (await file.exists()) {
      await file.delete().catchError((_) => file);
    }
  }

  void cancelAllExcept(String? keepVideoId) {
    final keys = _activeTokens.keys
        .where((k) => keepVideoId == null || k != keepVideoId)
        .toList();
    for (final k in keys) {
      final token = _activeTokens.remove(k);
      if (token != null && !token.isCancelled) {
        token.cancel('track_switched');
      }
    }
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
    CancelToken? cancelToken,
  }) async {
    if (videoId.isEmpty || streamUrl.isEmpty) return null;
    final dir = await _ensureDir();
    if (dir == null) return null;

    final existing = getCachedFileSync(
      videoId,
      expectedContentLength: expectedContentLength,
    );
    if (existing != null) {
      unawaited(
        existing.setLastModified(DateTime.now()).catchError((_) => existing),
      );
      return existing;
    }

    final inflight = _inflightDownloads[videoId];
    if (inflight != null) return inflight;

    final effectiveToken = cancelToken ?? CancelToken();
    _activeTokens[videoId] = effectiveToken;

    final future = _downloadWithIntegrity(
      dir: dir,
      videoId: videoId,
      streamUrl: streamUrl,
      expectedContentLength: expectedContentLength,
      cancelToken: effectiveToken,
    );
    _inflightDownloads[videoId] = future;

    try {
      return await future;
    } finally {
      if (_inflightDownloads[videoId] == future) {
        _inflightDownloads.remove(videoId);
      }
      if (_activeTokens[videoId] == effectiveToken) {
        _activeTokens.remove(videoId);
      }
    }
  }

  Future<File?> _downloadWithIntegrity({
    required Directory dir,
    required String videoId,
    required String streamUrl,
    required int expectedContentLength,
    required CancelToken cancelToken,
  }) async {
    final sw = Stopwatch()..start();
    final safe = _safeId(videoId);
    final finalPath = '${dir.path}/$safe.m4a';
    final tmpPath = '$finalPath.tmp';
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
        await _dio.download(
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
      }

      if (cancelToken.isCancelled || !await tmpFile.exists()) {
        if (await tmpFile.exists()) {
          await tmpFile.delete().catchError((_) => tmpFile);
        }
        return null;
      }

      if (totalSize > 0) {
        final minRequired = (totalSize * 0.98).floor();
        for (int attempt = 0; attempt < 3; attempt++) {
          final currentSize = await tmpFile.length();
          if (currentSize >= minRequired) break;
          if (cancelToken.isCancelled) break;
          final appended = await _appendMissingRange(
            streamUrl: streamUrl,
            tmpFile: tmpFile,
            startByte: currentSize,
            endByte: totalSize - 1,
            cancelToken: cancelToken,
          );
          if (!appended) break;
        }

        final verifiedSize = await tmpFile.length();
        if (verifiedSize < minRequired) {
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
    return res.data ?? const <int>[];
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

    final entry = await YoutubeStreamService.instance.resolveStreamEntry(track);
    if (entry == null || entry.url.isEmpty) return null;

    return getOrDownloadTrack(vid, entry.url, entry.contentLength);
  }

  Future<void> _enforceLruBudget() async {
    final dir = _cacheDir;
    if (dir == null || !await dir.exists()) return;
    try {
      final entities = await dir.list().toList();
      final files = <({File file, int size, DateTime modified})>[];
      int totalBytes = 0;

      for (final entity in entities) {
        if (entity is File && entity.path.endsWith('.m4a')) {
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
