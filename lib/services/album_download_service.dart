import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import '../models/music_models.dart';
import 'hive_cache_service.dart';
import 'offline_download_service.dart';
import 'youtube_stream_service.dart';

class AlbumDownloadManager {
  static const int maxConcurrency = 3;

  static final Dio _artDio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 12),
    ),
  );

  static final Set<String> _cancelledAlbums = {};
  static final Map<String, Set<String>> _activeAlbumTrackIds = {};

  static bool isDownloadingAlbum(String albumId) =>
      _activeAlbumTrackIds.containsKey(albumId);

  static void cancelAlbumDownload(String albumId) {
    _cancelledAlbums.add(albumId);
    final activeIds = _activeAlbumTrackIds[albumId];
    if (activeIds != null) {
      for (final trackId in activeIds.toList()) {
        OfflineDownloadService.cancelDownload(trackId);
      }
    }
  }

  static Future<String?> _downloadAlbumArtwork(AlbumSummary album) async {
    if (!album.artworkUrl.startsWith('http')) return null;
    try {
      final dir = await getApplicationDocumentsDirectory();
      final folder = Directory('${dir.path}/offline_music');
      if (!await folder.exists()) {
        await folder.create(recursive: true);
      }
      final safeId = album.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final artPath = '${folder.path}/album_$safeId.jpg';
      if (File(artPath).existsSync()) return artPath;
      await _artDio.download(
        album.artworkUrl,
        artPath,
        options: Options(headers: YoutubeStreamService.iosPlaybackHeaders),
      );
      return File(artPath).existsSync() ? artPath : null;
    } catch (_) {
      return null;
    }
  }

  static Future<OfflineAlbumRecord?> downloadAlbum(
    AlbumSummary album, {
    required void Function(String trackId, int? percent) onTrackProgress,
    required void Function(DownloadRecord record) onTrackDownloaded,
    required void Function(int completed, int total) onAlbumProgress,
  }) async {
    if (album.tracks.isEmpty || _activeAlbumTrackIds.containsKey(album.id)) {
      return null;
    }

    _cancelledAlbums.remove(album.id);
    _activeAlbumTrackIds[album.id] = <String>{};

    final tracks = album.tracks;
    final total = tracks.length;
    int completed = 0;
    final downloadedTrackIds = <String>[];
    final pendingTracks = <Track>[];

    for (final t in tracks) {
      if (OfflineDownloadService.getLocalPathIfExists(t.id) != null) {
        completed++;
        downloadedTrackIds.add(t.id);
      } else {
        pendingTracks.add(t);
      }
    }

    onAlbumProgress(completed, total);

    final artFuture = _downloadAlbumArtwork(album);

    try {
      int cursor = 0;
      final workerCount = pendingTracks.length < maxConcurrency
          ? pendingTracks.length
          : maxConcurrency;

      Future<void> runWorker() async {
        while (true) {
          if (_cancelledAlbums.contains(album.id)) break;
          if (cursor >= pendingTracks.length) break;
          final track = pendingTracks[cursor++];

          if (OfflineDownloadService.getLocalPathIfExists(track.id) != null) {
            completed++;
            if (!downloadedTrackIds.contains(track.id)) {
              downloadedTrackIds.add(track.id);
            }
            onAlbumProgress(completed, total);
            continue;
          }

          _activeAlbumTrackIds[album.id]?.add(track.id);
          onTrackProgress(track.id, 1);

          DownloadRecord? record;
          try {
            for (int attempt = 0; attempt < 2; attempt++) {
              if (_cancelledAlbums.contains(album.id)) break;
              record = await OfflineDownloadService.downloadTrack(
                track,
                onProgress: (pct) {
                  if (!_cancelledAlbums.contains(album.id)) {
                    onTrackProgress(track.id, pct);
                  }
                },
              ).timeout(const Duration(seconds: 45), onTimeout: () => null);
              if (record != null) break;
            }
          } catch (_) {
            record = null;
          } finally {
            _activeAlbumTrackIds[album.id]?.remove(track.id);
            onTrackProgress(track.id, null);
          }

          if (record != null) {
            completed++;
            if (!downloadedTrackIds.contains(track.id)) {
              downloadedTrackIds.add(track.id);
            }
            debugPrint(
              '[AlbumDownload] "${album.title}" progress $completed/$total',
            );
            onTrackDownloaded(record);
            onAlbumProgress(completed, total);
          }
        }
      }

      if (workerCount > 0) {
        await Future.wait(List.generate(workerCount, (_) => runWorker()));
      }

      final artLocalPath = await artFuture;
      final orderedTrackIds = tracks
          .map((t) => t.id)
          .where((id) => downloadedTrackIds.contains(id))
          .toList();

      if (orderedTrackIds.isEmpty) return null;

      final record = OfflineAlbumRecord(
        albumId: album.id,
        title: album.title,
        artist: album.artist,
        artworkUrl: album.artworkUrl,
        artworkLocalPath: artLocalPath,
        trackIds: orderedTrackIds,
        downloadedAt: DateTime.now().millisecondsSinceEpoch,
      );
      await HiveCacheService.saveOfflineAlbum(record);
      return record;
    } finally {
      _activeAlbumTrackIds.remove(album.id);
      _cancelledAlbums.remove(album.id);
    }
  }

  static Future<void> deleteOfflineAlbum(String albumId) async {
    cancelAlbumDownload(albumId);
    final albums = HiveCacheService.getOfflineAlbumsSync();
    for (final a in albums.where((e) => e.albumId == albumId)) {
      if (a.artworkLocalPath != null) {
        final f = File(a.artworkLocalPath!);
        if (await f.exists()) {
          await f.delete().catchError((_) => f);
        }
      }
    }
    await HiveCacheService.deleteOfflineAlbum(albumId);
  }
}
