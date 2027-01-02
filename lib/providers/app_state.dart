import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/music_models.dart';
import '../services/album_download_service.dart';
import '../services/audio_handler.dart';
import '../services/connectivity_service.dart';
import '../services/dsp_service.dart';
import '../services/hive_cache_service.dart';
import '../services/khang_jam_service.dart';
import '../services/lyrics_service.dart';
import '../services/music_api_service.dart';
import '../services/offline_download_service.dart';
import '../services/playlist_import_service.dart';
import '../services/recommendation_service.dart';
import '../services/rust_core_bridge.dart';
import '../services/rust_music_engine.dart';
import '../services/sleep_timer_service.dart';
import '../utils/app_strings.dart';
import '../utils/artwork_color_extractor.dart';
import '../services/soundcloud_service.dart';
import '../services/sponsorblock_service.dart';
import '../services/supabase_sync_service.dart';
import '../utils/privacy_legal_texts.dart';
import '../utils/queue_cycle.dart';
import '../utils/search_matcher.dart';

part 'app_state_library_part.dart';

final appStateProvider = ChangeNotifierProvider<AppState>((ref) {
  throw UnimplementedError('appStateProvider must be overridden in ProviderScope');
});

final currentTrackProvider = Provider<Track?>((ref) {
  return ref.watch(appStateProvider.select((s) => s.currentTrack));
});

final isPlayingProvider = Provider<bool>((ref) {
  return ref.watch(appStateProvider.select((s) => s.isPlaying));
});

final isBufferingProvider = Provider<bool>((ref) {
  return ref.watch(appStateProvider.select((s) => s.isBuffering));
});

final sleepTimerProvider = Provider<SleepTimerState>((ref) {
  return ref.watch(appStateProvider.select((s) => s.sleepTimerState));
});

