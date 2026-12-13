import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import '../models/music_models.dart';
import 'network_speed_estimator.dart';

/// Encrypted Smart Cache (.kenc) for frequently/recently played tracks.
/// File format:
/// - Bytes 0..5: Magic "KENC01"
/// - Bytes 6..21: 16-byte random salt
/// - Bytes 22..25: 4-byte uint32 BE original audio length (informational)
/// - Bytes 26..end: Stream-cipher encrypted audio payload (O(1) random-access by byte offset)
class EncryptedSmartCacheService {
  EncryptedSmartCacheService._();
  static final EncryptedSmartCacheService instance =
      EncryptedSmartCacheService._();

  static const int headerSize = 26;
  static const List<int> _magic = [0x4B, 0x45, 0x4E, 0x43, 0x30, 0x31]; // KENC01
  static const int maxCachedTracks = 60;
  static const int maxTotalBytes = 250 * 1024 * 1024; // 250 MB

  static final Uint8List _appSecret = Uint8List.fromList(
    utf8.encode('KhangMusic-Obsidian-SmartCache-2026-v1'),
  );

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 15),
      followRedirects: true,
    ),
  );

  Directory? _dir;
  bool _initialized = false;
  final Map<String, ({int plays, int lastAccessMs})> _usageMeta = {};
  final Set<String> _inflightKeys = {};

  Future<void> init() async {
    if (_initialized) return;
    try {
      final tmp = await getTemporaryDirectory();
      final legacy = Directory('${tmp.path}/smart_enc_cache_v3');
      if (await legacy.exists()) {
        await legacy.delete(recursive: true).catchError((_) => legacy);
      }
      final d = Directory('${tmp.path}/smart_enc_cache_v4');
      if (!await d.exists()) {
        await d.create(recursive: true);
      }
      _dir = d;
      _initialized = true;
      await _loadMeta();
    } catch (_) {}
  }

  Future<Directory?> _ensureDir() async {
    if (!_initialized) await init();
    return _dir;
  }

  String _safeKey(String key) {
    final cleaned = key.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return cleaned.isEmpty ? 'track' : cleaned;
  }

  File? getCachedEncryptedFileSync(String key) {
    if (key.isEmpty || _dir == null) return null;
    final f = File('${_dir!.path}/${_safeKey(key)}.kenc');
    if (f.existsSync() && f.lengthSync() > headerSize + 65536) {
      return f;
    }
    return null;
  }

  int? getPlaintextLengthSync(File encFile) {
    if (!encFile.existsSync()) return null;
    final len = encFile.lengthSync();
    if (len <= headerSize) return null;
    return len - headerSize;
  }

  void recordPlay(String key) {
    if (key.isEmpty) return;
    final prev = _usageMeta[key];
    _usageMeta[key] = (
      plays: (prev?.plays ?? 0) + 1,
      lastAccessMs: DateTime.now().millisecondsSinceEpoch,
    );
    unawaited(_saveMeta());
  }

  /// O(1) deterministic keystream generator for any 64-byte block index using a 32-bit ARX mixer.
  static void _fillBlockKeystream(
    Uint8List out64,
    Uint8List salt16,
    int blockIndex,
  ) {
    final bd = ByteData(16);
    for (int i = 0; i < 4; i++) {
      final b0 = salt16[i * 4];
      final b1 = salt16[i * 4 + 1];
      final b2 = salt16[i * 4 + 2];
      final b3 = salt16[i * 4 + 3];
      final sWord = (b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)) & 0xFFFFFFFF;
      final secIdx = (i * 4) % _appSecret.length;
      final kWord = (_appSecret[secIdx] |
              (_appSecret[(secIdx + 1) % _appSecret.length] << 8) |
              (_appSecret[(secIdx + 2) % _appSecret.length] << 16) |
              (_appSecret[(secIdx + 3) % _appSecret.length] << 24)) &
          0xFFFFFFFF;
      bd.setUint32(i * 4, (sWord ^ kWord ^ (blockIndex * 0x9E3779B9)) & 0xFFFFFFFF, Endian.little);
    }

    int s0 = bd.getUint32(0, Endian.little) ^ 0x61707865;
    int s1 = bd.getUint32(4, Endian.little) ^ 0x3320646E;
    int s2 = bd.getUint32(8, Endian.little) ^ 0x79622D32;
    int s3 = bd.getUint32(12, Endian.little) ^ 0x6B206574;

    for (int w = 0; w < 16; w++) {
      s0 = (s0 + s1) & 0xFFFFFFFF;
      s3 = (((s3 ^ s0) << 16) | ((s3 ^ s0) >>> 16)) & 0xFFFFFFFF;
      s2 = (s2 + s3) & 0xFFFFFFFF;
      s1 = (((s1 ^ s2) << 12) | ((s1 ^ s2) >>> 20)) & 0xFFFFFFFF;
      s0 = (s0 + s1) & 0xFFFFFFFF;
      s3 = (((s3 ^ s0) << 8) | ((s3 ^ s0) >>> 24)) & 0xFFFFFFFF;
      s2 = (s2 + s3) & 0xFFFFFFFF;
      s1 = (((s1 ^ s2) << 7) | ((s1 ^ s2) >>> 25)) & 0xFFFFFFFF;

      final word = (s0 ^ s1 ^ s2 ^ s3 ^ (w * 0x85EBCA6B)) & 0xFFFFFFFF;
      out64[w * 4] = word & 0xFF;
      out64[w * 4 + 1] = (word >> 8) & 0xFF;
      out64[w * 4 + 2] = (word >> 16) & 0xFF;
      out64[w * 4 + 3] = (word >> 24) & 0xFF;
    }
  }

  /// Symmetric XOR cipher supporting O(1) random-access decryption at [plainOffset].
  static Uint8List xorTransformAtOffset(
    Uint8List input,
    Uint8List salt16,
    int plainOffset,
  ) {
    final output = Uint8List(input.length);
    final keystream = Uint8List(64);
    int lastBlock = -1;
    for (int i = 0; i < input.length; i++) {
      final pos = plainOffset + i;
      final blockIdx = pos >> 6; // / 64
      if (blockIdx != lastBlock) {
        _fillBlockKeystream(keystream, salt16, blockIdx);
        lastBlock = blockIdx;
      }
      output[i] = input[i] ^ keystream[pos & 63];
    }
    return output;
  }

  static Uint8List encryptPayload(Uint8List plainBytes, {Uint8List? salt}) {
    final rng = Random.secure();
    final salt16 = salt ??
        Uint8List.fromList(List<int>.generate(16, (_) => rng.nextInt(256)));
    final out = Uint8List(headerSize + plainBytes.length);
    for (int i = 0; i < 6; i++) {
      out[i] = _magic[i];
    }
    out.setRange(6, 22, salt16);
    final lenBd = ByteData(4)..setUint32(0, plainBytes.length, Endian.big);
    out.setRange(22, 26, lenBd.buffer.asUint8List());
    final cipher = xorTransformAtOffset(plainBytes, salt16, 0);
    out.setRange(headerSize, out.length, cipher);
    return out;
  }

  static Future<Uint8List?> readDecryptedRange(
    File encFile,
    int start,
    int endInclusive,
  ) async {
    if (!encFile.existsSync()) return null;
    final fileLen = encFile.lengthSync();
    final plainLen = fileLen - headerSize;
    if (plainLen <= 0 || start < 0 || start >= plainLen) return null;
    final clampedEnd = endInclusive.clamp(start, plainLen - 1);
    final count = clampedEnd - start + 1;

    final raf = await encFile.open(mode: FileMode.read);
    try {
      final hdr = await raf.read(headerSize);
      if (hdr.length < headerSize) return null;
      for (int i = 0; i < 6; i++) {
        if (hdr[i] != _magic[i]) return null;
      }
      final salt16 = Uint8List.sublistView(hdr, 6, 22);
      await raf.setPosition(headerSize + start);
      final cipher = await raf.read(count);
      return xorTransformAtOffset(cipher, salt16, start);
    } finally {
      await raf.close();
    }
  }

  Future<void> saveEncryptedBytes(String key, Uint8List plainBytes) async {
    if (key.isEmpty || plainBytes.length < 500000) return;
    final dir = await _ensureDir();
    if (dir == null) return;
    final safe = _safeKey(key);
    final finalPath = '${dir.path}/$safe.kenc';
    final tmpPath = '$finalPath.tmp';
    try {
      final enc = encryptPayload(plainBytes);
      await File(tmpPath).writeAsBytes(enc, flush: true);
      final target = File(finalPath);
      if (await target.exists()) {
        await target.delete().catchError((_) => target);
      }
      await File(tmpPath).rename(finalPath);
      recordPlay(key);
      debugPrint(
        '[SmartCache] Encrypted & cached $safe (${(plainBytes.length / 1024).round()} KB)',
      );
      unawaited(_evictIfNeeded());
    } catch (_) {
      try {
        final tmp = File(tmpPath);
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
    }
  }

  Future<void> saveEncryptedFromFile(String key, File plainFile) async {
    if (key.isEmpty || !plainFile.existsSync()) return;
    if (getCachedEncryptedFileSync(key) != null) {
      recordPlay(key);
      return;
    }
    if (_inflightKeys.contains(key)) return;
    _inflightKeys.add(key);
    try {
      final bytes = await plainFile.readAsBytes();
      await saveEncryptedBytes(key, bytes);
    } catch (_) {
    } finally {
      _inflightKeys.remove(key);
    }
  }

  Future<void> invalidateKey(String key) async {
    if (key.isEmpty) return;
    _usageMeta.remove(key);
    final dir = _dir;
    if (dir == null) return;
    final f = File('${dir.path}/${_safeKey(key)}.kenc');
    if (await f.exists()) {
      await f.delete().catchError((_) => f);
    }
    unawaited(_saveMeta());
  }

  Future<void> cacheStreamUrlInBackground({
    required String key,
    required String url,
    Map<String, String>? headers,
  }) async {
    if (key.isEmpty || url.isEmpty || url.contains('.m3u8')) return;
    if (getCachedEncryptedFileSync(key) != null) return;
    if (_inflightKeys.contains(key)) return;
    _inflightKeys.add(key);
    final sw = Stopwatch()..start();
    try {
      final effectiveHeaders = <String, String>{
        if (headers != null) ...headers,
      };
      if (!effectiveHeaders.keys.any((k) => k.toLowerCase() == 'range')) {
        effectiveHeaders['Range'] = 'bytes=0-';
      }
      final res = await _dio.get<List<int>>(
        url,
        options: Options(
          responseType: ResponseType.bytes,
          headers: effectiveHeaders,
          receiveTimeout: const Duration(seconds: 20),
        ),
      );
      sw.stop();
      if (res.statusCode != null &&
          res.statusCode! >= 200 &&
          res.statusCode! < 300 &&
          res.data != null &&
          res.data!.length >= 500000) {
        int expectedLen = 0;
        final cr = res.headers.value('content-range');
        if (cr != null) {
          final m = RegExp(r'/(\d+)').firstMatch(cr);
          if (m != null) expectedLen = int.tryParse(m.group(1) ?? '') ?? 0;
        }
        if (expectedLen <= 0) {
          expectedLen =
              int.tryParse(res.headers.value('content-length') ?? '') ?? 0;
        }
        if (expectedLen > 0 && res.data!.length < (expectedLen * 0.98).floor()) {
          return;
        }
        final bytes = Uint8List.fromList(res.data!);
        NetworkSpeedEstimator.instance.recordSample(
          bytes: bytes.length,
          elapsedMs: sw.elapsedMilliseconds,
        );
        await saveEncryptedBytes(key, bytes);
      }
    } catch (_) {
    } finally {
      _inflightKeys.remove(key);
    }
  }

  Future<void> cacheHlsInBackground({
    required String key,
    required String m3u8Url,
    Map<String, String>? headers,
  }) async {
    if (key.isEmpty || m3u8Url.isEmpty) return;
    if (getCachedEncryptedFileSync(key) != null) return;
    if (_inflightKeys.contains(key)) return;
    _inflightKeys.add(key);
    final sw = Stopwatch()..start();
    try {
      final m3u8Res = await _dio.get<String>(
        m3u8Url,
        options: Options(
          responseType: ResponseType.plain,
          headers: headers,
          receiveTimeout: const Duration(seconds: 10),
        ),
      );
      if (m3u8Res.statusCode != 200 || m3u8Res.data == null) return;
      final baseUri = Uri.parse(m3u8Url);
      final segUrls = <String>[];
      for (final raw in m3u8Res.data!.split(RegExp(r'\r?\n'))) {
        final line = raw.trim();
        if (line.isEmpty) continue;
        if (line.startsWith('#EXT-X-MAP:')) {
          final m = RegExp(r'URI="([^"]+)"').firstMatch(line);
          if (m != null && m.group(1) != null) {
            segUrls.add(baseUri.resolve(m.group(1)!).toString());
          }
          continue;
        }
        if (line.startsWith('#')) continue;
        segUrls.add(baseUri.resolve(line).toString());
      }
      if (segUrls.isEmpty) return;

      final segments = List<List<int>?>.filled(segUrls.length, null);
      var cursor = 0;
      var failed = false;
      final workers = List.generate(segUrls.length < 4 ? segUrls.length : 4, (_) async {
        while (!failed) {
          final idx = cursor++;
          if (idx >= segUrls.length) break;
          try {
            final r = await _dio.get<List<int>>(
              segUrls[idx],
              options: Options(
                responseType: ResponseType.bytes,
                headers: headers,
                receiveTimeout: const Duration(seconds: 10),
              ),
            );
            if (r.statusCode != null &&
                r.statusCode! >= 200 &&
                r.statusCode! < 300 &&
                r.data != null) {
              segments[idx] = r.data!;
            } else {
              failed = true;
            }
          } catch (_) {
            failed = true;
          }
        }
      });
      await Future.wait(workers);
      sw.stop();
      if (!failed && segments.every((s) => s != null)) {
        final builder = BytesBuilder(copy: false);
        for (final s in segments) {
          builder.add(s!);
        }
        final all = builder.takeBytes();
        NetworkSpeedEstimator.instance.recordSample(
          bytes: all.length,
          elapsedMs: sw.elapsedMilliseconds,
        );
        await saveEncryptedBytes(key, all);
      }
    } catch (_) {
    } finally {
      _inflightKeys.remove(key);
    }
  }

  String smartKeyForTrack(Track track, {String? resolvedVideoId}) {
    if (resolvedVideoId != null && resolvedVideoId.length == 11) {
      return resolvedVideoId;
    }
    return track.id;
  }

  Future<void> _evictIfNeeded() async {
    final dir = _dir;
    if (dir == null) return;
    try {
      final files = await dir
          .list()
          .where((e) => e is File && e.path.endsWith('.kenc'))
          .cast<File>()
          .toList();
      int totalBytes = 0;
      final entries = <({File file, String key, int size, double score})>[];
      for (final f in files) {
        final len = f.lengthSync();
        totalBytes += len;
        final name = f.uri.pathSegments.last.replaceAll('.kenc', '');
        final meta = _usageMeta[name];
        final plays = meta?.plays ?? 1;
        final lastMs = meta?.lastAccessMs ?? f.lastModifiedSync().millisecondsSinceEpoch;
        final ageHours =
            (DateTime.now().millisecondsSinceEpoch - lastMs) / 3600000.0;
        // LFU + LRU score: higher plays & fresher access stay
        final score = (plays * 10.0) - ageHours;
        entries.add((file: f, key: name, size: len, score: score));
      }
      if (entries.length <= maxCachedTracks && totalBytes <= maxTotalBytes) {
        return;
      }
      entries.sort((a, b) => a.score.compareTo(b.score));
      int count = entries.length;
      for (final item in entries) {
        if (count <= maxCachedTracks && totalBytes <= maxTotalBytes) break;
        await item.file.delete().catchError((_) => item.file);
        totalBytes -= item.size;
        count--;
      }
    } catch (_) {}
  }

  Future<void> _loadMeta() async {
    final dir = _dir;
    if (dir == null) return;
    try {
      final f = File('${dir.path}/meta.json');
      if (!await f.exists()) return;
      final raw = jsonDecode(await f.readAsString());
      if (raw is Map) {
        for (final entry in raw.entries) {
          if (entry.value is Map) {
            _usageMeta[entry.key.toString()] = (
              plays: (entry.value['p'] as num?)?.toInt() ?? 1,
              lastAccessMs: (entry.value['t'] as num?)?.toInt() ?? 0,
            );
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _saveMeta() async {
    final dir = _dir;
    if (dir == null) return;
    try {
      final f = File('${dir.path}/meta.json');
      final map = <String, dynamic>{
        for (final e in _usageMeta.entries)
          e.key: {'p': e.value.plays, 't': e.value.lastAccessMs},
      };
      await f.writeAsString(jsonEncode(map));
    } catch (_) {}
  }

  Future<void> clearAll() async {
    final dir = _dir;
    if (dir == null) return;
    try {
      _usageMeta.clear();
      await for (final e in dir.list(followLinks: false)) {
        await e.delete(recursive: true).catchError((_) => e);
      }
    } catch (_) {}
  }
}
