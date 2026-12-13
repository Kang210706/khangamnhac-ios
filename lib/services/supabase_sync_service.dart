import 'dart:async';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/music_models.dart';

class SupabaseSyncService {
  static bool _initialized = false;
  static Timer? _debounceTimer;
  static RealtimeChannel? _libraryChannel;

  static bool get isConfigured => _initialized;

  static SupabaseClient? get client =>
      _initialized ? Supabase.instance.client : null;

  static Future<void> initialize() async {
    if (_initialized) return;
    final url = (dotenv.env['VITE_SUPABASE_URL'] ?? '').trim();
    final anonKey = (dotenv.env['VITE_SUPABASE_ANON_KEY'] ?? '').trim();
    if (url.isEmpty || anonKey.isEmpty) {
      return;
    }
    await Supabase.initialize(
      url: url,
      anonKey: anonKey,
    );
    _initialized = true;
  }

  static AuthUserProfile? extractUserProfile(User? user) {
    if (user == null) return null;
    final email = user.email ?? '';
    final meta = user.userMetadata ?? const <String, dynamic>{};
    final displayNameRaw = meta['display_name']?.toString().trim() ?? '';
    final fullNameRaw = meta['full_name']?.toString().trim() ?? '';
    final fallbackName =
        email.contains('@') ? email.split('@').first : 'Người dùng';
    final displayName = displayNameRaw.isNotEmpty
        ? displayNameRaw
        : (fullNameRaw.isNotEmpty ? fullNameRaw : fallbackName);
    return AuthUserProfile(
      id: user.id,
      email: email,
      displayName: displayName,
    );
  }

  static String mapAuthErrorVi(String? message) {
    final m = (message ?? '').toLowerCase();
    if (m.contains('invalid login credentials') ||
        m.contains('invalid credentials')) {
      return 'Email hoặc mật khẩu không chính xác.';
    }
    if (m.contains('user already registered') || m.contains('already exists')) {
      return 'Email này đã được đăng ký. Hãy chuyển sang tab Đăng nhập.';
    }
    if (m.contains('email not confirmed')) {
      return 'Tài khoản chưa được xác nhận qua email. Vui lòng kiểm tra hộp thư của bạn.';
    }
    if (m.contains('password should be at least') ||
        m.contains('weak password')) {
      return 'Mật khẩu phải có ít nhất 6 ký tự.';
    }
    if (m.contains('unable to validate email') || m.contains('invalid email')) {
      return 'Địa chỉ email không hợp lệ.';
    }
    if (m.contains('rate limit') || m.contains('too many requests')) {
      return 'Bạn thao tác quá nhanh. Vui lòng thử lại sau ít phút.';
    }
    if (m.contains('failed to fetch') ||
        m.contains('network') ||
        m.contains('socketexception')) {
      return 'Không thể kết nối máy chủ. Vui lòng kiểm tra kết nối Internet.';
    }
    return (message != null && message.isNotEmpty)
        ? message
        : 'Đã xảy ra lỗi xác thực. Vui lòng thử lại.';
  }

  static List<Track> _dedupeTracksById(
    List<Track> primary,
    List<Track> secondary, {
    int? maxLen,
  }) {
    final seen = <String>{};
    final merged = <Track>[];
    for (final t in [...primary, ...secondary]) {
      if (t.id.isEmpty || seen.contains(t.id)) continue;
      seen.add(t.id);
      merged.add(t);
      if (maxLen != null && merged.length >= maxLen) break;
    }
    return merged;
  }

