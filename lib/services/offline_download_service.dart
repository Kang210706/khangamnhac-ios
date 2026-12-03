import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import '../models/music_models.dart';
import 'hive_cache_service.dart';
import 'hybrid_music_resolver.dart';
import 'music_api_service.dart';
import 'progressive_audio_cache_service.dart';
import 'youtube_stream_service.dart';

class OfflineDownloadService {
  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 30),
      followRedirects: true,
    ),
  );

  static final Map<String, CancelToken> _activeTokens = {};

  static bool isDownloading(String trackId) =>
      _activeTokens.containsKey(trackId);

  static Future<List<DownloadRecord>> loadDownloads() async {
    final records = HiveCacheService.getOfflineTracksSync();
    final valid = <DownloadRecord>[];
    for (final rec in records) {
      if (rec.filePath.isNotEmpty && File(rec.filePath).existsSync()) {
        valid.add(rec);
      } else {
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

  static String? lastError;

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

    String tmpPath = '';
    try {
      onProgress(10);

      String? normalizedVid = MusicApiService.extractValidVideoId(track.id);
      normalizedVid ??=
          await YoutubeStreamService.instance.resolveVideoId(track);
      if (cancelToken.isCancelled) return null;

      final Track resolvedTrack = (normalizedVid != null &&
              normalizedVid.length == 11 &&
              normalizedVid != track.id)
          ? track.copyWith(id: normalizedVid)
          : track;

      final safeId = (normalizedVid ?? track.id)
          .replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final finalPath = '${folder.path}/$safeId.m4a';
      tmpPath = '$finalPath.tmp';
      final artPath = '${folder.path}/$safeId.jpg';

      onProgress(25);
      final resolved = await HybridMusicResolver.resolve(
        track: resolvedTrack,
        forceRefresh: false,
        cancelToken: cancelToken,
      );
      if (cancelToken.isCancelled) return null;

      if (resolved == null || !resolved.isValid) {
        lastError = 'Không giải mã được luồng âm thanh';
        debugPrint(
          '[OfflineDownload] Failed to resolve "${track.title}" (id=${track.id}, vid=$normalizedVid)',
        );
        return null;
      }

      int fileSize = 0;
      final resolvedLocal = resolved.localFilePath;
      if (resolvedLocal != null &&
          resolvedLocal.isNotEmpty &&
          File(resolvedLocal).existsSync() &&
          File(resolvedLocal).lengthSync() > 0) {
        onProgress(80);
        final srcFile = File(resolvedLocal);
        if (srcFile.path != finalPath) {
          final finalFile = File(finalPath);
          if (await finalFile.exists()) {
            await finalFile.delete().catchError((_) => finalFile);
          }
          await srcFile.copy(finalPath);
        }
        fileSize = await File(finalPath).length();
      } else if (resolved.url != null && resolved.url!.isNotEmpty) {
        DateTime lastEmit = DateTime.fromMillisecondsSinceEpoch(0);
        int lastPercent = -1;

        await _dio.download(
          resolved.url!,
          tmpPath,
          cancelToken: cancelToken,
          deleteOnError: true,
          options: Options(
            headers: const {
              'User-Agent':
                  ProgressiveAudioCacheService.androidYoutubeUserAgent,
              'Accept': '*/*',
              'Connection': 'keep-alive',
            },
            receiveTimeout: const Duration(seconds: 45),
          ),
          onReceiveProgress: (received, total) {
            if (total <= 0) return;
            final pct = ((received / total) * 100).clamp(25, 99).round();
            final now = DateTime.now();
            if (pct != lastPercent &&
                (pct == 99 ||
                    now.difference(lastEmit).inMilliseconds >= 200)) {
              lastEmit = now;
              lastPercent = pct;
              onProgress(pct);
            }
          },
        );

        final tmpFile = File(tmpPath);
        if (!await tmpFile.exists()) {
          lastError = 'Không tạo được file tải xuống';
          return null;
        }
        fileSize = await tmpFile.length();
        if (fileSize <= 0) {
          await tmpFile.delete().catchError((_) => tmpFile);
          lastError = 'File tải xuống rỗng (0 bytes)';
          return null;
        }

        final finalFile = File(finalPath);
        if (await finalFile.exists()) {
          await finalFile.delete().catchError((_) => finalFile);
        }
        await tmpFile.rename(finalPath);
      } else {
        lastError = 'Không có đường dẫn âm thanh hợp lệ';
        return null;
      }

      if (fileSize <= 0) {
        lastError = 'File âm thanh không hợp lệ';
        return null;
      }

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
        '[OfflineDownload] Saved "${track.title}" -> $finalPath (${(fileSize / 1024).round()} KB)',
      );
      return record;
    } catch (e) {
      lastError = e.toString();
      debugPrint('[OfflineDownload] Error "${track.title}": $e');
      if (tmpPath.isNotEmpty) {
        final tmpFile = File(tmpPath);
        if (await tmpFile.exists()) {
          await tmpFile.delete().catchError((_) => tmpFile);
        }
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
      if (await f.exists()) {
        await f.delete().catchError((_) => f);
      }
      if (rec.artworkPath != null) {
        final af = File(rec.artworkPath!);
        if (await af.exists()) {
          await af.delete().catchError((_) => af);
        }
      }
    }
    await HiveCacheService.deleteOfflineTrack(trackId);
  }
}
