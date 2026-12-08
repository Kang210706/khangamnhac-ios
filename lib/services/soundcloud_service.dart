import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import '../models/music_models.dart';
import '../utils/high_res_artwork.dart';

class SoundCloudResolvedStream {
  final String url;
  final String? localFilePath;
  final Map<String, String> headers;
  final String mimeType;
  final DateTime expiresAt;

  const SoundCloudResolvedStream({
    required this.url,
    this.localFilePath,
    required this.headers,
    required this.mimeType,
    required this.expiresAt,
  });
}

class SoundCloudService {
  static const String _scUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  static String? _cachedClientId;
  static DateTime _clientIdFetchedAt = DateTime.fromMillisecondsSinceEpoch(0);
  static Future<String?>? _clientIdInFlight;

  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 7),
      receiveTimeout: const Duration(seconds: 8),
      followRedirects: true,
      validateStatus: (status) => status != null && status < 500,
      headers: const {
        'User-Agent': _scUa,
        'Accept-Language': 'vi-VN,vi;q=0.9,en-US;q=0.8',
      },
    ),
  );

  static void invalidateClientId() {
    _cachedClientId = null;
    _clientIdFetchedAt = DateTime.fromMillisecondsSinceEpoch(0);
  }

  static Future<String?> getClientId({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _cachedClientId != null &&
        DateTime.now().difference(_clientIdFetchedAt).inHours < 12) {
      return _cachedClientId;
    }
    if (_clientIdInFlight != null) return _clientIdInFlight;

    final completer = Completer<String?>();
    _clientIdInFlight = completer.future;

    () async {
      try {
        final homeRes = await _dio.get<String>('https://soundcloud.com');
        if (homeRes.statusCode != 200 || homeRes.data == null) {
          completer.complete(null);
          return;
        }
        final html = homeRes.data!;
        final scriptUrls = RegExp(
          r'src="(https://a-v2\.sndcdn\.com/assets/[^"]+\.js)"',
        )
            .allMatches(html)
            .map((m) => m.group(1)!)
            .toList()
            .reversed
            .take(8)
            .toList();

        for (final jsUrl in scriptUrls) {
          try {
            final jsRes = await _dio.get<String>(jsUrl);
            if (jsRes.statusCode != 200 || jsRes.data == null) continue;
            final jsText = jsRes.data!;
            final match = RegExp(r'client_id\s*:\s*"([a-zA-Z0-9]{24,40})"')
                    .firstMatch(jsText) ??
                RegExp(r'client_id=([a-zA-Z0-9]{24,40})').firstMatch(jsText);
            if (match != null && match.group(1) != null) {
              _cachedClientId = match.group(1)!;
              _clientIdFetchedAt = DateTime.now();
              completer.complete(_cachedClientId);
              return;
            }
          } catch (_) {}
        }
        completer.complete(null);
      } catch (_) {
        completer.complete(null);
      } finally {
        _clientIdInFlight = null;
      }
    }();

    return completer.future;
  }

  static Future<List<Track>> searchTracks(
    String query, {
    int limit = 20,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    Future<List<Track>?> runSearch(String clientId) async {
      final res = await _dio.get<dynamic>(
        'https://api-v2.soundcloud.com/search/tracks',
        queryParameters: {
          'q': trimmed,
          'client_id': clientId,
          'limit': limit,
          'linked_partitioning': 1,
        },
        options: Options(headers: const {'Accept': 'application/json'}),
      );
      if (res.statusCode == 401 || res.statusCode == 403) return null;
      if (res.statusCode != 200 || res.data is! Map) return const [];

      final collection = res.data['collection'];
      if (collection is! List) return const [];

      final results = <Track>[];
      for (final item in collection) {
        if (item is! Map) continue;
        final id = item['id']?.toString() ?? '';
        final title = (item['title'] ?? '').toString().trim();
        final permalink = (item['permalink_url'] ?? '').toString().trim();
        if (id.isEmpty || title.isEmpty || permalink.isEmpty) continue;

        final policy = (item['policy'] ?? '').toString().toUpperCase();
        if (policy == 'SNIP' || policy == 'BLOCK' || item['streamable'] == false) {
          continue;
        }

        final durMs = (item['duration'] as num?)?.toInt() ?? 0;
        final fullDurMs = (item['full_duration'] as num?)?.toInt() ?? durMs;
        if (durMs < 35000 || (fullDurMs > durMs + 10000 && durMs <= 45000)) {
          continue;
        }

        final transcodings = (item['media']?['transcodings'] as List?) ?? const [];
        if (transcodings.isNotEmpty &&
            transcodings.every((t) => t is Map && t['snipped'] == true)) {
          continue;
        }

        final durSec = (durMs / 1000).round();
        final rawArt =
            (item['artwork_url'] ?? item['user']?['avatar_url'] ?? '').toString();
        final art = rawArt.isNotEmpty
            ? HighResArtworkHelper.upgrade(rawArt, size: 500)
            : kFallbackArtwork;
        final plays = ((item['playback_count'] as num?)?.toInt() ?? 0) +
            ((item['likes_count'] ?? item['favoritings_count']) as num? ?? 0)
                    .toInt() *
                5;

        results.add(
          Track(
            id: 'sc-$id',
            title: title,
            artist: (item['user']?['username'] ?? 'SoundCloud Artist')
                .toString()
                .trim(),
            album: 'SoundCloud',
            artworkUrl: art,
            duration: durSec > 0 ? durSec : 180,
            plays: plays,
            source: 'soundcloud',
            permalinkUrl: permalink,
          ),
        );
      }
      return results;
    }

    var clientId = await getClientId(forceRefresh: false);
    if (clientId == null) return const [];

    var tracks = await runSearch(clientId);
    if (tracks == null) {
      invalidateClientId();
      clientId = await getClientId(forceRefresh: true);
      if (clientId == null) return const [];
      tracks = await runSearch(clientId);
    }
    return tracks ?? const [];
  }

  static Future<({int status, SoundCloudResolvedStream? stream})>
      _resolveByNumericIdWithClient(String scNumericId, String clientId) async {
    final res = await _dio.get<dynamic>(
      'https://api-v2.soundcloud.com/tracks/${Uri.encodeComponent(scNumericId)}',
      queryParameters: {'client_id': clientId},
      options: Options(headers: const {'Accept': 'application/json'}),
    );
    final status = res.statusCode ?? 500;
    if (status != 200 || res.data is! Map) {
      return (status: status, stream: null);
    }
    final data = res.data as Map;
    if ((data['id']?.toString() ?? '') != scNumericId) {
      return (status: 409, stream: null);
    }

    final trackAuth = data['track_authorization']?.toString();
    final transcodings = ((data['media']?['transcodings'] as List?) ?? const [])
        .whereType<Map>()
        .where((t) => t['snipped'] != true)
        .toList();

    // 1. Prefer progressive direct stream (MP3/Opus)
    for (final tr in transcodings) {
      if (tr['format']?['protocol'] == 'progressive' &&
          tr['url'] is String &&
          (tr['url'] as String).isNotEmpty) {
        final transUrl = tr['url'] as String;
        final sep = transUrl.contains('?') ? '&' : '?';
        final authParam = trackAuth != null && trackAuth.isNotEmpty
            ? '&track_authorization=${Uri.encodeQueryComponent(trackAuth)}'
            : '';
        final metaRes = await _dio.get<dynamic>(
          '$transUrl${sep}client_id=${Uri.encodeQueryComponent(clientId)}$authParam',
        );
        if (metaRes.statusCode == 200 &&
            metaRes.data is Map &&
            (metaRes.data['url'] ?? '').toString().isNotEmpty) {
          final mime = (tr['format']?['mime_type'] ?? '').toString();
          return (
            status: 200,
            stream: SoundCloudResolvedStream(
              url: metaRes.data['url'].toString(),
              headers: const {'User-Agent': _scUa},
              mimeType: mime.contains('ogg') ? 'audio/ogg' : 'audio/mpeg',
              expiresAt: DateTime.now().add(const Duration(minutes: 50)),
            ),
          );
        }
      }
    }

    // 2. Fallback to HLS (.m3u8) — download & concatenate segments into local MP3/M4A file
    final hlsCandidates = [
      ...transcodings.where((t) =>
          t['format']?['protocol'] == 'hls' &&
          t['url'] is String &&
          (t['format']?['mime_type'] ?? '').toString().contains('mpeg')),
      ...transcodings.where((t) =>
          t['format']?['protocol'] == 'hls' &&
          t['url'] is String &&
          (t['format']?['mime_type'] ?? '').toString().contains('audio/mp4')),
      ...transcodings.where((t) =>
          t['format']?['protocol'] == 'hls' &&
          t['url'] is String &&
          !(t['format']?['mime_type'] ?? '').toString().contains('mpeg') &&
          !(t['format']?['mime_type'] ?? '').toString().contains('audio/mp4')),
    ];

    for (final tr in hlsCandidates) {
      try {
        final transUrl = tr['url'] as String;
        final sep = transUrl.contains('?') ? '&' : '?';
        final authParam = trackAuth != null && trackAuth.isNotEmpty
            ? '&track_authorization=${Uri.encodeQueryComponent(trackAuth)}'
            : '';
        final metaRes = await _dio.get<dynamic>(
          '$transUrl${sep}client_id=${Uri.encodeQueryComponent(clientId)}$authParam',
        );
        if (metaRes.statusCode != 200 || metaRes.data is! Map) continue;
        final m3u8Url = (metaRes.data['url'] ?? '').toString();
        if (m3u8Url.isEmpty) continue;

        final mime = (tr['format']?['mime_type'] ?? '').toString();
        final isMp4 = mime.contains('mp4');
        final ext = isMp4 ? 'm4a' : 'mp3';
        final tempDir = await getTemporaryDirectory();
        final cacheDir = Directory('${tempDir.path}/audio_cache');
        if (!await cacheDir.exists()) {
          await cacheDir.create(recursive: true);
        }
        final outFile = File('${cacheDir.path}/sc_$scNumericId.$ext');
        if (outFile.existsSync() && outFile.lengthSync() > 16384) {
          return (
            status: 200,
            stream: SoundCloudResolvedStream(
              url: m3u8Url,
              localFilePath: outFile.path,
              headers: const {'User-Agent': _scUa},
              mimeType: isMp4 ? 'audio/mp4' : 'audio/mpeg',
              expiresAt: DateTime.now().add(const Duration(minutes: 45)),
            ),
          );
        }

        final m3u8Res = await _dio.get<String>(
          m3u8Url,
          options: Options(responseType: ResponseType.plain),
        );
        if (m3u8Res.statusCode != 200 || m3u8Res.data == null) continue;
        final m3u8Text = m3u8Res.data!;
        final segments = <String>[];
        final mapMatch =
            RegExp(r'#EXT-X-MAP:URI="([^"]+)"', caseSensitive: false)
                .firstMatch(m3u8Text);
        if (mapMatch != null && mapMatch.group(1) != null) {
          segments.add(mapMatch.group(1)!);
        }
        for (final line in m3u8Text.split(RegExp(r'\r?\n'))) {
          final trimmedLine = line.trim();
          if (trimmedLine.isNotEmpty &&
              !trimmedLine.startsWith('#') &&
              RegExp(r'^https?://', caseSensitive: false)
                  .hasMatch(trimmedLine)) {
            segments.add(trimmedLine);
          }
        }
        if (segments.isEmpty) continue;

        final downloadedChunks =
            List<Uint8List?>.filled(segments.length, null);
        var segCursor = 0;
        final workers = List.generate(
          segments.length < 6 ? segments.length : 6,
          (_) async {
            while (segCursor < segments.length) {
              final idx = segCursor++;
              try {
                final segRes = await _dio.get<List<int>>(
                  segments[idx],
                  options: Options(responseType: ResponseType.bytes),
                );
                if (segRes.statusCode == 200 && segRes.data != null) {
                  downloadedChunks[idx] = Uint8List.fromList(segRes.data!);
                }
              } catch (_) {}
            }
          },
        );
        await Future.wait(workers);

        final sink = outFile.openWrite();
        var totalBytes = 0;
        for (final chunk in downloadedChunks) {
          if (chunk != null && chunk.isNotEmpty) {
            sink.add(chunk);
            totalBytes += chunk.length;
          }
        }
        await sink.flush();
        await sink.close();

        if (totalBytes > 16384) {
          return (
            status: 200,
            stream: SoundCloudResolvedStream(
              url: m3u8Url,
              localFilePath: outFile.path,
              headers: const {'User-Agent': _scUa},
              mimeType: isMp4 ? 'audio/mp4' : 'audio/mpeg',
              expiresAt: DateTime.now().add(const Duration(minutes: 45)),
            ),
          );
        } else {
          try {
            if (outFile.existsSync()) outFile.deleteSync();
          } catch (_) {}
        }
      } catch (_) {}
    }

    return (status: 404, stream: null);
  }

  static Future<SoundCloudResolvedStream?> resolveStreamUrl(Track track) async {
    final isExplicitSc = track.id.startsWith('sc-');
    var scNumericId = isExplicitSc ? track.id.substring(3) : '';
    var permalinkUrl = track.permalinkUrl ?? '';

    if (!isExplicitSc && scNumericId.isEmpty && permalinkUrl.isEmpty) {
      final primaryArtist = track.artist
          .split(RegExp(r'[,&•|/]|\s+(?:feat\.?|ft\.?|x|with)\s+',
              caseSensitive: false))
          .first
          .trim();
      final found = await searchTracks(
        '${track.title} ${primaryArtist.isNotEmpty ? primaryArtist : track.artist}',
        limit: 5,
      );
      if (found.isNotEmpty) {
        scNumericId = found.first.id.substring(3);
        permalinkUrl = found.first.permalinkUrl ?? '';
      }
    }

    if (scNumericId.isEmpty && permalinkUrl.isNotEmpty) {
      final clientId = await getClientId(forceRefresh: false);
      if (clientId != null) {
        try {
          final res = await _dio.get<dynamic>(
            'https://api-v2.soundcloud.com/resolve',
            queryParameters: {'url': permalinkUrl, 'client_id': clientId},
          );
          if (res.statusCode == 200 && res.data is Map && res.data['id'] != null) {
            scNumericId = res.data['id'].toString();
          }
        } catch (_) {}
      }
    }

    if (scNumericId.isEmpty) return null;

    var clientId = await getClientId(forceRefresh: false);
    if (clientId == null) return null;

    final firstTry = await _resolveByNumericIdWithClient(scNumericId, clientId);
    if (firstTry.stream != null) return firstTry.stream;

    if (firstTry.status == 401 || firstTry.status == 403 || firstTry.status == 404) {
      invalidateClientId();
      clientId = await getClientId(forceRefresh: true);
      if (clientId != null) {
        final secondTry =
            await _resolveByNumericIdWithClient(scNumericId, clientId);
        if (secondTry.stream != null) return secondTry.stream;
      }
    }

    return null;
  }

  static Track? _mapPlaylistItem(Map item, String albumFallback) {
    final id = item['id']?.toString() ?? '';
    final title = (item['title'] ?? '').toString().trim();
    final permalink = (item['permalink_url'] ?? '').toString().trim();
    if (id.isEmpty || title.isEmpty || permalink.isEmpty) return null;

    final policy = (item['policy'] ?? '').toString().toUpperCase();
    if (policy == 'SNIP' || policy == 'BLOCK' || item['streamable'] == false) {
      return null;
    }

    final durMs = (item['duration'] as num?)?.toInt() ?? 0;
    if (durMs < 20000) return null;

    final rawArt =
        (item['artwork_url'] ?? item['user']?['avatar_url'] ?? '').toString();
    final art = rawArt.isNotEmpty
        ? HighResArtworkHelper.upgrade(rawArt, size: 500)
        : kFallbackArtwork;
    return Track(
      id: 'sc-$id',
      title: title,
      artist: (item['user']?['username'] ?? 'SoundCloud').toString().trim(),
      album: albumFallback.isNotEmpty ? albumFallback : title,
      artworkUrl: art,
      duration: (durMs / 1000).round().clamp(1, 36000),
      plays: (item['playback_count'] as num?)?.toInt(),
      source: 'soundcloud',
      permalinkUrl: permalink,
    );
  }

  static Future<PlaylistImportResult> importPlaylist(String rawUrl) async {
    var targetUrl = rawUrl.trim();
    if (targetUrl.isEmpty) {
      return const PlaylistImportResult(
        ok: false,
        error: 'invalid_url',
        message: 'Vui lòng dán liên kết playlist SoundCloud.',
      );
    }

    try {
      if (RegExp(r'^https?://(?:on\.soundcloud\.com|snd\.click)/',
              caseSensitive: false)
          .hasMatch(targetUrl)) {
        final redir = await _dio.get<dynamic>(targetUrl);
        final finalUri = redir.realUri.toString();
        if (finalUri.isNotEmpty) targetUrl = finalUri;
      }

      Future<Response<dynamic>?> resolveWithClient(String clientId) async {
        return _dio.get<dynamic>(
          'https://api-v2.soundcloud.com/resolve',
          queryParameters: {'url': targetUrl, 'client_id': clientId},
          options: Options(headers: const {'Accept': 'application/json'}),
        );
      }

      var clientId = await getClientId(forceRefresh: false);
      var res = clientId != null ? await resolveWithClient(clientId) : null;
      if (res != null && (res.statusCode == 401 || res.statusCode == 403)) {
        invalidateClientId();
        clientId = await getClientId(forceRefresh: true);
        res = clientId != null ? await resolveWithClient(clientId) : null;
      }

      if (res != null &&
          res.statusCode == 200 &&
          res.data is Map &&
          clientId != null) {
        final data = res.data as Map;
        if (data['kind'] == 'playlist' || data['tracks'] is List) {
          final playlistId =
              (data['id'] ?? DateTime.now().millisecondsSinceEpoch).toString();
          final name =
              (data['title'] ?? 'SoundCloud Playlist').toString().trim();
          final rawCover =
              (data['artwork_url'] ?? data['user']?['avatar_url'] ?? '')
                  .toString();
          final coverUrl = rawCover.isNotEmpty
              ? HighResArtworkHelper.upgrade(rawCover, size: 500)
              : '';
          final rawTracks = (data['tracks'] as List?)?.whereType<Map>().toList() ??
              const <Map>[];

          final missingIds = rawTracks
              .where((t) =>
                  t['id'] != null &&
                  ((t['title'] ?? '').toString().isEmpty ||
                      (t['permalink_url'] ?? '').toString().isEmpty))
              .map((t) => t['id'].toString())
              .toList();

          final hydratedById = <String, Map>{};
          for (var i = 0; i < missingIds.length; i += 50) {
            final chunk = missingIds.sublist(
              i,
              (i + 50).clamp(0, missingIds.length),
            );
            try {
              final batchRes = await _dio.get<dynamic>(
                'https://api-v2.soundcloud.com/tracks',
                queryParameters: {
                  'ids': chunk.join(','),
                  'client_id': clientId,
                },
              );
              if (batchRes.statusCode == 200 && batchRes.data is List) {
                for (final tr in (batchRes.data as List).whereType<Map>()) {
                  final tid = tr['id']?.toString();
                  if (tid != null && tid.isNotEmpty) {
                    hydratedById[tid] = tr;
                  }
                }
              }
            } catch (_) {}
          }

          final tracks = <Track>[];
          for (final item in rawTracks) {
            final full = ((item['title'] ?? '').toString().isNotEmpty &&
                    (item['permalink_url'] ?? '').toString().isNotEmpty)
                ? item
                : hydratedById[item['id']?.toString() ?? ''];
            if (full == null) continue;
            final mapped = _mapPlaylistItem(full, name);
            if (mapped != null) tracks.add(mapped);
          }

          if (tracks.isNotEmpty) {
            return PlaylistImportResult(
              ok: true,
              source: 'soundcloud',
              playlistId: playlistId,
              name: name,
              coverUrl:
                  coverUrl.isNotEmpty ? coverUrl : tracks.first.artworkUrl,
              tracks: tracks,
              totalCount: tracks.length,
            );
          }
        }
      }

      return const PlaylistImportResult(
        ok: false,
        error: 'not_found',
        message:
            'Không thể đọc playlist SoundCloud. Hãy kiểm tra link và đảm bảo playlist công khai.',
      );
    } catch (_) {
      return const PlaylistImportResult(
        ok: false,
        error: 'network_error',
        message: 'Không thể kết nối tới SoundCloud. Vui lòng thử lại.',
      );
    }
  }
}