  static List<Playlist> _mergePlaylistsById(
    List<Playlist> local,
    List<Playlist> cloud,
  ) {
    final map = <String, Playlist>{};
    for (final pl in cloud) {
      if (pl.id.isEmpty ||
          pl.isLikedSongs == true ||
          !pl.id.startsWith('pl-custom-')) {
        continue;
      }
      map[pl.id] = pl.copyWith(
        tracks: _dedupeTracksById(pl.tracks, const []),
      );
    }
    for (final pl in local) {
      if (pl.id.isEmpty ||
          pl.isLikedSongs == true ||
          !pl.id.startsWith('pl-custom-')) {
        continue;
      }
      final existing = map[pl.id];
      if (existing != null) {
        map[pl.id] = pl.copyWith(
          tracks: _dedupeTracksById(pl.tracks, existing.tracks),
        );
      } else {
        map[pl.id] = pl.copyWith(
          tracks: _dedupeTracksById(pl.tracks, const []),
        );
      }
    }
    return map.values.toList();
  }

  static List<FollowedArtist> _mergeFollowedArtists(
    List<FollowedArtist> local,
    List<FollowedArtist> cloud,
  ) {
    final seen = <String>{};
    final merged = <FollowedArtist>[];
    for (final artist in [...local, ...cloud]) {
      final key = artist.name.trim().toLowerCase();
      if (key.isEmpty || seen.contains(key)) continue;
      seen.add(key);
      merged.add(artist);
    }
    merged.sort((a, b) => b.followedAt.compareTo(a.followedAt));
    return merged;
  }

  static CloudLibraryPayload mergeLibraryPayloads(
    CloudLibraryPayload local,
    CloudLibraryPayload? cloud,
  ) {
    if (cloud == null) return local;

    final likedSongs = _dedupeTracksById(local.likedSongs, cloud.likedSongs);
    final playlists = _mergePlaylistsById(local.playlists, cloud.playlists);
    final history = _dedupeTracksById(local.history, cloud.history, maxLen: 60);
    final followedArtists = _mergeFollowedArtists(
      local.settings.followedArtists,
      cloud.settings.followedArtists,
    );

    final preferCloudSettings =
        (cloud.settings.updatedAt ?? 0) > (local.settings.updatedAt ?? 0);

    final primary = preferCloudSettings ? cloud.settings : local.settings;
    final secondary = preferCloudSettings ? local.settings : cloud.settings;

    final settings = CloudSettingsPayload(
      theme: primary.theme ?? secondary.theme,
      crossfadeEnabled: primary.crossfadeEnabled ?? secondary.crossfadeEnabled,
      crossfadeDuration:
          primary.crossfadeDuration ?? secondary.crossfadeDuration,
      normalizeVolume: primary.normalizeVolume ?? secondary.normalizeVolume,
      followedArtists: followedArtists,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );

    return CloudLibraryPayload(
      likedSongs: likedSongs,
      playlists: playlists,
      history: history,
      settings: settings,
    );
  }

  static CloudLibraryPayload _parseRow(Map<String, dynamic> data) {
    final rawLiked = data['liked_songs'];
    final likedSongs = rawLiked is List
        ? rawLiked
            .whereType<Map>()
            .map((e) => Track.fromJson(Map<String, dynamic>.from(e)))
            .where((t) => t.id.isNotEmpty)
            .toList()
        : <Track>[];

    final rawPlaylists = data['playlists'];
    final playlists = rawPlaylists is List
        ? rawPlaylists
            .whereType<Map>()
            .map((e) => Playlist.fromJson(Map<String, dynamic>.from(e)))
            .where((p) => p.id.isNotEmpty)
            .toList()
        : <Playlist>[];

    final rawHistory = data['history'];
    final history = rawHistory is List
        ? rawHistory
            .whereType<Map>()
            .map((e) => Track.fromJson(Map<String, dynamic>.from(e)))
            .where((t) => t.id.isNotEmpty)
            .toList()
        : <Track>[];

    final rawSettings = data['settings'];
    final settings = rawSettings is Map
        ? CloudSettingsPayload.fromJson(Map<String, dynamic>.from(rawSettings))
        : const CloudSettingsPayload();

    return CloudLibraryPayload(
      likedSongs: likedSongs,
      playlists: playlists,
      history: history,
      settings: settings,
    );
  }

