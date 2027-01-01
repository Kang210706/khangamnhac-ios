import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import '../models/music_models.dart';
import 'hive_cache_service.dart';
import 'rust_music_engine.dart';

class OfflineDownloadService {
  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 30),
      followRedirects: true,
    ),
  );

  static final Map<String, CancelToken> _activeTokens = {};
  static String? lastError;

  static bool isDownloading(String trackId) =>
      _activeTokens.containsKey(trackId);

  static Future<List<DownloadRecord>> loadDownloads() async {
    final records = HiveCacheService.getOfflineTracksSync();
    final valid = <DownloadRecord>[];
    for (final rec in records) {
      final f = File(rec.filePath);
      final isTruncatedLongTrack =
          rec.track.duration > 120 && f.existsSync() && f.lengthSync() < 1200000;
      if (rec.filePath.isNotEmpty &&
          f.existsSync() &&
          f.lengthSync() >= 200000 &&
          !isTruncatedLongTrack) {
        valid.add(rec);
      } else {
        if (rec.filePath.isNotEmpty && f.existsSync()) {
          try {
            f.deleteSync();
          } catch (_) {}
        }
        await HiveCacheService.deleteOfflineTrack(rec.track.id);
      }
    }
    return valid;
  }

  static String? getLocalPathIfExists(String trackId) {
    final records = HiveCacheService.getOfflineTracksSync();
    for (final rec in records) {
      if (rec.track.id == trackId && rec.filePath.isNotEmpty) {
        final f = File(rec.filePath);
        if (f.existsSync() && f.lengthSync() > 0) {
          return rec.filePath;
        }
      }
    }
    return null;
  }

  static void cancelDownload(String trackId) {
    final token = _activeTokens.remove(trackId);
    if (token != null && !token.isCancelled) {
      token.cancel('user_cancelled');
    }
  }

  static Future<DownloadRecord?> downloadSingleTrack(
    Track track, {
    required void Function(int percent) onProgress,
  }) =>
      downloadTrack(track, onProgress: onProgress);

  static Future<DownloadRecord?> downloadTrack(
    Track track, {
    required void Function(int percent) onProgress,
  }) async {
    if (_activeTokens.containsKey(track.id)) return null;
    lastError = null;

    final dir = await getApplicationDocumentsDirectory();
    final folder = Directory('${dir.path}/offline_music');
    if (!await folder.exists()) {
      await folder.create(recursive: true);
    }

    final cancelToken = CancelToken();
    _activeTokens[track.id] = cancelToken;

    final safeId = track.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final finalPath = '${folder.path}/$safeId.m4a';
    final tmpPath = '$finalPath.tmp';
    final artPath = '${folder.path}/$safeId.jpg';

    try {
      onProgress(15);
      final meta = await RustMusicEngine.instance.resolveStream(
        track,
        cancelToken: cancelToken,
      );
      if (cancelToken.isCancelled) return null;
      if (meta == null) {
        lastError = 'Không thể lấy luồng phát cho "${track.title}"';
        return null;
      }

      onProgress(45);
      await _dio.download(
        meta.streamUri.toString(),
        tmpPath,
        cancelToken: cancelToken,
        deleteOnError: true,
        onReceiveProgress: (received, total) {
          if (total > 0) {
            final pct = (45 + (received / total) * 50).clamp(45, 95).round();
            onProgress(pct);
          }
        },
        options: Options(receiveTimeout: const Duration(seconds: 40)),
      );
      if (cancelToken.isCancelled) return null;

      final tmpFile = File(tmpPath);
      if (!await tmpFile.exists() || await tmpFile.length() < 200000) {
        if (await tmpFile.exists()) await tmpFile.delete();
        lastError = 'File tải xuống không hợp lệ';
        return null;
      }

      final finalFile = File(finalPath);
      if (await finalFile.exists()) {
        await finalFile.delete().catchError((_) => finalFile);
      }
      await tmpFile.rename(finalPath);
      final fileSize = await finalFile.length();

      String? savedArtPath;
      if (track.artworkUrl.startsWith('http')) {
        try {
          await _dio.download(
            track.artworkUrl,
            artPath,
            options: Options(receiveTimeout: const Duration(seconds: 10)),
          );
          if (File(artPath).existsSync()) {
            savedArtPath = artPath;
          }
        } catch (_) {}
      }

      onProgress(100);
      final record = DownloadRecord(
        track: track,
        filePath: finalPath,
        artworkPath: savedArtPath,
        fileSize: fileSize,
        downloadedAt: DateTime.now().millisecondsSinceEpoch,
      );
      await HiveCacheService.saveOfflineTrack(record);
      debugPrint(
        '[OfflineDownload] Saved "${track.title}" via Rust core (${(fileSize / 1024).round()} KB)',
      );
      return record;
    } catch (e) {
      lastError = e.toString();
      final tmpFile = File(tmpPath);
      if (await tmpFile.exists()) {
        await tmpFile.delete().catchError((_) => tmpFile);
      }
      return null;
    } finally {
      _activeTokens.remove(track.id);
    }
  }

  static Future<void> deleteDownload(String trackId) async {
    cancelDownload(trackId);
    final records = HiveCacheService.getOfflineTracksSync();
    for (final rec in records.where((d) => d.track.id == trackId)) {
      final f = File(rec.filePath);
      if (await f.exists()) await f.delete().catchError((_) => f);
      if (rec.artworkPath != null) {
        final af = File(rec.artworkPath!);
        if (await af.exists()) await af.delete().catchError((_) => af);
      }
    }
    await HiveCacheService.deleteOfflineTrack(trackId);
  }
}
