import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/music_models.dart';
import 'youtube_stream_service.dart';

class OfflineDownloadService {
  static const String _storageKey = 'khang_music_downloads_v1';

  static Future<List<DownloadRecord>> loadDownloads() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final valid = <DownloadRecord>[];
      for (final item in decoded.whereType<Map>()) {
        final rec = DownloadRecord.fromJson(Map<String, dynamic>.from(item));
        if (rec.filePath.isNotEmpty && await File(rec.filePath).exists()) {
          valid.add(rec);
        }
      }
      return valid;
    } catch (_) {
      return [];
    }
  }

  static Future<void> _saveDownloads(List<DownloadRecord> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _storageKey,
      jsonEncode(list.map((d) => d.toJson()).toList()),
    );
  }

  static Future<DownloadRecord?> downloadTrack(
    Track track, {
    required void Function(int percent) onProgress,
  }) async {
    final streamInfo =
        await YoutubeStreamService.instance.resolveAudioStreamInfo(track);
    if (streamInfo == null) return null;

    final dir = await getApplicationDocumentsDirectory();
    final folder = Directory('${dir.path}/khang_downloads');
    if (!await folder.exists()) {
      await folder.create(recursive: true);
    }

    final safeId = track.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final ext =
        streamInfo.container.name.toLowerCase() == 'mp4' ? 'm4a' : 'webm';
    final file = File('${folder.path}/$safeId.$ext');

    final sink = file.openWrite();
    final totalBytes = streamInfo.size.totalBytes;
    int received = 0;

    try {
      await for (final chunk
          in YoutubeStreamService.instance.openAudioByteStream(streamInfo)) {
        sink.add(chunk);
        received += chunk.length;
        if (totalBytes > 0) {
          final pct = ((received / totalBytes) * 100).clamp(1, 99).round();
          onProgress(pct);
        }
      }
      await sink.flush();
      await sink.close();
      onProgress(100);

      final record = DownloadRecord(
        track: track,
        filePath: file.path,
        fileSize: received,
        downloadedAt: DateTime.now().millisecondsSinceEpoch,
      );

      final existing = await loadDownloads();
      final updated = [
        record,
        ...existing.where((d) => d.track.id != track.id),
      ];
      await _saveDownloads(updated);
      return record;
    } catch (_) {
      await sink.close();
      if (await file.exists()) {
        await file.delete().catchError((_) => file);
      }
      return null;
    }
  }

  static Future<void> deleteDownload(String trackId) async {
    final existing = await loadDownloads();
    final target = existing.where((d) => d.track.id == trackId).toList();
    for (final rec in target) {
      final f = File(rec.filePath);
      if (await f.exists()) {
        await f.delete().catchError((_) => f);
      }
    }
    final remaining = existing.where((d) => d.track.id != trackId).toList();
    await _saveDownloads(remaining);
  }
}