final positionProvider = StreamProvider<Duration>((ref) {
  final state = ref.read(appStateProvider);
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
  final state = ref.read(appStateProvider);
  final controller = StreamController<Duration>();
  Duration lastDur = state.duration;

  controller.add(lastDur);

  final sub = state.audioHandler.durationStream.listen((dur) {
    if (dur != lastDur) {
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

final bufferedPositionProvider = StreamProvider<Duration>((ref) {
  final state = ref.read(appStateProvider);
  final controller = StreamController<Duration>();
  DateTime lastEmit = DateTime.fromMillisecondsSinceEpoch(0);

  controller.add(Duration.zero);

  StreamSubscription<Duration>? sub;
  try {
    final Stream<Duration> stream = state.audioHandler.bufferedPositionStream;
    sub = stream.listen((buf) {
      final now = DateTime.now();
      if (now.difference(lastEmit).inMilliseconds >= 250 ||
          buf == Duration.zero) {
        lastEmit = now;
        if (!controller.isClosed) {
          controller.add(buf);
        }
      }
    });
  } catch (_) {}

  ref.onDispose(() {
    sub?.cancel();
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

  static const int maxPlayRecords = 500;
  static const String _kThemeKey = 'khang_theme';
  static const String _kLanguageCodeKey = 'khang_language_code';
  static const String _kCrossfadeEnabledKey = 'khang_crossfade_enabled';
  static const String _kCrossfadeDurationKey = 'khang_crossfade_duration';
  static const String _kNormalizeVolumeKey = 'khang_normalize_volume';
  static const String _kSkipSponsorIntroKey = 'khang_skip_sponsor_intro';
  static const String _kAutoplayRadioKey = 'khang_autoplay_radio';
  static const String _kDynamicPlayerBgKey = 'khang_dynamic_player_bg';
  static const String _kBackupStreamKey = 'khang_backup_stream_enabled';
  static const String _kLowEndModeKey = 'khang_low_end_mode_v1';
  static const String _kLikedSongsKey = 'khang_liked_songs';
  static const String _kPlaylistsKey = 'khang_custom_playlists';
  static const String _kHistoryKey = 'khang_history';
  static const String _kPlayRecordsKey = 'khang_play_records';
  static const String _kResumePlaybackKey = 'khang_resume_playback_v1';
  static const String _kPodcastSpeedKey = 'khang_podcast_speed_v1';
  static const List<double> playbackSpeedPresets = [
    0.75,
    1.0,
    1.25,
    1.5,
    1.75,
    2.0,
  ];

  static bool isPodcastTrack(Track? track) {
    if (track == null) return false;
    final g = (track.genre ?? '').trim().toLowerCase();
    final a = track.album.trim().toLowerCase();
    return g == 'podcast' || a == 'podcast';
  }
  static const String _kFollowedArtistsKey = 'khang_followed_artists';
  static const String _kSettingsUpdatedAtKey = 'khang_settings_updated_at';
  static const String _kLegalConsentAcceptedKey = 'khang_legal_consent_accepted';
  static const String _kLegalConsentVersionKey = 'khang_legal_consent_version';
  static const String _kLegalConsentTimestampKey =
      'khang_legal_consent_timestamp';

  bool _isLightTheme = false;
  String _languageCode = 'vi';
  bool _crossfadeEnabled = true;
  int _crossfadeDuration = 4;
  bool _normalizeVolume = false;
  bool _skipSponsorIntroEnabled = true;
  bool _autoplayRadioEnabled = true;
  bool _dynamicPlayerBgEnabled = true;
  bool _backupStreamEnabled = true;
  bool _lowEndMode = false;
  int _settingsUpdatedAt = 0;
  bool _legalConsentAccepted = false;
  String? _legalConsentVersion;
  int? _legalConsentTimestampMs;

  String? _userAvatarPath;

  String _searchCategory = 'music';
  List<Track> _searchPodcasts = [];

  AuthUserProfile? _authUser;
  CloudSyncStatus _syncStatus = CloudSyncStatus.idle;
  StreamSubscription<AuthState>? _authSub;
  final List<StreamSubscription<dynamic>> _playerSubs = [];

  List<Playlist> _homeShelves = [];
  List<Playlist> _madeForYouShelves = [];
  List<Track> _recommendedTracks = [];
  List<AlbumSummary> _homeAlbums = [];
  bool _homeCacheFresh = false;
  bool _isLoadingHome = false;

  List<Track> _likedSongs = [];
  List<Playlist> _customPlaylists = [];
  List<Track> _history = [];
  List<PlayHistoryRecord> _playRecords = [];
  List<FollowedArtist> _followedArtists = [];
  List<Track> _searchedPlayedTracks = [];

  String _searchQuery = '';
  List<String> _autocompleteSuggestions = [];
  List<Track> _searchTracks = [];
  List<Track> _soundCloudResults = [];
  List<ArtistSearchResult> _searchArtists = [];
  List<AlbumSummary> _searchAlbums = [];
  List<Playlist> _searchPlaylists = [];
  bool _isSearching = false;
  Timer? _searchDebounce;
  int _searchRequestSeq = 0;
  final Map<
      String,
      ({
        DateTime ts,
        List<Track> tracks,
        List<Track> soundCloud,
        List<ArtistSearchResult> artists,
        List<AlbumSummary> albums,
        List<Playlist> playlists,
      })> _searchCache = {};

  List<DownloadRecord> _downloads = [];
  List<OfflineAlbumRecord> _offlineAlbums = [];
  final Map<String, ({int completed, int total})> _albumDownloadProgress = {};
  final Map<String, int> _downloadProgress = {};
  final StreamController<({String trackId, int? percent})>
      _downloadProgressController =
      StreamController<({String trackId, int? percent})>.broadcast();

  Track? _currentTrack;
  List<Track> _queue = [];
  int _hardwareQueuePrefetchGen = 0;
  bool _isAppInBackground = false;
  bool _isPlaying = false;
  bool _isBuffering = false;
  bool _isLoadingStream = false;
  int _playRequestId = 0;
  int _playbackSessionId = 0;
  CancelToken? _activeResolveCancelToken;
  String? _lastResolvedTrackId;
  String? _lastResolvedM3u8Url;
  Map<String, String>? _lastResolvedM3u8Headers;
  Timer? _rapidSwitchDebounce;
  Completer<void>? _rapidSwitchCompleter;
  DateTime _lastManualSwitchAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _trackTransitionDirection = 1;
  int _trackTransitionDurationMs = 1150;
  Track? _bannerTargetTrack;
  int _bannerTransitionDurationMs = 1150;
  bool _bannerTransitionTriggered = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  int _resolvedStreamDurationSec = 0;
  bool _isShuffle = false;
  RepeatMode _repeatMode = RepeatMode.off;
  String? _queuedShuffleNextId;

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
  final Map<String, int> _retryStageByTrackId = {};
  int? _recoveringRequestId;
  List<SponsorSegment> _activeSponsorSegments = const [];
  final Set<int> _skippedSegmentHashes = {};
  bool _autoCrossfadeTriggered = false;
  bool _prebufferTriggeredForCurrentTrack = false;
  String? _standbyPreloadingTrackId;
  Future<bool>? _standbyPreloadFuture;
  String? _hardwareQueuePrefetchKey;
  bool _applyingRemote = false;
  bool _isLoadingRadioQueue = false;
  bool _disposed = false;
  final Set<String> _sessionPlayedIds = {};
  final Set<String> _currentCycleIds = {};
  final Set<String> _currentCycleTitles = {};
  final Set<String> _dismissedTrackIds = {};
  final Set<String> _dismissedTitles = {};
  List<LyricsSourceConfig> _lyricsSources =
      List<LyricsSourceConfig>.from(LyricsService.defaultSources);
  final SleepTimerService _sleepTimer = SleepTimerService();
  final ConnectivityService _connectivity = ConnectivityService();
  StreamSubscription<bool>? _connectivitySub;
  double _playbackSpeed = 1.0;
  double _podcastPlaybackSpeed = 1.0;

  Duration _pendingResumePosition = Duration.zero;
  bool _isRestoredPausedTrack = false;
  int _lastResumeSavedAtMs = 0;

  List<PodcastContinueEntry> _podcastContinueEntries = [];
  int _lastPodcastSavedAtMs = 0;
  Timer? _jamHeartbeatTimer;
  bool _applyingRemoteJamSync = false;
  bool? _latestJamHostIsPlaying;
  JamSyncPayload? _pendingJamSync;
  String? _jamLoadingTrackId;
  bool _lastJamIsHost = false;
  bool _lastJamIsGuest = false;

  bool get isJamGuestLocked => KhangJamService.instance.isGuest;

  bool _blockIfJamGuest() {
    if (KhangJamService.instance.isGuest) {
      showNotice('Chỉ Host mới có quyền phát nhạc & tua trong Phòng Jam');
      return true;
    }
    return false;
  }

  static String encodeResumeSnapshot({
    required Track track,
    required List<Track> queue,
    required Duration position,
    int? savedAtMs,
  }) {
    return jsonEncode({
      'track': track.toJson(),
      'queue': queue.take(30).map((t) => t.toJson()).toList(),
      'positionMs': position.inMilliseconds.clamp(0, 86400000),
      'savedAtMs': savedAtMs ?? DateTime.now().millisecondsSinceEpoch,
    });
  }

  static ({Track track, List<Track> queue, Duration position})?
      decodeResumeSnapshot(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return null;
      final trackRaw = map['track'];
      if (trackRaw is! Map) return null;
      final track = Track.fromJson(Map<String, dynamic>.from(trackRaw));
      if (track.id.isEmpty) return null;
      final qRaw = map['queue'];
      final queue = qRaw is List
          ? qRaw
              .whereType<Map>()
              .map((e) => Track.fromJson(Map<String, dynamic>.from(e)))
              .where((t) => t.id.isNotEmpty)
              .take(30)
              .toList()
          : <Track>[track];
      final posMs = (map['positionMs'] is num)
          ? (map['positionMs'] as num).toInt().clamp(0, 86400000)
          : 0;
      return (
        track: track,
        queue: queue.isEmpty ? <Track>[track] : queue,
        position: Duration(milliseconds: posMs),
      );
    } catch (_) {
      return null;
    }
  }

  AppState({required this.audioHandler}) {
    audioHandler.resolveOfflineArtworkPath = (trackId) {
      for (final d in _downloads) {
        if (d.track.id == trackId &&
            d.artworkPath != null &&
            d.artworkPath!.isNotEmpty) {
          return d.artworkPath;
        }
      }
      return null;
    };
    _hydrateHomeFromHiveSync();
    _bindAudioStreams();
    _bindSleepTimer();
    _setupJamCallbacks();
    _connectivitySub = _connectivity.offlineStream.listen((_) {
      notifyListeners();
    });
    unawaited(_connectivity.checkNow());
  }

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  bool get isLightTheme => _isLightTheme;
  String get languageCode => _languageCode;
  bool get crossfadeEnabled => _crossfadeEnabled;
  int get crossfadeDuration => _crossfadeDuration;
  bool get normalizeVolume => _normalizeVolume;
  bool get skipSponsorIntroEnabled => _skipSponsorIntroEnabled;
  bool get autoplayRadioEnabled => _autoplayRadioEnabled;
  bool get dynamicPlayerBgEnabled => _dynamicPlayerBgEnabled;
  bool get backupStreamEnabled => _backupStreamEnabled;
  bool get lowEndMode => _lowEndMode;
  bool get isOffline => _connectivity.isOffline;
  double get playbackSpeed => _playbackSpeed;
  double get podcastPlaybackSpeed => _podcastPlaybackSpeed;
  DspConfig get dspConfig => DspService.instance.config;
  List<LyricsSourceConfig> get lyricsSources => List.unmodifiable(_lyricsSources);
  String? get userAvatarPath => _userAvatarPath;
  String get searchCategory => _searchCategory;
  List<Track> get searchPodcasts => _searchPodcasts;
  bool get isLoadingRadioQueue => _isLoadingRadioQueue;
  SleepTimerState get sleepTimerState => _sleepTimer.state;
  AuthUserProfile? get authUser => _authUser;
  CloudSyncStatus get syncStatus => _syncStatus;
  bool get hasAcceptedLegalConsent =>
      _legalConsentAccepted && _legalConsentVersion == kLegalConsentVersion;
  String? get legalConsentVersion => _legalConsentVersion;
  int? get legalConsentTimestampMs => _legalConsentTimestampMs;

  List<Playlist> get homeShelves => _homeShelves;
  List<Playlist> get madeForYouShelves => _madeForYouShelves;
  List<Track> get recommendedTracks => _recommendedTracks;
  List<AlbumSummary> get homeAlbums => _homeAlbums;
  bool get isLoadingHome => _isLoadingHome;

  List<Track> get likedSongs => _likedSongs;
  Set<String> get likedTrackIds => _likedSongs.map((t) => t.id).toSet();
  List<Playlist> get customPlaylists => _customPlaylists;
  List<Track> get history => _history;
  List<PlayHistoryRecord> get playRecords => _playRecords;
  WrappedSummary get wrappedSummary => computeWrappedSummary(
        records: _playRecords,
        history: _history,
        likedSongs: _likedSongs,
        isEn: _languageCode == 'en',
      );
  List<FollowedArtist> get followedArtists => _followedArtists;
  List<Track> get searchedPlayedTracks => _searchedPlayedTracks;

  String get searchQuery => _searchQuery;
  List<String> get autocompleteSuggestions => _autocompleteSuggestions;
  List<Track> get searchTracks => _searchTracks;
  List<Track> get soundCloudResults => _soundCloudResults;
  List<ArtistSearchResult> get searchArtists => _searchArtists;
  List<AlbumSummary> get searchAlbums => _searchAlbums;
  List<Playlist> get searchPlaylists => _searchPlaylists;
  bool get isSearching => _isSearching;

  List<DownloadRecord> get downloads => _downloads;
  List<OfflineAlbumRecord> get offlineAlbums => _offlineAlbums;
  ({int completed, int total})? albumDownloadProgress(String albumId) =>
      _albumDownloadProgress[albumId];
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
  bool get isBuffering => _isBuffering;
  bool get isLoadingStream => _isLoadingStream;
  int get trackTransitionDirection => _trackTransitionDirection;
  int get trackTransitionDurationMs => _trackTransitionDurationMs;
  Track? get bannerTrack => _bannerTargetTrack ?? _currentTrack;
  int get bannerTransitionDurationMs => _bannerTargetTrack != null
      ? _bannerTransitionDurationMs
      : _trackTransitionDurationMs;
  bool get isBannerCrossfadeSynced => _bannerTargetTrack != null;
  Duration get position => _position;
  Duration get duration => _duration;
  int get expectedDurationSeconds => _resolvedStreamDurationSec > 0
      ? _resolvedStreamDurationSec
      : (_currentTrack?.duration ?? 0);
  bool get isShuffle => _isShuffle;
  RepeatMode get repeatMode => _repeatMode;

  LyricsResult get currentLyrics => _currentLyrics;
  bool get isLoadingLyrics => _isLoadingLyrics;
  List<PodcastContinueEntry> get podcastContinueEntries =>
      List.unmodifiable(_podcastContinueEntries);
  List<Color> get meshColors => _meshColors;
  Color get dominantArtworkColor => _meshColors.first;
  String? get statusNotice => _statusNotice;

  Track? _resolveShuffleNextTrack() {
    if (!_isShuffle || _queue.length <= 1 || _currentTrack == null) {
      _queuedShuffleNextId = null;
      return null;
    }
    final curId = _currentTrack!.id;
    if (_queuedShuffleNextId != null && _queuedShuffleNextId != curId) {
      final existingIdx = _queue.indexWhere((t) => t.id == _queuedShuffleNextId);
      if (existingIdx >= 0) {
        return _queue[existingIdx];
      }
    }
    final candidates = _queue.where((t) => t.id != curId).toList();
    if (candidates.isEmpty) {
      _queuedShuffleNextId = null;
      return null;
    }
    final picked = candidates[Random().nextInt(candidates.length)];
    _queuedShuffleNextId = picked.id;
    return picked;
  }

  Track? get nextTrack {
    if (_queue.isEmpty || _currentTrack == null) return null;
    if (_isShuffle && _queue.length > 1) {
      return _resolveShuffleNextTrack();
    }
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
    if (cached.albums.isNotEmpty) {
      _homeAlbums = cached.albums;
    }
    _homeCacheFresh = cached.isFresh;
    _searchedPlayedTracks = HiveCacheService.getSearchedPlayedTracksSync();
  }

  void _bindSleepTimer() {
    _sleepTimer.onStateChanged = (_) => notifyListeners();
    _sleepTimer.onStartGentleFadeOut = () {
      unawaited(
        audioHandler.gentleFadeOutAndPause(
          duration: const Duration(seconds: 5),
          restoreVolume: _normalizeVolume ? 0.85 : 1.0,
          onCompleted: () {
            unawaited(audioHandler.setNativeLoopMode(_repeatMode));
            showNotice('Đã tạm dừng nhạc theo hẹn giờ đi ngủ');
          },
        ),
      );
    };
    _sleepTimer.onCancelGentleFadeOut = () {
      audioHandler.cancelSleepFade(
        restoreVolume: _normalizeVolume ? 0.85 : 1.0,
      );
    };
    _sleepTimer.onTimerCompleted = () {
      unawaited(
        audioHandler.pause().then((_) {
          audioHandler.cancelSleepFade(
            restoreVolume: _normalizeVolume ? 0.85 : 1.0,
          );
        }),
      );
      unawaited(audioHandler.setNativeLoopMode(_repeatMode));
      showNotice('Đã tạm dừng nhạc theo hẹn giờ đi ngủ');
    };
  }

  void startSleepTimerMinutes(int minutes) {
    HapticFeedback.lightImpact();
    _sleepTimer.startMinutes(minutes);
    unawaited(audioHandler.setNativeLoopMode(_repeatMode));
    showNotice('Đã đặt hẹn giờ đi ngủ: $minutes phút');
  }

  void startSleepTimerEndOfTrack() {
    HapticFeedback.lightImpact();
    _sleepTimer.startEndOfTrack();
    unawaited(audioHandler.setNativeLoopMode(RepeatMode.off));
    showNotice('Sẽ dừng nhạc khi hết bài hát hiện tại');
  }

  void addSleepTimerMinutes(int extraMinutes) {
    HapticFeedback.lightImpact();
    _sleepTimer.addMinutes(extraMinutes);
    showNotice('Đã gia hạn thêm $extraMinutes phút');
  }

  void cancelSleepTimer() {
    HapticFeedback.lightImpact();
    _sleepTimer.cancel();
    unawaited(audioHandler.setNativeLoopMode(_repeatMode));
    showNotice('Đã hủy hẹn giờ đi ngủ');
  }

  void setAutoplayRadioEnabled(bool enabled) {
    HapticFeedback.selectionClick();
    _autoplayRadioEnabled = enabled;
    notifyListeners();
    unawaited(_persistLocalLibrary());
    if (enabled && _currentTrack != null) {
      unawaited(_ensureInfiniteQueue(_currentTrack!));
    }
  }

  void _bindAudioStreams() {
    audioHandler.onSkipNextCallback = () => skipNext();
    audioHandler.onSkipPreviousCallback = () => skipPrevious();
    audioHandler.onTrackCompletedCallback = () => _handleTrackCompleted();
    audioHandler.onNativeQueueAdvancedCallback =
        (track) => _handleNativeQueueAdvanced(track);
    audioHandler.onPlaybackFailureCallback =
        (track, reason, {resumePosition}) => unawaited(
              _handlePlaybackFailure(
                track,
                reason,
                resumePosition: resumePosition,
              ),
            );

    _playerSubs.add(
      audioHandler.playingStream.listen((playing) {
        if (playing &&
            KhangJamService.instance.isGuest &&
            _latestJamHostIsPlaying == false) {
          unawaited(audioHandler.pause());
          if (_isPlaying) {
            _isPlaying = false;
            notifyListeners();
          }
          return;
        }
        if (_isPlaying != playing) {
          _isPlaying = playing;
          notifyListeners();
          if (!_applyingRemoteJamSync && KhangJamService.instance.isHost) {
            unawaited(_broadcastJamHostSync(isPlayingOverride: playing));
          }
        }
      }),
    );

    _playerSubs.add(
      audioHandler.bufferingStream.listen((buffering) {
        if (_isBuffering != buffering) {
          _isBuffering = buffering;
          notifyListeners();
        }
      }),
    );

    _playerSubs.add(
      audioHandler.positionStream.listen((pos) {
        _sleepTimer.checkCountdown();
        _position = pos;
        if (pos > Duration.zero) {
          bool changed = false;
          if (_isBuffering) {
            _isBuffering = false;
            changed = true;
          }
          if (!_isPlaying &&
              audioHandler.isPlaying &&
              !(KhangJamService.instance.isGuest &&
                  _latestJamHostIsPlaying == false)) {
            _isPlaying = true;
            changed = true;
          }
          if (changed) notifyListeners();
        }
        _checkSponsorAndAutoCrossfade(pos);
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if (_isPlaying &&
            _currentTrack != null &&
            nowMs - _lastResumeSavedAtMs >= 5000) {
          _lastResumeSavedAtMs = nowMs;
          unawaited(_persistResumeSnapshot());
        }
        _savePodcastProgressIfNeeded(pos, nowMs);
      }),
    );

    _playerSubs.add(
      audioHandler.durationStream.listen((dur) {
        final sanitized = KhangAudioHandler.sanitizeDuration(
          dur,
          expectedSec: expectedDurationSeconds,
        );
        if (sanitized != _duration) {
          _duration = sanitized;
        }
      }),
    );
  }

  Future<void> initLocalLibrary() async {
    await _loadLocalState();
    _downloads = await OfflineDownloadService.loadDownloads();
    _offlineAlbums = HiveCacheService.getOfflineAlbumsSync();
    _podcastContinueEntries = HiveCacheService.getPodcastContinueEntries();
    notifyListeners();
    _warmTopHomeTracks();
  }

  void _setupJamCallbacks() {
    final jam = KhangJamService.instance;
    jam.addListener(_onJamStateChanged);
    jam.onSyncRequested = () {
      if (jam.isHost) {
        unawaited(_broadcastJamHostSync());
      }
    };
    jam.onHostSyncReceived = (payload) {
      unawaited(_handleJamHostSync(payload));
    };
    jam.onQueueAddReceived = (track, sender) {
      final wasRemote = _applyingRemoteJamSync;
      _applyingRemoteJamSync = true;
      try {
        addToQueue(track, showDefaultNotice: false);
      } finally {
        _applyingRemoteJamSync = wasRemote;
      }
      showNotice('$sender đã thêm "${track.title}" vào hàng đợi Jam');
      if (jam.isHost) {
        unawaited(_broadcastJamHostSync());
      }
    };
    jam.onQueueRemoveReceived = (trackId, sender) {
      final cid = canonicalJamTrackId(trackId);
      final curCid = canonicalJamTrackId(_currentTrack?.id ?? '');
      if (cid.isEmpty || cid == curCid) return;
      final before = _queue.length;
      _queue = _queue.where((t) => canonicalJamTrackId(t.id) != cid).toList();
      if (_queue.length != before) {
        if (_queuedShuffleNextId != null &&
            canonicalJamTrackId(_queuedShuffleNextId!) == cid) {
          _queuedShuffleNextId = null;
        }
        notifyListeners();
        showNotice('$sender đã xóa 1 bài khỏi hàng đợi Jam');
        if (jam.isHost) {
          unawaited(_broadcastJamHostSync());
        }
      }
    };
    _onJamStateChanged();
  }

  void _onJamStateChanged() {
    if (_disposed) return;
    final jam = KhangJamService.instance;
    final nowHost = jam.isHost;
    final nowGuest = jam.isGuest;
    if (!nowGuest) {
      _latestJamHostIsPlaying = null;
      _pendingJamSync = null;
    }
    if (nowHost != _lastJamIsHost) {
      _lastJamIsHost = nowHost;
      _jamHeartbeatTimer?.cancel();
      _jamHeartbeatTimer = null;
      if (nowHost) {
        unawaited(_broadcastJamHostSync());
        _jamHeartbeatTimer = Timer.periodic(
          const Duration(seconds: 6),
          (_) {
            if (!_disposed && KhangJamService.instance.isHost) {
              unawaited(_broadcastJamHostSync());
            }
          },
        );
      }
    }
    if (nowGuest != _lastJamIsGuest) {
      _lastJamIsGuest = nowGuest;
      notifyListeners();
    }
  }

  Future<void> _broadcastJamHostSync({
    Track? trackOverride,
    Duration? posOverride,
    bool? isPlayingOverride,
  }) async {
    final jam = KhangJamService.instance;
    if (!jam.isHost) return;
    final track = trackOverride ?? _currentTrack;
    final pos = posOverride ?? _position;
    final playing = isPlayingOverride ?? _isPlaying;
    final upcoming = track == null
        ? _queue.take(25).toList()
        : _queue
            .where((t) =>
                canonicalJamTrackId(t.id) != canonicalJamTrackId(track.id))
            .take(25)
            .toList();
    await jam.broadcastHostSync(
      track: track,
      positionSeconds: pos.inMilliseconds / 1000.0,
      isPlaying: playing,
      queue: upcoming,
    );
  }

  Future<void> _handleJamHostSync(JamSyncPayload payload) async {
    final jam = KhangJamService.instance;
    if (!jam.isGuest || _disposed) return;

    // Always capture the latest host play/pause intent immediately and never drop a pause.
    _latestJamHostIsPlaying = payload.isPlaying;
    _pendingJamSync = payload;
    if (!payload.isPlaying) {
      unawaited(audioHandler.pause());
      if (_isPlaying) {
        _isPlaying = false;
        notifyListeners();
      }
    }

    if (_applyingRemoteJamSync) return;
    _applyingRemoteJamSync = true;
    try {
      while (_pendingJamSync != null && !_disposed && jam.isGuest) {
        final nextPayload = _pendingJamSync!;
        _pendingJamSync = null;
        await _applySingleJamHostSync(nextPayload);
      }
    } finally {
      _applyingRemoteJamSync = false;
    }
  }

  void _mergeQueueFromJamHost(Track? hostCurrent, List<Track> hostUpcoming) {
    final desired = <Track>[];
    final seen = <String>{};
    if (hostCurrent != null) {
      final cid = canonicalJamTrackId(hostCurrent.id);
      if (seen.add(cid)) desired.add(hostCurrent);
    } else if (_currentTrack != null) {
      final cid = canonicalJamTrackId(_currentTrack!.id);
      if (seen.add(cid)) desired.add(_currentTrack!);
    }
    for (final t in hostUpcoming) {
      final cid = canonicalJamTrackId(t.id);
      if (seen.add(cid)) desired.add(t);
    }
    final currentKey = _queue.map((t) => canonicalJamTrackId(t.id)).join('|');
    final desiredKey = desired.map((t) => canonicalJamTrackId(t.id)).join('|');
    if (desired.isNotEmpty && currentKey != desiredKey) {
      _queue = desired;
      notifyListeners();
    }
  }

  Future<void> _applySingleJamHostSync(JamSyncPayload payload) async {
    final jam = KhangJamService.instance;
    if (!jam.isGuest || _disposed) return;
    final expectedSec = computeGuestExpectedPositionSeconds(
      payload,
      DateTime.now().millisecondsSinceEpoch,
    );
    final targetTrack = payload.track;

    if (payload.queue != null) {
      _mergeQueueFromJamHost(targetTrack, payload.queue!);
    }

    if (targetTrack == null) {
      _latestJamHostIsPlaying = false;
      await audioHandler.pause();
      if (_isPlaying) {
        _isPlaying = false;
        notifyListeners();
      }
      return;
    }

    final targetCid = canonicalJamTrackId(targetTrack.id);
    final localCid = canonicalJamTrackId(_currentTrack?.id ?? '');

    if (targetCid != localCid) {
      if (_jamLoadingTrackId == targetCid && _isLoadingStream) {
        if (_latestJamHostIsPlaying == false) {
          await audioHandler.pause();
        }
        return;
      }
      _jamLoadingTrackId = targetCid;
      try {
        await _playTrackInternal(
          targetTrack,
          contextQueue: _queue.isNotEmpty ? _queue : [targetTrack],
          isManualSwitch: false,
          initialPosition: Duration(milliseconds: (expectedSec * 1000).round()),
        );
        if (_disposed || !jam.isGuest) return;
        if (_pendingJamSync != null) {
          if (_latestJamHostIsPlaying == false) {
            await audioHandler.pause();
          }
          return;
        }
        if (canonicalJamTrackId(_currentTrack?.id ?? '') != targetCid) return;
        if (_latestJamHostIsPlaying == false || !payload.isPlaying) {
          await audioHandler.pause();
          if (_isPlaying) {
            _isPlaying = false;
            notifyListeners();
          }
        } else {
          final postExpectedSec = computeGuestExpectedPositionSeconds(
            payload,
            DateTime.now().millisecondsSinceEpoch,
          );
          final localSec = _position.inMilliseconds / 1000.0;
          if (shouldGuestSeek(localSec, postExpectedSec, thresholdSeconds: 1.0)) {
            await audioHandler.seek(
              Duration(milliseconds: (postExpectedSec * 1000).round()),
            );
          }
        }
      } finally {
        if (_jamLoadingTrackId == targetCid) {
          _jamLoadingTrackId = null;
        }
      }
      return;
    }

    // Same track: pause must execute unconditionally even while stream is resolving.
    if (!payload.isPlaying || _latestJamHostIsPlaying == false) {
      await audioHandler.pause();
      if (_isPlaying) {
        _isPlaying = false;
        notifyListeners();
      }
      if (!_isLoadingStream) {
        final localSec = _position.inMilliseconds / 1000.0;
        if (shouldGuestSeek(localSec, expectedSec, thresholdSeconds: 1.0)) {
          await audioHandler.seek(
            Duration(milliseconds: (expectedSec * 1000).round()),
          );
        }
      }
      return;
    }

    // Same track, Host playing: never disturb an active stream resolve.
    if (_isLoadingStream) return;
    if (!_isPlaying) {
      await audioHandler.play();
    }
    final localSec = _position.inMilliseconds / 1000.0;
    if (shouldGuestSeek(localSec, expectedSec, thresholdSeconds: 1.0)) {
      await audioHandler.seek(
        Duration(milliseconds: (expectedSec * 1000).round()),
      );
    }
  }

  void _savePodcastProgressIfNeeded(Duration pos, int nowMs) {
    final track = _currentTrack;
    if (!_isPlaying || track == null || !isPodcastTrack(track)) return;
    if (nowMs - _lastPodcastSavedAtMs < 5000) return;

    final posSec = pos.inSeconds;
    final totalSec = _duration.inSeconds > 0 ? _duration.inSeconds : track.duration;
    if (posSec <= 5 || totalSec <= 30) return;
    _lastPodcastSavedAtMs = nowMs;

    if (posSec >= totalSec - 15) {
      unawaited(removePodcastContinue(track.id));
      return;
    }

    final entry = PodcastContinueEntry(
      track: track,
      positionSeconds: posSec,
      durationSeconds: totalSec,
      updatedAt: nowMs,
    );
    final next = [
      entry,
      ..._podcastContinueEntries.where((e) => e.track.id != track.id),
    ].take(12).toList();
    _podcastContinueEntries = next;
    notifyListeners();
    unawaited(HiveCacheService.savePodcastContinueEntries(next));
  }

  Future<void> removePodcastContinue(String trackId) async {
    final next = _podcastContinueEntries
        .where((e) => e.track.id != trackId)
        .toList();
    if (next.length == _podcastContinueEntries.length) return;
    _podcastContinueEntries = next;
    notifyListeners();
    await HiveCacheService.savePodcastContinueEntries(next);
  }

  void initCloudAuth() {
    _initAuthListener();
  }

  void _warmTopHomeTracks() {}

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
    await DspService.instance.loadSavedConfig();
    unawaited(DspService.instance.applyToCurrentSession());
    _lyricsSources = await LyricsService.loadSources();
    unawaited(RustCoreBridge.instance.ensureStarted().then((ok) {
      if (ok) {
        unawaited(
          RustMusicEngine.instance.setBackupStreamEnabled(_backupStreamEnabled),
        );
      }
    }));
    final prefs = await SharedPreferences.getInstance();
    _isLightTheme = prefs.getString(_kThemeKey) == 'light';
    final savedLang = prefs.getString(_kLanguageCodeKey);
    _languageCode = savedLang == 'en' ? 'en' : 'vi';
    AppStrings.lang = _languageCode;
    _crossfadeEnabled = prefs.getBool(_kCrossfadeEnabledKey) ?? true;
    final savedDur = prefs.getInt(_kCrossfadeDurationKey) ?? 4;
    _crossfadeDuration = savedDur.clamp(0, 12);
    if (_crossfadeDuration == 0) _crossfadeEnabled = false;
    audioHandler.setCrossfadeEnabled(_crossfadeEnabled && _crossfadeDuration > 0);
    _normalizeVolume = prefs.getBool(_kNormalizeVolumeKey) ?? false;
    _skipSponsorIntroEnabled = prefs.getBool(_kSkipSponsorIntroKey) ?? true;
    _autoplayRadioEnabled = prefs.getBool(_kAutoplayRadioKey) ?? true;
    _dynamicPlayerBgEnabled = prefs.getBool(_kDynamicPlayerBgKey) ?? true;
    _backupStreamEnabled = prefs.getBool(_kBackupStreamKey) ?? true;
    _lowEndMode = prefs.getBool(_kLowEndModeKey) ?? false;
    _podcastPlaybackSpeed =
        (prefs.getDouble(_kPodcastSpeedKey) ?? 1.0).clamp(0.5, 2.0);
    _applyLowEndTuning(_lowEndMode);
    _settingsUpdatedAt = prefs.getInt(_kSettingsUpdatedAtKey) ?? 0;
    _legalConsentAccepted = prefs.getBool(_kLegalConsentAcceptedKey) ?? false;
    _legalConsentVersion = prefs.getString(_kLegalConsentVersionKey);
    _legalConsentTimestampMs = prefs.getInt(_kLegalConsentTimestampKey);
    _userAvatarPath = HiveCacheService.getUserAvatarPathSync();

    _likedSongs = _decodeTrackList(prefs.getString(_kLikedSongsKey));
    _history = _decodeTrackList(prefs.getString(_kHistoryKey));
    _customPlaylists = _decodePlaylistList(prefs.getString(_kPlaylistsKey));
    _followedArtists = _decodeArtistList(prefs.getString(_kFollowedArtistsKey));
    _playRecords = _decodePlayRecords(prefs.getString(_kPlayRecordsKey));
    if (_currentTrack == null) {
      final restored =
          decodeResumeSnapshot(prefs.getString(_kResumePlaybackKey));
      if (restored != null) {
        _currentTrack = restored.track;
        _queue = restored.queue;
        _position = restored.position;
        _pendingResumePosition = restored.position;
        _isRestoredPausedTrack = true;
        _isPlaying = false;
        if (restored.track.duration > 0) {
          _duration = Duration(seconds: restored.track.duration);
        }
      }
    }
  }

  Future<void> _persistResumeSnapshot() async {
    final track = _currentTrack;
    if (track == null || track.id.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _kResumePlaybackKey,
        encodeResumeSnapshot(
          track: track,
          queue: _queue.isNotEmpty ? _queue : [track],
          position: _position,
        ),
      );
    } catch (_) {}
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
      prefs.setString(_kLanguageCodeKey, _languageCode),
      prefs.setBool(_kCrossfadeEnabledKey, _crossfadeEnabled),
      prefs.setInt(_kCrossfadeDurationKey, _crossfadeDuration),
      prefs.setBool(_kNormalizeVolumeKey, _normalizeVolume),
      prefs.setBool(_kSkipSponsorIntroKey, _skipSponsorIntroEnabled),
      prefs.setBool(_kAutoplayRadioKey, _autoplayRadioEnabled),
      prefs.setBool(_kDynamicPlayerBgKey, _dynamicPlayerBgEnabled),
      prefs.setBool(_kLowEndModeKey, _lowEndMode),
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
        jsonEncode(
          _playRecords.take(maxPlayRecords).map((r) => r.toJson()).toList(),
        ),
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
    audioHandler.setCrossfadeEnabled(_crossfadeEnabled && _crossfadeDuration > 0);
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
      final results = await Future.wait<dynamic>([
        SupabaseSyncService.fetchCloudLibrary(uid),
        SupabaseSyncService.fetchCloudPlayHistory(uid),
      ]);
      final cloud = results[0] as CloudLibraryPayload?;
      final cloudPlayHistory = results[1] as List<PlayHistoryRecord>;
      if (cloudPlayHistory.isNotEmpty) {
        _playRecords = SupabaseSyncService.mergePlayHistoryRecords(
          _playRecords,
          cloudPlayHistory,
          cap: maxPlayRecords,
        );
      }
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
    SupabaseSyncService.unsubscribeFromUserLibrary();
    SupabaseSyncService.cancelScheduledCloudSync();
    if (sb != null) {
      try {
        await sb.auth.signOut();
      } catch (_) {}
    }
    _authUser = null;
    _syncStatus = CloudSyncStatus.idle;
    notifyListeners();
    showNotice(tr('Đã đăng xuất tài khoản.', 'Signed out.'));
  }

  @visibleForTesting
  void setAuthUserForTest(AuthUserProfile? user) {
    _authUser = user;
    notifyListeners();
  }

  @visibleForTesting
  void setPlayRecordsForTest(List<PlayHistoryRecord> records) {
    _playRecords = records.take(maxPlayRecords).toList();
    notifyListeners();
  }

  Future<void> loadLegalConsentState() async {
    final prefs = await SharedPreferences.getInstance();
    _legalConsentAccepted = prefs.getBool(_kLegalConsentAcceptedKey) ?? false;
    _legalConsentVersion = prefs.getString(_kLegalConsentVersionKey);
    _legalConsentTimestampMs = prefs.getInt(_kLegalConsentTimestampKey);
    notifyListeners();
  }

  Future<void> acceptLegalConsent({String? version}) async {
    final resolvedVersion = version ?? kLegalConsentVersion;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _legalConsentAccepted = true;
    _legalConsentVersion = resolvedVersion;
    _legalConsentTimestampMs = nowMs;
    final prefs = await SharedPreferences.getInstance();
    await Future.wait([
      prefs.setBool(_kLegalConsentAcceptedKey, true),
      prefs.setString(_kLegalConsentVersionKey, resolvedVersion),
      prefs.setInt(_kLegalConsentTimestampKey, nowMs),
    ]);
    notifyListeners();
  }

  Future<void> clearLegalConsent() async {
    _legalConsentAccepted = false;
    _legalConsentVersion = null;
    _legalConsentTimestampMs = null;
    final prefs = await SharedPreferences.getInstance();
    await Future.wait([
      prefs.remove(_kLegalConsentAcceptedKey),
      prefs.remove(_kLegalConsentVersionKey),
      prefs.remove(_kLegalConsentTimestampKey),
    ]);
    notifyListeners();
  }

  Future<({bool cloudDeleted, String? warning})>
      withdrawConsentAndDeleteCloudData({
    Future<void> Function(String table, String userId)? deleteTableOverride,
  }) async {
    SupabaseSyncService.unsubscribeFromUserLibrary();
    SupabaseSyncService.cancelScheduledCloudSync();

    final uid = _authUser?.id;
    bool cloudDeleted = true;
    String? warning;

    if (uid != null && uid.isNotEmpty) {
      final res = await SupabaseSyncService.deleteUserCloudData(
        uid,
        deleteTableOverride: deleteTableOverride,
      );
      cloudDeleted = res.ok;
      if (!res.ok) {
        warning = res.error;
      }
    }

    await clearLegalConsent();

    final sb = SupabaseSyncService.client;
    if (sb != null) {
      try {
        await sb.auth.signOut();
      } catch (_) {}
    }

    _authUser = null;
    _syncStatus = CloudSyncStatus.idle;
    notifyListeners();

    if (cloudDeleted) {
      showNotice(
        tr(
          'Đã rút lại đồng ý và xóa dữ liệu đám mây (user_library & play_history).',
          'Consent withdrawn and cloud data deleted (user_library & play_history).',
        ),
      );
    } else {
      showNotice(
        tr(
          'Đã xóa trạng thái đồng ý và đăng xuất. Xóa dữ liệu đám mây chưa hoàn tất, hãy thử lại hoặc liên hệ $kPrivacySupportEmail.',
          'Local consent cleared and signed out. Cloud deletion incomplete; please retry or contact $kPrivacySupportEmail.',
        ),
      );
    }

    return (cloudDeleted: cloudDeleted, warning: warning);
  }

  Future<void> refreshHomeFeed({bool silent = false}) async {
    if (silent && _homeCacheFresh && _homeShelves.isNotEmpty) {
      return;
    }
    if (!silent && _homeShelves.isEmpty) {
      _isLoadingHome = true;
      notifyListeners();
    }
    try {
      final results = await Future.wait([
        MusicApiService.getHomeShelves(),
        MusicApiService.fetchNewOfficialAlbums(),
        MusicApiService.fetchNewVPopReleases(),
      ]);
      final shelves = results[0] as List<Playlist>;
      final albums = results[1] as List<AlbumSummary>;
      final newReleases = results[2] as List<Track>;
      final fallbackPool = shelves.expand((s) => s.tracks).toList();
      final recs = await RecommendationService.buildRecommendations(
        userId: _authUser?.id,
        localRecords: _playRecords,
        recentHistory: _history,
        likedSongs: _likedSongs,
        fallbackPool: fallbackPool,
      );
      final prioritized = <Track>[];
      final seenRecIds = <String>{};
      for (final t in newReleases) {
        if (MusicApiService.isTopCurrentVPopArtist(t) &&
            seenRecIds.add(t.id)) {
          prioritized.add(t);
          if (prioritized.length >= 4) break;
        }
      }
      for (final t in recs) {
        if (seenRecIds.add(t.id)) {
          prioritized.add(t);
        }
      }
      if (shelves.isNotEmpty) {
        _homeShelves = shelves;
      }
      if (prioritized.isNotEmpty) {
        _recommendedTracks = prioritized;
      }
      if (albums.isNotEmpty) {
        _homeAlbums = albums;
      }
      unawaited(
        RecommendationService.buildMadeForYouShelves(
          localRecords: _playRecords,
          recentHistory: _history,
          likedSongs: _likedSongs,
          fallbackPool: fallbackPool,
        ).then((mfy) {
          if (mfy.isNotEmpty) {
            _madeForYouShelves = mfy;
            notifyListeners();
          }
        }).catchError((_) {}),
      );
      _homeCacheFresh = true;
      await HiveCacheService.saveHomeFeedCache(
        shelves: _homeShelves,
        recommended: _recommendedTracks,
        albums: _homeAlbums,
      );
      unawaited(_prefetchTopHomeTracks());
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

  void setLanguage(String code) {
    final normalized = code == 'en' ? 'en' : 'vi';
    if (_languageCode == normalized) return;
    HapticFeedback.selectionClick();
    _languageCode = normalized;
    AppStrings.lang = normalized;
    notifyListeners();
    unawaited(_persistLocalLibrary());
  }

  void setCrossfadeEnabled(bool enabled) {
    HapticFeedback.selectionClick();
    _crossfadeEnabled = enabled;
    audioHandler.setCrossfadeEnabled(_crossfadeEnabled && _crossfadeDuration > 0);
    if (!enabled) {
      _bannerTransitionTriggered = false;
      _bannerTargetTrack = null;
    }
    _settingsUpdatedAt = DateTime.now().millisecondsSinceEpoch;
    notifyListeners();
    unawaited(_persistLocalLibrary());
    _triggerAutoCloudSync();
  }

  void setCrossfadeDuration(int seconds) {
    final clamped = seconds.clamp(0, 12);
    HapticFeedback.selectionClick();
    _crossfadeDuration = clamped;
    _crossfadeEnabled = clamped > 0;
    audioHandler.setCrossfadeEnabled(_crossfadeEnabled && _crossfadeDuration > 0);
    if (!_crossfadeEnabled) {
      _bannerTransitionTriggered = false;
      _bannerTargetTrack = null;
    }
    _settingsUpdatedAt = DateTime.now().millisecondsSinceEpoch;
    notifyListeners();
    unawaited(_persistLocalLibrary());
    _triggerAutoCloudSync();
  }

  void setDynamicPlayerBgEnabled(bool enabled) {
    HapticFeedback.selectionClick();
    _dynamicPlayerBgEnabled = enabled;
    notifyListeners();
    unawaited(_persistLocalLibrary());
  }

  void _applyLowEndTuning(bool enabled) {
    try {
      PaintingBinding.instance.imageCache.maximumSize = enabled ? 40 : 100;
      PaintingBinding.instance.imageCache.maximumSizeBytes =
          enabled ? 30 * 1024 * 1024 : 80 * 1024 * 1024;
    } catch (_) {}
  }

  void setLowEndMode(bool enabled) {
    HapticFeedback.selectionClick();
    _lowEndMode = enabled;
    _applyLowEndTuning(enabled);
    notifyListeners();
    unawaited(_persistLocalLibrary());
  }

  Future<void> _prefetchTopHomeTracks() async {
    final candidates = <Track>[
      ..._recommendedTracks.take(1),
      if (_recommendedTracks.isEmpty && _homeShelves.isNotEmpty)
        ..._homeShelves.first.tracks.take(1),
    ];
    for (final track in candidates.take(1)) {
      unawaited(RustMusicEngine.instance.preload(track));
    }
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

  Future<PlaylistImportResult> importPlaylistFromUrl(String rawUrl) async {
    final res = await PlaylistImportService.importFromUrl(rawUrl);
    if (!res.ok || res.tracks.isEmpty) return res;

    final sourcePrefix = (res.source ?? 'import').toLowerCase();
    final importId = 'pl-$sourcePrefix-${res.playlistId ?? DateTime.now().millisecondsSinceEpoch}';
    final existingIdx = _customPlaylists.indexWhere(
      (p) =>
          p.id == importId ||
          p.name.trim().toLowerCase() == (res.name ?? '').trim().toLowerCase(),
    );

    if (existingIdx >= 0) {
      final existing = _customPlaylists[existingIdx];
      final existingIds = existing.tracks.map((t) => t.id).toSet();
      final additions =
          res.tracks.where((t) => !existingIds.contains(t.id)).toList();
      final merged = [...existing.tracks, ...additions];
      final updatedPl = existing.copyWith(
        tracks: merged,
        artworkUrl: existing.artworkUrl ?? res.coverUrl,
      );
      final next = [..._customPlaylists];
      next[existingIdx] = updatedPl;
      _customPlaylists = next;
      notifyListeners();
      unawaited(_persistLocalLibrary());
      _triggerAutoCloudSync();
      return PlaylistImportResult(
        ok: true,
        source: res.source,
        playlistId: updatedPl.id,
        name: updatedPl.name,
        coverUrl: updatedPl.artworkUrl,
        tracks: merged,
        updated: true,
        addedCount: additions.length,
        totalCount: merged.length,
      );
    }

    final newPl = Playlist(
      id: importId,
      name: (res.name ?? 'Imported Playlist').trim(),
      description: 'Đã nhập từ ${(res.source ?? 'link').toUpperCase()}',
      owner: _authUser?.displayName ?? 'You',
      artworkUrl: (res.coverUrl != null && res.coverUrl!.isNotEmpty)
          ? res.coverUrl
          : res.tracks.first.artworkUrl,
      tracks: res.tracks,
      type: 'playlist',
    );
    _customPlaylists = [newPl, ..._customPlaylists];
    notifyListeners();
    unawaited(_persistLocalLibrary());
    _triggerAutoCloudSync();
    showNotice('Đã nhập "${newPl.name}" (${newPl.tracks.length} bài)');
    return PlaylistImportResult(
      ok: true,
      source: res.source,
      playlistId: newPl.id,
      name: newPl.name,
      coverUrl: newPl.artworkUrl,
      tracks: newPl.tracks,
      updated: false,
      addedCount: newPl.tracks.length,
      totalCount: newPl.tracks.length,
    );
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
      _searchAlbums = [];
      _searchPlaylists = [];
      _isSearching = false;
      notifyListeners();
      return;
    }
    _isSearching = true;
    notifyListeners();
    _searchDebounce = Timer(const Duration(milliseconds: 420), () {
      unawaited(_fetchAutocomplete(query));
      unawaited(performSearch(query));
    });
  }

  Future<void> _fetchAutocomplete(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    final list = await MusicApiService.fetchAutocompleteSuggestions(
      trimmed,
      localHistory: const [],
      likedSongs: _likedSongs,
      recentHistory: _history,
    );
    if (_searchQuery.trim() == trimmed) {
      _autocompleteSuggestions = list;
      notifyListeners();
    }
  }

  Future<void> setUserAvatarPath(String? path) async {
    _userAvatarPath = path;
    notifyListeners();
    await HiveCacheService.saveUserAvatarPath(path);
  }

  void setSearchCategory(String category) {
    if (_searchCategory == category) return;
    HapticFeedback.selectionClick();
    _searchCategory = category;
    notifyListeners();
    if (_searchQuery.trim().isNotEmpty) {
      unawaited(performSearch(_searchQuery));
    }
  }

  Future<void> performSearch(String query, {bool saveToHistory = false}) async {
    final trimmed = query.trim();
    final mySeq = ++_searchRequestSeq;
    if (trimmed.isEmpty) {
      _searchTracks = [];
      _soundCloudResults = [];
      _searchArtists = [];
      _searchAlbums = [];
      _searchPlaylists = [];
      _isSearching = false;
      notifyListeners();
      return;
    }

    _searchQuery = trimmed;
    final cacheKey = SearchMatcher.normalizeQuery(trimmed).lower.isNotEmpty
        ? SearchMatcher.normalizeQuery(trimmed).lower
        : trimmed.toLowerCase();

    if (_searchCategory != 'podcast') {
      final cached = _searchCache[cacheKey];
      if (cached != null &&
          DateTime.now().difference(cached.ts).inMinutes < 5) {
        _searchTracks = cached.tracks;
        _soundCloudResults = cached.soundCloud;
        _searchArtists = cached.artists;
        _searchAlbums = cached.albums;
        _searchPlaylists = cached.playlists;
        _isSearching = false;
        notifyListeners();
        return;
      }
    }

    _isSearching = true;
    notifyListeners();

    try {
      if (_searchCategory == 'podcast') {
        final podcasts = await MusicApiService.searchPodcasts(trimmed);
        if (_searchQuery.trim() == trimmed && mySeq == _searchRequestSeq) {
          _searchPodcasts = podcasts;
        }
      } else {
        List<Track> latestMainTracks = const [];
        List<Track> latestScTracks = const [];
        List<ArtistSearchResult> latestArtists = const [];
        List<AlbumSummary> latestAlbums = const [];
        List<Playlist> latestPlaylists = const [];

        void publish({bool done = false}) {
          if (_searchQuery.trim() != trimmed || mySeq != _searchRequestSeq) {
            return;
          }
          // Desktop 1:1 rule: trust Rust 3-tier Official Artist ranking verbatim.
          final rankedMain = latestMainTracks;
          final rankedSc = [...latestScTracks]..sort(
              (a, b) => SearchMatcher.scoreTrackRelevance(b, trimmed)
                  .compareTo(SearchMatcher.scoreTrackRelevance(a, trimmed)),
            );

          _searchTracks = rankedMain;
          _soundCloudResults = rankedSc;
          _searchArtists = latestArtists;
          _searchAlbums = latestAlbums;
          _searchPlaylists = latestPlaylists;
          _isSearching =
              done ? false : (rankedMain.isEmpty && rankedSc.isEmpty);
          notifyListeners();

          if (done && (rankedMain.isNotEmpty || rankedSc.isNotEmpty)) {
            if (_searchCache.length >= 30) {
              _searchCache.remove(_searchCache.keys.first);
            }
            _searchCache[cacheKey] = (
              ts: DateTime.now(),
              tracks: rankedMain,
              soundCloud: rankedSc,
              artists: latestArtists,
              albums: latestAlbums,
              playlists: latestPlaylists,
            );
          }
        }

        final pMain = MusicApiService.searchMusic(
          trimmed,
          preferredArtists: _buildPreferredArtists(),
        ).then((res) {
          latestMainTracks = res.tracks;
          latestArtists = res.artists;
          latestAlbums = res.albums;
          latestPlaylists = res.playlists;
          if (res.tracks.isNotEmpty) publish(done: false);
        }).catchError((_) {});

        final pSc = SoundCloudService.searchTracks(trimmed, limit: 20).then((sc) {
          latestScTracks = sc;
          if (sc.isNotEmpty) publish(done: false);
        }).catchError((_) {});

        await Future.wait([pMain, pSc]);
        publish(done: true);
        if (_searchTracks.isNotEmpty && mySeq == _searchRequestSeq) {
          unawaited(RustMusicEngine.instance.preload(_searchTracks.first));
        }
      }
    } finally {
      if (mySeq == _searchRequestSeq) {
        _isSearching = false;
        notifyListeners();
      }
    }
  }

  void removeSearchedPlayedTrack(String trackId) {
    _searchedPlayedTracks =
        _searchedPlayedTracks.where((t) => t.id != trackId).toList();
    notifyListeners();
    unawaited(
      HiveCacheService.saveSearchedPlayedTracks(_searchedPlayedTracks),
    );
  }

  void clearSearchedPlayedTracks() {
    _searchedPlayedTracks = [];
    notifyListeners();
    unawaited(HiveCacheService.saveSearchedPlayedTracks(const []));
  }

  void _recordSearchedPlayedTrack(Track track) {
    _searchedPlayedTracks = [
      track,
      ..._searchedPlayedTracks.where((t) => t.id != track.id),
    ].take(20).toList();
    unawaited(
      HiveCacheService.saveSearchedPlayedTracks(_searchedPlayedTracks),
    );
  }

  Future<void> playTrackFromSearch(Track track) async {
    _recordSearchedPlayedTrack(track);
    await playTrack(track, contextQueue: [track]);
  }

  Future<void> playFromSearch(Track track) => playTrackFromSearch(track);

  Future<void> loadMoreRadioTracks() async {
    final seed = _queue.isNotEmpty ? _queue.last : _currentTrack;
    if (seed == null) return;
    await _appendInfiniteRadioTracks(seed, targetCount: 18, force: true);
  }

  void _recordCycleTracks(List<Track> tracks) {
    for (final t in tracks) {
      addWithCap(_currentCycleIds, t.id);
      final norm = normalizeQueueTitle(t.title);
      if (norm.isNotEmpty) addWithCap(_currentCycleTitles, norm);
    }
  }

  Future<void> _ensureInfiniteQueue(Track seedTrack) async {
    if (!_autoplayRadioEnabled) return;
    final idx = _queue.indexWhere((t) => t.id == seedTrack.id);
    final remainingAfter = idx >= 0 ? (_queue.length - 1 - idx) : 0;
    // Replenish one track early so autoplay stays gapless without end-of-track stutter.
    if (remainingAfter > 1) return;
    await _appendInfiniteRadioTracks(seedTrack, targetCount: 18);
  }

  Future<void> _appendInfiniteRadioTracks(
    Track seedTrack, {
    int targetCount = 18,
    bool force = false,
  }) async {
    if (_isLoadingRadioQueue) return;
    if (!force && !_autoplayRadioEnabled) return;
    _isLoadingRadioQueue = true;
    notifyListeners();

    try {
      final excludeIdSet = <String>{
        seedTrack.id,
        ..._sessionPlayedIds,
        ..._dismissedTrackIds,
        ..._currentCycleIds,
        ..._queue.map((t) => t.id),
      };
      final excludeTitleSet = <String>{
        normalizeQueueTitle(seedTrack.title),
        ..._dismissedTitles,
        ..._currentCycleTitles,
        ..._history.take(20).map((t) => normalizeQueueTitle(t.title)),
        ..._queue.map((t) => normalizeQueueTitle(t.title)),
      }..remove('');

      final targetLang = detectTrackLanguage(
        title: seedTrack.title,
        artist: seedTrack.artist,
        album: seedTrack.album,
        genre: seedTrack.genre,
      );
      final currentArtist = primaryArtistKey(seedTrack.artist);
      final sameLangHistory = _history.where((h) =>
          detectTrackLanguage(
            title: h.title,
            artist: h.artist,
            album: h.album,
            genre: h.genre,
          ) ==
          targetLang);

      final tasteSeeds = <Map<String, String>>[];
      final seenArtists = <String>{currentArtist};
      tasteSeeds.add({'title': seedTrack.title, 'artist': seedTrack.artist});
      for (final h in sameLangHistory) {
        final aKey = primaryArtistKey(h.artist);
        if (seenArtists.add(aKey)) {
          tasteSeeds.add({'artist': h.artist.split(',').first.trim()});
          if (tasteSeeds.length >= 4) break;
        }
      }

      final rawAdditions = await RustMusicEngine.instance.getRelatedQueue(
        seedTrack,
        tasteSeeds: tasteSeeds,
        excludeIds: excludeIdSet.toList(),
        excludeTitles: excludeTitleSet.toList(),
        targetSize: targetCount,
      );

      final fresh = filterNonOverlappingNextCycle(
        rawAdditions,
        excludeIdSet,
        excludeTitleSet,
        normalizeQueueTitle,
        limit: targetCount,
      );

      if (fresh.isNotEmpty) {
        _recordCycleTracks(fresh);
        _queue = [..._queue, ...fresh];
        notifyListeners();
        _schedulePredictivePrefetch();
      }
    } finally {
      _isLoadingRadioQueue = false;
      notifyListeners();
    }
  }

  List<Track> _collectUpcomingTracks({int count = 3}) {
    if (_queue.isEmpty || _currentTrack == null) return const [];
    if (_isShuffle && _queue.length > 1) {
      final first = _resolveShuffleNextTrack();
      if (first == null) return const [];
      final result = <Track>[first];
      if (count > 1) {
        final firstIdx = _queue.indexWhere((t) => t.id == first.id);
        for (int offset = 1;
            offset < _queue.length && result.length < count;
            offset++) {
          final cand = _queue[(firstIdx + offset) % _queue.length];
          if (cand.id != _currentTrack!.id &&
              !result.any((t) => t.id == cand.id)) {
            result.add(cand);
          }
        }
      }
      return result;
    }
    final idx = _queue.indexWhere((t) => t.id == _currentTrack!.id);
    if (idx < 0) return const [];
    final result = <Track>[];
    for (int offset = 1; offset <= count; offset++) {
      final targetIdx = idx + offset;
      if (targetIdx < _queue.length) {
        result.add(_queue[targetIdx]);
      } else if (_repeatMode == RepeatMode.all && _queue.length > 1) {
        final wrapped = _queue[targetIdx % _queue.length];
        if (wrapped.id != _currentTrack!.id &&
            !result.any((t) => t.id == wrapped.id)) {
          result.add(wrapped);
        }
      }
    }
    return result;
  }

  void _completePendingRapidSwitch() {
    final pending = _rapidSwitchCompleter;
    _rapidSwitchCompleter = null;
    if (pending != null && !pending.isCompleted) {
      pending.complete();
    }
  }

  Future<void> playTrack(
    Track track, {
    List<Track>? contextQueue,
    bool forceRefreshStream = false,
    bool preferMuxed = false,
    bool isManualSwitch = true,
    int? transitionDirection,
    Duration? initialPosition,
  }) async {
    if (!_applyingRemoteJamSync && _blockIfJamGuest()) return;
    return _playTrackInternal(
      track,
      contextQueue: contextQueue,
      forceRefreshStream: forceRefreshStream,
      preferMuxed: preferMuxed,
      isManualSwitch: isManualSwitch,
      transitionDirection: transitionDirection,
      initialPosition: initialPosition,
    );
  }

  Future<void> _playTrackInternal(
    Track track, {
    List<Track>? contextQueue,
    bool forceRefreshStream = false,
    bool preferMuxed = false,
    bool isManualSwitch = true,
    int? transitionDirection,
    Duration? initialPosition,
  }) async {
    Duration? effectiveInitialPosition = initialPosition;
    if (effectiveInitialPosition == null &&
        !_applyingRemoteJamSync &&
        isPodcastTrack(track)) {
      final saved = _podcastContinueEntries
          .where((e) => e.track.id == track.id)
          .firstOrNull;
      if (saved != null &&
          saved.positionSeconds > 5 &&
          (saved.durationSeconds <= 0 ||
              saved.positionSeconds < saved.durationSeconds - 15)) {
        effectiveInitialPosition = Duration(seconds: saved.positionSeconds);
      }
    }
    final int currentRequestId = ++_playRequestId;
    final int currentSession = ++_playbackSessionId;
    ++_hardwareQueuePrefetchGen;
    _queuedShuffleNextId = null;
    _isRestoredPausedTrack = false;
    _pendingResumePosition = Duration.zero;
    _applySpeedForTrack(track);
    _rapidSwitchDebounce?.cancel();
    _rapidSwitchDebounce = null;
    _completePendingRapidSwitch();
    if (_activeResolveCancelToken != null &&
        !_activeResolveCancelToken!.isCancelled) {
      _activeResolveCancelToken!.cancel('track_switched');
    }
    final cancelToken = CancelToken();
    _activeResolveCancelToken = cancelToken;
    _recoveringRequestId = null;
    if (!forceRefreshStream) {
      _retryStageByTrackId.remove(track.id);
    }

    final int prevIdx = _currentTrack != null
        ? _queue.indexWhere((t) => t.id == _currentTrack!.id)
        : -1;
    final queueChanged = contextQueue != null && contextQueue.isNotEmpty;
    if (queueChanged) {
      _queue = List<Track>.from(contextQueue);
      _currentCycleIds.clear();
      _currentCycleTitles.clear();
      _recordCycleTracks(_queue);
    } else {
      final hit = advanceOrDetectQueueHit(_queue, track.id);
      if (hit.hit) {
        _recordCycleTracks(hit.skippedAndPlayed);
        // Preserve the existing queue order intact without regenerating duplicates.
      } else {
        _queue = [track, ..._queue];
        _recordCycleTracks([track]);
      }
    }

    _trackTransitionDurationMs = 950;
    _bannerTransitionTriggered = false;
    _bannerTargetTrack = null;
    _bannerTransitionDurationMs = 950;
    if (transitionDirection != null) {
      _trackTransitionDirection = transitionDirection;
    } else if (prevIdx >= 0) {
      final int nextIdx = _queue.indexWhere((t) => t.id == track.id);
      _trackTransitionDirection = (nextIdx >= 0 && nextIdx < prevIdx) ? -1 : 1;
    } else {
      _trackTransitionDirection = 1;
    }

    final standbyHit = !forceRefreshStream &&
        !preferMuxed &&
        !audioHandler.isCrossfading &&
        audioHandler.isStandbyReadyFor(track.id);
    final localPath = !forceRefreshStream
        ? OfflineDownloadService.getLocalPathIfExists(track.id)
        : null;

    _currentTrack = track;
    _sessionPlayedIds.add(track.id);
    _isLoadingStream = !standbyHit && localPath == null;
    _isBuffering = !standbyHit && localPath == null;
    _position = effectiveInitialPosition ?? Duration.zero;
    _resolvedStreamDurationSec = 0;
    _duration =
        track.duration > 0 ? Duration(seconds: track.duration) : Duration.zero;
    _activeSponsorSegments = const [];
    _skippedSegmentHashes.clear();
    _autoCrossfadeTriggered = false;
    _prebufferTriggeredForCurrentTrack = false;
    notifyListeners();
    if (!_applyingRemoteJamSync && KhangJamService.instance.isHost) {
      unawaited(
        _broadcastJamHostSync(
          trackOverride: track,
          posOverride: effectiveInitialPosition ?? Duration.zero,
          isPlayingOverride: true,
        ),
      );
    }

    final now = DateTime.now();
    final isRapidTap = isManualSwitch &&
        !forceRefreshStream &&
        now.difference(_lastManualSwitchAt).inMilliseconds < 250;
    if (isManualSwitch) {
      _lastManualSwitchAt = now;
    }

    if (isRapidTap) {
      final completer = Completer<void>();
      _rapidSwitchCompleter = completer;
      _rapidSwitchDebounce = Timer(const Duration(milliseconds: 250), () async {
        _rapidSwitchDebounce = null;
        if (identical(_rapidSwitchCompleter, completer)) {
          _rapidSwitchCompleter = null;
        }
        try {
          if (currentSession != _playbackSessionId ||
              currentRequestId != _playRequestId) {
            return;
          }
          await _executePlaySession(
            track: track,
            currentRequestId: currentRequestId,
            currentSession: currentSession,
            standbyHit: standbyHit,
            localPath: localPath,
            forceRefreshStream: forceRefreshStream,
            preferMuxed: preferMuxed,
            isManualSwitch: isManualSwitch,
            quickFadeOut: false,
            initialPosition: effectiveInitialPosition,
          );
        } finally {
          if (!completer.isCompleted) completer.complete();
        }
      });
      return completer.future;
    }

    await _executePlaySession(
      track: track,
      currentRequestId: currentRequestId,
      currentSession: currentSession,
      standbyHit: standbyHit,
      localPath: localPath,
      forceRefreshStream: forceRefreshStream,
      preferMuxed: preferMuxed,
      isManualSwitch: isManualSwitch,
      quickFadeOut: false,
      initialPosition: effectiveInitialPosition,
    );
  }

  Future<void> _executePlaySession({
    required Track track,
    required int currentRequestId,
    required int currentSession,
    required bool standbyHit,
    required String? localPath,
    required bool forceRefreshStream,
    required bool preferMuxed,
    required bool isManualSwitch,
    required bool quickFadeOut,
    Duration? initialPosition,
  }) async {
    audioHandler.beginBackgroundTransition();
    try {
      final effectiveStandbyHit = standbyHit &&
          !forceRefreshStream &&
          !preferMuxed &&
          !audioHandler.isCrossfading &&
          audioHandler.isStandbyReadyFor(track.id);
      if (standbyHit && !effectiveStandbyHit && localPath == null) {
        _isLoadingStream = true;
        _isBuffering = true;
        notifyListeners();
      }
      Future<RustStreamMeta?>? concurrentResolveFuture;
      if (!effectiveStandbyHit && localPath == null) {
        concurrentResolveFuture = RustMusicEngine.instance.resolveStream(
          track,
          forceRefresh: forceRefreshStream,
          preferDirectAdaptive: preferMuxed,
          cancelToken: _activeResolveCancelToken,
        );
        // Prevent unhandled error if this request is superseded before awaiting.
        concurrentResolveFuture.ignore();
      }
      final bool delayStopUntilResolved = !effectiveStandbyHit &&
          localPath == null &&
          !isManualSwitch &&
          _isAppInBackground;
      if (!effectiveStandbyHit && !delayStopUntilResolved) {
        await audioHandler.stopForSwitch(
          preserveForCrossfade: false,
          preserveStandbyForTrackId: false,
          quickFadeOut: quickFadeOut,
          keepPlayingState: !isManualSwitch && _isAppInBackground,
          nextTrackId: track.id,
          restoreVolume: _normalizeVolume ? 0.85 : 1.0,
        );
        if (currentRequestId != _playRequestId ||
            currentSession != _playbackSessionId) {
          return;
        }
      }

      if (!forceRefreshStream) {
        _recordHistory(track);
        unawaited(_loadLyricsForTrack(track));
        unawaited(_extractMeshColors(track));
      }

      if (effectiveStandbyHit) {
        await audioHandler.loadAndPlay(
          track: track,
          sourceLabel: 'STANDBY_PRELOAD',
          resolvedMs: 0,
          crossfadeEnabled: _crossfadeEnabled,
          crossfadeSeconds: _crossfadeDuration,
          normalizeVolume: _normalizeVolume,
          isManualSwitch: isManualSwitch,
          initialPosition: initialPosition,
        );
        if (currentRequestId != _playRequestId ||
            currentSession != _playbackSessionId) {
          return;
        }
      } else if (localPath != null) {
        if (currentRequestId != _playRequestId ||
            currentSession != _playbackSessionId) {
          return;
        }
        await audioHandler.loadAndPlay(
          track: track,
          localFilePath: localPath,
          sourceLabel: 'OFFLINE',
          resolvedMs: 0,
          crossfadeEnabled: _crossfadeEnabled,
          crossfadeSeconds: _crossfadeDuration,
          normalizeVolume: _normalizeVolume,
          isManualSwitch: isManualSwitch,
          initialPosition: initialPosition,
        );
        if (currentRequestId != _playRequestId ||
            currentSession != _playbackSessionId) {
          return;
        }
      } else {
        final resolved = await (concurrentResolveFuture ??
            RustMusicEngine.instance.resolveStream(
              track,
              forceRefresh: forceRefreshStream,
              preferDirectAdaptive: preferMuxed,
              cancelToken: _activeResolveCancelToken,
            ));
        if (currentRequestId != _playRequestId ||
            currentSession != _playbackSessionId) {
          return;
        }
        if (resolved == null) {
          _isLoadingStream = false;
          _isBuffering = false;
          _isPlaying = false;
          notifyListeners();
          try {
            await audioHandler.stop();
          } catch (_) {}
          if (currentRequestId != _playRequestId ||
              currentSession != _playbackSessionId) {
            return;
          }
          final err = RustMusicEngine.instance.lastError;
          debugPrint('[Playback] Failed to resolve "${track.title}": $err');
          final hint = (err != null && err.isNotEmpty)
              ? ' (${err.length > 48 ? err.substring(0, 48) : err})'
              : '';
          showNotice('Không tìm thấy luồng phát cho "${track.title}"$hint.');
          return;
        }
        _lastResolvedTrackId = track.id;
        _lastResolvedM3u8Url = resolved.m3u8Url;
        _lastResolvedM3u8Headers = resolved.headers;
        final cachedLocalFile = (resolved.localFilePath != null &&
                File(resolved.localFilePath!).existsSync())
            ? resolved.localFilePath
            : null;
        if (delayStopUntilResolved) {
          await audioHandler.stopForSwitch(
            preserveForCrossfade: false,
            preserveStandbyForTrackId: false,
            quickFadeOut: quickFadeOut,
            keepPlayingState: true,
            nextTrackId: track.id,
            restoreVolume: _normalizeVolume ? 0.85 : 1.0,
          );
          if (currentRequestId != _playRequestId ||
              currentSession != _playbackSessionId) {
            return;
          }
        }
        await audioHandler.loadAndPlay(
          track: track,
          localFilePath: cachedLocalFile,
          proxyUri: cachedLocalFile == null ? resolved.streamUri : null,
          sourceLabel: cachedLocalFile != null
              ? '${resolved.source}_file'
              : resolved.source,
          resolvedMs: 0,
          crossfadeEnabled: _crossfadeEnabled,
          crossfadeSeconds: _crossfadeDuration,
          normalizeVolume: _normalizeVolume,
          isManualSwitch: isManualSwitch,
          initialPosition: initialPosition,
          expectedDurationSeconds: track.duration,
        );
        if (currentRequestId != _playRequestId ||
            currentSession != _playbackSessionId) {
          return;
        }
      }

      if (_skipSponsorIntroEnabled) {
        unawaited(_loadSponsorSegmentsForTrack(track, currentRequestId));
      }
      unawaited(_ensureInfiniteQueue(track));
      _schedulePredictivePrefetch();
    } catch (_) {
      if (currentRequestId == _playRequestId &&
          currentSession == _playbackSessionId) {
        await _handlePlaybackFailure(track, 'open_exception');
      }
    } finally {
      if (currentRequestId == _playRequestId &&
          currentSession == _playbackSessionId) {
        audioHandler.endBackgroundTransition();
        _isLoadingStream = false;
        notifyListeners();
      }
    }
  }

  Future<void> _loadSponsorSegmentsForTrack(
    Track track,
    int requestId,
  ) async {
    if (KhangJamService.instance.isGuest) return;
    final rawId = track.id.startsWith('yt-') ? track.id.substring(3) : track.id;
    final videoId = RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(rawId) ? rawId : null;
    if (videoId == null || videoId.isEmpty) return;
    final segments = await SponsorBlockService.fetchSegments(videoId);
    if (requestId != _playRequestId ||
        _currentTrack?.id != track.id ||
        segments.isEmpty) {
      return;
    }
    _activeSponsorSegments = segments;

    for (final seg in segments) {
      if ((seg.category == 'intro' || seg.category == 'music_offtopic') &&
          seg.start <= 2.0 &&
          seg.end > 3.0) {
        final hash = Object.hash(track.id, seg.start, seg.end);
        if (!_skippedSegmentHashes.contains(hash) &&
            _position.inSeconds < seg.end) {
          _skippedSegmentHashes.add(hash);
          if (requestId != _playRequestId) return;
          await seekTo(Duration(milliseconds: (seg.end * 1000).round()));
          if (requestId != _playRequestId) return;
          showNotice('Đã bỏ qua đoạn dạo/ngoài lề');
        }
        break;
      }
    }
  }

  void _checkSponsorAndAutoCrossfade(Duration pos) {
    final track = _currentTrack;
    if (track == null || !_isPlaying) return;
    if (KhangJamService.instance.isGuest) return;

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

    final upcomingNext = nextTrack;
    if (upcomingNext != null && !_prebufferTriggeredForCurrentTrack) {
      final remainingSec = _duration.inSeconds > 0
          ? (_duration - pos).inMilliseconds / 1000.0
          : 999.0;
      if (pos.inSeconds >= 5 || remainingSec <= 35.0) {
        _prebufferTriggeredForCurrentTrack = true;
        if (_crossfadeEnabled && _crossfadeDuration > 0) {
          unawaited(
            _preloadNextIntoStandby().then((ready) {
              if (!ready &&
                  _isAppInBackground &&
                  _currentTrack?.id == track.id &&
                  !_autoCrossfadeTriggered) {
                unawaited(_prebufferNextThreeIntoHardwareQueue());
              }
            }),
          );
        } else if (_isAppInBackground) {
          unawaited(_prebufferNextThreeIntoHardwareQueue());
        } else {
          unawaited(_preloadNextIntoStandby());
        }
      }
    }

    if (_bannerTransitionTriggered &&
        !_autoCrossfadeTriggered &&
        _duration.inSeconds > _crossfadeDuration + 4) {
      final remainingSec = (_duration - pos).inMilliseconds / 1000.0;
      if (remainingSec > _crossfadeDuration + 2.75) {
        _bannerTransitionTriggered = false;
        _bannerTargetTrack = null;
        notifyListeners();
      }
    }

    if (_crossfadeEnabled &&
        _crossfadeDuration > 0 &&
        _repeatMode != RepeatMode.one &&
        _sleepTimer.state.mode != SleepTimerMode.endOfTrack &&
        !_sleepTimer.state.isFadingOut &&
        upcomingNext != null &&
        _duration.inSeconds > _crossfadeDuration + 4 &&
        pos.inSeconds >= 2) {
      final remainingSec = (_duration - pos).inMilliseconds / 1000.0;
      if (!_isAppInBackground &&
          !_bannerTransitionTriggered &&
          remainingSec <= _crossfadeDuration + 2 &&
          remainingSec > 0.4) {
        _bannerTransitionTriggered = true;
        _bannerTargetTrack = upcomingNext;
        _bannerTransitionDurationMs = (_crossfadeDuration + 2) * 1000;
        notifyListeners();
      }
      if (!_autoCrossfadeTriggered &&
          remainingSec <= _crossfadeDuration &&
          remainingSec > 0.4) {
        _autoCrossfadeTriggered = true;
        unawaited(_executeTrueCrossfade(upcomingNext, isManual: false));
      } else if (!_autoCrossfadeTriggered &&
          remainingSec <= 0.4 &&
          audioHandler.isStandbyReadyFor(upcomingNext.id)) {
        _autoCrossfadeTriggered = true;
        unawaited(
          playTrack(
            upcomingNext,
            contextQueue: _queue,
            isManualSwitch: false,
            transitionDirection: 1,
          ),
        );
      }
    }
  }

  Future<bool> _preloadNextIntoStandby() {
    final next = nextTrack;
    if (next == null) return Future.value(false);
    if (audioHandler.isStandbyReadyFor(next.id)) return Future.value(true);
    if (_standbyPreloadingTrackId == next.id && _standbyPreloadFuture != null) {
      return _standbyPreloadFuture!;
    }
    _standbyPreloadingTrackId = next.id;
    final future = () async {
      try {
        final offlinePath = OfflineDownloadService.getLocalPathIfExists(next.id);
        if (offlinePath != null && File(offlinePath).existsSync()) {
          if (nextTrack?.id != next.id) return false;
          return await audioHandler.preloadStandby(
            track: next,
            localFilePath: offlinePath,
            expectedDurationSeconds: next.duration,
          );
        }

        final resolved = await RustMusicEngine.instance.resolveStream(next);
        if (nextTrack?.id != next.id || resolved == null) {
          return false;
        }
        return await audioHandler.preloadStandby(
          track: next,
          proxyUri: resolved.streamUri,
          expectedDurationSeconds: next.duration,
        );
      } catch (_) {
        return false;
      } finally {
        if (_standbyPreloadingTrackId == next.id) {
          _standbyPreloadingTrackId = null;
          _standbyPreloadFuture = null;
        }
      }
    }();
    _standbyPreloadFuture = future;
    return future;
  }

  Future<void> _executeTrueCrossfade(
    Track next, {
    required bool isManual,
  }) async {
    final int currentRequestId = ++_playRequestId;
    final int currentSession = ++_playbackSessionId;
    ++_hardwareQueuePrefetchGen;
    if (_activeResolveCancelToken != null &&
        !_activeResolveCancelToken!.isCancelled) {
      _activeResolveCancelToken!.cancel('crossfade_started');
    }
    final cancelToken = CancelToken();
    _activeResolveCancelToken = cancelToken;
    _recoveringRequestId = null;
    if (isManual) {
      _retryStageByTrackId.remove(next.id);
    }

    audioHandler.beginBackgroundTransition();
    try {
      final resolved = await RustMusicEngine.instance.resolveStream(
        next,
        cancelToken: cancelToken,
      );
      if (currentRequestId != _playRequestId ||
          currentSession != _playbackSessionId ||
          _sleepTimer.state.isFadingOut) {
        return;
      }
      if (resolved == null) {
        await playTrack(
          next,
          contextQueue: _queue,
          isManualSwitch: isManual,
          transitionDirection: 1,
        );
        return;
      }

      final resolvedExpectedDur = next.duration;
      final succeeded = await audioHandler.beginTrueCrossfade(
        track: next,
        proxyUri: resolved.streamUri,
        crossfadeSeconds: _crossfadeDuration,
        normalizeVolume: _normalizeVolume,
        isManualSwitch: isManual,
        expectedDurationSeconds: resolvedExpectedDur,
        onAudibleSwap: () {
          if (currentRequestId != _playRequestId ||
              currentSession != _playbackSessionId) {
            return;
          }
          _retryStageByTrackId.remove(next.id);
          _trackTransitionDirection = 1;
          _trackTransitionDurationMs =
              (!isManual && _crossfadeEnabled && _crossfadeDuration > 0)
                  ? (_crossfadeDuration * 1000).clamp(1500, 12000)
                  : 950;
          _bannerTransitionTriggered = false;
          _bannerTargetTrack = null;
          _queuedShuffleNextId = null;
          _currentTrack = next;
          _position = Duration.zero;
          _resolvedStreamDurationSec = 0;
          _duration = resolvedExpectedDur > 0
              ? Duration(seconds: resolvedExpectedDur)
              : Duration.zero;
          _activeSponsorSegments = const [];
          _skippedSegmentHashes.clear();
          _autoCrossfadeTriggered = false;
          _prebufferTriggeredForCurrentTrack = false;
          _isLoadingStream = false;
          _isBuffering = false;
          _isPlaying = true;
          notifyListeners();

          _recordHistory(next);
          _sessionPlayedIds.add(next.id);
          unawaited(_loadLyricsForTrack(next));
          unawaited(_extractMeshColors(next));
          if (_skipSponsorIntroEnabled) {
            unawaited(_loadSponsorSegmentsForTrack(next, currentRequestId));
          }
          unawaited(_ensureInfiniteQueue(next));
          _schedulePredictivePrefetch();
        },
        onCrossfadeFailed: () {
          if (currentRequestId == _playRequestId &&
              currentSession == _playbackSessionId) {
            unawaited(
              playTrack(
                next,
                contextQueue: _queue,
                isManualSwitch: isManual,
                transitionDirection: 1,
              ),
            );
          }
        },
      );

      if (!succeeded &&
          currentRequestId == _playRequestId &&
          currentSession == _playbackSessionId) {
        await playTrack(
          next,
          contextQueue: _queue,
          isManualSwitch: isManual,
          transitionDirection: 1,
        );
      }
    } catch (_) {
      if (currentRequestId == _playRequestId &&
          currentSession == _playbackSessionId) {
        await playTrack(
          next,
          contextQueue: _queue,
          isManualSwitch: isManual,
          transitionDirection: 1,
        );
      }
    } finally {
      audioHandler.endBackgroundTransition();
    }
  }

  Future<void> _handlePlaybackFailure(
    Track track,
    String reason, {
    Duration? resumePosition,
  }) async {
    final int currentRequestId = _playRequestId;
    int activeRecoveryId = currentRequestId;
    if (_currentTrack?.id != track.id) return;
    if (_recoveringRequestId == currentRequestId) return;
    _recoveringRequestId = currentRequestId;

    try {
      final stage = _retryStageByTrackId[track.id] ?? 0;

      if (stage == 0) {
        _retryStageByTrackId[track.id] = 1;
        await playTrack(
          track,
          contextQueue: _queue,
          forceRefreshStream: true,
          preferMuxed: true,
          initialPosition: resumePosition,
          transitionDirection: _trackTransitionDirection,
        );
        return;
      }

      if (stage == 1 &&
          _lastResolvedTrackId == track.id &&
          _lastResolvedM3u8Url != null &&
          _lastResolvedM3u8Url!.isNotEmpty) {
        _retryStageByTrackId[track.id] = 2;
        await audioHandler.loadAndPlay(
          track: track,
          audioUrl: _lastResolvedM3u8Url,
          headers: _lastResolvedM3u8Headers,
          sourceLabel: 'NATIVE_HLS_FALLBACK',
          crossfadeEnabled: _crossfadeEnabled,
          crossfadeSeconds: _crossfadeDuration,
          normalizeVolume: _normalizeVolume,
          isManualSwitch: false,
          initialPosition: resumePosition,
          expectedDurationSeconds: track.duration,
        );
        return;
      }

      final int terminalRequestId = _playRequestId;
      _retryStageByTrackId[track.id] = 3;
      _isPlaying = false;
      _isLoadingStream = false;
      _isBuffering = false;
      notifyListeners();
      try {
        await audioHandler.stop();
      } catch (_) {}
      if (terminalRequestId == _playRequestId &&
          _currentTrack?.id == track.id) {
        final shortReason =
            reason.length > 36 ? '${reason.substring(0, 36)}...' : reason;
        showNotice('Không thể phát "${track.title}" ($shortReason).');
      }
    } finally {
      if (_recoveringRequestId == activeRecoveryId) {
        _recoveringRequestId = null;
      }
    }
  }

  Future<void> _prebufferNextThreeIntoHardwareQueue() async {
    if ((_crossfadeEnabled && _crossfadeDuration > 0 && !_isAppInBackground) ||
        _repeatMode == RepeatMode.one) {
      return;
    }
    final upcoming = _collectUpcomingTracks(count: 3);
    if (upcoming.isEmpty) return;
    final key = upcoming.map((t) => t.id).join(',');
    if (_hardwareQueuePrefetchKey == key) return;
    _hardwareQueuePrefetchKey = key;
    final int gen = ++_hardwareQueuePrefetchGen;

    try {
      for (final track in upcoming) {
        if (gen != _hardwareQueuePrefetchGen) return;
        if (audioHandler.isTrackInHardwareQueue(track.id)) continue;
        bool appended = false;
        try {
          final localOffline = OfflineDownloadService.getLocalPathIfExists(
            track.id,
          );
          if (localOffline != null && File(localOffline).existsSync()) {
            appended = await audioHandler.appendTrackToHardwareQueue(
              track: track,
              localFilePath: localOffline,
            );
          } else {
            final resolved = await RustMusicEngine.instance.resolveStream(track);
            if (gen != _hardwareQueuePrefetchGen) return;
            if (resolved != null) {
              appended = await audioHandler.appendTrackToHardwareQueue(
                track: track,
                proxyUri: resolved.streamUri,
              );
            }
          }
        } catch (_) {}
        // Preserve strict queue order: never append a later cached track ahead of an unresolved one.
        if (!appended) break;
      }
    } finally {
      if (_hardwareQueuePrefetchKey == key) {
        _hardwareQueuePrefetchKey = null;
      }
    }
  }

  void _handleNativeQueueAdvanced(Track track) {
    if (_sleepTimer.handleTrackCompleted()) {
      unawaited(audioHandler.pause());
      return;
    }
    ++_playRequestId;
    ++_playbackSessionId;
    ++_hardwareQueuePrefetchGen;
    _queuedShuffleNextId = null;
    if (_activeResolveCancelToken != null &&
        !_activeResolveCancelToken!.isCancelled) {
      _activeResolveCancelToken!.cancel('native_queue_advanced');
    }
    _activeResolveCancelToken = null;
    _recoveringRequestId = null;
    _retryStageByTrackId.remove(track.id);
    _bannerTransitionTriggered = false;
    _bannerTargetTrack = null;
    _currentTrack = track;
    _sessionPlayedIds.add(track.id);
    _position = Duration.zero;
    _resolvedStreamDurationSec = 0;
    _duration = track.duration > 0
        ? Duration(seconds: track.duration)
        : audioHandler.currentDuration;
    _activeSponsorSegments = const [];
    _skippedSegmentHashes.clear();
    _autoCrossfadeTriggered = false;
    _prebufferTriggeredForCurrentTrack = false;
    _isLoadingStream = false;
    _isBuffering = false;
    _isPlaying = true;
    notifyListeners();

    _recordHistory(track);
    unawaited(_loadLyricsForTrack(track));
    unawaited(_extractMeshColors(track));
    if (_isAppInBackground) {
      audioHandler.beginBackgroundTransition();
      unawaited(() async {
        try {
          if (_autoplayRadioEnabled && _collectUpcomingTracks(count: 3).length < 3) {
            await _ensureInfiniteQueue(track);
          }
          if (_crossfadeEnabled && _crossfadeDuration > 0) {
            final standbyOk = await _preloadNextIntoStandby();
            if (!standbyOk &&
                _isAppInBackground &&
                _currentTrack?.id == track.id) {
              await _prebufferNextThreeIntoHardwareQueue();
            }
          } else {
            await _prebufferNextThreeIntoHardwareQueue();
          }
        } finally {
          audioHandler.endBackgroundTransition();
        }
      }());
    } else if (_autoplayRadioEnabled && _collectUpcomingTracks(count: 3).length < 3) {
      unawaited(
        _ensureInfiniteQueue(track).then((_) {
          unawaited(_prebufferNextThreeIntoHardwareQueue());
        }),
      );
    } else {
      unawaited(_prebufferNextThreeIntoHardwareQueue());
    }
  }

  void onAppLifecycleResumed() {
    _isAppInBackground = false;
    audioHandler.setBackgroundMode(false);
    _sleepTimer.checkCountdown();
    audioHandler.syncLockScreenState();
    unawaited(RustCoreBridge.instance.ensureAlive());
    unawaited(_connectivity.checkNow());
    if (KhangJamService.instance.isGuest) {
      unawaited(KhangJamService.instance.requestSync());
    }
    notifyListeners();
  }

  void onAppLifecyclePaused() {
    if (_isAppInBackground) return;
    _isAppInBackground = true;
    audioHandler.setBackgroundMode(true);
    unawaited(_persistResumeSnapshot());
    if (_isPlaying && _currentTrack != null) {
      final seed = _currentTrack!;
      audioHandler.beginBackgroundTransition();
      unawaited(() async {
        try {
          if (_autoplayRadioEnabled && _collectUpcomingTracks(count: 3).length < 3) {
            await _ensureInfiniteQueue(seed);
          }
          if (_crossfadeEnabled && _crossfadeDuration > 0) {
            final standbyOk = await _preloadNextIntoStandby();
            if (!standbyOk &&
                _isAppInBackground &&
                _currentTrack?.id == seed.id) {
              await _prebufferNextThreeIntoHardwareQueue();
            }
          } else {
            await _prebufferNextThreeIntoHardwareQueue();
          }
        } finally {
          audioHandler.endBackgroundTransition();
        }
      }());
      return;
    }
    _prefetchTimer?.cancel();
    _prefetchTimer = null;
  }

  void _schedulePredictivePrefetch() {
    _prefetchTimer?.cancel();
    _prefetchTimer = Timer(const Duration(milliseconds: 500), () async {
      if (!_isPlaying || _currentTrack == null || _queue.isEmpty) return;
      if (!(_crossfadeEnabled && _crossfadeDuration > 0)) {
        unawaited(_prebufferNextThreeIntoHardwareQueue());
      }
      final upcoming = _collectUpcomingTracks(count: 1);
      for (final track in upcoming) {
        unawaited(RustMusicEngine.instance.preload(track));
      }
    });
  }

  void _recordHistory(Track track) {
    _history = [
      track,
      ..._history.where((t) => t.id != track.id),
    ].take(60).toList();

    final realDurationSec = track.duration > 0
        ? track.duration
        : (_resolvedStreamDurationSec > 0 ? _resolvedStreamDurationSec : 0);

    _playRecords = [
      PlayHistoryRecord(
        trackId: track.id,
        title: track.title,
        artist: track.artist,
        album: track.album,
        artworkUrl: track.artworkUrl,
        playedAt: DateTime.now().millisecondsSinceEpoch,
        durationListened: realDurationSec,
      ),
      ..._playRecords,
    ].take(maxPlayRecords).toList();

    unawaited(_persistLocalLibrary());
    final uid = _authUser?.id;
    if (uid != null && uid.isNotEmpty && hasAcceptedLegalConsent) {
      final recordTrack = realDurationSec > 0 && track.duration <= 0
          ? track.copyWith(duration: realDurationSec)
          : track;
      unawaited(
        RecommendationService.recordPlayToSupabase(
          userId: uid,
          track: recordTrack,
        ),
      );
    }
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

  Future<void> reloadCurrentLyrics() async {
    final track = _currentTrack;
    if (track != null) {
      await _loadLyricsForTrack(track);
    }
  }

  Future<void> saveCustomLyrics(Track track, String content) async {
    await LyricsService.saveCustomLyrics(track.id, content);
    if (_currentTrack?.id == track.id) {
      await _loadLyricsForTrack(track);
    }
    showNotice('Đã lưu lời bài hát tùy chỉnh');
  }

  Future<void> deleteCustomLyrics(Track track) async {
    await LyricsService.deleteCustomLyrics(track.id);
    if (_currentTrack?.id == track.id) {
      await _loadLyricsForTrack(track);
    }
    showNotice('Đã khôi phục lời bài hát tự động');
  }

  Future<void> _extractMeshColors(Track track) async {
    final cached = HiveCacheService.getPaletteColors(track.id);
    if (cached != null) {
      _meshColors = cached.map((v) => Color(v)).toList();
      notifyListeners();
      return;
    }

    try {
      final colors = await ArtworkColorExtractor.extractFromImageProvider(
        CachedNetworkImageProvider(track.artworkUrl),
      );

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
        _meshColors = ArtworkColorExtractor.fallbackColors;
        notifyListeners();
      }
    }
  }

  Future<void> togglePlayPause() async {
    if (!_applyingRemoteJamSync && _blockIfJamGuest()) return;
    HapticFeedback.lightImpact();
    if (_isRestoredPausedTrack && _currentTrack != null) {
      final track = _currentTrack!;
      final resumeQueue = List<Track>.from(_queue);
      final resumePos = _pendingResumePosition;
      _isRestoredPausedTrack = false;
      _pendingResumePosition = Duration.zero;
      await _playTrackInternal(
        track,
        contextQueue: resumeQueue.isNotEmpty ? resumeQueue : [track],
        initialPosition: resumePos > Duration.zero ? resumePos : null,
      );
      return;
    }
    if (_isPlaying) {
      unawaited(_persistResumeSnapshot());
      if (!_applyingRemoteJamSync && KhangJamService.instance.isHost) {
        unawaited(_broadcastJamHostSync(isPlayingOverride: false));
      }
      await audioHandler.pause();
    } else {
      if (!_applyingRemoteJamSync && KhangJamService.instance.isHost) {
        unawaited(_broadcastJamHostSync(isPlayingOverride: true));
      }
      await audioHandler.play();
    }
  }

  Future<void> seekTo(Duration pos) async {
    if (!_applyingRemoteJamSync && _blockIfJamGuest()) return;
    await audioHandler.seek(pos);
    if (!_applyingRemoteJamSync && KhangJamService.instance.isHost) {
      unawaited(_broadcastJamHostSync(posOverride: pos));
    }
  }

  void setBackupStreamEnabled(bool enabled) {
    HapticFeedback.selectionClick();
    _backupStreamEnabled = enabled;
    unawaited(RustMusicEngine.instance.setBackupStreamEnabled(enabled));
    notifyListeners();
    unawaited(
      SharedPreferences.getInstance()
          .then((p) => p.setBool(_kBackupStreamKey, enabled)),
    );
  }

  Future<void> toggleLyricsSource(String id) async {
    HapticFeedback.selectionClick();
    _lyricsSources = _lyricsSources
        .map((s) => s.id == id ? s.copyWith(enabled: !s.enabled) : s)
        .toList();
    notifyListeners();
    await LyricsService.saveSources(_lyricsSources);
  }

  Future<void> moveLyricsSource(int oldIndex, int newIndex) async {
    if (oldIndex == newIndex) return;
    final list = List<LyricsSourceConfig>.from(_lyricsSources);
    if (oldIndex < 0 || oldIndex >= list.length) return;
    if (newIndex > oldIndex) newIndex -= 1;
    if (newIndex < 0 || newIndex >= list.length) return;
    final item = list.removeAt(oldIndex);
    list.insert(newIndex, item);
    _lyricsSources = list;
    notifyListeners();
    await LyricsService.saveSources(_lyricsSources);
  }

  Future<RustCacheStats> getRustCacheStats() =>
      RustMusicEngine.instance.getCacheStats();

  Future<RustCacheStats> clearRustCache() async {
    final stats = await RustMusicEngine.instance.clearCache();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    return stats;
  }

  Future<RustNetworkTestResult> testRustConnection() =>
      RustMusicEngine.instance.testConnection();

  void addTrackToQueueNext(Track track) {
    HapticFeedback.mediumImpact();
    if (_currentTrack == null) {
      unawaited(playTrack(track, contextQueue: [track]));
      return;
    }
    final nextQueue = List<Track>.from(_queue)
      ..removeWhere((t) => t.id == track.id);
    final curIdx = nextQueue.indexWhere((t) => t.id == _currentTrack!.id);
    final insertAt = curIdx >= 0 ? curIdx + 1 : 0;
    nextQueue.insert(insertAt, track);
    _queue = nextQueue;
    _dismissedTrackIds.remove(track.id);
    notifyListeners();
    showNotice(tr('Sẽ phát tiếp theo: ${track.title}', 'Up next: ${track.title}'));
    unawaited(RustMusicEngine.instance.preload(track));
  }

  Future<void> _updateDspConfig(DspConfig next) async {
    if (Platform.isAndroid && DspService.instance.activeSessionId == null) {
      await DspService.instance.attachToSession(
        audioHandler.activeAndroidAudioSessionId,
      );
    }
    await DspService.instance.updateConfig(next);
    notifyListeners();
  }

  Future<void> setEqEnabled(bool enabled) async {
    await _updateDspConfig(dspConfig.copyWith(eqEnabled: enabled));
  }

  Future<void> setEqPreset(String presetName) async {
    final bands = DspService.eqPresets[presetName];
    if (bands == null) return;
    await _updateDspConfig(
      dspConfig.copyWith(
        eqEnabled: true,
        eqPreset: presetName,
        eqBands: List<double>.from(bands),
      ),
    );
  }

  Future<void> setEqBand(int index, double db) async {
    if (index < 0 || index >= 10) return;
    final nextBands = List<double>.from(dspConfig.eqBands);
    nextBands[index] = db.clamp(-12.0, 12.0);
    await _updateDspConfig(
      dspConfig.copyWith(
        eqEnabled: true,
        eqPreset: 'Custom',
        eqBands: nextBands,
      ),
    );
  }

  Future<void> setReverbEnabled(bool enabled) async {
    await _updateDspConfig(dspConfig.copyWith(reverbEnabled: enabled));
  }

  Future<void> setReverbMode(String mode) async {
    await _updateDspConfig(
      dspConfig.copyWith(reverbEnabled: true, reverbMode: mode),
    );
  }

  Future<void> setBassBoost(int strength) async {
    await _updateDspConfig(
      dspConfig.copyWith(bassBoost: strength.clamp(0, 1000)),
    );
  }

  Future<void> setAudio8DEnabled(bool enabled) async {
    await _updateDspConfig(dspConfig.copyWith(audio8DEnabled: enabled));
  }

  Future<void> setLoudnessGain(int gainMb) async {
    await _updateDspConfig(
      dspConfig.copyWith(loudnessGainMb: gainMb.clamp(0, 600)),
    );
  }

  Future<void> resetDsp() async {
    await _updateDspConfig(const DspConfig());
  }

  void toggleShuffle() {
    HapticFeedback.lightImpact();
    _isShuffle = !_isShuffle;
    _queuedShuffleNextId = null;
    notifyListeners();
  }

  void cycleRepeatMode() {
    HapticFeedback.lightImpact();
    switch (_repeatMode) {
      case RepeatMode.off:
        _repeatMode = RepeatMode.all;
        showNotice('Lặp lại toàn bộ danh sách');
        break;
      case RepeatMode.all:
        _repeatMode = RepeatMode.one;
        showNotice('Lặp lại 1 bài hát');
        break;
      case RepeatMode.one:
        _repeatMode = RepeatMode.off;
        showNotice('Đã tắt lặp lại');
        break;
    }
    final nativeMode = _sleepTimer.state.mode == SleepTimerMode.endOfTrack
        ? RepeatMode.off
        : _repeatMode;
    unawaited(audioHandler.setNativeLoopMode(nativeMode));
    notifyListeners();
  }

  void addToQueue(Track track, {bool showDefaultNotice = true}) {
    final cid = canonicalJamTrackId(track.id);
    if (!_queue.any((t) => canonicalJamTrackId(t.id) == cid)) {
      _queue = [..._queue, track];
      notifyListeners();
      if (!_applyingRemoteJamSync && KhangJamService.instance.isHost) {
        unawaited(_broadcastJamHostSync());
      }
      if (showDefaultNotice) {
        showNotice('Đã thêm "${track.title}" vào danh sách chờ');
      }
    }
  }

  void removeFromQueue(String trackId) {
    final cid = canonicalJamTrackId(trackId);
    if (_queuedShuffleNextId != null &&
        canonicalJamTrackId(_queuedShuffleNextId!) == cid) {
      _queuedShuffleNextId = null;
    }
    _queue = _queue.where((t) => canonicalJamTrackId(t.id) != cid).toList();
    notifyListeners();
    if (!_applyingRemoteJamSync && KhangJamService.instance.isHost) {
      unawaited(_broadcastJamHostSync());
    }
  }

  void clearUpcomingQueue() {
    HapticFeedback.lightImpact();
    _queuedShuffleNextId = null;
    if (_currentTrack != null) {
      _queue = [_currentTrack!];
    } else {
      _queue = [];
    }
    notifyListeners();
    if (!_applyingRemoteJamSync && KhangJamService.instance.isHost) {
      unawaited(_broadcastJamHostSync());
    }
    showNotice('Đã xóa danh sách chờ');
  }

  Future<void> skipNext({bool isManual = true}) async {
    if (!_applyingRemoteJamSync && _blockIfJamGuest()) return;
    if (isManual) HapticFeedback.lightImpact();
    if (_queue.isEmpty || _currentTrack == null) return;
    final Track? target = (_isShuffle && _queue.length > 1)
        ? _resolveShuffleNextTrack()
        : nextTrack;

    if (target == null) return;
    if (_isPlaying &&
        _crossfadeEnabled &&
        _crossfadeDuration > 0 &&
        audioHandler.isStandbyReadyFor(target.id)) {
      await _executeTrueCrossfade(target, isManual: isManual);
      return;
    }
    await _playTrackInternal(
      target,
      contextQueue: _queue,
      isManualSwitch: isManual,
      transitionDirection: 1,
    );
  }

  Future<void> skipPrevious() async {
    if (!_applyingRemoteJamSync && _blockIfJamGuest()) return;
    HapticFeedback.lightImpact();
    if (_position.inSeconds > 3) {
      await seekTo(Duration.zero);
      return;
    }
    if (_queue.isEmpty || _currentTrack == null) return;
    final idx = _queue.indexWhere((t) => t.id == _currentTrack!.id);
    if (idx > 0) {
      await _playTrackInternal(
        _queue[idx - 1],
        contextQueue: _queue,
        isManualSwitch: true,
        transitionDirection: -1,
      );
    } else {
      await seekTo(Duration.zero);
    }
  }

  void _handleTrackCompleted() {
    final finishedTrack = _currentTrack;
    if (finishedTrack != null && isPodcastTrack(finishedTrack)) {
      unawaited(removePodcastContinue(finishedTrack.id));
    }
    if (_sleepTimer.handleTrackCompleted()) {
      unawaited(audioHandler.pause());
      return;
    }
    if (KhangJamService.instance.isGuest) {
      unawaited(audioHandler.pause());
      return;
    }
    final bool shouldContinue =
        (_repeatMode == RepeatMode.one && _currentTrack != null) ||
            nextTrack != null ||
            (_autoplayRadioEnabled && _currentTrack != null);
    if (shouldContinue) {
      audioHandler.markTransitioningToNextTrack();
    }
    if (_repeatMode == RepeatMode.one && _currentTrack != null) {
      unawaited(() async {
        try {
          await seekTo(Duration.zero);
          await audioHandler.play();
        } catch (_) {
          try {
            await audioHandler.stop();
          } catch (_) {}
        }
      }());
    } else if (nextTrack == null &&
        _autoplayRadioEnabled &&
        _currentTrack != null) {
      unawaited(() async {
        try {
          await _ensureInfiniteQueue(_currentTrack!);
          if (nextTrack != null) {
            await skipNext(isManual: false);
          } else {
            await audioHandler.stop();
          }
        } catch (_) {
          try {
            await audioHandler.stop();
          } catch (_) {}
        }
      }());
    } else if (nextTrack != null) {
      unawaited(
        skipNext(isManual: false).catchError((_) async {
          try {
            await audioHandler.stop();
          } catch (_) {}
        }),
      );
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

    final record = await OfflineDownloadService.downloadSingleTrack(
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
      final err = OfflineDownloadService.lastError;
      showNotice(
        err != null && err.isNotEmpty
            ? 'Lỗi tải "${track.title}": $err'
            : 'Không thể tải "${track.title}". Vui lòng thử lại.',
      );
    }
  }

  Future<void> deleteDownload(String trackId) async {
    HapticFeedback.lightImpact();
    await OfflineDownloadService.deleteDownload(trackId);
    _downloads = _downloads.where((d) => d.track.id != trackId).toList();
    notifyListeners();
    showNotice('Đã xóa bản tải xuống');
  }

  List<Track> getOfflineAlbumTracks(OfflineAlbumRecord album) {
    final map = {for (final d in _downloads) d.track.id: d.track};
    return album.trackIds
        .map((id) => map[id])
        .whereType<Track>()
        .toList();
  }

  void cancelAlbumDownload(String albumId) {
    HapticFeedback.lightImpact();
    AlbumDownloadManager.cancelAlbumDownload(albumId);
    _albumDownloadProgress.remove(albumId);
    notifyListeners();
    showNotice('Đã hủy tải album');
  }

  void _upsertDownloadedAlbumPlaylist(
    AlbumSummary album,
    List<Track> downloadedTracks,
  ) {
    if (downloadedTracks.isEmpty) return;
    final playlistId = 'album_pl_${album.id}';
    final targetNameLower = album.title.trim().toLowerCase();

    final existingIdx = _customPlaylists.indexWhere(
      (pl) =>
          pl.id == playlistId ||
          pl.name.trim().toLowerCase() == targetNameLower,
    );

    if (existingIdx >= 0) {
      final existing = _customPlaylists[existingIdx];
      final merged = <Track>[];
      final seen = <String>{};
      for (final t in [...downloadedTracks, ...existing.tracks]) {
        if (seen.add(t.id)) merged.add(t);
      }
      final updated = existing.copyWith(
        artworkUrl: existing.artworkUrl?.isNotEmpty == true
            ? existing.artworkUrl
            : album.artworkUrl,
        tracks: merged,
      );
      _customPlaylists = [
        updated,
        ..._customPlaylists.where((pl) => pl.id != existing.id),
      ];
    } else {
      final created = Playlist(
        id: playlistId,
        name: album.title.trim().isNotEmpty ? album.title.trim() : 'Album đã tải',
        description: 'Album đã tải ngoại tuyến • ${album.artist}',
        owner: 'Album đã tải',
        artworkUrl: album.artworkUrl,
        tracks: downloadedTracks,
        type: 'album',
      );
      _customPlaylists = [created, ..._customPlaylists];
    }

    unawaited(_persistLocalLibrary());
    _triggerAutoCloudSync();
  }

  Future<void> downloadFullAlbum({
    required String albumId,
    required String albumTitle,
    String? coverUrl,
    String artist = '',
    required List<Track> tracks,
  }) async {
    HapticFeedback.mediumImpact();
    if (AlbumDownloadManager.isDownloadingAlbum(albumId)) return;

    var tracksToDownload = List<Track>.from(tracks);
    String resolvedCover = coverUrl ?? '';

    if (tracksToDownload.isEmpty && albumId.isNotEmpty) {
      showNotice('Đang lấy danh sách bài hát của "$albumTitle"...');
      try {
        final full = await MusicApiService.fetchAlbumDetail(
          AlbumSummary(
            id: albumId,
            title: albumTitle,
            artist: artist,
            artworkUrl: resolvedCover,
          ),
        );
        tracksToDownload = List<Track>.from(full.tracks);
        if (resolvedCover.isEmpty) resolvedCover = full.artworkUrl;
      } catch (_) {}
    }

    if (tracksToDownload.isEmpty) {
      showNotice('Album chưa có danh sách bài hát.');
      return;
    }

    final effectiveAlbum = AlbumSummary(
      id: albumId,
      title: albumTitle,
      artist: artist,
      artworkUrl: resolvedCover.isNotEmpty
          ? resolvedCover
          : tracksToDownload.first.artworkUrl,
      trackCount: tracksToDownload.length,
      tracks: tracksToDownload,
    );

    _albumDownloadProgress[albumId] = (
      completed: 0,
      total: tracksToDownload.length,
    );
    notifyListeners();

    final record = await AlbumDownloadManager.downloadAlbum(
      effectiveAlbum,
      onTrackProgress: (trackId, pct) {
        if (pct == null) {
          _downloadProgress.remove(trackId);
        } else {
          _downloadProgress[trackId] = pct;
        }
        if (!_downloadProgressController.isClosed) {
          _downloadProgressController.add((trackId: trackId, percent: pct));
        }
      },
      onTrackDownloaded: (dl) {
        _downloads = [
          dl,
          ..._downloads.where((d) => d.track.id != dl.track.id),
        ];
        notifyListeners();
      },
      onAlbumProgress: (completed, total) {
        _albumDownloadProgress[albumId] = (completed: completed, total: total);
        notifyListeners();
      },
    );

    _albumDownloadProgress.remove(albumId);
    if (record != null) {
      _offlineAlbums = [
        record,
        ..._offlineAlbums.where((a) => a.albumId != record.albumId),
      ];
      final downloadedIdSet = record.trackIds.toSet();
      final orderedDownloadedTracks = tracksToDownload
          .where((t) => downloadedIdSet.contains(t.id))
          .toList();
      _upsertDownloadedAlbumPlaylist(effectiveAlbum, orderedDownloadedTracks);
      notifyListeners();
      showNotice(
        'Đã tải xong ${orderedDownloadedTracks.length} bài và tạo Playlist "$albumTitle"',
      );
    } else {
      notifyListeners();
      final err = OfflineDownloadService.lastError;
      showNotice(
        err != null && err.isNotEmpty
            ? 'Không thể tải album "$albumTitle": $err'
            : 'Không thể tải album "$albumTitle". Vui lòng thử lại.',
      );
    }
  }

  Future<void> downloadAlbum(AlbumSummary album) {
    return downloadFullAlbum(
      albumId: album.id,
      albumTitle: album.title,
      coverUrl: album.artworkUrl,
      artist: album.artist,
      tracks: album.tracks,
    );
  }

  Future<void> deleteOfflineAlbum(String albumId) async {
    HapticFeedback.lightImpact();
    await AlbumDownloadManager.deleteOfflineAlbum(albumId);
    _offlineAlbums = _offlineAlbums.where((a) => a.albumId != albumId).toList();
    notifyListeners();
    showNotice('Đã xóa album khỏi mục ngoại tuyến');
  }

  @override
  void dispose() {
    _disposed = true;
    _authSub?.cancel();
    for (final sub in _playerSubs) {
      sub.cancel();
    }
    _playerSubs.clear();
    _searchDebounce?.cancel();
    _rapidSwitchDebounce?.cancel();
    _rapidSwitchDebounce = null;
    _completePendingRapidSwitch();
    if (_activeResolveCancelToken != null &&
        !_activeResolveCancelToken!.isCancelled) {
      _activeResolveCancelToken!.cancel('disposed');
    }
    _noticeTimer?.cancel();
    _prefetchTimer?.cancel();
    _jamHeartbeatTimer?.cancel();
    final jam = KhangJamService.instance;
    jam.removeListener(_onJamStateChanged);
    jam.onSyncRequested = null;
    jam.onHostSyncReceived = null;
    jam.onQueueAddReceived = null;
    jam.onQueueRemoveReceived = null;
    _connectivitySub?.cancel();
    _connectivity.dispose();
    _sleepTimer.dispose();
    _downloadProgressController.close();
    SupabaseSyncService.unsubscribeFromUserLibrary();
    SupabaseSyncService.cancelScheduledCloudSync();
    unawaited(audioHandler.dispose());
    super.dispose();
  }
}

class WrappedTrackStat {
  final String trackId;
  final String title;
  final String artist;
  final String album;
  final String artworkUrl;
  final int plays;
  final int seconds;

  const WrappedTrackStat({
    required this.trackId,
    required this.title,
    required this.artist,
    required this.album,
    required this.artworkUrl,
    required this.plays,
    required this.seconds,
  });

  Track toTrack() => Track(
        id: trackId,
        title: title,
        artist: artist,
        album: album,
        artworkUrl: artworkUrl,
        duration: plays > 0 ? (seconds ~/ plays) : 0,
      );
}

class WrappedArtistStat {
  final String artist;
  final String artworkUrl;
  final int plays;
  final int seconds;

  const WrappedArtistStat({
    required this.artist,
    required this.artworkUrl,
    required this.plays,
    required this.seconds,
  });
}

class WrappedSummary {
  final int year;
  final int totalMinutes;
  final int totalPlays;
  final int activeDays;
  final int uniqueTracks;
  final int uniqueArtists;
  final WrappedTrackStat? topTrack;
  final List<WrappedTrackStat> top5Tracks;
  final WrappedArtistStat? topArtist;
  final List<WrappedArtistStat> top5Artists;
  final int topArtistSharePct;
  final List<int> monthSeconds;
  final int peakMonthIdx;
  final String rhythmLabel;
  final String personaTitle;
  final String personaDesc;
  final String topGenre;

  const WrappedSummary({
    required this.year,
    required this.totalMinutes,
    required this.totalPlays,
    required this.activeDays,
    required this.uniqueTracks,
    required this.uniqueArtists,
    required this.topTrack,
    required this.top5Tracks,
    required this.topArtist,
    required this.top5Artists,
    required this.topArtistSharePct,
    required this.monthSeconds,
    required this.peakMonthIdx,
    required this.rhythmLabel,
    required this.personaTitle,
    required this.personaDesc,
    required this.topGenre,
  });
}

final RegExp _wrappedVnDiacriticRe = RegExp(
  r'[àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ]',
  caseSensitive: false,
);

final RegExp _wrappedEmojiNoBulletRe = RegExp(
  r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE0E}\u{FE0F}♪♫♬★☆▶►]+',
  unicode: true,
);

final RegExp _wrappedEmojiAllRe = RegExp(
  r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE0E}\u{FE0F}♪♫♬★☆▶►•]+',
  unicode: true,
);

const String _wrappedNoiseTerm =
    r'(?:official\s*(?:music\s*)?(?:video|mv|audio|lyric(?:s)?(?:\s*video)?)'
    r'|official\s+m/v'
    r'|m/v\s+official'
    r'|mv\s+official'
    r'|audio\s+official'
    r'|lyric(?:s)?\s+video'
    r'|video\s+lyric(?:s)?'
    r'|full\s+audio'
    r'|music\s+video'
    r'|visualizer'
    r'|karaoke'
    r'|vietsub'
    r'|lyrics?'
    r'|m/v'
    r'|mv'
    r'|audio'
    r'|acoustic'
    r'|official'
    r'|4k'
    r'|hd)';

final RegExp _wrappedBracketContentRe = RegExp(
  r'\s*(?:\(([^)]*)\)|\[([^\]]*)\]|【([^】]*)】|「([^」]*)」|『([^』]*)』)',
);

final RegExp _wrappedNoiseOnlyInnerRe = RegExp(
  '^[\\s|\\-–—•/,&+]*$_wrappedNoiseTerm(?:[\\s|\\-–—•/,&+]+$_wrappedNoiseTerm)*[\\s|\\-–—•/,&+]*\$',
  caseSensitive: false,
);

final RegExp _wrappedTrailingNoiseRe = RegExp(
  '\\s*(?:\\||-|–|—|•|/)\\s*$_wrappedNoiseTerm(?:[\\s|\\-–—•/,&+]+$_wrappedNoiseTerm)*\\s*\$',
  caseSensitive: false,
);

String cleanWrappedTrackArtist(String artist) {
  final original = artist.trim();
  if (original.isEmpty) return '';
  var cleaned = original.replaceAll(_wrappedEmojiAllRe, ' ');
  cleaned = cleaned.replaceAll(
    RegExp(r'\s*[-–—]\s*topic\s*$', caseSensitive: false),
    '',
  );
  cleaned = cleaned.replaceAll(RegExp(r'\s+'), ' ').trim();
  return cleaned.isNotEmpty ? cleaned : original;
}

String cleanWrappedTrackTitle(String title, {String artist = ''}) {
  final original = title.trim();
  if (original.isEmpty) return '';

  String stripTags(String input) {
    var s = input.replaceAllMapped(_wrappedBracketContentRe, (m) {
      final inner = (m.group(1) ??
              m.group(2) ??
              m.group(3) ??
              m.group(4) ??
              m.group(5) ??
              '')
          .trim();
      if (inner.isNotEmpty && _wrappedNoiseOnlyInnerRe.hasMatch(inner)) {
        return ' ';
      }
      return m.group(0)!;
    });
    while (true) {
      final next = s.replaceAll(_wrappedTrailingNoiseRe, '').trim();
      if (next == s) break;
      s = next;
    }
    return s;
  }

  var cleaned = original.replaceAll(_wrappedEmojiNoBulletRe, ' ');
  cleaned = cleaned.replaceAll(RegExp(r'\s+'), ' ').trim();
  cleaned = stripTags(cleaned);
  cleaned = cleaned.replaceAll('•', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  final cleanedArtist = cleanWrappedTrackArtist(artist);
  if (cleanedArtist.isNotEmpty) {
    final escapedArtist = RegExp.escape(cleanedArtist);
    final prefixRe = RegExp(
      '^$escapedArtist\\s*(?:[-–—|])\\s*',
      caseSensitive: false,
    );
    final suffixRe = RegExp(
      '\\s*(?:[-–—|])\\s*$escapedArtist\$',
      caseSensitive: false,
    );
    final withoutPrefix = cleaned.replaceFirst(prefixRe, '').trim();
    if (withoutPrefix.isNotEmpty) {
      cleaned = withoutPrefix;
    }
    final withoutSuffix = cleaned.replaceFirst(suffixRe, '').trim();
    if (withoutSuffix.isNotEmpty) {
      cleaned = withoutSuffix;
    }
    cleaned = stripTags(cleaned);
  }

  cleaned = cleaned
      .replaceAll(RegExp(r'^[\s|\-–—/•]+|[\s|\-–—/•]+$'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return cleaned.isNotEmpty ? cleaned : original;
}

String detectWrappedGenre(String title, String artist, int durationSec) {
  final hay = '$title $artist'.toLowerCase();
  if (durationSec >= 780 || hay.contains('podcast') || hay.contains('vietcetera')) {
    return 'Podcast';
  }
  if (const ['mck', 'hieuthuhai', 'low g', 'obito', 'tlinh', 'rhyder', 'rap']
      .any(hay.contains)) {
    return 'Rap / Hip-hop';
  }
  if (const ['vũ.', 'ngọt', 'chillies', 'ballad', 'indie', 'buitruonglinh']
      .any(hay.contains)) {
    return 'Ballad / Indie';
  }
  if (!_wrappedVnDiacriticRe.hasMatch(hay)) {
    return 'US-UK';
  }
  return 'V-Pop';
}

WrappedSummary computeWrappedSummary({
  required List<PlayHistoryRecord> records,
  required List<Track> history,
  required List<Track> likedSongs,
  bool isEn = false,
  DateTime? now,
}) {
  final refNow = now ?? DateTime.now();
  final currentYear = refNow.year;
  final yearRecords = records
      .where(
        (r) =>
            r.playedAt > 0 &&
            DateTime.fromMillisecondsSinceEpoch(r.playedAt).year == currentYear,
      )
      .toList();

  var totalSeconds = 0;
  final trackMap = <String, WrappedTrackStat>{};
  final artistMap = <String, WrappedArtistStat>{};
  final genreCounts = <String, int>{};
  final hourBuckets = <int>[0, 0, 0, 0];
  final monthSeconds = List<int>.filled(12, 0);
  final activeDaySet = <String>{};

  void countGenre(String title, String artist, int dur) {
    final g = detectWrappedGenre(title, artist, dur);
    genreCounts[g] = (genreCounts[g] ?? 0) + 1;
  }

  if (yearRecords.isNotEmpty) {
    for (final r in yearRecords) {
      final dur = r.durationListened > 0 ? r.durationListened : 0;
      totalSeconds += dur;

      final cleanArtist = cleanWrappedTrackArtist(r.artist);
      final cleanTitle = cleanWrappedTrackTitle(r.title, artist: cleanArtist);

      final prevT = trackMap[r.trackId];
      trackMap[r.trackId] = WrappedTrackStat(
        trackId: r.trackId,
        title: cleanTitle,
        artist: cleanArtist,
        album: r.album.isNotEmpty ? r.album : cleanTitle,
        artworkUrl: r.artworkUrl,
        plays: (prevT?.plays ?? 0) + 1,
        seconds: (prevT?.seconds ?? 0) + dur,
      );

      final splitArtist = cleanArtist.split(',').first.trim();
      final primaryArtist = splitArtist.isNotEmpty ? splitArtist : cleanArtist;
      final aKey = primaryArtist.toLowerCase();
      if (aKey.isNotEmpty) {
        final prevA = artistMap[aKey];
        artistMap[aKey] = WrappedArtistStat(
          artist: prevA?.artist ?? primaryArtist,
          artworkUrl: prevA?.artworkUrl ?? r.artworkUrl,
          plays: (prevA?.plays ?? 0) + 1,
          seconds: (prevA?.seconds ?? 0) + dur,
        );
      }

      final dt = DateTime.fromMillisecondsSinceEpoch(r.playedAt);
      final hr = dt.hour;
      if (hr >= 5 && hr < 12) {
        hourBuckets[0]++;
      } else if (hr >= 12 && hr < 17) {
        hourBuckets[1]++;
      } else if (hr >= 17 && hr < 22) {
        hourBuckets[2]++;
      } else {
        hourBuckets[3]++;
      }

      monthSeconds[(dt.month - 1).clamp(0, 11)] += dur;
      activeDaySet.add('${dt.year}-${dt.month}-${dt.day}');
      countGenre(cleanTitle, cleanArtist, dur);
    }
  } else {
    final fallback = [...history, ...likedSongs];
    for (final tr in fallback) {
      final dur = tr.duration > 0 ? tr.duration : 0;
      totalSeconds += dur;

      final cleanArtist = cleanWrappedTrackArtist(tr.artist);
      final cleanTitle = cleanWrappedTrackTitle(tr.title, artist: cleanArtist);

      final prevT = trackMap[tr.id];
      trackMap[tr.id] = WrappedTrackStat(
        trackId: tr.id,
        title: cleanTitle,
        artist: cleanArtist,
        album: tr.album.isNotEmpty ? tr.album : cleanTitle,
        artworkUrl: tr.artworkUrl,
        plays: (prevT?.plays ?? 0) + 1,
        seconds: (prevT?.seconds ?? 0) + dur,
      );

      final splitArtist = cleanArtist.split(',').first.trim();
      final primaryArtist = splitArtist.isNotEmpty ? splitArtist : cleanArtist;
      final aKey = primaryArtist.toLowerCase();
      if (aKey.isNotEmpty) {
        final prevA = artistMap[aKey];
        artistMap[aKey] = WrappedArtistStat(
          artist: prevA?.artist ?? primaryArtist,
          artworkUrl: prevA?.artworkUrl ?? tr.artworkUrl,
          plays: (prevA?.plays ?? 0) + 1,
          seconds: (prevA?.seconds ?? 0) + dur,
        );
      }
      countGenre(cleanTitle, cleanArtist, dur);
    }
  }

  final topTracks = trackMap.values.toList()
    ..sort((a, b) {
      if (b.plays != a.plays) return b.plays.compareTo(a.plays);
      if (b.seconds != a.seconds) return b.seconds.compareTo(a.seconds);
      return a.trackId.compareTo(b.trackId);
    });
  final topArtists = artistMap.values.toList()
    ..sort((a, b) {
      if (b.plays != a.plays) return b.plays.compareTo(a.plays);
      if (b.seconds != a.seconds) return b.seconds.compareTo(a.seconds);
      return a.artist.compareTo(b.artist);
    });
  final topGenres = genreCounts.entries.toList()
    ..sort((a, b) {
      final byCount = b.value.compareTo(a.value);
      return byCount != 0 ? byCount : a.key.compareTo(b.key);
    });

  var peakBucket = 2;
  var maxBucketVal = -1;
  for (var i = 0; i < 4; i++) {
    if (hourBuckets[i] > maxBucketVal) {
      maxBucketVal = hourBuckets[i];
      peakBucket = i;
    }
  }

  var peakMonthIdx = (refNow.month - 1).clamp(0, 11);
  var maxMonthVal = -1;
  for (var m = 0; m < 12; m++) {
    if (monthSeconds[m] > maxMonthVal) {
      maxMonthVal = monthSeconds[m];
      peakMonthIdx = m;
    }
  }

  final rhythmLabels = isEn
      ? const [
          'Morning (05:00 – 12:00)',
          'Afternoon (12:00 – 17:00)',
          'Evening (17:00 – 22:00)',
          'Night Owl (22:00 – 05:00)',
        ]
      : const [
          'Buổi sáng (05:00 – 12:00)',
          'Buổi chiều (12:00 – 17:00)',
          'Buổi tối (17:00 – 22:00)',
          'Đêm khuya (22:00 – 05:00)',
        ];

  final totalPlays =
      yearRecords.isNotEmpty ? yearRecords.length : history.length + likedSongs.length;

  var personaTitle = isEn ? 'Sound Explorer' : 'Nhà thám hiểm âm thanh';
  var personaDesc = isEn
      ? 'You balance fresh discoveries with timeless favorites across moods.'
      : 'Bạn cân bằng giữa những giai điệu mới mẻ và các bản hit quen thuộc theo từng khoảnh khắc.';

  if (peakBucket == 3 && maxBucketVal > 0) {
    personaTitle = isEn ? 'Midnight Listener' : 'Tâm hồn đồng điệu đêm khuya';
    personaDesc = isEn
        ? 'Your deepest listening sessions happen after dark when the world slows down.'
        : 'Những giờ nghe nhạc sâu lắng nhất của bạn luôn diễn ra khi màn đêm buông xuống.';
  } else if (artistMap.length >= 15) {
    personaTitle = isEn ? 'Eclectic Curator' : 'Người sưu tầm đa sắc';
    personaDesc = isEn
        ? 'You explored ${artistMap.length} distinct artists — never staying in one lane for long.'
        : 'Bạn đã đi qua ${artistMap.length} nghệ sĩ khác nhau với gu thưởng thức rộng mở.';
  } else if (topArtists.isNotEmpty &&
      totalPlays > 0 &&
      topArtists.first.plays / totalPlays >= 0.35) {
    personaTitle = isEn ? 'Devoted Listener' : 'Tín đồ trung thành';
    personaDesc = isEn
        ? '${topArtists.first.artist} defined your soundtrack in $currentYear.'
        : '${topArtists.first.artist} là thanh âm định hình nên năm $currentYear của bạn.';
  }

  final topArtistSharePct = (topArtists.isNotEmpty && totalPlays > 0)
      ? ((topArtists.first.plays / totalPlays) * 100).round().clamp(1, 100)
      : 0;

  final computedMinutes = (totalSeconds / 60).round();

  return WrappedSummary(
    year: currentYear,
    totalMinutes: computedMinutes < 0 ? 0 : computedMinutes,
    totalPlays: totalPlays,
    activeDays:
        activeDaySet.isNotEmpty ? activeDaySet.length : (totalPlays > 0 ? 1 : 0),
    uniqueTracks: trackMap.length,
    uniqueArtists: artistMap.length,
    topTrack: topTracks.isNotEmpty ? topTracks.first : null,
    top5Tracks: topTracks.take(5).toList(),
    topArtist: topArtists.isNotEmpty ? topArtists.first : null,
    top5Artists: topArtists.take(5).toList(),
    topArtistSharePct: topArtistSharePct,
    monthSeconds: monthSeconds,
    peakMonthIdx: peakMonthIdx,
    rhythmLabel: rhythmLabels[peakBucket],
    personaTitle: personaTitle,
    personaDesc: personaDesc,
    topGenre: topGenres.isNotEmpty ? topGenres.first.key : 'V-Pop',
  );
}
