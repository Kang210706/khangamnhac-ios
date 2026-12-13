import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import '../models/music_models.dart';
import 'backup_stream_service.dart';
import 'hive_cache_service.dart';
import 'hybrid_music_resolver.dart';
import 'local_hybrid_audio_proxy.dart';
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
      final f = File(rec.filePath);
      final isTruncatedLongTrack =
          rec.track.duration > 120 && f.existsSync() && f.lengthSync() < 1200000;
      if (rec.filePath.isNotEmpty &&
          f.existsSync() &&
          f.lengthSync() >= 250000 &&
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
      int fileSize = 0;
      String? readyLocalPath;

      final cachedVid = normalizedVid ??
          YoutubeStreamService.instance.getCachedVideoIdSync(resolvedTrack);
      if (cachedVid != null) {
        final cached = ProgressiveAudioCacheService.instance
            .getCachedFileSync(cachedVid);
        if (cached != null &&
            cached.existsSync() &&
            cached.lengthSync() >= 500000) {
          readyLocalPath = cached.path;
        }
      }

      if (readyLocalPath == null &&
          !YoutubeStreamService.instance.isYtCircuitOpen &&
          !resolvedTrack.id.startsWith('sc-') &&
          resolvedTrack.source != 'soundcloud') {
        onProgress(40);
        final entry = await YoutubeStreamService.instance
            .resolveStreamEntry(resolvedTrack, forceRefresh: true)
            .timeout(const Duration(seconds: 10), onTimeout: () => null);
        if (cancelToken.isCancelled) return null;
        if (entry != null && entry.url.isNotEmpty) {
          onProgress(55);
          final cached = await ProgressiveAudioCacheService.instance
              .getOrDownloadTrack(
                normalizedVid ?? resolvedTrack.id,
                entry.url,
                entry.contentLength,
                cancelToken: cancelToken,
              )
              .timeout(const Duration(seconds: 25), onTimeout: () => null);
          if (cached != null &&
              cached.existsSync() &&
              cached.lengthSync() >= 250000) {
            readyLocalPath = cached.path;
          }
        }
      }

      if (readyLocalPath != null && readyLocalPath.isNotEmpty) {
        onProgress(85);
        final srcFile = File(readyLocalPath);
        if (srcFile.path != finalPath) {
          final finalFile = File(finalPath);
          if (await finalFile.exists()) {
            await finalFile.delete().catchError((_) => finalFile);
          }
          await srcFile.copy(finalPath);
        }
        fileSize = await File(finalPath).length();
      } else {
        bool downloaded = false;

        if (normalizedVid != null &&
            normalizedVid.length == 11 &&
            !YoutubeStreamService.instance.isYtCircuitOpen &&
            !resolvedTrack.id.startsWith('sc-') &&
            resolvedTrack.source != 'soundcloud') {
          onProgress(60);
          downloaded = await _downloadViaYoutubeExplode(
            normalizedVid,
            tmpPath,
            cancelToken,
            onProgress,
          );
        }

        if (!downloaded && !cancelToken.isCancelled) {
          final resolved = await HybridMusicResolver.resolve(
            track: resolvedTrack,
            forceRefresh: true,
            cancelToken: cancelToken,
          );
          if (resolved?.localFilePath != null &&
              File(resolved!.localFilePath!).existsSync() &&
              File(resolved.localFilePath!).lengthSync() >= 250000) {
            await File(resolved.localFilePath!).copy(tmpPath);
            downloaded = true;
          } else if (resolved?.url != null && resolved!.url!.isNotEmpty) {
            final isHls = resolved.url!.contains('.m3u8') ||
                resolved.source.contains('HLS');
            if (isHls) {
              downloaded = await _downloadHlsM3u8ToFile(
                resolved.url!,
                tmpPath,
                resolved.headers,
                cancelToken,
                onProgress,
              );
            } else {
              try {
                await _dio.download(
                  resolved.url!,
                  tmpPath,
                  cancelToken: cancelToken,
                  deleteOnError: true,
                  options: Options(
                    headers: {
                      ...YoutubeStreamService.playbackHeadersForUrl(
                        resolved.url!,
                      ),
                      if (resolved.headers != null) ...resolved.headers!,
                      'Range': 'bytes=0-',
                    },
                    receiveTimeout: const Duration(seconds: 35),
                  ),
                );
                downloaded = File(tmpPath).existsSync() &&
                    File(tmpPath).lengthSync() >= 250000;
              } catch (_) {}
            }
          }
        }

        if (!downloaded && !cancelToken.isCancelled) {
          final backup = await BackupStreamService.resolveBackupStream(
            resolvedTrack,
            videoId: normalizedVid,
          );
          if (backup != null && backup.url.isNotEmpty && !cancelToken.isCancelled) {
            if (backup.url.contains('.m3u8')) {
              downloaded = await _downloadHlsM3u8ToFile(
                backup.url,
                tmpPath,
                backup.headers,
                cancelToken,
                onProgress,
              );
            } else {
              try {
                await _dio.download(
                  backup.url,
                  tmpPath,
                  cancelToken: cancelToken,
                  deleteOnError: true,
                  options: Options(
                    headers: backup.headers,
                    receiveTimeout: const Duration(seconds: 35),
                  ),
                );
                downloaded = File(tmpPath).existsSync() &&
                    File(tmpPath).lengthSync() >= 250000;
              } catch (_) {}
            }
          }
        }

        final tmpFile = File(tmpPath);
        if (!downloaded || !await tmpFile.exists()) {
          if (await tmpFile.exists()) {
            await tmpFile.delete().catchError((_) => tmpFile);
          }
          lastError = 'Không thể tải xuống "${track.title}"';
          return null;
        }
        fileSize = await tmpFile.length();
        if (fileSize < 250000) {
          await tmpFile.delete().catchError((_) => tmpFile);
          lastError =
              'File tải xuống không hợp lệ (${(fileSize / 1024).round()} KB)';
          return null;
        }
        final finalFile = File(finalPath);
        if (await finalFile.exists()) {
          await finalFile.delete().catchError((_) => finalFile);
        }
        await tmpFile.rename(finalPath);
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

  static Future<bool> _downloadHlsM3u8ToFile(
    String m3u8Url,
    String tmpPath,
    Map<String, String>? headers,
    CancelToken cancelToken,
    void Function(int percent) onProgress,
  ) async {
    try {
      final m3u8Res = await _dio.get<String>(
        m3u8Url,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.plain,
          headers: headers,
          receiveTimeout: const Duration(seconds: 12),
        ),
      );
      if (m3u8Res.statusCode != 200 || m3u8Res.data == null) return false;

      final baseUri = Uri.parse(m3u8Url);
      final segmentEntries = <({String url, bool isInit})>[];
      for (final rawLine in m3u8Res.data!.split(RegExp(r'\r?\n'))) {
        final line = rawLine.trim();
        if (line.isEmpty) continue;
        if (line.startsWith('#EXT-X-MAP:')) {
          final match = RegExp(r'URI="([^"]+)"').firstMatch(line);
          if (match != null && match.group(1) != null) {
            segmentEntries.add((
              url: baseUri.resolve(match.group(1)!).toString(),
              isInit: true,
            ));
          }
          continue;
        }
        if (line.startsWith('#')) continue;
        segmentEntries.add((
          url: baseUri.resolve(line).toString(),
          isInit: false,
        ));
      }

      if (segmentEntries.isEmpty) return false;

      final numSegments = segmentEntries.length;
      final segments = List<List<int>?>.filled(numSegments, null);
      var cursor = 0;
      var completed = 0;
      var failed = false;

      final workerCount = numSegments < 6 ? numSegments : 6;
      final workers = List.generate(workerCount, (_) async {
        while (!failed && !cancelToken.isCancelled) {
          final idx = cursor++;
          if (idx >= numSegments) break;
          final seg = segmentEntries[idx];
          final segUrl = seg.url;
          List<int>? bytes;
          for (int attempt = 0; attempt < 3; attempt++) {
            if (failed || cancelToken.isCancelled) break;
            try {
              final res = await _dio.get<List<int>>(
                segUrl,
                cancelToken: cancelToken,
                options: Options(
                  responseType: ResponseType.bytes,
                  headers: headers,
                  receiveTimeout: const Duration(seconds: 12),
                ),
              );
              if (res.statusCode != null &&
                  res.statusCode! >= 200 &&
                  res.statusCode! < 300 &&
                  res.data != null &&
                  res.data!.isNotEmpty) {
                bytes = res.data!;
                break;
              }
            } catch (_) {}
          }
          if (bytes == null || bytes.isEmpty) {
            failed = true;
            break;
          }
          final segPath = (Uri.tryParse(segUrl)?.path ?? segUrl).toLowerCase();
          if (!seg.isInit &&
              (segPath.endsWith('.m4s') || segPath.endsWith('.mp4'))) {
            bytes = LocalHybridAudioProxy.stripFmp4SegmentIndexBoxes(
              Uint8List.fromList(bytes),
            );
          }
          segments[idx] = bytes;
          completed++;
          final pct = ((completed / numSegments) * 63 + 35).clamp(35, 98).round();
          onProgress(pct);
        }
      });

      await Future.wait(workers);

      if (!failed && segments.every((s) => s != null && s.isNotEmpty)) {
        final outFile = File(tmpPath);
        final sink = outFile.openWrite();
        for (final s in segments) {
          sink.add(s!);
        }
        await sink.flush();
        await sink.close();
        if (outFile.existsSync() && outFile.lengthSync() >= 250000) {
          return true;
        }
      }
      return false;
    } catch (e) {
      debugPrint('[OfflineDownload] HLS download failed: $e');
      return false;
    }
  }

  static Future<bool> _downloadViaYoutubeExplode(
    String videoId,
    String tmpPath,
    CancelToken cancelToken,
    void Function(int percent) onProgress,
  ) async {
    final yt = YoutubeExplode();
    try {
      for (final client in [
        YoutubeApiClient.androidSdkless,
        YoutubeApiClient.android,
      ]) {
        if (cancelToken.isCancelled) return false;
        try {
          final manifest = await yt.videos.streamsClient
              .getManifest(
                videoId,
                ytClients: [client],
                requireWatchPage: false,
              )
              .timeout(const Duration(seconds: 4));
          final audioOnly = manifest.audioOnly.toList();
          if (audioOnly.isEmpty) continue;

          audioOnly.sort((a, b) {
            final aM4a = a.container.name.toLowerCase() == 'mp4' ? 1 : 0;
            final bM4a = b.container.name.toLowerCase() == 'mp4' ? 1 : 0;
            if (aM4a != bM4a) return bM4a.compareTo(aM4a);
            return b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond);
          });

          final chosen = audioOnly.first;
          final url = chosen.url.toString();
          final totalBytes = chosen.size.totalBytes;
          if (url.isEmpty || totalBytes < 500000) continue;

          final ua = client == YoutubeApiClient.ios
              ? YoutubeStreamService.iosPlaybackHeaders['User-Agent']!
              : ProgressiveAudioCacheService.androidYoutubeUserAgent;

          const chunkSize = 524288; // 512 KB chunks avoid YouTube single-GET 403 & throttling
          final numChunks = (totalBytes / chunkSize).ceil();
          final chunks = List<List<int>?>.filled(numChunks, null);
          var cursor = 0;
          var completedChunks = 0;
          var failed = false;

          final workers = List.generate(numChunks < 4 ? numChunks : 4, (_) async {
            while (!failed && !cancelToken.isCancelled) {
              final idx = cursor++;
              if (idx >= numChunks) break;
              final start = idx * chunkSize;
              final end = (start + chunkSize - 1) >= totalBytes
                  ? totalBytes - 1
                  : (start + chunkSize - 1);
              try {
                final res = await _dio.get<List<int>>(
                  url,
                  cancelToken: cancelToken,
                  options: Options(
                    responseType: ResponseType.bytes,
                    headers: {
                      'User-Agent': ua,
                      'Accept': '*/*',
                      'Connection': 'keep-alive',
                      'Range': 'bytes=$start-$end',
                    },
                    receiveTimeout: const Duration(seconds: 10),
                  ),
                );
                if (res.statusCode != null &&
                    res.statusCode! >= 200 &&
                    res.statusCode! < 300 &&
                    res.data != null &&
                    res.data!.isNotEmpty) {
                  chunks[idx] = res.data!;
                  completedChunks++;
                  final pct = ((completedChunks / numChunks) * 100)
                      .clamp(35, 99)
                      .round();
                  onProgress(pct);
                } else {
                  failed = true;
                }
              } catch (_) {
                failed = true;
              }
            }
          });

          await Future.wait(workers).timeout(
            const Duration(seconds: 10),
            onTimeout: () {
              failed = true;
              return const [];
            },
          );

          if (!failed && chunks.every((c) => c != null && c.isNotEmpty)) {
            final outFile = File(tmpPath);
            final sink = outFile.openWrite();
            for (final c in chunks) {
              sink.add(c!);
            }
            await sink.flush();
            await sink.close();
            if (outFile.existsSync() && outFile.lengthSync() >= 250000) {
              return true;
            }
          }
        } catch (e) {
          debugPrint(
            '[OfflineDownload] Client ${client.toString()} failed ($videoId): $e',
          );
        }
      }
      return false;
    } catch (e) {
      debugPrint('[OfflineDownload] YoutubeExplode failed ($videoId): $e');
      return false;
    } finally {
      yt.close();
    }
  }
}
