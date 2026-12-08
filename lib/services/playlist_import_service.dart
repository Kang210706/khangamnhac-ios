import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import '../models/music_models.dart';
import '../utils/high_res_artwork.dart';
import 'soundcloud_service.dart';

class PlaylistImportService {
  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 12),
      followRedirects: true,
      validateStatus: (status) => status != null && status < 500,
      headers: const {
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
        'Accept-Language': 'vi-VN,vi;q=0.9,en-US;q=0.8,en;q=0.7',
      },
    ),
  );

  static Future<PlaylistImportResult> importFromUrl(String rawUrl) async {
    final input = rawUrl.trim();
    if (input.isEmpty) {
      return const PlaylistImportResult(
        ok: false,
        error: 'invalid_url',
        message:
            'Vui lòng dán liên kết playlist Spotify, YouTube, YouTube Music hoặc SoundCloud.',
      );
    }

    if (RegExp(
      r'^spotify:playlist:|(?:open\.spotify\.com|spotify\.link|spotify\.app\.link|spoti\.fi)',
      caseSensitive: false,
    ).hasMatch(input)) {
      return _importSpotifyPlaylist(input);
    }

    if (RegExp(
      r'(?:youtube\.com|music\.youtube\.com|youtu\.be)',
      caseSensitive: false,
    ).hasMatch(input)) {
      return _importYouTubePlaylist(input);
    }

    if (RegExp(
      r'(?:soundcloud\.com|on\.soundcloud\.com|snd\.click)',
      caseSensitive: false,
    ).hasMatch(input)) {
      return SoundCloudService.importPlaylist(input);
    }

    return const PlaylistImportResult(
      ok: false,
      error: 'invalid_url',
      message:
          'Chỉ hỗ trợ liên kết playlist từ Spotify, YouTube, YouTube Music hoặc SoundCloud.',
    );
  }

  static Future<PlaylistImportResult> _importSpotifyPlaylist(
    String rawUrl,
  ) async {
    try {
      var targetUrl = rawUrl.trim();
      final uriMatch = RegExp(
        r'^spotify:playlist:([a-zA-Z0-9]{10,32})$',
        caseSensitive: false,
      ).firstMatch(targetUrl);
      if (uriMatch != null) {
        targetUrl = 'https://open.spotify.com/playlist/${uriMatch.group(1)}';
      } else if (RegExp(
        r'^https?://(?:spotify\.link|spotify\.app\.link|spoti\.fi)/',
        caseSensitive: false,
      ).hasMatch(targetUrl)) {
        final redir = await _dio.get<dynamic>(targetUrl);
        final finalUri = redir.realUri.toString();
        if (finalUri.isNotEmpty) targetUrl = finalUri;
      }

      final idMatch = RegExp(
        r'open\.spotify\.com/(?:intl-[a-z-]+/)?playlist/([a-zA-Z0-9]{10,32})',
        caseSensitive: false,
      ).firstMatch(targetUrl);
      if (idMatch == null) {
        return const PlaylistImportResult(
          ok: false,
          error: 'invalid_url',
          message:
              'Liên kết không phải playlist Spotify hợp lệ (ví dụ: open.spotify.com/playlist/...).',
        );
      }

      final playlistId = idMatch.group(1)!;
      final embedUrl = 'https://open.spotify.com/embed/playlist/$playlistId';
      final res = await _dio.get<String>(embedUrl);

      if (res.statusCode == 404 || res.statusCode == 403) {
        return const PlaylistImportResult(
          ok: false,
          error: 'private_or_not_found',
          message: 'Không tìm thấy playlist hoặc playlist đang ở chế độ riêng tư.',
        );
      }
      if (res.statusCode != 200 || res.data == null) {
        return PlaylistImportResult(
          ok: false,
          error: 'network_error',
          message: 'Spotify phản hồi lỗi HTTP ${res.statusCode}. Vui lòng thử lại.',
        );
      }

      final html = res.data!;
      final nextMatch = RegExp(
        r'<script id="__NEXT_DATA__" type="application/json">([\s\S]*?)</script>',
        caseSensitive: false,
      ).firstMatch(html);
      if (nextMatch == null || nextMatch.group(1) == null) {
        return const PlaylistImportResult(
          ok: false,
          error: 'private_or_not_found',
          message:
              'Không đọc được danh sách bài hát. Hãy đảm bảo playlist ở chế độ công khai.',
        );
      }

      final nextData = jsonDecode(nextMatch.group(1)!) as Map<String, dynamic>;
      final entity = nextData['props']?['pageProps']?['state']?['data']
          ?['entity'] as Map<String, dynamic>?;
      final rawTracks = (entity?['trackList'] as List?) ?? const [];

      if (entity == null || rawTracks.isEmpty) {
        return const PlaylistImportResult(
          ok: false,
          error: 'empty_or_private',
          message: 'Playlist trống hoặc đang ở chế độ riêng tư trên Spotify.',
        );
      }

      final playlistName =
          (entity['name'] ?? entity['title'] ?? 'Spotify Playlist')
              .toString()
              .trim();
      final coverUrl = (entity['visualIdentity']?['image']?[0]?['url'] ??
              entity['coverArt']?['sources']?[0]?['url'] ??
              '')
          .toString();

      final rawItems = <({
        String id,
        String spotifyTrackId,
        String title,
        String artist,
        int duration,
      })>[];

      for (var idx = 0; idx < rawTracks.length && idx < 80; idx++) {
        final item = rawTracks[idx];
        if (item is! Map) continue;
        final title = (item['title'] ?? '').toString().trim();
        if (title.isEmpty) continue;
        final artist = (item['subtitle'] ?? '')
            .toString()
            .replaceAll('\u00A0', ' ')
            .trim();
        final durMs = item['duration'] is num ? (item['duration'] as num).toInt() : 0;
        final durSec = durMs > 0 ? (durMs / 1000).round() : 210;
        final rawUri =
            (item['uri'] ?? item['uid'] ?? '$playlistId-$idx').toString();
        final cleanUid = rawUri.split(':').last;
        final isSpotifyTrackId =
            RegExp(r'^[a-zA-Z0-9]{20,24}$').hasMatch(cleanUid);
        rawItems.add((
          id: 'sp-$cleanUid',
          spotifyTrackId: isSpotifyTrackId ? cleanUid : '',
          title: title,
          artist: artist.isNotEmpty ? artist : 'Unknown Artist',
          duration: durSec,
        ));
      }

      String normStr(String s) => s
          .toLowerCase()
          .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), '')
          .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();

      Future<Track> enrichTrack(({
        String id,
        String spotifyTrackId,
        String title,
        String artist,
        int duration,
      }) t) async {
        final primaryArtist = t.artist
                .split(RegExp(r'[,&•|]|(?:\s+(?:feat\.?|ft\.?|x|with)\s+)',
                    caseSensitive: false))
                .first
                .trim();

        Future<({String artworkUrl, String album})?> fetchItunesMeta() async {
          final normTitle = normStr(t.title);
          final normArtist = normStr(primaryArtist);
          for (final country in const ['VN', 'US']) {
            try {
              final r = await _dio.get<dynamic>(
                'https://itunes.apple.com/search',
                queryParameters: {
                  'term': '${t.title} $primaryArtist',
                  'entity': 'song',
                  'limit': 5,
                  'country': country,
                },
                options: Options(receiveTimeout: const Duration(seconds: 4)),
              );
              if (r.statusCode != 200) continue;
              final decoded = r.data is String
                  ? jsonDecode(r.data as String)
                  : r.data;
              final items =
                  (decoded is Map ? decoded['results'] as List? : null) ??
                      const [];
              for (final it in items.whereType<Map>()) {
                final itTitle = normStr((it['trackName'] ?? '').toString());
                final itArtist = normStr((it['artistName'] ?? '').toString());
                final titleOk = itTitle == normTitle ||
                    (normTitle.length >= 3 &&
                        (itTitle.contains(normTitle) ||
                            normTitle.contains(itTitle)));
                final artistOk = normArtist.isEmpty ||
                    itArtist.contains(normArtist) ||
                    normArtist.contains(itArtist);
                final art = (it['artworkUrl100'] ?? '').toString();
                if (titleOk && artistOk && art.isNotEmpty) {
                  return (
                    artworkUrl: HighResArtworkHelper.upgrade(art, size: 1000),
                    album: (it['collectionName'] ?? '').toString().trim(),
                  );
                }
              }
            } catch (_) {}
          }
          return null;
        }

        Future<String> fetchSpotifyOembedArt() async {
          if (t.spotifyTrackId.isEmpty) return '';
          try {
            final r = await _dio.get<dynamic>(
              'https://open.spotify.com/oembed',
              queryParameters: {
                'url': 'https://open.spotify.com/track/${t.spotifyTrackId}',
              },
              options: Options(receiveTimeout: const Duration(seconds: 4)),
            );
            if (r.statusCode == 200 && r.data is Map) {
              return (r.data['thumbnail_url'] ?? '').toString().trim();
            }
          } catch (_) {}
          return '';
        }

        final results = await Future.wait([
          fetchItunesMeta(),
          fetchSpotifyOembedArt(),
        ]);
        final itunesMeta = results[0] as ({String artworkUrl, String album})?;
        final oembedArt = results[1] as String;
        final finalArt = itunesMeta?.artworkUrl.isNotEmpty == true
            ? itunesMeta!.artworkUrl
            : (oembedArt.isNotEmpty
                ? oembedArt
                : (coverUrl.isNotEmpty ? coverUrl : kFallbackArtwork));
        final finalAlbum =
            itunesMeta?.album.isNotEmpty == true ? itunesMeta!.album : t.title;

        return Track(
          id: t.id,
          title: t.title,
          artist: t.artist,
          album: finalAlbum,
          artworkUrl: finalArt,
          duration: t.duration,
          source: 'spotify',
        );
      }

      final tracks = List<Track?>.filled(rawItems.length, null);
      var cursor = 0;
      final workers = List.generate(
        rawItems.length < 6 ? rawItems.length : 6,
        (_) async {
          while (cursor < rawItems.length) {
            final idx = cursor++;
            tracks[idx] = await enrichTrack(rawItems[idx]);
          }
        },
      );
      await Future.wait(workers);

      final nonNullTracks = tracks.whereType<Track>().toList();
      return PlaylistImportResult(
        ok: true,
        source: 'spotify',
        playlistId: playlistId,
        name: playlistName,
        coverUrl: coverUrl.isNotEmpty
            ? coverUrl
            : (nonNullTracks.isNotEmpty ? nonNullTracks.first.artworkUrl : ''),
        tracks: nonNullTracks,
        totalCount: nonNullTracks.length,
      );
    } catch (_) {
      return const PlaylistImportResult(
        ok: false,
        error: 'network_error',
        message: 'Không thể kết nối tới Spotify. Vui lòng kiểm tra mạng và thử lại.',
      );
    }
  }

  static Future<PlaylistImportResult> _importYouTubePlaylist(
    String rawUrl,
  ) async {
    final yt = YoutubeExplode();
    try {
      final uri = Uri.tryParse(rawUrl.trim());
      final listId = uri?.queryParameters['list']?.trim() ?? '';
      if (listId.isEmpty) {
        return const PlaylistImportResult(
          ok: false,
          error: 'invalid_url',
          message:
              'Liên kết YouTube thiếu tham số playlist (?list=...). Hãy dán link playlist công khai.',
        );
      }

      final playlist = await yt.playlists
          .get(listId)
          .timeout(const Duration(seconds: 12));
      final videos = await yt.playlists
          .getVideos(listId)
          .take(120)
          .toList()
          .timeout(const Duration(seconds: 18));

      final tracks = videos
          .where((v) => v.title.trim().isNotEmpty)
          .map((v) {
            final vid = v.id.value;
            final thumb = HighResArtworkHelper.upgrade(
              v.thumbnails.highResUrl.isNotEmpty
                  ? v.thumbnails.highResUrl
                  : 'https://i.ytimg.com/vi/$vid/maxresdefault.jpg',
              size: 1000,
            );
            return Track(
              id: 'yt-$vid',
              title: v.title.trim(),
              artist: v.author.replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '').trim(),
              album: playlist.title.trim().isNotEmpty ? playlist.title.trim() : 'YouTube Playlist',
              artworkUrl: thumb,
              duration: (v.duration?.inSeconds ?? 210).clamp(1, 36000),
              source: 'youtube',
            );
          })
          .toList();

      if (tracks.isEmpty) {
        return const PlaylistImportResult(
          ok: false,
          error: 'empty_or_private',
          message: 'Playlist YouTube trống hoặc đang ở chế độ riêng tư.',
        );
      }

      return PlaylistImportResult(
        ok: true,
        source: 'youtube',
        playlistId: listId,
        name: playlist.title.trim().isNotEmpty
            ? playlist.title.trim()
            : 'YouTube Playlist',
        coverUrl: tracks.first.artworkUrl,
        tracks: tracks,
        totalCount: tracks.length,
      );
    } catch (_) {
      return const PlaylistImportResult(
        ok: false,
        error: 'network_error',
        message:
            'Không thể đọc playlist YouTube. Hãy kiểm tra liên kết và đảm bảo playlist công khai.',
      );
    } finally {
      yt.close();
    }
  }
}
