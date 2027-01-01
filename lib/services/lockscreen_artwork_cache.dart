import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import '../models/music_models.dart';
import '../utils/high_res_artwork.dart';

typedef ArtworkBytesFetcher = Future<Uint8List?> Function(String url);

/// Downloads, validates (JPEG/PNG), and caches local files for iOS Lock Screen
/// (`MPNowPlayingInfoCenter` / `AudioServicePlugin.m` requires `extras['artCacheFile']`)
/// and Android media notifications.
class LockscreenArtworkCache {
  LockscreenArtworkCache._();

  static final LockscreenArtworkCache instance = LockscreenArtworkCache._();

  static const int maxCachedFiles = 40;
  static const int _minValidBytes = 128;

  final Map<String, String> _memoryPaths = {};
  final Map<String, Future<String?>> _inFlight = {};
  Directory? _cacheDirOverride;
  ArtworkBytesFetcher? _fetcherOverride;

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: const Duration(seconds: 6),
      responseType: ResponseType.bytes,
      followRedirects: true,
      maxRedirects: 4,
      validateStatus: (s) => s != null && s >= 200 && s < 300,
    ),
  );

  @visibleForTesting
  void configureForTest({
    Directory? cacheDir,
    ArtworkBytesFetcher? fetcher,
  }) {
    _cacheDirOverride = cacheDir;
    _fetcherOverride = fetcher;
    _memoryPaths.clear();
    _inFlight.clear();
  }

  /// Validates JPEG (`FF D8 FF`) or PNG (`89 50 4E 47`) magic headers so iOS
  /// `UIImage(contentsOfFile:)` never silently fails on HTML/404/WebP payloads.
  static bool isSupportedImageBytes(Uint8List bytes) {
    if (bytes.length < _minValidBytes) return false;
    final isJpeg = bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF;
    final isPng = bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47;
    return isJpeg || isPng;
  }

  static String _cacheKey(String trackId, String artworkUrl) {
    final input = '$trackId|${artworkUrl.trim()}';
    var hash = 0x811c9dc5;
    for (final unit in input.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    final safeId = trackId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final prefix = safeId.length > 20 ? safeId.substring(0, 20) : safeId;
    return '${prefix}_${hash.toRadixString(16).padLeft(8, '0')}.jpg';
  }

  static String safeImmediateUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return kFallbackArtwork;
    if (trimmed.contains('maxresdefault.jpg')) {
      return trimmed.replaceFirst('maxresdefault.jpg', 'hqdefault.jpg');
    }
    return trimmed;
  }

  static List<String> buildCandidateUrls(String rawUrl) {
    final trimmed = rawUrl.trim();
    final out = <String>[];
    final seen = <String>{};
    void addUrl(String u) {
      final clean = u.trim();
      if (clean.startsWith('http://') || clean.startsWith('https://')) {
        if (seen.add(clean)) out.add(clean);
      }
    }

    if (trimmed.isNotEmpty) {
      final upgraded = HighResArtworkHelper.upgrade(trimmed, size: 600);
      addUrl(upgraded);
      for (final fb in HighResArtworkHelper.fallbackChain(upgraded)) {
        addUrl(fb);
      }
      addUrl(trimmed);
    }
    addUrl(kFallbackArtwork);
    return out;
  }

  String? peekCachedPath(String trackId, String artworkUrl) {
    final key = _cacheKey(trackId, artworkUrl);
    final path = _memoryPaths[key];
    if (path != null && File(path).existsSync()) {
      return path;
    }
    _memoryPaths.remove(key);
    return null;
  }

  Future<Directory> _ensureCacheDir() async {
    if (_cacheDirOverride != null) {
      if (!await _cacheDirOverride!.exists()) {
        await _cacheDirOverride!.create(recursive: true);
      }
      return _cacheDirOverride!;
    }
    final temp = await getTemporaryDirectory();
    final dir = Directory('${temp.path}${Platform.pathSeparator}lockscreen_art');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Uint8List?> _fetchBytes(String url) async {
    if (_fetcherOverride != null) {
      return _fetcherOverride!(url);
    }
    try {
      final res = await _dio.get<List<int>>(url);
      final data = res.data;
      if (data == null || data.isEmpty) return null;
      return Uint8List.fromList(data);
    } catch (_) {
      return null;
    }
  }

  Future<String?> resolveLocalPath(
    Track track, {
    String? offlineArtworkPath,
  }) async {
    if (offlineArtworkPath != null &&
        offlineArtworkPath.isNotEmpty &&
        File(offlineArtworkPath).existsSync()) {
      return offlineArtworkPath;
    }

    final key = _cacheKey(track.id, track.artworkUrl);
    final mem = _memoryPaths[key];
    if (mem != null && File(mem).existsSync()) {
      return mem;
    }

    final inflight = _inFlight[key];
    if (inflight != null) return inflight;

    final task = _downloadAndPersist(track, key);
    _inFlight[key] = task;
    try {
      return await task;
    } finally {
      if (identical(_inFlight[key], task)) {
        _inFlight.remove(key);
      }
    }
  }

  Future<String?> _downloadAndPersist(Track track, String key) async {
    try {
      final dir = await _ensureCacheDir();
      final target = File('${dir.path}${Platform.pathSeparator}$key');
      if (await target.exists()) {
        final len = await target.length();
        if (len >= _minValidBytes) {
          _memoryPaths[key] = target.path;
          return target.path;
        }
      }

      for (final url in buildCandidateUrls(track.artworkUrl)) {
        final bytes = await _fetchBytes(url);
        if (bytes != null && isSupportedImageBytes(bytes)) {
          final isPng = bytes[0] == 0x89 && bytes[1] == 0x50;
          final ext = isPng ? '.png' : '.jpg';
          final finalPath =
              target.path.replaceAll(RegExp(r'\.(jpg|png)$'), ext);
          final finalFile = File(finalPath);
          final tmp = File('$finalPath.tmp');
          await tmp.writeAsBytes(bytes, flush: true);
          await tmp.rename(finalFile.path);
          _memoryPaths[key] = finalFile.path;
          unawaited(_pruneOldFiles(dir));
          return finalFile.path;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<void> _pruneOldFiles(Directory dir) async {
    try {
      final files = <File>[];
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File && !entity.path.endsWith('.tmp')) {
          files.add(entity);
        }
      }
      if (files.length <= maxCachedFiles) return;
      final stats = await Future.wait(
        files.map((f) async => (f, await f.lastModified())),
      );
      stats.sort((a, b) => a.$2.compareTo(b.$2));
      final toDelete = stats.length - maxCachedFiles;
      for (var i = 0; i < toDelete; i++) {
        try {
          await stats[i].$1.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }
}