  static Future<CloudLibraryPayload?> fetchCloudLibrary(String userId) async {
    final sb = client;
    if (sb == null || userId.isEmpty) return null;

    final data = await sb
        .from('user_library')
        .select('user_id, liked_songs, playlists, history, settings')
        .eq('user_id', userId)
        .maybeSingle();

    if (data == null) return null;
    return _parseRow(data);
  }

  static Future<void> pushCloudLibrary(
    String userId,
    CloudLibraryPayload payload,
  ) async {
    final sb = client;
    if (sb == null || userId.isEmpty) return;

    await sb.from('user_library').upsert(
      {
        'user_id': userId,
        'liked_songs': payload.likedSongs.map((t) => t.toJson()).toList(),
        'playlists': payload.playlists.map((p) => p.toJson()).toList(),
        'history': payload.history.map((t) => t.toJson()).toList(),
        'settings': payload.settings.toJson(),
      },
      onConflict: 'user_id',
    );
  }

  static void cancelScheduledCloudSync() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
  }

  static void scheduleCloudSync(
    String userId,
    Future<CloudLibraryPayload> Function() getPayload,
    void Function(CloudSyncStatus status) onStatus,
  ) {
    if (client == null || userId.isEmpty) return;
    cancelScheduledCloudSync();
    _debounceTimer = Timer(const Duration(seconds: 2), () async {
      _debounceTimer = null;
      try {
        onStatus(CloudSyncStatus.syncing);
        final payload = await getPayload();
        await pushCloudLibrary(userId, payload);
        onStatus(CloudSyncStatus.synced);
      } catch (_) {
        onStatus(CloudSyncStatus.error);
      }
    });
  }

  static void subscribeToUserLibrary(
    String userId,
    void Function(CloudLibraryPayload payload) onRemoteChange,
  ) {
    unsubscribeFromUserLibrary();
    final sb = client;
    if (sb == null || userId.isEmpty) return;

    _libraryChannel = sb
        .channel('user_library_$userId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'user_library',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: userId,
          ),
          callback: (payload) {
            final record = payload.newRecord;
            if (record.isNotEmpty) {
              onRemoteChange(_parseRow(record));
            }
          },
        )
        .subscribe();
  }

  static void unsubscribeFromUserLibrary() {
    if (_libraryChannel != null) {
      client?.removeChannel(_libraryChannel!);
      _libraryChannel = null;
    }
  }

  static Future<List<PlayHistoryRecord>> fetchCloudPlayHistory(
    String userId,
  ) async {
    final sb = client;
    if (sb == null || userId.isEmpty) return const [];

    try {
      final year = DateTime.now().year;
      final since = '$year-01-01T00:00:00.000Z';
      final rows = await sb
          .from('play_history')
          .select(
            'video_id, title, artist, thumbnail_url, duration_seconds, played_at',
          )
          .eq('user_id', userId)
          .gte('played_at', since)
          .order('played_at', ascending: false)
          .limit(300);

      final result = <PlayHistoryRecord>[];
      for (final item in (rows as List).whereType<Map>()) {
        final trackId = (item['video_id'] ?? '').toString().trim();
        final title = (item['title'] ?? '').toString().trim();
        final playedAtRaw = item['played_at']?.toString();
        final playedAtMs = playedAtRaw != null
            ? (DateTime.tryParse(playedAtRaw)?.millisecondsSinceEpoch ?? 0)
            : 0;
        if (trackId.isEmpty || title.isEmpty || playedAtMs <= 0) continue;

        final rawDur = item['duration_seconds'] is num
            ? (item['duration_seconds'] as num).round()
            : 0;
        final rawArt = (item['thumbnail_url'] ?? '').toString().trim();
        final rawArtist = (item['artist'] ?? '').toString().trim();

        result.add(
          PlayHistoryRecord(
            trackId: trackId,
            title: title,
            artist: rawArtist.isNotEmpty ? rawArtist : 'Unknown Artist',
            album: 'Single',
            artworkUrl: rawArt.isNotEmpty ? rawArt : kFallbackArtwork,
            playedAt: playedAtMs,
            durationListened: rawDur > 0 ? rawDur : 0,
          ),
        );
      }
      return result;
    } catch (_) {
      return const [];
    }
  }

  static List<PlayHistoryRecord> mergePlayHistoryRecords(
    List<PlayHistoryRecord> local,
    List<PlayHistoryRecord> cloud, {
    int cap = 500,
  }) {
    final deduped = <String, PlayHistoryRecord>{};

    for (final r in [...local, ...cloud]) {
      if (r.trackId.isEmpty || r.playedAt <= 0) continue;
      final bucket = r.playedAt ~/ 15000;
      final key = '${r.trackId}::$bucket';
      final existing = deduped[key];
      if (existing == null) {
        deduped[key] = r;
      } else {
        final maxDur = existing.durationListened >= r.durationListened
            ? existing.durationListened
            : r.durationListened;
        final bestArt = (existing.artworkUrl.isNotEmpty &&
                existing.artworkUrl != kFallbackArtwork)
            ? existing.artworkUrl
            : (r.artworkUrl.isNotEmpty ? r.artworkUrl : existing.artworkUrl);
        final bestAlbum = (existing.album.isNotEmpty && existing.album != 'Single')
            ? existing.album
            : (r.album.isNotEmpty ? r.album : existing.album);
        deduped[key] = PlayHistoryRecord(
          trackId: existing.trackId,
          title: existing.title.isNotEmpty ? existing.title : r.title,
          artist: existing.artist.isNotEmpty ? existing.artist : r.artist,
          album: bestAlbum,
          artworkUrl: bestArt,
          playedAt: existing.playedAt >= r.playedAt ? existing.playedAt : r.playedAt,
          durationListened: maxDur,
        );
      }
    }

    final merged = deduped.values.toList()
      ..sort((a, b) => b.playedAt.compareTo(a.playedAt));
    if (merged.length > cap) {
      return merged.sublist(0, cap);
    }
    return merged;
  }

  /// Deletes all cloud records belonging to [userId] from both `user_library`
  /// and `play_history` (Vietnam PDPL withdrawal & deletion flow).
  static Future<({bool ok, bool userLibraryDeleted, bool playHistoryDeleted, String? error})>
      deleteUserCloudData(
    String userId, {
    Future<void> Function(String table, String userId)? deleteTableOverride,
  }) async {
    if (userId.isEmpty) {
      return (
        ok: false,
        userLibraryDeleted: false,
        playHistoryDeleted: false,
        error: 'Thiếu mã người dùng.',
      );
    }

    final sb = client;
    if (sb == null && deleteTableOverride == null) {
      return (
        ok: false,
        userLibraryDeleted: false,
        playHistoryDeleted: false,
        error: 'Supabase chưa được cấu hình.',
      );
    }

    Future<void> deleteTable(String table) async {
      if (deleteTableOverride != null) {
        await deleteTableOverride(table, userId);
        return;
      }
      await sb!.from(table).delete().eq('user_id', userId);
    }

    bool userLibraryDeleted = false;
    bool playHistoryDeleted = false;
    final errors = <String>[];

    try {
      await deleteTable('user_library');
      userLibraryDeleted = true;
    } catch (e) {
      errors.add('user_library: ${mapAuthErrorVi(e.toString())}');
    }

    try {
      await deleteTable('play_history');
      playHistoryDeleted = true;
    } catch (e) {
      errors.add('play_history: ${mapAuthErrorVi(e.toString())}');
    }

    final ok = userLibraryDeleted && playHistoryDeleted;
    return (
      ok: ok,
      userLibraryDeleted: userLibraryDeleted,
      playHistoryDeleted: playHistoryDeleted,
      error: errors.isEmpty ? null : errors.join(' | '),
    );
  }
}
