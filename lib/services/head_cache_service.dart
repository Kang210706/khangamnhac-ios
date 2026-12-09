import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import '../models/music_models.dart';
import 'hive_cache_service.dart';
import 'offline_download_service.dart';
import 'youtube_stream_service.dart';

class HeadCacheEntry {
  final String videoId;
  final Uint8List bytes;
  final String upstreamUrl;
  final int contentLength;
  final String mimeType;
  final int expireEpochSeconds;

  const HeadCacheEntry({
    required this.videoId,
    required this.bytes,
    required this.upstreamUrl,
    required this.contentLength,
    required this.mimeType,
    required this.expireEpochSeconds,
  });

  bool get isUrlValid {
    if (upstreamUrl.isEmpty) return false;
    final nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return expireEpochSeconds == 0 || nowSeconds < (expireEpochSeconds - 900);
  }
}

class HeadCacheService {
  static const int headSizeBytes = 196608;
  static const int maxCacheBytes = 150 * 1024 * 1024;
  static const int _maxMemoryEntries = 20;

  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: const Duration(seconds: 5),
      followRedirects: true,
    ),
  );

  static final LinkedHashMap<String, Uint8List> _memoryHeads =
      LinkedHashMap<String, Uint8List>();
  static final Set<String> _inflightIds = {};
  static Directory? _cacheDir;
  static bool _isPrewarmingBatch = false;
  static bool _initialized = false;

  static Future<void> init() async {
    if (_initialized) return;
    try {
      final tmp = await getTemporaryDirectory();
      final dir = Directory('${tmp.path}/head_cache');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      _cacheDir = dir;
      _initialized = true;
      unawaited(_enforceLruBudget());
    } catch (_) {}
  }

  static Future<Directory?> _ensureDir() async {
    if (_cacheDir != null) return _cacheDir;
    await init();
    return _cacheDir;
  }

  static void _putMemoryHead(String videoId, Uint8List bytes) {
    _memoryHeads.remove(videoId);
    _memoryHeads[videoId] = bytes;
    while (_memoryHeads.length > _maxMemoryEntries) {
      _memoryHeads.remove(_memoryHeads.keys.first);
    }
  }

  static Uint8List? getMemoryHeadSync(String videoId) {
    final hit = _memoryHeads.remove(videoId);
    if (hit != null) {
      _memoryHeads[videoId] = hit;
    }
    return hit;
  }

  static bool hasHeadSync(String videoId) {
    if (_memoryHeads.containsKey(videoId)) return true;
    final dir = _cacheDir;
    if (dir == null || videoId.isEmpty) return false;
    final safeId = videoId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return File('${dir.path}/$safeId.head').existsSync();
  }

  static Future<HeadCacheEntry?> getHeadEntry(String videoId) async {
    if (videoId.isEmpty) return null;
    final dir = await _ensureDir();
    final safeId = videoId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');

    Uint8List? bytes = getMemoryHeadSync(videoId);
    if (bytes == null && dir != null) {
      final file = File('${dir.path}/$safeId.head');
      if (await file.exists()) {
        try {
          bytes = await file.readAsBytes();
          if (bytes.isNotEmpty) {
            _putMemoryHead(videoId, bytes);
            unawaited(
              file.setLastModified(DateTime.now()).catchError((_) => file),
            );
          }
        } catch (_) {
          bytes = null;
        }
      }
    }

    if (bytes == null || bytes.isEmpty) return null;

    final meta = HiveCacheService.getHeadCacheMetaSync(videoId);
    final streamEntry =
        YoutubeStreamService.instance.getCachedEntryByVideoIdSync(videoId);

    final upstreamUrl = (streamEntry != null && streamEntry.isValid)
        ? streamEntry.url
        : (meta?['url']?.toString() ?? '');
    final contentLength = (streamEntry != null && streamEntry.contentLength > 0)
        ? streamEntry.contentLength
        : ((meta?['contentLength'] as num?)?.toInt() ?? 0);
    final mimeType = (meta?['mimeType']?.toString().isNotEmpty ?? false)
        ? meta!['mimeType'].toString()
        : 'audio/mp4';
    final expireEpochSeconds = streamEntry?.expireEpochSeconds ??
        ((meta?['expireEpochSeconds'] as num?)?.toInt() ?? 0);

    return HeadCacheEntry(
      videoId: videoId,
      bytes: bytes,
      upstreamUrl: upstreamUrl,
      contentLength: contentLength,
      mimeType: mimeType,
      expireEpochSeconds: expireEpochSeconds,
    );
  }

  static Future<void> cacheHeadForTrack(Track track) async {
    if (OfflineDownloadService.getLocalPathIfExists(track.id) != null) return;
    final dir = await _ensureDir();
    if (dir == null) return;

    final vid = await YoutubeStreamService.instance.resolveVideoId(track);
    if (vid == null || vid.isEmpty) return;
    if (_inflightIds.contains(vid) || hasHeadSync(vid)) return;

    _inflightIds.add(vid);
    try {
      final entry = await YoutubeStreamService.instance.resolveStreamEntry(
        track,
      );
      if (entry == null || entry.url.isEmpty) return;

      final res = await _dio.get<List<int>>(
        entry.url,
        options: Options(
          responseType: ResponseType.bytes,
          headers: const {
            'User-Agent': YoutubeStreamService.android20UserAgent,
            'Accept': '*/*',
            'Range': 'bytes=0-${headSizeBytes - 1}',
          },
          validateStatus: (code) => code != null && code >= 200 && code < 400,
        ),
      );

      final rawBytes = res.data;
      if (rawBytes == null || rawBytes.isEmpty) return;

      final bytes = Uint8List.fromList(rawBytes);
      final safeId = vid.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final file = File('${dir.path}/$safeId.head');
      await file.writeAsBytes(bytes, flush: true);
      _putMemoryHead(vid, bytes);

      int totalLen = entry.contentLength;
      final contentRange = res.headers.value('content-range');
      if (totalLen <= 0 && contentRange != null) {
        final match = RegExp(r'/(\d+)').firstMatch(contentRange);
        if (match != null) {
          totalLen = int.tryParse(match.group(1) ?? '') ?? 0;
        }
      }

      final mimeType =
          entry.container == 'webm' ? 'audio/webm' : 'audio/mp4';

      await HiveCacheService.saveHeadCacheMeta(vid, {
        'url': entry.url,
        'contentLength': totalLen,
        'mimeType': mimeType,
        'expireEpochSeconds': entry.expireEpochSeconds,
        'cachedAt': DateTime.now().millisecondsSinceEpoch,
      });

      unawaited(_enforceLruBudget());
    } catch (_) {
    } finally {
      _inflightIds.remove(vid);
    }
  }

  static Future<void> prewarmHeadBatch(List<Track> tracks) async {
    if (_isPrewarmingBatch || tracks.isEmpty) return;
    _isPrewarmingBatch = true;
    try {
      for (final track in tracks.take(3)) {
        await cacheHeadForTrack(track);
      }
    } finally {
      _isPrewarmingBatch = false;
    }
  }

  static Future<void> _enforceLruBudget() async {
    final dir = _cacheDir;
    if (dir == null || !await dir.exists()) return;
    try {
      final entities = await dir.list().toList();
      final files = <({File file, int size, DateTime modified})>[];
      int totalBytes = 0;

      for (final entity in entities) {
        if (entity is File && entity.path.endsWith('.head')) {
          final stat = await entity.stat();
          totalBytes += stat.size;
          files.add((file: entity, size: stat.size, modified: stat.modified));
        }
      }

      if (totalBytes <= maxCacheBytes) return;

      files.sort((a, b) => a.modified.compareTo(b.modified));
      for (final item in files) {
        if (totalBytes <= maxCacheBytes) break;
        final name = item.file.uri.pathSegments.last;
        final vid = name.replaceAll('.head', '');
        _memoryHeads.remove(vid);
        await HiveCacheService.deleteHeadCacheMeta(vid);
        await item.file.delete().catchError((_) => item.file);
        totalBytes -= item.size;
      }
      debugPrint(
        '[HeadCache] Pruned LRU cache down to ${(totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB',
      );
    } catch (_) {}
  }
}
