import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/music_models.dart';
import '../services/audio_handler.dart';
import '../services/hive_cache_service.dart';
import '../services/lyrics_service.dart';
import '../services/music_api_service.dart';
import '../services/offline_download_service.dart';
import '../services/recommendation_service.dart';
import '../services/sponsorblock_service.dart';
import '../services/supabase_sync_service.dart';
import '../services/youtube_stream_service.dart';

final appStateProvider = ChangeNotifierProvider<AppState>((ref) {
  throw UnimplementedError('appStateProvider must be overridden in ProviderScope');
});

final currentTrackProvider = Provider<Track?>((ref) {
  return ref.watch(appStateProvider.select((s) => s.currentTrack));
});

final isPlayingProvider = Provider<bool>((ref) {
  return ref.watch(appStateProvider.select((s) => s.isPlaying));
});

final positionProvider = StreamProvider<Duration>((ref) {
  final state = ref.watch(appStateProvider);
  final controller = StreamController<Duration>();
  DateTime lastEmit = DateTime.fromMillisecondsSinceEpoch(0);
  Duration lastPos = state.position;

  controller.add(lastPos);

  final sub = state.audioHandler.positionStream.listen((pos) {
    final now = DateTime.now();
    final jumped = (pos - lastPos).abs() > const Duration(seconds: 1);
    if (jumped || now.difference(lastEmit).inMilliseconds >= 250) {
      if (pos != lastPos || jumped) {
        lastEmit = now;
        lastPos = pos;
        if (!controller.isClosed) {
          controller.add(pos);
        }
      }
    }
  });

  ref.onDispose(() {
    sub.cancel();
    controller.close();
  });

  return controller.stream.distinct();
});

final durationProvider = StreamProvider<Duration>((ref) {
  final state = ref.watch(appStateProvider);
  final controller = StreamController<Duration>();
  Duration lastDur = state.duration;

  controller.add(lastDur);

  final sub = state.audioHandler.durationStream.listen((dur) {
    if (dur > Duration.zero && dur != lastDur) {
      lastDur = dur;
      if (!controller.isClosed) {
        controller.add(dur);
      }
    }
  });

  ref.onDispose(() {
    sub.cancel();
    controller.close();
  });

  return controller.stream.distinct();
});

final downloadProgressProvider = StreamProvider.family<int?, String>((
  ref,
  trackId,
) {
  final state = ref.watch(appStateProvider);
  return state.watchDownloadProgress(trackId);
});

class AppState extends ChangeNotifier {
  final KhangAudioHandler audioHandler;

  static const String _kThemeKey = 'khang_theme';
  static const String _kCrossfadeEnabledKey = 'khang_crossfade_enabled';
  static const String _kCrossfadeDurationKey = 'khang_crossfade_duration';
  static const String _kNormalizeVolumeKey = 'khang_normalize_volume';
  static const String _kSkipSponsorIntroKey = 'khang_skip_sponsor_intro';
  static const String _kLikedSongsKey = 'khang_liked_songs';
  static const String _kPlaylistsKey = 'khang_custom_playlists';
  static const String _kHistoryKey = 'khang_history';
  static const String _kPlayRecordsKey = 'khang_play_records';
  static const String _kFollowedArtistsKey = 'khang_followed_artists';
  static const String _kSettingsUpdatedAtKey = 'khang_settings_updated_at';

  bool _isLightTheme = false;
  bool _crossfadeEnabled = false;
  int _crossfadeDuration = 3;
  bool _normalizeVolume = false;
  bool _skipSponsorIntroEnabled = true;
  int _settingsUpdatedAt = 0;

  AuthUserProfile? _authUser;
  CloudSyncStatus _syncStatus = CloudSyncStatus.idle;
  StreamSubscription<AuthState>? _authSub;
  final List<StreamSubscription<dynamic>> _playerSubs = [];

  List<Playlist> _homeShelves = [];
  List<Track> _recommendedTracks = [];
  bool _isLoadingHome = false;

  List<Track> _likedSongs = [];
  List<Playlist> _customPlaylists = [];
  List<Track> _history = [];
  List<PlayHistoryRecord> _playRecords = [];
  List<FollowedArtist> _followedArtists = [];
  List<String> _searchHistory = [];

  String _searchQuery = '';
  List<String> _autocompleteSuggestions = [];
  List<Track> _searchTracks = [];
  List<ArtistSearchResult> _searchArtists = [];
  List<Playlist> _searchPlaylists = [];
  bool _isSearching = false;
  Timer? _searchDebounce;

  List<DownloadRecord> _downloads = [];
  final Map<String, int> _downloadProgress = {};
  final StreamController<({String trackId, int? percent})>
      _downloadProgressController =
      StreamController<({String trackId, int? percent})>.broadcast();

  Track? _currentTrack;
  List<Track> _queue = [];
  bool _isPlaying = false;
  bool _isLoadingStream = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _isShuffle = false;
  RepeatMode _repeatMode = RepeatMode.off;

  LyricsResult _currentLyrics = const LyricsResult();
  bool _isLoadingLyrics = false;

  List<Color> _meshColors = const [
    Color(0xFF0E2B40),
    Color(0xFF1D4E6B),
    Color(0xFF09090B),
  ];

  String? _statusNotice;
  Timer? _noticeTimer;
  Timer? _prefetchTimer;
  final Set<String> _retriedTrackIds = {};
  List<SponsorSegment> _activeSponsorSegments = const [];
  final Set<int> _skippedSegmentHashes = {};
  bool _autoCrossfadeTriggered = false;
  bool _applyingRemote = false;

  AppState({required this.audioHandler}) {
    _hydrateHomeFromHiveSync();
    _bindAudioStreams();
  }

  bool get isLightTheme => _isLightTheme;
  bool get crossfadeEnabled => _crossfadeEnabled;
  int get crossfadeDuration => _crossfadeDuration;
  bool get normalizeVolume => _normalizeVolume;
  bool get skipSponsorIntroEnabled => _skipSponsorIntroEnabled;
  AuthUserProfile? get authUser => _authUser;
  CloudSyncStatus get syncStatus => _syncStatus;

  List<Playlist> get homeShelves => _homeShelves;
  List<Track> get recommendedTracks => _recommendedTracks;
  bool get isLoadingHome => _isLoadingHome;

  List<Track> get likedSongs => _likedSongs;
  Set<String> get likedTrackIds => _likedSongs.map((t) => t.id).toSet();
  List<Playlist> get customPlaylists => _customPlaylists;
  List<Track> get history => _history;
  List<PlayHistoryRecord> get playRecords => _playRecords;
  List<FollowedArtist> get followedArtists => _followedArtists;
  List<String> get searchHistory => _searchHistory;

  String get searchQuery => _searchQuery;
  List<String> get autocompleteSuggestions => _autocompleteSuggestions;
  List<Track> get searchTracks => _searchTracks;
  List<ArtistSearchResult> get searchArtists => _searchArtists;
  List<Playlist> get searchPlaylists => _searchPlaylists;
  bool get isSearching => _isSearching;

  List<DownloadRecord> get downloads => _downloads;
  Set<String> get downloadedTrackIds =>
      _downloads.map((d) => d.track.id).toSet();
  Map<String, int> get downloadProgress => _downloadProgress;

  Stream<int?> watchDownloadProgress(String trackId) async* {
    yield _downloadProgress[trackId];
    await for (final event in _downloadProgressController.stream) {
      if (event.trackId == trackId) {
        yield event.percent;
      }
    }
  }

  Track? get currentTrack => _currentTrack;
  List<Track> get queue => _queue;
  bool get isPlaying => _isPlaying;
  bool get isLoadingStream => _isLoadingStream;
  Duration get position => _position;
  Duration get duration => _duration;
  bool get isShuffle => _isShuffle;
  RepeatMode get repeatMode => _repeatMode;

  LyricsResult get currentLyrics => _currentLyrics;
  bool get isLoadingLyrics => _isLoadingLyrics;
  List<Color> get meshColors => _meshColors;
  Color get dominantArtworkColor => _meshColors.first;
  String? get statusNotice => _statusNotice;

  Track? get nextTrack {
    if (_queue.isEmpty || _currentTrack == null) return null;
    final idx = _queue.indexWhere((t) => t.id == _currentTrack!.id);
    if (idx >= 0 && idx + 1 < _queue.length) {
      return _queue[idx + 1];
    }
    if (_repeatMode == RepeatMode.all && _queue.isNotEmpty) {
      return _queue.first;
    }
    return null;
  }

  void _hydrateHomeFromHiveSync() {
    final cached = HiveCacheService.getHomeFeedCacheSync();
    if (cached.shelves.isNotEmpty) {
      _homeShelves = cached.shelves;
    }
    if (cached.recommended.isNotEmpty) {
      _recommendedTracks = cached.recommended;
    }
    _searchHistory = HiveCacheService.getSearchHistory();
  }

  void _bindAudioStreams() {
    audioHandler.onSkipNextCallback = () => skipNext();
    audioHandler.onSkipPreviousCallback = () => skipPrevious();
    audioHandler.onTrackCompletedCallback = () => _handleTrackCompleted();
    audioHandler.onPlaybackFailureCallback =
        (track, reason) => unawaited(_handlePlaybackFailure(track, reason));

    _playerSubs.add(
      audioHandler.playingStream.listen((playing) {
        if (_isPlaying != playing) {
          _isPlaying = playing;
          notifyListeners();
        }
      }),
    );

    _playerSubs.add(
      audioHandler.positionStream.listen((pos) {
        _position = pos;
        _checkSponsorAndAutoCrossfade(pos);
      }),
    );

    _playerSubs.add(
      audioHandler.durationStream.listen((dur) {
        if (dur > Duration.zero && dur != _duration) {
          _duration = dur;
        }
      }),
    );
  }

  Future<void> initLocalLibrary() async {
    await _loadLocalState();
    _downloads = await OfflineDownloadService.loadDownloads();
    notifyListeners();
    _warmTopHomeTracks();
  }

  void initCloudAuth() {
    _initAuthListener();
  }

  void _warmTopHomeTracks() {
    final candidates = <Track>[];
    if (_recommendedTracks.isNotEmpty) {
      candidates.addAll(_recommendedTracks.take(2));
    }
    if (_homeShelves.isNotEmpty && _homeShelves.first.tracks.isNotEmpty) {
      candidates.addAll(_homeShelves.first.tracks.take(2));
    }
    if (candidates.isNotEmpty) {
      unawaited(YoutubeStreamService.instance.preloadBatchStreams(candidates));
    }
  }

  void showNotice(String message) {
    _statusNotice = message;
    notifyListeners();
    _noticeTimer?.cancel();
    _noticeTimer = Timer(const Duration(seconds: 3), () {
      _statusNotice = null;
      notifyListeners();
    });
  }

  Future<void> _loadLocalState() async {
    final prefs = await SharedPreferences.getInstance();
    _isLightTheme = prefs.getString(_kThemeKey) == 'light';
    _crossfadeEnabled = prefs.getBool(_kCrossfadeEnabledKey) ?? false;
    final savedDur = prefs.getInt(_kCrossfadeDurationKey) ?? 3;
    _crossfadeDuration = [3, 5, 8, 10].contains(savedDur) ? savedDur : 3;
    _normalizeVolume = prefs.getBool(_kNormalizeVolumeKey) ?? false;
    _skipSponsorIntroEnabled = prefs.getBool(_kSkipSponsorIntroKey) ?? true;
    _settingsUpdatedAt = prefs.getInt(_kSettingsUpdatedAtKey) ?? 0;

    _likedSongs = _decodeTrackList(prefs.getString(_kLikedSongsKey));
    _history = _decodeTrackList(prefs.getString(_kHistoryKey));
    _customPlaylists = _decodePlaylistList(prefs.getString(_kPlaylistsKey));
    _followedArtists = _decodeArtistList(prefs.getString(_kFollowedArtistsKey));
    _playRecords = _decodePlayRecords(prefs.getString(_kPlayRecordsKey));
  }

  List<Track> _decodeTrackList(String? raw) {
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return [];
      return list
          .whereType<Map>()
          .map((e) => Track.fromJson(Map<String, dynamic>.from(e)))
          .where((t) => t.id.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  List<Playlist> _decodePlaylistList(String? raw) {
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return [];
      return list
          .whereType<Map>()
          .map((e) => Playlist.fromJson(Map<String, dynamic>.from(e)))
          .where((p) => p.id.startsWith('pl-custom-'))
          .toList();
    } catch (_) {
      return [];
    }
  }

  List<FollowedArtist> _decodeArtistList(String? raw) {
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return [];
      return list
          .whereType<Map>()
          .map((e) => FollowedArtist.fromJson(Map<String, dynamic>.from(e)))
          .where((a) => a.name.trim().isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  List<PlayHistoryRecord> _decodePlayRecords(String? raw) {
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return [];
      return list
          .whereType<Map>()
          .map((e) => PlayHistoryRecord.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _persistLocalLibrary() async {
    final prefs = await SharedPreferences.getInstance();
    await Future.wait([
      prefs.setString(_kThemeKey, _isLightTheme ? 'light' : 'dark'),
      prefs.setBool(_kCrossfadeEnabledKey, _crossfadeEnabled),
      prefs.setInt(_kCrossfadeDurationKey, _crossfadeDuration),
      prefs.setBool(_kNormalizeVolumeKey, _normalizeVolume),
      prefs.setBool(_kSkipSponsorIntroKey, _skipSponsorIntroEnabled),
      prefs.setInt(_kSettingsUpdatedAtKey, _settingsUpdatedAt),
      prefs.setString(
        _kLikedSongsKey,
        jsonEncode(_likedSongs.map((t) => t.toJson()).toList()),
      ),
      prefs.setString(
        _kPlaylistsKey,
        jsonEncode(_customPlaylists.map((p) => p.toJson()).toList()),
      ),
      prefs.setString(
        _kHistoryKey,
        jsonEncode(_history.take(60).map((t) => t.toJson()).toList()),
      ),
      prefs.setString(
        _kFollowedArtistsKey,
        jsonEncode(_followedArtists.map((a) => a.toJson()).toList()),
      ),
      prefs.setString(
        _kPlayRecordsKey,
        jsonEncode(_playRecords.take(300).map((r) => r.toJson()).toList()),
      ),
    ]);
  }

  void _initAuthListener() {
    final sb = SupabaseSyncService.client;
    if (sb == null) return;

    final currentSessionUser = sb.auth.currentUser;
    if (currentSessionUser != null) {
      _authUser = SupabaseSyncService.extractUserProfile(currentSessionUser);
      _startRealtimeAndSync();
    }

    _authSub?.cancel();
    _authSub = sb.auth.onAuthStateChange.listen((data) {
      final user = data.session?.user;
      final profile = SupabaseSyncService.extractUserProfile(user);
      final changed = _authUser?.id != profile?.id;
      _authUser = profile;
      notifyListeners();

      if (profile != null && changed) {
        _startRealtimeAndSync();
      } else if (profile == null) {
        SupabaseSyncService.unsubscribeFromUserLibrary();
        SupabaseSyncService.cancelScheduledCloudSync();
        _syncStatus = CloudSyncStatus.idle;
        notifyListeners();
      }
    });
  }

  void _startRealtimeAndSync() {
    final uid = _authUser?.id;
    if (uid == null) return;
    SupabaseSyncService.subscribeToUserLibrary(uid, _applyRemotePayload);
    unawaited(syncWithCloud(showFeedback: false));
  }

  CloudLibraryPayload _buildLocalPayload() {
    return CloudLibraryPayload(
      likedSongs: List<Track>.from(_likedSongs),
      playlists: List<Playlist>.from(_customPlaylists),
      history: _history.take(50).toList(),
      settings: CloudSettingsPayload(
        theme: _isLightTheme ? 'light' : 'dark',
        crossfadeEnabled: _crossfadeEnabled,
        crossfadeDuration: _crossfadeDuration,
        normalizeVolume: _normalizeVolume,
        followedArtists: List<FollowedArtist>.from(_followedArtists),
        updatedAt: _settingsUpdatedAt > 0
            ? _settingsUpdatedAt
            : DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  Future<void> _applyMergedPayload(CloudLibraryPayload merged) async {
    _likedSongs = merged.likedSongs;
    _customPlaylists = merged.playlists;
    _history = merged.history;
    _followedArtists = merged.settings.followedArtists;
    if (merged.settings.theme != null) {
      _isLightTheme = merged.settings.theme == 'light';
    }
    if (merged.settings.crossfadeEnabled != null) {
      _crossfadeEnabled = merged.settings.crossfadeEnabled!;
    }
    if (merged.settings.crossfadeDuration != null) {
      _crossfadeDuration = merged.settings.crossfadeDuration!;
    }
    if (merged.settings.normalizeVolume != null) {
      _normalizeVolume = merged.settings.normalizeVolume!;
      unawaited(audioHandler.setNormalizedVolume(_normalizeVolume));
    }
    _settingsUpdatedAt =
        merged.settings.updatedAt ?? DateTime.now().millisecondsSinceEpoch;
    await _persistLocalLibrary();
    notifyListeners();
  }

  Future<void> _applyRemotePayload(CloudLibraryPayload remote) async {
    if (_applyingRemote) return;
    _applyingRemote = true;
    try {
      final merged = SupabaseSyncService.mergeLibraryPayloads(
        _buildLocalPayload(),
        remote,
      );
      await _applyMergedPayload(merged);
      _syncStatus = CloudSyncStatus.synced;
      notifyListeners();
    } finally {
      _applyingRemote = false;
    }
  }

  void _triggerAutoCloudSync() {
    final uid = _authUser?.id;
    if (uid == null) return;
    SupabaseSyncService.scheduleCloudSync(
      uid,
      () async => _buildLocalPayload(),
      (status) {
        _syncStatus = status;
        notifyListeners();
      },
    );
  }

  Future<void> syncWithCloud({bool showFeedback = true}) async {
    final uid = _authUser?.id;
    if (uid == null) {
      if (showFeedback) showNotice('Vui lòng đăng nhập để đồng bộ đám mây.');
      return;
    }
    _syncStatus = CloudSyncStatus.syncing;
    notifyListeners();

    try {
      final cloud = await SupabaseSyncService.fetchCloudLibrary(uid);
      final local = _buildLocalPayload();
      final merged = SupabaseSyncService.mergeLibraryPayloads(local, cloud);
      await _applyMergedPayload(merged);
      await SupabaseSyncService.pushCloudLibrary(uid, merged);
      _syncStatus = CloudSyncStatus.synced;
      notifyListeners();
      if (showFeedback) {
        showNotice('Đã đồng bộ dữ liệu đám mây thành công.');
      }
    } catch (_) {
      _syncStatus = CloudSyncStatus.error;
      notifyListeners();
      if (showFeedback) {
        showNotice('Đồng bộ thất bại. Vui lòng kiểm tra kết nối mạng.');
      }
    }
  }

  Future<String?> signIn(String email, String password) async {
    final sb = SupabaseSyncService.client;
    if (sb == null) return 'Chưa cấu hình Supabase (.env).';
    try {
      await sb.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );
      return null;
    } on AuthException catch (e) {
      return SupabaseSyncService.mapAuthErrorVi(e.message);
    } catch (e) {
      return SupabaseSyncService.mapAuthErrorVi(e.toString());
    }
  }

  Future<({String? error, String? info})> signUp(
    String email,
    String password,
    String displayName,
  ) async {
    final sb = SupabaseSyncService.client;
    if (sb == null) {
      return (error: 'Chưa cấu hình Supabase (.env).', info: null);
    }
    try {
      final res = await sb.auth.signUp(
        email: email.trim(),
        password: password,
        data: {'display_name': displayName.trim()},
      );
      if (res.session == null) {
        return (
          error: null,
          info: 'Tài khoản đã được tạo. Vui lòng kiểm tra email để xác nhận.',
        );
      }
      return (error: null, info: null);
    } on AuthException catch (e) {
      return (error: SupabaseSyncService.mapAuthErrorVi(e.message), info: null);
    } catch (e) {
      return (
        error: SupabaseSyncService.mapAuthErrorVi(e.toString()),
        info: null,
      );
    }
  }

  Future<void> signOut() async {
    final sb = SupabaseSyncService.client;
    if (sb == null) return;
    SupabaseSyncService.unsubscribeFromUserLibrary();
    SupabaseSyncService.cancelScheduledCloudSync();
    await sb.auth.signOut();
    _authUser = null;
    _syncStatus = CloudSyncStatus.idle;
    notifyListeners();
    showNotice('Đã đăng xuất tài khoản.');
  }

  Future<void> refreshHomeFeed({bool silent = false}) async {
    if (!silent && _homeShelves.isEmpty) {
      _isLoadingHome = true;
      notifyListeners();
    }
    try {
      final shelves = await MusicApiService.getHomeShelves();
      final fallbackPool = shelves.expand((s) => s.tracks).toList();
      final recs = await RecommendationService.buildRecommendations(
        userId: _authUser?.id,
        localRecords: _playRecords,
        recentHistory: _history,
        likedSongs: _likedSongs,
        fallbackPool: fallbackPool,
      );
      if (shelves.isNotEmpty) {
        _homeShelves = shelves;
      }
      if (recs.isNotEmpty) {
        _recommendedTracks = recs;
      }
      await HiveCacheService.saveHomeFeedCache(
        shelves: _homeShelves,
        recommended: _recommendedTracks,
      );
      _warmTopHomeTracks();
    } finally {
      _isLoadingHome = false;
      notifyListeners();
    }
  }

  Future<void> refreshHome() => refreshHomeFeed(silent: false);

  void setTheme(bool light) {
    if (_isLightTheme == light) return;
    HapticFeedback.selectionClick();
    _isLightTheme = light;
    _settingsUpdatedAt = DateTime.now().millisecondsSinceEpoch;
    notifyListeners();
    unawaited(_persistLocalLibrary());
    _triggerAutoCloudSync();
  }

  void setCrossfadeEnabled(bool enabled) {
    HapticFeedback.selectionClick();
    _crossfadeEnabled = enabled;
    _settingsUpdatedAt = DateTime.now().millisecondsSinceEpoch;
    notifyListeners();
    unawaited(_persistLocalLibrary());
    _triggerAutoCloudSync();
  }

  void setCrossfadeDuration(int seconds) {
    if (![3, 5, 8, 10].contains(seconds)) return;
    HapticFeedback.selectionClick();
    _crossfadeDuration = seconds;
    _settingsUpdatedAt = DateTime.now().millisecondsSinceEpoch;
    notifyListeners();
    unawaited(_persistLocalLibrary());
    _triggerAutoCloudSync();
  }

  void setNormalizeVolume(bool enabled) {
    HapticFeedback.selectionClick();
    _normalizeVolume = enabled;
    _settingsUpdatedAt = DateTime.now().millisecondsSinceEpoch;
    unawaited(audioHandler.setNormalizedVolume(enabled));
    notifyListeners();
    unawaited(_persistLocalLibrary());
    _triggerAutoCloudSync();
  }

  void setSkipSponsorIntroEnabled(bool enabled) {
    HapticFeedback.selectionClick();
    _skipSponsorIntroEnabled = enabled;
    notifyListeners();
    unawaited(_persistLocalLibrary());
  }

  void toggleLike(Track track) {
    HapticFeedback.lightImpact();
    final exists = _likedSongs.any((t) => t.id == track.id);
    if (exists) {
      _likedSongs = _likedSongs.where((t) => t.id != track.id).toList();
      showNotice('Đã bỏ thích "${track.title}"');
    } else {
      _likedSongs = [
        track.copyWith(dateAdded: DateTime.now().toIso8601String()),
        ..._likedSongs,
      ];
      showNotice('Đã thêm vào Bài hát đã thích');
    }
    notifyListeners();
    unawaited(_persistLocalLibrary());
    _triggerAutoCloudSync();
  }

  bool isArtistFollowed(String artistName) {
    final key = artistName.trim().toLowerCase();
    return _followedArtists.any((a) => a.name.trim().toLowerCase() == key);
  }

  void toggleFollowArtist({
    required String id,
    required String name,
    required String avatar,
    String? subscribers,
  }) {
    HapticFeedback.lightImpact();
    final key = name.trim().toLowerCase();
    final exists =
        _followedArtists.any((a) => a.name.trim().toLowerCase() == key);
    if (exists) {
      _followedArtists = _followedArtists
          .where((a) => a.name.trim().toLowerCase() != key)
          .toList();
      showNotice('Đã hủy theo dõi $name');
    } else {
      _followedArtists = [
        FollowedArtist(
          id: id.isNotEmpty ? id : 'artist-${key.hashCode.abs()}',
          name: name.trim(),
          avatar: avatar.isNotEmpty ? avatar : kFallbackArtwork,
          subscribers: subscribers,
          followedAt: DateTime.now().millisecondsSinceEpoch,
        ),
        ..._followedArtists,
      ];
      showNotice('Đang theo dõi $name');
    }
    _settingsUpdatedAt = DateTime.now().millisecondsSinceEpoch;
    notifyListeners();
    unawaited(_persistLocalLibrary());
    _triggerAutoCloudSync();
  }

  Playlist createPlaylist(String name, {Track? initialTrack}) {
    final trimmed = name.trim();
    final count = _customPlaylists.length;
    final pl = Playlist(
      id: 'pl-custom-${DateTime.now().millisecondsSinceEpoch}',
      name: trimmed.isNotEmpty ? trimmed : 'My Playlist #${count + 1}',
      description: 'Custom playlist',
      owner: _authUser?.displayName ?? 'You',
      artworkUrl: initialTrack?.artworkUrl,
      tracks: initialTrack != null ? [initialTrack] : const [],
      type: 'playlist',
    );
    _customPlaylists = [pl, ..._customPlaylists];
    notifyListeners();
    unawaited(_persistLocalLibrary());
    _triggerAutoCloudSync();
    showNotice('Đã tạo playlist "${pl.name}"');
    return pl;
  }

  void renamePlaylist(String playlistId, String newName) {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    _customPlaylists = _customPlaylists
        .map((p) => p.id == playlistId ? p.copyWith(name: trimmed) : p)
        .toList();
    notifyListeners();
    unawaited(_persistLocalLibrary());
    _triggerAutoCloudSync();
  }

  void deletePlaylist(String playlistId) {
    _customPlaylists =
        _customPlaylists.where((p) => p.id != playlistId).toList();
    notifyListeners();
    unawaited(_persistLocalLibrary());
    _triggerAutoCloudSync();
    showNotice('Đã xóa playlist');
  }

  void addTrackToPlaylist(String playlistId, Track track) {
    _customPlaylists = _customPlaylists.map((p) {
      if (p.id != playlistId) return p;
      if (p.tracks.any((t) => t.id == track.id)) return p;
      return p.copyWith(
        artworkUrl: p.artworkUrl ?? track.artworkUrl,
        tracks: [...p.tracks, track],
      );
    }).toList();
    notifyListeners();
    unawaited(_persistLocalLibrary());
    _triggerAutoCloudSync();
    showNotice('Đã thêm "${track.title}" vào playlist');
  }

  void removeTrackFromPlaylist(String playlistId, String trackId) {
    _customPlaylists = _customPlaylists.map((p) {
      if (p.id != playlistId) return p;
      return p.copyWith(
        tracks: p.tracks.where((t) => t.id != trackId).toList(),
      );
    }).toList();
    notifyListeners();
    unawaited(_persistLocalLibrary());
    _triggerAutoCloudSync();
  }

  Set<String> _buildPreferredArtists() {
    final set = <String>{};
    for (final t in _likedSongs) {
      final a = t.artist.split(',').first.trim().toLowerCase();
      if (a.isNotEmpty) set.add(a);
    }
    for (final r in _playRecords.take(40)) {
      final a = r.artist.split(',').first.trim().toLowerCase();
      if (a.isNotEmpty) set.add(a);
    }
    return set;
  }

  void onSearchQueryChanged(String query) {
    _searchQuery = query;
    _searchDebounce?.cancel();
    if (query.trim().isEmpty) {
      _autocompleteSuggestions = [];
      _searchTracks = [];
      _searchArtists = [];
      _searchPlaylists = [];
      _isSearching = false;
      notifyListeners();
      return;
    }
    _isSearching = true;
    notifyListeners();
    _searchDebounce = Timer(const Duration(milliseconds: 180), () {
      unawaited(_fetchAutocomplete(query));
      unawaited(performSearch(query));
    });
  }

  Future<void> _fetchAutocomplete(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    final list = await MusicApiService.fetchAutocompleteSuggestions(
      trimmed,
      localHistory: _searchHistory,
      likedSongs: _likedSongs,
      recentHistory: _history,
    );
    if (_searchQuery.trim() == trimmed) {
      _autocompleteSuggestions = list;
      notifyListeners();
    }
  }

  Future<void> performSearch(String query, {bool saveToHistory = false}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    _searchQuery = trimmed;
    _isSearching = true;
    if (saveToHistory) {
      _searchHistory = [
        trimmed,
        ..._searchHistory
            .where((q) => q.toLowerCase() != trimmed.toLowerCase()),
      ].take(15).toList();
      unawaited(HiveCacheService.saveSearchHistory(_searchHistory));
    }
    notifyListeners();

    try {
      final res = await MusicApiService.searchMusic(
        trimmed,
        preferredArtists: _buildPreferredArtists(),
      );
      if (_searchQuery.trim() == trimmed) {
        _searchTracks = res.tracks;
        _searchArtists = res.artists;
        _searchPlaylists = res.playlists;
        if (res.tracks.isNotEmpty) {
          unawaited(
            YoutubeStreamService.instance
                .preloadBatchStreams(res.tracks.take(3).toList()),
          );
        }
      }
    } finally {
      _isSearching = false;
      notifyListeners();
    }
  }

  void removeSearchHistoryItem(String query) {
    _searchHistory = _searchHistory.where((q) => q != query).toList();
    notifyListeners();
    unawaited(HiveCacheService.saveSearchHistory(_searchHistory));
  }

  void clearSearchHistory() {
    _searchHistory = [];
    notifyListeners();
    unawaited(HiveCacheService.saveSearchHistory(_searchHistory));
  }

  Future<void> playFromSearch(Track track) async {
    await playTrack(track, contextQueue: [track]);
    unawaited(_appendRelatedToQueue(track));
  }

  Future<void> _appendRelatedToQueue(Track seedTrack) async {
    final related = await YoutubeStreamService.instance
        .getRelatedTracks(seedTrack, limit: 10);
    if (related.isEmpty || _currentTrack?.id != seedTrack.id) return;
    final existingIds = _queue.map((t) => t.id).toSet();
    final additions = related.where((t) => !existingIds.contains(t.id)).toList();
    if (additions.isNotEmpty) {
      _queue = [..._queue, ...additions];
      notifyListeners();
      _schedulePredictivePrefetch();
    }
  }

  Future<void> playTrack(
    Track track, {
    List<Track>? contextQueue,
    bool forceRefreshStream = false,
    bool preferMuxed = false,
    bool isManualSwitch = true,
  }) async {
    if (!forceRefreshStream) {
      _retriedTrackIds.remove(track.id);
    }
    if (contextQueue != null && contextQueue.isNotEmpty) {
      _queue = List<Track>.from(contextQueue);
    } else if (!_queue.any((t) => t.id == track.id)) {
      _queue = [track, ..._queue];
    }

    _currentTrack = track;
    _isLoadingStream = true;
    _position = Duration.zero;
    _duration =
        track.duration > 0 ? Duration(seconds: track.duration) : Duration.zero;
    _activeSponsorSegments = const [];
    _skippedSegmentHashes.clear();
    _autoCrossfadeTriggered = false;
    notifyListeners();

    if (!forceRefreshStream) {
      _recordHistory(track);
      unawaited(_loadLyricsForTrack(track));
      unawaited(_extractMeshColors(track));
    }

    try {
      final localPath = !forceRefreshStream
          ? OfflineDownloadService.getLocalPathIfExists(track.id)
          : null;
      if (localPath != null) {
        await audioHandler.loadAndPlay(
          track: track,
          localFilePath: localPath,
          crossfadeEnabled: _crossfadeEnabled,
          crossfadeSeconds: _crossfadeDuration,
          normalizeVolume: _normalizeVolume,
          isManualSwitch: isManualSwitch,
        );
      } else {
        final audioUrl = await YoutubeStreamService.instance.resolveAudioUrl(
          track,
          forceRefresh: forceRefreshStream,
          preferMuxed: preferMuxed,
        );
        if (audioUrl == null || audioUrl.isEmpty) {
          showNotice('Không tìm thấy luồng phát cho "${track.title}".');
          return;
        }
        await audioHandler.loadAndPlay(
          track: track,
          audioUrl: audioUrl,
          crossfadeEnabled: _crossfadeEnabled,
          crossfadeSeconds: _crossfadeDuration,
          normalizeVolume: _normalizeVolume,
          isManualSwitch: isManualSwitch,
        );
      }
      if (_skipSponsorIntroEnabled) {
        unawaited(_loadSponsorSegmentsForTrack(track));
      }
      _schedulePredictivePrefetch();
    } catch (_) {
      await _handlePlaybackFailure(track, 'open_exception');
    } finally {
      _isLoadingStream = false;
      notifyListeners();
    }
  }

  Future<void> _loadSponsorSegmentsForTrack(Track track) async {
    final videoId = YoutubeStreamService.instance.getCachedVideoIdSync(track);
    if (videoId == null || videoId.isEmpty) return;
    final segments = await SponsorBlockService.fetchSegments(videoId);
    if (_currentTrack?.id != track.id || segments.isEmpty) return;
    _activeSponsorSegments = segments;

    for (final seg in segments) {
      if ((seg.category == 'intro' || seg.category == 'music_offtopic') &&
          seg.start <= 2.0 &&
          seg.end > 3.0) {
        final hash = Object.hash(track.id, seg.start, seg.end);
        if (!_skippedSegmentHashes.contains(hash) && _position.inSeconds < seg.end) {
          _skippedSegmentHashes.add(hash);
          await seekTo(Duration(milliseconds: (seg.end * 1000).round()));
          showNotice('Đã bỏ qua đoạn dạo/ngoài lề');
        }
        break;
      }
    }
  }

  void _checkSponsorAndAutoCrossfade(Duration pos) {
    final track = _currentTrack;
    if (track == null || !_isPlaying) return;

    if (_skipSponsorIntroEnabled && _activeSponsorSegments.isNotEmpty) {
      final posSec = pos.inMilliseconds / 1000.0;
      for (final seg in _activeSponsorSegments) {
        if (posSec >= seg.start && posSec < seg.end - 0.5) {
          final hash = Object.hash(track.id, seg.start, seg.end);
          if (_skippedSegmentHashes.contains(hash)) continue;
          _skippedSegmentHashes.add(hash);

          final totalSec = _duration.inSeconds > 0
              ? _duration.inSeconds.toDouble()
              : track.duration.toDouble();
          if (seg.category == 'outro' &&
              totalSec > 0 &&
              (totalSec - seg.end) <= 4.0 &&
              nextTrack != null) {
            showNotice('Đã bỏ qua đoạn dạo/ngoài lề');
            unawaited(skipNext(isManual: false));
          } else {
            unawaited(seekTo(Duration(milliseconds: (seg.end * 1000).round())));
            showNotice('Đã bỏ qua đoạn dạo/ngoài lề');
          }
          return;
        }
      }
    }

    if (_crossfadeEnabled &&
        !_autoCrossfadeTriggered &&
        _duration.inSeconds > 15 &&
        nextTrack != null) {
      final remainingSec = (_duration - pos).inMilliseconds / 1000.0;
      if (remainingSec <= _crossfadeDuration && remainingSec > 0.4) {
        _autoCrossfadeTriggered = true;
        unawaited(skipNext(isManual: false));
      }
    }
  }

  Future<void> _handlePlaybackFailure(Track track, String reason) async {
    if (_currentTrack?.id != track.id) return;
    if (!_retriedTrackIds.contains(track.id)) {
      _retriedTrackIds.add(track.id);
      await YoutubeStreamService.instance.invalidateTrackCache(track);
      await playTrack(
        track,
        contextQueue: _queue,
        forceRefreshStream: true,
        preferMuxed: true,
      );
      return;
    }
    _isLoadingStream = false;
    notifyListeners();
    showNotice('Không thể phát "${track.title}". Vui lòng thử bài khác.');
  }

  void onAppLifecyclePaused() {
    _prefetchTimer?.cancel();
    _prefetchTimer = null;
  }

  void _schedulePredictivePrefetch() {
    _prefetchTimer?.cancel();
    _prefetchTimer = Timer(const Duration(milliseconds: 1500), () async {
      if (!_isPlaying || _currentTrack == null || _queue.isEmpty) return;
      final idx = _queue.indexWhere((t) => t.id == _currentTrack!.id);
      if (idx < 0) return;
      if (idx + 1 < _queue.length) {
        final next = _queue[idx + 1];
        final localPath = OfflineDownloadService.getLocalPathIfExists(next.id);
        if (localPath != null) {
          if (_crossfadeEnabled) {
            unawaited(
              audioHandler.preloadStandby(
                track: next,
                localFilePath: localPath,
              ),
            );
          }
        } else {
          final url = await YoutubeStreamService.instance.resolveAudioUrl(next);
          if (url != null && _crossfadeEnabled) {
            unawaited(
              audioHandler.preloadStandby(track: next, audioUrl: url),
            );
          }
        }
      }
      if (idx + 2 < _queue.length) {
        unawaited(
          YoutubeStreamService.instance.prefetchTrackStream(_queue[idx + 2]),
        );
      }
    });
  }

  void _recordHistory(Track track) {
    _history = [
      track,
      ..._history.where((t) => t.id != track.id),
    ].take(60).toList();

    _playRecords = [
      PlayHistoryRecord(
        trackId: track.id,
        title: track.title,
        artist: track.artist,
        album: track.album,
        artworkUrl: track.artworkUrl,
        playedAt: DateTime.now().millisecondsSinceEpoch,
        durationListened: track.duration > 0 ? track.duration : 180,
      ),
      ..._playRecords,
    ].take(300).toList();

    unawaited(_persistLocalLibrary());
    unawaited(
      RecommendationService.recordPlayToSupabase(
        userId: _authUser?.id,
        track: track,
      ),
    );
    _triggerAutoCloudSync();
  }

  Future<void> _loadLyricsForTrack(Track track) async {
    _isLoadingLyrics = true;
    _currentLyrics = const LyricsResult();
    notifyListeners();
    try {
      final res = await LyricsService.fetchLyrics(track);
      if (_currentTrack?.id == track.id) {
        _currentLyrics = res;
      }
    } finally {
      if (_currentTrack?.id == track.id) {
        _isLoadingLyrics = false;
        notifyListeners();
      }
    }
  }

  Future<void> _extractMeshColors(Track track) async {
    final cached = HiveCacheService.getPaletteColors(track.id);
    if (cached != null) {
      _meshColors = cached.map((v) => Color(v)).toList();
      notifyListeners();
      return;
    }

    try {
      final generator = await PaletteGenerator.fromImageProvider(
        CachedNetworkImageProvider(track.artworkUrl),
        size: const Size(112, 112),
        maximumColorCount: 12,
      ).timeout(const Duration(seconds: 4));

      final dominant = generator.dominantColor?.color ?? const Color(0xFF0E2B40);
      final vibrant = generator.vibrantColor?.color ??
          generator.lightVibrantColor?.color ??
          dominant;
      final darkMuted = generator.darkMutedColor?.color ??
          generator.darkVibrantColor?.color ??
          const Color(0xFF09090B);

      final colors = [dominant, vibrant, darkMuted];
      await HiveCacheService.savePaletteColors(
        track.id,
        colors.map((c) => c.toARGB32()).toList(),
      );

      if (_currentTrack?.id == track.id) {
        _meshColors = colors;
        notifyListeners();
      }
    } catch (_) {
      if (_currentTrack?.id == track.id) {
        _meshColors = const [
          Color(0xFF0E2B40),
          Color(0xFF1D4E6B),
          Color(0xFF09090B),
        ];
        notifyListeners();
      }
    }
  }

  Future<void> togglePlayPause() async {
    HapticFeedback.lightImpact();
    if (_isPlaying) {
      await audioHandler.pause();
    } else {
      await audioHandler.play();
    }
  }

  Future<void> seekTo(Duration pos) async {
    await audioHandler.seek(pos);
  }

  void toggleShuffle() {
    HapticFeedback.lightImpact();
    _isShuffle = !_isShuffle;
    notifyListeners();
  }

  void cycleRepeatMode() {
    HapticFeedback.lightImpact();
    switch (_repeatMode) {
      case RepeatMode.off:
        _repeatMode = RepeatMode.all;
        break;
      case RepeatMode.all:
        _repeatMode = RepeatMode.one;
        break;
      case RepeatMode.one:
        _repeatMode = RepeatMode.off;
        break;
    }
    notifyListeners();
  }

  void addToQueue(Track track) {
    if (!_queue.any((t) => t.id == track.id)) {
      _queue = [..._queue, track];
      notifyListeners();
      showNotice('Đã thêm "${track.title}" vào danh sách chờ');
    }
  }

  void removeFromQueue(String trackId) {
    _queue = _queue.where((t) => t.id != trackId).toList();
    notifyListeners();
  }

  Future<void> skipNext({bool isManual = true}) async {
    if (isManual) HapticFeedback.lightImpact();
    if (_queue.isEmpty || _currentTrack == null) return;
    final idx = _queue.indexWhere((t) => t.id == _currentTrack!.id);
    if (_isShuffle && _queue.length > 1) {
      final rng = Random();
      int nextIdx = idx;
      while (nextIdx == idx) {
        nextIdx = rng.nextInt(_queue.length);
      }
      await playTrack(
        _queue[nextIdx],
        contextQueue: _queue,
        isManualSwitch: isManual,
      );
      return;
    }
    if (idx + 1 < _queue.length) {
      await playTrack(
        _queue[idx + 1],
        contextQueue: _queue,
        isManualSwitch: isManual,
      );
    } else if (_repeatMode == RepeatMode.all) {
      await playTrack(
        _queue.first,
        contextQueue: _queue,
        isManualSwitch: isManual,
      );
    }
  }

  Future<void> skipPrevious() async {
    HapticFeedback.lightImpact();
    if (_position.inSeconds > 3) {
      await seekTo(Duration.zero);
      return;
    }
    if (_queue.isEmpty || _currentTrack == null) return;
    final idx = _queue.indexWhere((t) => t.id == _currentTrack!.id);
    if (idx > 0) {
      await playTrack(
        _queue[idx - 1],
        contextQueue: _queue,
        isManualSwitch: true,
      );
    } else {
      await seekTo(Duration.zero);
    }
  }

  void _handleTrackCompleted() {
    if (_repeatMode == RepeatMode.one && _currentTrack != null) {
      unawaited(seekTo(Duration.zero).then((_) => audioHandler.play()));
    } else {
      unawaited(skipNext());
    }
  }

  void cancelDownload(String trackId) {
    HapticFeedback.lightImpact();
    OfflineDownloadService.cancelDownload(trackId);
    _downloadProgress.remove(trackId);
    if (!_downloadProgressController.isClosed) {
      _downloadProgressController.add((trackId: trackId, percent: null));
    }
    showNotice('Đã hủy tải xuống');
  }

  Future<void> downloadTrack(Track track) async {
    HapticFeedback.lightImpact();
    if (downloadedTrackIds.contains(track.id) ||
        _downloadProgress.containsKey(track.id)) {
      return;
    }
    _downloadProgress[track.id] = 1;
    if (!_downloadProgressController.isClosed) {
      _downloadProgressController.add((trackId: track.id, percent: 1));
    }

    final record = await OfflineDownloadService.downloadTrack(
      track,
      onProgress: (pct) {
        _downloadProgress[track.id] = pct;
        if (!_downloadProgressController.isClosed) {
          _downloadProgressController.add((trackId: track.id, percent: pct));
        }
      },
    );

    _downloadProgress.remove(track.id);
    if (!_downloadProgressController.isClosed) {
      _downloadProgressController.add((trackId: track.id, percent: null));
    }
    if (record != null) {
      _downloads = [
        record,
        ..._downloads.where((d) => d.track.id != track.id),
      ];
      notifyListeners();
      showNotice('Đã tải ngoại tuyến "${track.title}"');
    } else if (!OfflineDownloadService.isDownloading(track.id)) {
      showNotice('Không thể tải "${track.title}". Vui lòng thử lại.');
    }
  }

  Future<void> deleteDownload(String trackId) async {
    HapticFeedback.lightImpact();
    await OfflineDownloadService.deleteDownload(trackId);
    _downloads = _downloads.where((d) => d.track.id != trackId).toList();
    notifyListeners();
    showNotice('Đã xóa bản tải xuống');
  }

  @override
  void dispose() {
    _authSub?.cancel();
    for (final sub in _playerSubs) {
      sub.cancel();
    }
    _playerSubs.clear();
    _searchDebounce?.cancel();
    _noticeTimer?.cancel();
    _prefetchTimer?.cancel();
    _downloadProgressController.close();
    SupabaseSyncService.unsubscribeFromUserLibrary();
    SupabaseSyncService.cancelScheduledCloudSync();
    unawaited(audioHandler.dispose());
    YoutubeStreamService.instance.dispose();
    super.dispose();
  }
}
