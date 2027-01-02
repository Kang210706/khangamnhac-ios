import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import '../models/music_models.dart';
import 'dsp_service.dart';
import 'lockscreen_artwork_cache.dart';

typedef AudioPlayerFactory = AudioPlayer Function();

class KhangAudioHandler extends BaseAudioHandler with SeekHandler {
  final AudioPlayerFactory _playerFactory;
  late AudioPlayer _playerA;
  late AudioPlayer _playerB;

  bool _isPlayerAActive = true;
  String? _standbyTrackId;
  bool _standbyReady = false;
  bool _standbyIsLocal = false;
  bool _crossfadeEnabled = false;
  double _playbackSpeed = 1.0;
  bool _isInBackground = false;
  bool _crossfadeInProgress = false;
  Track? _crossfadeIncomingTrack;
  void Function()? _onCrossfadeFailed;
  AudioPlayer? _fadingOutPlayer;
  AudioPlayer? _fadingInPlayer;
  Future<AudioSession?>? _sessionFuture;
  Future<void> _commandChain = Future<void>.value();
  ConcatenatingAudioSource? _playlistA;
  ConcatenatingAudioSource? _playlistB;
  final List<Track> _playlistTracksA = [];
  final List<Track> _playlistTracksB = [];

  final StreamController<bool> _playingCtrl =
      StreamController<bool>.broadcast();
  final StreamController<Duration> _positionCtrl =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _durationCtrl =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _bufferedCtrl =
      StreamController<Duration>.broadcast();
  final StreamController<bool> _bufferingCtrl =
      StreamController<bool>.broadcast();

  void Function()? onSkipNextCallback;
  void Function()? onSkipPreviousCallback;
  void Function()? onTrackCompletedCallback;
  void Function(Track track)? onNativeQueueAdvancedCallback;
  void Function(Track track)? onReadyForPreloadCallback;
  void Function(Track track, String reason, {Duration? resumePosition})?
      onPlaybackFailureCallback;
  String? Function(String trackId)? resolveOfflineArtworkPath;

  final List<StreamSubscription<dynamic>> _sessionSubs = [];
  final List<StreamSubscription<dynamic>> _subsA = [];
  final List<StreamSubscription<dynamic>> _subsB = [];
  Timer? _stallWatchdog;
  Timer? _midTrackStallTimer;
  Timer? _expectingPlayTimer;
  Timer? _crossfadeTimer;
  Timer? _sleepFadeTimer;
  int _sleepFadeGen = 0;
  bool _sleepFadeActive = false;
  double _sleepFadeRestoreVol = 1.0;
  Track? _activeTrack;
  String? _preloadedSignaledTrackId;
  String? _prematureEofRecoveredKey;
  Duration _lastWatchdogPos = Duration.zero;
  Duration _watchdogAnchorPos = Duration.zero;
  bool _wasPlayingBeforeInterruption = false;
  bool _sessionConfigured = false;
  bool _isBuffering = false;
  bool _isPlaying = false;
  bool _expectingPlay = false;
  bool _transitioningToNextTrack = false;
  bool _completedDispatched = false;
  int _openGeneration = 0;
  int _failedGeneration = -1;
  int _recoveredActiveGen = -1;
  bool _pausedDuringOpen = false;
  DateTime _lastOpenAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _lastResolvedMs = 0;
  String _activeSourceLabel = 'NETWORK';
  String _standbySourceLabel = 'STANDBY_PRELOAD';
  bool _loggedFirstFrame = false;
  Duration _position = Duration.zero;
  Duration _buffered = Duration.zero;
  Duration _duration = Duration.zero;
  int _expectedDurationSec = 0;
  int _standbyExpectedDurationSec = 0;
  DateTime _lastPositionBroadcastAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastNativeAdvanceAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _didCorrectPostAdvancePos = false;

  MediaItem _buildMediaItem(
    Track track,
    Duration duration, {
    String? localArtPath,
  }) {
    final resolvedLocal = localArtPath ??
        resolveOfflineArtworkPath?.call(track.id) ??
        LockscreenArtworkCache.instance.peekCachedPath(
          track.id,
          track.artworkUrl,
        );
    final hasValidLocal = resolvedLocal != null &&
        resolvedLocal.isNotEmpty &&
        File(resolvedLocal).existsSync();

    if (hasValidLocal) {
      return MediaItem(
        id: track.id,
        title: track.title,
        artist: track.artist,
        album: track.album,
        duration: duration > Duration.zero ? duration : null,
        artUri: Uri.file(resolvedLocal),
        extras: {'artCacheFile': resolvedLocal},
      );
    }

    final safeUrl = LockscreenArtworkCache.safeImmediateUrl(track.artworkUrl);
    final parsedArt = Uri.tryParse(safeUrl);
    final safeArt = (parsedArt != null &&
            (parsedArt.scheme == 'http' ||
                parsedArt.scheme == 'https' ||
                parsedArt.scheme == 'file' ||
                parsedArt.scheme == 'content'))
        ? parsedArt
        : null;
    return MediaItem(
      id: track.id,
      title: track.title,
      artist: track.artist,
      album: track.album,
      duration: duration > Duration.zero ? duration : null,
      artUri: safeArt,
    );
  }

  void _publishMediaItem(Track track, Duration duration) {
    final item = _buildMediaItem(track, duration);
    mediaItem.add(item);
    final hasLocalFile = item.extras?['artCacheFile'] is String;
    if (!hasLocalFile) {
      unawaited(_hydrateLockscreenArtwork(track));
    }
  }

  Future<void> _hydrateLockscreenArtwork(Track track) async {
    final offlinePath = resolveOfflineArtworkPath?.call(track.id);
    final localPath = await LockscreenArtworkCache.instance.resolveLocalPath(
      track,
      offlineArtworkPath: offlinePath,
    );
    if (_disposed || localPath == null || _activeTrack?.id != track.id) return;
    final current = mediaItem.value;
    if (current != null &&
        current.id == track.id &&
        current.extras?['artCacheFile'] == localPath) {
      return;
    }
    mediaItem.add(_buildMediaItem(track, _duration, localArtPath: localPath));
  }

  static Duration sanitizeDuration(Duration? raw, {int expectedSec = 0}) {
    if (raw == null || raw <= Duration.zero) {
      return expectedSec > 0 ? Duration(seconds: expectedSec) : Duration.zero;
    }
    if (expectedSec >= 30 && raw.inSeconds > (expectedSec * 1.35 + 20)) {
      return Duration(seconds: expectedSec);
    }
    return raw;
  }
  LoopMode _loopMode = LoopMode.off;
  bool _disposed = false;

  static AudioPlayer _createConfiguredPlayer() {
    if (Platform.isAndroid) {
      return AudioPlayer(
        handleInterruptions: false,
        handleAudioSessionActivation: false,
        audioLoadConfiguration: const AudioLoadConfiguration(
          androidLoadControl: AndroidLoadControl(
            minBufferDuration: Duration(seconds: 25),
            maxBufferDuration: Duration(seconds: 120),
            bufferForPlaybackDuration: Duration(milliseconds: 120),
            bufferForPlaybackAfterRebufferDuration: Duration(milliseconds: 400),
          ),
        ),
      );
    }
    return AudioPlayer(
      handleInterruptions: false,
      handleAudioSessionActivation: false,
    );
  }

  int? get activeAndroidAudioSessionId => _activePlayer.androidAudioSessionId;

  void _attachDspNow() {
    if (_disposed) return;
    if (Platform.isIOS) {
      if (DspService.instance.config.hasAnyActive) {
        unawaited(DspService.instance.applyToCurrentSession(force: true));
      }
      return;
    }
    if (!Platform.isAndroid) return;
    final sid = _activePlayer.androidAudioSessionId;
    if (sid != null && sid > 0) {
      unawaited(DspService.instance.attachToSession(sid));
    }
    Future<void>.delayed(const Duration(milliseconds: 250), () {
      if (_disposed) return;
      final retrySid = _activePlayer.androidAudioSessionId;
      if (retrySid != null && retrySid > 0) {
        unawaited(DspService.instance.attachToSession(retrySid));
      }
    });
  }

  KhangAudioHandler({@visibleForTesting AudioPlayerFactory? playerFactory})
      : _playerFactory = playerFactory ?? _createConfiguredPlayer {
    _playerA = _playerFactory();
    _playerB = _playerFactory();
    _init();
  }

  Future<T> _withControlTimeout<T>(
    Future<T> future, {
    Duration timeout = const Duration(seconds: 3),
  }) =>
      future.timeout(timeout);

  void _emitFailureOnce(
    int generation,
    Track track,
    String reason, {
    Duration? resumePosition,
  }) {
    if (_disposed || generation != _openGeneration) return;
    if (_failedGeneration == generation) return;
    _failedGeneration = generation;
    onPlaybackFailureCallback?.call(
      track,
      reason,
      resumePosition: resumePosition,
    );
  }

  Future<T> _runSerialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _commandChain = _commandChain.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  void setCrossfadeEnabled(bool enabled) {
    _crossfadeEnabled = enabled;
    if (enabled && !_isInBackground && !_disposed) {
      unawaited(_runSerialized(() => _clearUpcomingHardwareQueue()));
    }
  }

  void setBackgroundMode(bool inBackground) {
    _isInBackground = inBackground;
    if (!inBackground && _crossfadeEnabled && !_disposed) {
      unawaited(_runSerialized(() => _clearUpcomingHardwareQueue()));
    }
  }

  bool get _allowHardwareQueue => !_crossfadeEnabled || _isInBackground;

  Future<void> _clearUpcomingHardwareQueue() async {
    await _trimPlaylistAfterCurrent(_playlistA, _playlistTracksA, _playerA);
    await _trimPlaylistAfterCurrent(_playlistB, _playlistTracksB, _playerB);
  }

  Future<void> _trimPlaylistAfterCurrent(
    ConcatenatingAudioSource? playlist,
    List<Track> tracks,
    AudioPlayer player,
  ) async {
    if (playlist == null || tracks.length <= 1) return;
    final rawIdx = player.currentIndex ?? 0;
    final keepCount = (rawIdx + 1).clamp(1, tracks.length);
    if (tracks.length > keepCount) {
      tracks.removeRange(keepCount, tracks.length);
    }
    if (playlist.length > keepCount) {
      try {
        await _withControlTimeout(
          playlist.removeRange(keepCount, playlist.length),
        );
      } catch (_) {}
    }
  }

  AudioPlayer get _activePlayer => _isPlayerAActive ? _playerA : _playerB;
  AudioPlayer get _standbyPlayer => _isPlayerAActive ? _playerB : _playerA;
  ConcatenatingAudioSource? get _activePlaylist =>
      _isPlayerAActive ? _playlistA : _playlistB;
  List<Track> get _activePlaylistTracks =>
      _isPlayerAActive ? _playlistTracksA : _playlistTracksB;
  AudioPlayer get player => _activePlayer;

  bool get _hasMoreInHardwareQueue {
    if (!_allowHardwareQueue) return false;
    final idx = _activePlayer.currentIndex ?? 0;
    return idx + 1 < _activePlaylistTracks.length;
  }

  bool isTrackInHardwareQueue(String trackId) {
    return _activePlaylistTracks.any((t) => t.id == trackId);
  }

  Future<bool> appendTrackToHardwareQueue({
    required Track track,
    String? localFilePath,
    Uri? proxyUri,
    String? audioUrl,
    Map<String, String>? headers,
  }) async {
    if (_disposed ||
        !_allowHardwareQueue ||
        _crossfadeInProgress ||
        isStandbyReadyFor(track.id)) {
      return false;
    }
    final hasLocal = localFilePath != null && File(localFilePath).existsSync();
    final hasRemote =
        proxyUri != null || (audioUrl != null && audioUrl.isNotEmpty);
    if (!hasLocal && !hasRemote) return false;
    return _runSerialized(() async {
      if (_disposed ||
          !_allowHardwareQueue ||
          _crossfadeInProgress ||
          isStandbyReadyFor(track.id)) {
        return false;
      }
      final playlist = _activePlaylist;
      final tracks = _activePlaylistTracks;
      if (playlist == null ||
          _activeTrack?.id == track.id ||
          tracks.any((t) => t.id == track.id)) {
        return false;
      }
      try {
        final dur = track.duration > 0
            ? Duration(seconds: track.duration)
            : Duration.zero;
        final tag = _buildMediaItem(track, dur);
        final source = hasLocal
            ? AudioSource.file(localFilePath, tag: tag)
            : (proxyUri != null
                ? AudioSource.uri(proxyUri, tag: tag)
                : AudioSource.uri(
                    Uri.parse(audioUrl!),
                    headers: headers,
                    tag: tag,
                  ));
        tracks.add(track);
        await _withControlTimeout(
          playlist.add(source),
          timeout: const Duration(seconds: 5),
        );
        return true;
      } catch (_) {
        tracks.removeWhere((t) => t.id == track.id);
        return false;
      }
    });
  }

  bool get isPlaying => _isPlaying;
  bool get isBuffering => _isBuffering;
  bool get isCrossfading => _crossfadeInProgress || _crossfadeTimer != null;

  bool isStandbyReadyFor(String trackId) {
    return _standbyTrackId == trackId &&
        _standbyReady &&
        _standbyPlayer.processingState == ProcessingState.ready;
  }

  Stream<bool> get playingStream => _playingCtrl.stream;
  Stream<Duration> get positionStream => _positionCtrl.stream;
  Stream<Duration> get durationStream => _durationCtrl.stream;
  Stream<Duration> get bufferedPositionStream => _bufferedCtrl.stream;
  Stream<bool> get bufferingStream => _bufferingCtrl.stream;
  Duration get currentBuffered => _buffered;

  Future<AudioSession?> _ensureAudioSession() async {
    if (Platform.isWindows || _disposed) return null;
    final existing = _sessionFuture;
    if (existing != null) return existing;
    final task = () async {
      final session = await AudioSession.instance;
      if (_disposed) return null;
      if (!_sessionConfigured) {
        await session.configure(const AudioSessionConfiguration.music());
        _sessionConfigured = true;
        _sessionSubs.add(
          session.interruptionEventStream.listen((event) {
            if (event.begin) {
              final sinceOpen =
                  DateTime.now().difference(_lastOpenAt).inMilliseconds;
              if (sinceOpen < 600) return;
              _wasPlayingBeforeInterruption = _isPlaying;
              if (_isPlaying) {
                unawaited(_pauseImpl(manual: false));
              }
            } else {
              if (_wasPlayingBeforeInterruption &&
                  (event.type == AudioInterruptionType.pause ||
                      event.type == AudioInterruptionType.duck)) {
                unawaited(play());
              }
              _wasPlayingBeforeInterruption = false;
            }
          }),
        );

        _sessionSubs.add(
          session.becomingNoisyEventStream.listen((_) {
            if (_isPlaying) {
              unawaited(_pauseImpl(manual: true));
            }
          }),
        );
      }
      return session;
    }();
    _sessionFuture = task;
    try {
      return await task;
    } on MissingPluginException {
      if (_sessionFuture == task) _sessionFuture = null;
      return null;
    } catch (e) {
      if (_sessionFuture == task) _sessionFuture = null;
      rethrow;
    }
  }

  Future<void> _init() async {
    _bindDeckStreams(true, _playerA);
    _bindDeckStreams(false, _playerB);

    if (Platform.isWindows) return;
    try {
      await _ensureAudioSession();
    } catch (_) {}
  }

  Future<void> recoverPlayerInstance({
    bool recoverActive = true,
    int? expectedGeneration,
  }) {
    if (_disposed) return Future.value();
    return _runSerialized(
      () => _recoverPlayerInstanceLocked(
        recoverActive: recoverActive,
        expectedGeneration: expectedGeneration,
      ),
    );
  }

  Future<void> _recoverPlayerInstanceLocked({
    bool recoverActive = true,
    int? expectedGeneration,
    bool skipStop = false,
  }) async {
    if (_disposed) return;
    if (expectedGeneration != null && expectedGeneration != _openGeneration) {
      return;
    }
    if (recoverActive &&
        expectedGeneration != null &&
        _recoveredActiveGen == expectedGeneration) {
      return;
    }

    final bool targetIsA = recoverActive ? _isPlayerAActive : !_isPlayerAActive;
    final targetSubs = targetIsA ? _subsA : _subsB;
    for (final s in targetSubs) {
      await s.cancel();
    }
    targetSubs.clear();

    final oldPlayer = targetIsA ? _playerA : _playerB;
    if (!skipStop) {
      try {
        await oldPlayer.stop().timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
    try {
      await oldPlayer.dispose().timeout(const Duration(seconds: 3));
    } catch (_) {}

    if (Platform.isAndroid && recoverActive) {
      try {
        await DspService.instance
            .releaseAll()
            .timeout(const Duration(seconds: 1));
      } catch (_) {}
    }

    if (!recoverActive) {
      _standbyTrackId = null;
      _standbyReady = false;
      _standbyIsLocal = false;
    }

    final fresh = _playerFactory();
    if (targetIsA) {
      _playerA = fresh;
      _playlistA = null;
      _playlistTracksA.clear();
    } else {
      _playerB = fresh;
      _playlistB = null;
      _playlistTracksB.clear();
    }
    _bindDeckStreams(targetIsA, fresh);
    if (recoverActive && expectedGeneration != null) {
      _recoveredActiveGen = expectedGeneration;
    }
    if (recoverActive &&
        (expectedGeneration == null || expectedGeneration == _openGeneration)) {
      _cancelStallWatchdog();
      _cancelMidTrackStallTimer();
      _cancelExpectingPlayTimer();
      _transitioningToNextTrack = false;
      _completedDispatched = false;
      _expectingPlay = false;
      _emitBuffering(false);
      _emitPlaying(false);
      _broadcastState();
    }
  }

  void _emitPlaying(bool value) {
    if (_isPlaying == value) return;
    _isPlaying = value;
    if (!_playingCtrl.isClosed) _playingCtrl.add(value);
  }

  void _emitBuffering(bool value) {
    if (_isBuffering == value) return;
    _isBuffering = value;
    if (!_bufferingCtrl.isClosed) _bufferingCtrl.add(value);
  }

  void _bindDeckStreams(bool isDeckA, AudioPlayer deck) {
    bool isActive() => isDeckA == _isPlayerAActive && !_disposed;
    final deckSubs = isDeckA ? _subsA : _subsB;

    if (Platform.isAndroid) {
      deckSubs.add(
        deck.androidAudioSessionIdStream.listen((sid) {
          if (sid != null && sid > 0 && isActive()) {
            unawaited(DspService.instance.attachToSession(sid));
          }
        }),
      );
    }

    deckSubs.add(
      deck.playbackEventStream.listen(
        (_) {},
        onError: (Object error, StackTrace _) {
          if (_disposed) return;
          if (_crossfadeInProgress && identical(deck, _fadingInPlayer)) {
            _abortCrossfadeOnIncomingFailure('crossfade_stream_error:$error');
            return;
          }
          if (_crossfadeInProgress || !isActive()) return;
          final active = _activeTrack;
          if (active == null) return;
          final int errGen = _openGeneration;
          _cancelStallWatchdog();
          _cancelMidTrackStallTimer();
          _cancelExpectingPlayTimer();
          _transitioningToNextTrack = false;
          _expectingPlay = false;
          _emitBuffering(false);
          _emitPlaying(false);
          _broadcastState();
          final resumePos = _position > Duration.zero ? _position : null;
          unawaited(
            recoverPlayerInstance(
              recoverActive: true,
              expectedGeneration: errGen,
            ),
          );
          _emitFailureOnce(
            errGen,
            active,
            'stream_error:$error',
            resumePosition: resumePos,
          );
        },
      ),
    );

    deckSubs.add(
      deck.playerStateStream.listen((state) {
        if (_disposed) return;
        if (_crossfadeInProgress && identical(deck, _fadingInPlayer)) {
          if (state.processingState == ProcessingState.idle) {
            _abortCrossfadeOnIncomingFailure('crossfade_incoming_idle');
          }
          return;
        }
        if (isDeckA != _isPlayerAActive) {
          if (state.processingState == ProcessingState.ready &&
              _standbyTrackId != null) {
            _standbyReady = true;
          }
          return;
        }

        final proc = state.processingState;
        if (proc == ProcessingState.completed) {
          if (_crossfadeInProgress ||
              _transitioningToNextTrack ||
              _completedDispatched ||
              _pausedDuringOpen) {
            return;
          }
          _cancelStallWatchdog();
          _cancelMidTrackStallTimer();
          _cancelExpectingPlayTimer();
          _emitBuffering(false);
          if (_hasMoreInHardwareQueue) {
            return;
          }
          final active = _activeTrack;
          final expected = _duration.inSeconds > 0
              ? _duration
              : Duration(seconds: active?.duration ?? 0);
          if (active != null &&
              expected.inSeconds >= 60 &&
              _position.inSeconds >= 5 &&
              _position < expected - const Duration(seconds: 15)) {
            final eofKey = '${active.id}:${_position.inSeconds ~/ 15}';
            if (_prematureEofRecoveredKey != eofKey) {
              _prematureEofRecoveredKey = eofKey;
              _emitBuffering(true);
              _emitFailureOnce(
                _openGeneration,
                active,
                'premature_eof_${_position.inSeconds}s',
                resumePosition: _position,
              );
              return;
            }
          }
          _completedDispatched = true;
          _expectingPlay = false;
          beginBackgroundTransition();
          final int genBefore = _openGeneration;
          onTrackCompletedCallback?.call();
          if (!_disposed && _openGeneration == genBefore && !_expectingPlay) {
            _emitPlaying(false);
            _broadcastState();
          }
          return;
        }
        if (proc != ProcessingState.idle) {
          _completedDispatched = false;
        }

        final buffering = proc == ProcessingState.loading ||
            proc == ProcessingState.buffering;
        _emitBuffering(buffering || _transitioningToNextTrack);
        if (buffering && (_isPlaying || _expectingPlay) && _position > Duration.zero) {
          final active = _activeTrack;
          if (active != null) {
            _startMidTrackStallTimer(active);
          }
        } else {
          _cancelMidTrackStallTimer();
        }

        if (proc == ProcessingState.ready) {
          final active = _activeTrack;
          if (active != null && _preloadedSignaledTrackId != active.id) {
            _preloadedSignaledTrackId = active.id;
            onReadyForPreloadCallback?.call(active);
          }
        }

        if (state.playing) {
          _cancelExpectingPlayTimer();
          _transitioningToNextTrack = false;
          _expectingPlay = false;
          _emitPlaying(true);
          _broadcastState();
          return;
        }

        final sinceOpen = DateTime.now().difference(_lastOpenAt).inMilliseconds;
        if (_transitioningToNextTrack ||
            (_expectingPlay &&
                (sinceOpen < 1200 ||
                    proc == ProcessingState.loading ||
                    proc == ProcessingState.buffering))) {
          return;
        }
        _cancelExpectingPlayTimer();
        _expectingPlay = false;
        _emitPlaying(false);
        _broadcastState();
      }),
    );

    deckSubs.add(
      deck.currentIndexStream.listen((idx) {
        if (!isActive() || idx == null || _crossfadeInProgress) return;
        final tracks = isDeckA ? _playlistTracksA : _playlistTracksB;
        if (idx < 0 || idx >= tracks.length) return;
        final nextTrack = tracks[idx];
        if (_activeTrack?.id == nextTrack.id) return;

        final int advanceGen = ++_openGeneration;
        _pausedDuringOpen = false;
        _completedDispatched = false;
        _loggedFirstFrame = false;
        _lastOpenAt = DateTime.now();
        _lastNativeAdvanceAt = _lastOpenAt;
        _didCorrectPostAdvancePos = false;
        _prematureEofRecoveredKey = null;
        _cancelStallWatchdog();
        _cancelMidTrackStallTimer();
        _cancelExpectingPlayTimer();
        _activeTrack = nextTrack;
        _preloadedSignaledTrackId = nextTrack.id;
        _position = Duration.zero;
        _buffered = Duration.zero;
        if (!_bufferedCtrl.isClosed) _bufferedCtrl.add(Duration.zero);
        _lastPositionBroadcastAt = DateTime.fromMillisecondsSinceEpoch(0);
        _expectedDurationSec = nextTrack.duration > 0 ? nextTrack.duration : 0;
        _duration = nextTrack.duration > 0
            ? Duration(seconds: nextTrack.duration)
            : sanitizeDuration(
                deck.duration,
                expectedSec: _expectedDurationSec,
              );
        _expectingPlay = false;
        _emitBuffering(false);
        _emitPlaying(true);

        _publishMediaItem(nextTrack, _duration);
        if (!_positionCtrl.isClosed) _positionCtrl.add(Duration.zero);
        if (!_durationCtrl.isClosed) {
          _durationCtrl.add(_duration);
        }
        _broadcastState();
        _attachDspNow();
        onNativeQueueAdvancedCallback?.call(nextTrack);
        Future<void>.delayed(const Duration(milliseconds: 250), () {
          if (_disposed || _openGeneration != advanceGen) return;
          _lastPositionBroadcastAt = DateTime.fromMillisecondsSinceEpoch(0);
          _broadcastState();
        });
      }),
    );

    deckSubs.add(
      deck.positionStream.listen((pos) {
        if (!isActive()) return;
        final msSinceAdvance =
            DateTime.now().difference(_lastNativeAdvanceAt).inMilliseconds;
        if (msSinceAdvance < 1200 && pos > const Duration(seconds: 5)) {
          if (Platform.isIOS && !_didCorrectPostAdvancePos) {
            _didCorrectPostAdvancePos = true;
            unawaited(_withControlTimeout(deck.seek(Duration.zero)).catchError((_) {}));
          }
          return;
        }
        _position = pos;
        if (pos > Duration.zero) {
          if (pos != _watchdogAnchorPos) {
            _cancelStallWatchdog();
          }
          if (pos != _lastWatchdogPos) {
            _cancelMidTrackStallTimer();
          }
          if (!_loggedFirstFrame) {
            _loggedFirstFrame = true;
            final firstFrameMs =
                DateTime.now().difference(_lastOpenAt).inMilliseconds;
            final vid = _activeTrack?.id ?? 'unknown';
            debugPrint(
              '[CommercialStream] $vid | Source: $_activeSourceLabel | First audio frame in ${firstFrameMs}ms (resolve ${_lastResolvedMs}ms)',
            );
            debugPrint(
              '[Perf] Play "${_activeTrack?.title ?? vid}" ready in ${firstFrameMs}ms (source=$_activeSourceLabel)',
            );
            _attachDspNow();
          }
          if (_isBuffering) {
            _emitBuffering(false);
          }
          if (!_isPlaying && deck.playing) {
            _cancelExpectingPlayTimer();
            _expectingPlay = false;
            _emitPlaying(true);
          }
        }
        if (!_positionCtrl.isClosed) _positionCtrl.add(pos);
        final now = DateTime.now();
        if (now.difference(_lastPositionBroadcastAt).inMilliseconds >= 1000) {
          _lastPositionBroadcastAt = now;
          _broadcastState();
        }
      }),
    );

    deckSubs.add(
      deck.bufferedPositionStream.listen((buf) {
        if (!isActive()) return;
        _buffered = buf;
        if (!_bufferedCtrl.isClosed) _bufferedCtrl.add(buf);
      }),
    );

    deckSubs.add(
      deck.durationStream.listen((dur) {
        if (_disposed || dur == null) return;
        if (isDeckA != _isPlayerAActive) {
          if (dur > Duration.zero && _standbyTrackId != null) {
            _standbyReady = true;
          }
          return;
        }
        final effectiveDur = sanitizeDuration(
          dur,
          expectedSec: _expectedDurationSec,
        );
        if (effectiveDur <= Duration.zero) return;
        _duration = effectiveDur;
        if (!_durationCtrl.isClosed) _durationCtrl.add(effectiveDur);
        final current = mediaItem.value;
        if (current != null && current.duration != effectiveDur) {
          mediaItem.add(current.copyWith(duration: effectiveDur));
        }
      }),
    );
  }

  void _startStallWatchdog(
    Track track, {
    Duration timeout = const Duration(seconds: 6),
    int? expectedGeneration,
  }) {
    _cancelStallWatchdog();
    final int gen = expectedGeneration ?? _openGeneration;
    final anchor = _position;
    _watchdogAnchorPos = anchor;
    _stallWatchdog = Timer(timeout, () {
      if (_disposed || gen != _openGeneration || _pausedDuringOpen) return;
      if (_activeTrack?.id == track.id && _position == anchor) {
        _cancelExpectingPlayTimer();
        _transitioningToNextTrack = false;
        _expectingPlay = false;
        _emitBuffering(false);
        _emitPlaying(false);
        _broadcastState();
        unawaited(
          recoverPlayerInstance(
            recoverActive: true,
            expectedGeneration: gen,
          ),
        );
        _emitFailureOnce(
          gen,
          track,
          anchor == Duration.zero
              ? 'stall_at_zero'
              : 'stall_at_${anchor.inSeconds}s',
          resumePosition: anchor > Duration.zero ? anchor : null,
        );
      }
    });
  }

  void _cancelStallWatchdog() {
    _stallWatchdog?.cancel();
    _stallWatchdog = null;
  }

  void _startExpectingPlayTimer() {
    _expectingPlayTimer?.cancel();
    _expectingPlayTimer = Timer(const Duration(milliseconds: 1500), () {
      _expectingPlayTimer = null;
      if (_disposed) return;
      if (_expectingPlay && !_transitioningToNextTrack && !_activePlayer.playing) {
        _expectingPlay = false;
        _emitPlaying(false);
        _broadcastState();
      }
    });
  }

  void _cancelExpectingPlayTimer() {
    _expectingPlayTimer?.cancel();
    _expectingPlayTimer = null;
  }

  void _abortCrossfadeOnIncomingFailure(String reason) {
    if (!_crossfadeInProgress) return;
    _crossfadeInProgress = false;
    _crossfadeTimer?.cancel();
    _crossfadeTimer = null;
    final incoming = _fadingInPlayer;
    final onFailed = _onCrossfadeFailed;
    final active = _crossfadeIncomingTrack ?? _activeTrack;
    _fadingOutPlayer = null;
    _fadingInPlayer = null;
    _crossfadeIncomingTrack = null;
    _onCrossfadeFailed = null;
    _standbyTrackId = null;
    _standbyReady = false;
    _standbyIsLocal = false;
    if (incoming != null) {
      unawaited(
        _withControlTimeout(incoming.stop()).catchError((_) {}),
      );
    }
    unawaited(
      recoverPlayerInstance(
        recoverActive: false,
        expectedGeneration: _openGeneration,
      ),
    );
    if (onFailed != null) {
      onFailed();
    } else if (active != null && _activeTrack?.id == active.id) {
      _emitFailureOnce(_openGeneration, active, reason);
    }
  }

  void _startMidTrackStallTimer(Track track) {
    if (_midTrackStallTimer != null) return;
    _lastWatchdogPos = _position;
    final capturedPos = _position;
    final int gen = _openGeneration;
    _midTrackStallTimer = Timer(const Duration(seconds: 12), () {
      _midTrackStallTimer = null;
      if (_disposed || gen != _openGeneration || _pausedDuringOpen) return;
      if (_activeTrack?.id == track.id &&
          (_isPlaying || _expectingPlay) &&
          _position == capturedPos &&
          capturedPos > Duration.zero) {
        _emitFailureOnce(
          gen,
          track,
          'mid_stall_${capturedPos.inSeconds}s',
          resumePosition: capturedPos,
        );
      }
    });
  }

  void _cancelMidTrackStallTimer() {
    _midTrackStallTimer?.cancel();
    _midTrackStallTimer = null;
  }

  Future<void> _cancelActiveCrossfade({double restoreActiveVolume = 1.0}) async {
    _crossfadeInProgress = false;
    _crossfadeTimer?.cancel();
    _crossfadeTimer = null;
    final fadingOut = _fadingOutPlayer;
    final fadingIn = _fadingInPlayer;
    _fadingOutPlayer = null;
    _fadingInPlayer = null;
    _crossfadeIncomingTrack = null;
    _onCrossfadeFailed = null;
    bool recoverOut = false;
    bool recoverIn = false;
    final stops = <Future<void>>[];
    if (fadingOut != null) {
      stops.add(() async {
        try {
          await _withControlTimeout(fadingOut.stop());
          await _withControlTimeout(fadingOut.setVolume(restoreActiveVolume));
        } catch (_) {
          recoverOut = true;
        }
      }());
    }
    if (fadingIn != null) {
      _standbyTrackId = null;
      _standbyReady = false;
      _standbyIsLocal = false;
      if (!identical(fadingIn, fadingOut)) {
        stops.add(() async {
          try {
            await _withControlTimeout(fadingIn.stop());
            await _withControlTimeout(fadingIn.setVolume(restoreActiveVolume));
          } catch (_) {
            recoverIn = true;
          }
        }());
      }
    }
    if (stops.isNotEmpty) {
      await Future.wait(stops);
    }
    if (recoverOut && fadingOut != null) {
      await _recoverPlayerInstanceLocked(
        recoverActive: identical(fadingOut, _activePlayer),
        skipStop: true,
      );
    }
    if (recoverIn && fadingIn != null) {
      await _recoverPlayerInstanceLocked(
        recoverActive: identical(fadingIn, _activePlayer),
        skipStop: true,
      );
    }
    try {
      await _withControlTimeout(_activePlayer.setVolume(restoreActiveVolume));
    } catch (_) {}
  }

  AudioSource _buildAudioSource({
    String? audioUrl,
    Uri? proxyUri,
    String? localFilePath,
    Map<String, String>? headers,
  }) {
    if (localFilePath != null && File(localFilePath).existsSync()) {
      return AudioSource.file(localFilePath);
    }
    if (proxyUri != null) {
      return AudioSource.uri(proxyUri);
    }
    return AudioSource.uri(
      Uri.parse(audioUrl!),
      headers: headers,
    );
  }

  Future<bool> preloadStandby({
    required Track track,
    String? audioUrl,
    Uri? proxyUri,
    String? localFilePath,
    Map<String, String>? headers,
    int expectedDurationSeconds = 0,
  }) {
    if (_disposed || _crossfadeInProgress || _crossfadeTimer != null) {
      return Future.value(false);
    }
    if (isStandbyReadyFor(track.id)) return Future.value(true);
    final int standbyGen = _openGeneration;
    return _runSerialized(
      () => _preloadStandbyLocked(
        track: track,
        standbyGen: standbyGen,
        audioUrl: audioUrl,
        proxyUri: proxyUri,
        localFilePath: localFilePath,
        headers: headers,
        expectedDurationSeconds: expectedDurationSeconds,
      ),
    );
  }

  Future<bool> _preloadStandbyLocked({
    required Track track,
    required int standbyGen,
    String? audioUrl,
    Uri? proxyUri,
    String? localFilePath,
    Map<String, String>? headers,
    int expectedDurationSeconds = 0,
  }) async {
    if (_disposed ||
        _crossfadeInProgress ||
        _crossfadeTimer != null ||
        standbyGen != _openGeneration) {
      return false;
    }
    if (isStandbyReadyFor(track.id)) return true;

    final hasLocal = localFilePath != null && File(localFilePath).existsSync();
    final hasRemote = proxyUri != null || (audioUrl != null && audioUrl.isNotEmpty);
    if (!hasLocal && !hasRemote) return false;

    final standby = _standbyPlayer;
    _standbyTrackId = track.id;
    _standbyReady = false;
    _standbyIsLocal = hasLocal;
    _standbySourceLabel = 'STANDBY_PRELOAD';
    _standbyExpectedDurationSec = expectedDurationSeconds > 0
        ? expectedDurationSeconds
        : (track.duration > 0 ? track.duration : 0);

    try {
      await _withControlTimeout(standby.setVolume(0.0));
      if (_disposed ||
          _crossfadeInProgress ||
          standbyGen != _openGeneration) {
        if (_standbyTrackId == track.id) {
          _standbyTrackId = null;
          _standbyReady = false;
          _standbyIsLocal = false;
        }
        try {
          await _withControlTimeout(standby.stop());
        } catch (_) {
          await _recoverPlayerInstanceLocked(
            recoverActive: false,
            expectedGeneration: standbyGen,
            skipStop: true,
          );
        }
        return false;
      }
      final source = _buildAudioSource(
        audioUrl: audioUrl,
        proxyUri: proxyUri,
        localFilePath: localFilePath,
        headers: headers,
      );
      final standbyPlaylist = ConcatenatingAudioSource(
        useLazyPreparation: false,
        children: [source],
      );
      if (_isPlayerAActive) {
        _playlistB = standbyPlaylist;
        _playlistTracksB
          ..clear()
          ..add(track);
      } else {
        _playlistA = standbyPlaylist;
        _playlistTracksA
          ..clear()
          ..add(track);
      }
      await standby
          .setAudioSource(standbyPlaylist, preload: true)
          .timeout(const Duration(seconds: 6));
      if (_standbyTrackId == track.id &&
          !_disposed &&
          !_crossfadeInProgress &&
          standbyGen == _openGeneration) {
        _standbyReady = true;
        return true;
      }
      if (_standbyTrackId == track.id) {
        _standbyTrackId = null;
        _standbyReady = false;
        _standbyIsLocal = false;
      }
      try {
        await _withControlTimeout(standby.stop());
      } catch (_) {
        await _recoverPlayerInstanceLocked(recoverActive: false, skipStop: true);
      }
      return false;
    } catch (_) {
      if (_standbyTrackId == track.id) {
        _standbyTrackId = null;
        _standbyReady = false;
        _standbyIsLocal = false;
      }
      try {
        await _withControlTimeout(standby.stop());
      } catch (_) {
        await _recoverPlayerInstanceLocked(recoverActive: false, skipStop: true);
      }
      return false;
    }
  }

  void markTransitioningToNextTrack() {
    if (_disposed) return;
    _transitioningToNextTrack = true;
    _pausedDuringOpen = false;
    _expectingPlay = true;
    _lastOpenAt = DateTime.now();
    _cancelExpectingPlayTimer();
    _emitBuffering(true);
    _emitPlaying(true);
    _broadcastState();
    beginBackgroundTransition();
  }

  Future<void> stopForSwitch({
    bool preserveForCrossfade = false,
    bool preserveStandbyForTrackId = false,
    bool quickFadeOut = false,
    bool keepPlayingState = false,
    String? nextTrackId,
    double restoreVolume = 1.0,
  }) {
    final int gen = ++_openGeneration;
    _cancelStallWatchdog();
    _cancelMidTrackStallTimer();
    _cancelExpectingPlayTimer();
    if (!keepPlayingState) {
      _transitioningToNextTrack = false;
    }
    if (!(preserveForCrossfade && _activeDeckHasActiveAudio())) {
      _expectingPlay = false;
    }
    return _runSerialized(() async {
      if (_disposed || gen != _openGeneration) return;
      await _cancelActiveCrossfade(restoreActiveVolume: restoreVolume);
      if (_disposed || gen != _openGeneration) return;
      if (preserveForCrossfade && _activeDeckHasActiveAudio()) {
        return;
      }
      if (keepPlayingState) {
        _lastOpenAt = DateTime.now();
      }
      _expectingPlay = keepPlayingState;
      _emitBuffering(keepPlayingState);
      if (!keepPlayingState) {
        _emitPlaying(false);
      }
      _broadcastState();
      if (quickFadeOut && _activeDeckHasActiveAudio()) {
        final startVol =
            _activePlayer.volume > 0 ? _activePlayer.volume : restoreVolume;
        const steps = 5;
        for (int i = 1; i <= steps; i++) {
          if (gen != _openGeneration || _disposed) return;
          final v = (startVol * (1.0 - (i / steps))).clamp(0.0, 1.0);
          unawaited(_activePlayer.setVolume(v).catchError((_) {}));
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }

      final keepStandby = preserveStandbyForTrackId &&
          nextTrackId != null &&
          _standbyTrackId == nextTrackId &&
          _standbyReady;
      if (!keepStandby) {
        _standbyTrackId = null;
        _standbyReady = false;
        _standbyIsLocal = false;
      }
      bool recoverStandby = false;
      bool recoverActive = false;
      await Future.wait([
        if (!keepStandby)
          () async {
            try {
              await _withControlTimeout(_standbyPlayer.stop());
            } catch (_) {
              recoverStandby = true;
            }
          }(),
        () async {
          try {
            await _withControlTimeout(_activePlayer.stop());
            await _withControlTimeout(
              _activePlayer.setVolume(restoreVolume),
            );
          } catch (_) {
            recoverActive = true;
          }
        }(),
      ]);
      if (recoverStandby && !_disposed && gen == _openGeneration) {
        await _recoverPlayerInstanceLocked(
          recoverActive: false,
          expectedGeneration: gen,
          skipStop: true,
        );
      }
      if (recoverActive && !_disposed && gen == _openGeneration) {
        await _recoverPlayerInstanceLocked(
          recoverActive: true,
          expectedGeneration: gen,
          skipStop: true,
        );
      }
      if (!_disposed && gen == _openGeneration) {
        if (keepPlayingState) {
          _lastOpenAt = DateTime.now();
        }
        _expectingPlay = keepPlayingState;
        _emitBuffering(keepPlayingState);
        if (!keepPlayingState) {
          _emitPlaying(false);
        }
        _broadcastState();
      }
    });
  }

  Future<bool> beginTrueCrossfade({
    required Track track,
    String? audioUrl,
    Uri? proxyUri,
    String? localFilePath,
    Map<String, String>? headers,
    required int crossfadeSeconds,
    required bool normalizeVolume,
    required bool isManualSwitch,
    int expectedDurationSeconds = 0,
    required void Function() onAudibleSwap,
    void Function()? onCrossfadeFailed,
  }) {
    final int openGen = ++_openGeneration;
    return _runSerialized(() async {
      if (_disposed || openGen != _openGeneration) return false;
      final targetVolume = normalizeVolume ? 0.85 : 1.0;
      await _cancelActiveCrossfade(restoreActiveVolume: targetVolume);
      if (openGen != _openGeneration || _disposed) return false;

      if (!_activeDeckHasActiveAudio()) return false;
      await _clearUpcomingHardwareQueue();

      if (!isStandbyReadyFor(track.id)) {
        final ready = await _preloadStandbyLocked(
          track: track,
          standbyGen: openGen,
          audioUrl: audioUrl,
          proxyUri: proxyUri,
          localFilePath: localFilePath,
          headers: headers,
          expectedDurationSeconds: expectedDurationSeconds,
        );
        if (!ready || openGen != _openGeneration || _disposed) return false;
      }

      if (!Platform.isWindows) {
        try {
          final session = await _withControlTimeout(_ensureAudioSession());
          if (openGen != _openGeneration || _disposed) return false;
          if (session != null) {
            await _withControlTimeout(session.setActive(true));
          }
        } catch (_) {}
        if (openGen != _openGeneration || _disposed) return false;
      }

      final outgoing = _activePlayer;
      final incoming = _standbyPlayer;

      try {
        _transitioningToNextTrack = false;
        _crossfadeInProgress = true;
        _crossfadeIncomingTrack = track;
        _onCrossfadeFailed = null;
        _fadingOutPlayer = outgoing;
        _fadingInPlayer = incoming;
        if (Platform.isAndroid && incoming.androidAudioSessionId != null) {
          unawaited(
            DspService.instance.attachToSession(incoming.androidAudioSessionId),
          );
        }
        await _withControlTimeout(incoming.setVolume(0.0));
        if (!_crossfadeInProgress || openGen != _openGeneration || _disposed) {
          await _cancelActiveCrossfade(restoreActiveVolume: targetVolume);
          return false;
        }

        unawaited(
          incoming.play().catchError((Object e) {
            _abortCrossfadeOnIncomingFailure('crossfade_play_error:$e');
          }),
        );
        if (incoming.position == Duration.zero) {
          try {
            await incoming.positionStream
                .firstWhere((p) => p > Duration.zero)
                .timeout(const Duration(milliseconds: 900));
          } catch (_) {}
        }
        if (!_crossfadeInProgress || openGen != _openGeneration || _disposed) {
          await _cancelActiveCrossfade(restoreActiveVolume: targetVolume);
          unawaited(_withControlTimeout(incoming.stop()).catchError((_) {}));
          return false;
        }

        _onCrossfadeFailed = onCrossfadeFailed;
        final fadeDurationMs = isManualSwitch
            ? 250
            : (crossfadeSeconds * 1000).clamp(1000, 12000);
        final outgoingStartVol =
            outgoing.volume > 0 ? outgoing.volume : targetVolume;

        _runDualDeckCrossfade(
          outgoing: outgoing,
          incoming: incoming,
          outgoingStartVol: outgoingStartVol,
          targetVol: targetVolume,
          durationMs: fadeDurationMs,
          onCompleteSwap: () {
            if (openGen != _openGeneration || _disposed) return;
            _crossfadeInProgress = false;
            _crossfadeIncomingTrack = null;
            _onCrossfadeFailed = null;
            _isPlayerAActive = !_isPlayerAActive;
            _attachDspNow();
            if (Platform.isIOS && DspService.instance.config.hasAnyActive) {
              unawaited(DspService.instance.applyToCurrentSession(force: true));
            }
            final standbyWasLocal = _standbyIsLocal;
            _standbyTrackId = null;
            _standbyReady = false;
            _standbyIsLocal = false;
            _activeTrack = track;
            _activeSourceLabel = _standbySourceLabel;
            _preloadedSignaledTrackId = null;
            _pausedDuringOpen = false;
            _completedDispatched = false;
            _cancelExpectingPlayTimer();
            _expectingPlay = true;
            _startExpectingPlayTimer();
            _lastOpenAt = DateTime.now();
            _position = incoming.position;
            _loggedFirstFrame = _position > Duration.zero;
            _expectedDurationSec = _standbyExpectedDurationSec > 0
                ? _standbyExpectedDurationSec
                : (expectedDurationSeconds > 0
                    ? expectedDurationSeconds
                    : (track.duration > 0 ? track.duration : 0));
            _duration = sanitizeDuration(
              incoming.duration,
              expectedSec: _expectedDurationSec,
            );
            _buffered = incoming.bufferedPosition;
            if (!standbyWasLocal) {
              _startStallWatchdog(track, expectedGeneration: openGen);
            } else {
              _cancelStallWatchdog();
            }
            _emitBuffering(false);
            _emitPlaying(true);

            _publishMediaItem(track, _duration);
            if (!_positionCtrl.isClosed) _positionCtrl.add(_position);
            if (!_durationCtrl.isClosed) {
              _durationCtrl.add(_duration);
            }
            _broadcastState();
            onAudibleSwap();
          },
        );
        return true;
      } catch (_) {
        _crossfadeInProgress = false;
        _crossfadeIncomingTrack = null;
        _onCrossfadeFailed = null;
        _fadingOutPlayer = null;
        _fadingInPlayer = null;
        return false;
      }
    });
  }

  Future<void> loadAndPlay({
    required Track track,
    String? audioUrl,
    Uri? proxyUri,
    String? localFilePath,
    Map<String, String>? headers,
    String sourceLabel = 'NETWORK',
    int resolvedMs = 0,
    bool crossfadeEnabled = false,
    int crossfadeSeconds = 3,
    bool normalizeVolume = false,
    bool isManualSwitch = false,
    Duration? initialPosition,
    int expectedDurationSeconds = 0,
  }) {
    final int openGen = ++_openGeneration;
    return _runSerialized(() async {
      if (_disposed || openGen != _openGeneration) return;
      _wasPlayingBeforeInterruption = false;
      _pausedDuringOpen = false;
      _completedDispatched = false;
      _crossfadeEnabled = crossfadeEnabled && crossfadeSeconds > 0;
      final targetVolume = normalizeVolume ? 0.85 : 1.0;
      await _cancelActiveCrossfade(restoreActiveVolume: targetVolume);
      if (openGen != _openGeneration || _disposed) return;

      final standbyHit = isStandbyReadyFor(track.id);
      _activeTrack = track;
      _preloadedSignaledTrackId = null;
      if (initialPosition == null || initialPosition == Duration.zero) {
        _prematureEofRecoveredKey = null;
      }
      _position = initialPosition ?? Duration.zero;
      _buffered = Duration.zero;
      if (!_bufferedCtrl.isClosed) _bufferedCtrl.add(Duration.zero);
      final fallbackSec = track.duration > 0 ? track.duration : 0;
      _expectedDurationSec = standbyHit
          ? (_standbyExpectedDurationSec > 0
              ? _standbyExpectedDurationSec
              : (expectedDurationSeconds > 0
                  ? expectedDurationSeconds
                  : fallbackSec))
          : (expectedDurationSeconds > 0 ? expectedDurationSeconds : fallbackSec);
      _duration = _expectedDurationSec > 0
          ? Duration(seconds: _expectedDurationSec)
          : Duration.zero;
      if (!_positionCtrl.isClosed) _positionCtrl.add(_position);
      if (!_durationCtrl.isClosed) _durationCtrl.add(_duration);
      _cancelExpectingPlayTimer();
      _expectingPlay = true;
      _lastOpenAt = DateTime.now();
      _lastResolvedMs = resolvedMs;
      _loggedFirstFrame = false;
      _cancelStallWatchdog();
      _cancelMidTrackStallTimer();

      _activeSourceLabel = standbyHit ? _standbySourceLabel : sourceLabel;
      final isLocal = localFilePath != null && File(localFilePath).existsSync();
      _emitBuffering(!isLocal && !standbyHit);
      _emitPlaying(true);

      if (!Platform.isWindows) {
        try {
          final session = await _withControlTimeout(_ensureAudioSession());
          if (openGen != _openGeneration || _disposed) return;
          if (session != null) {
            await _withControlTimeout(session.setActive(true));
          }
        } catch (_) {}
        if (openGen != _openGeneration || _disposed) return;
      }

      if (standbyHit &&
          _standbyPlayer.processingState == ProcessingState.ready) {
        final outgoing = _activePlayer;
        _isPlayerAActive = !_isPlayerAActive;
        _standbyTrackId = null;
        _standbyReady = false;
        final standbyWasLocal = _standbyIsLocal;
        _standbyIsLocal = false;
        final standbyDur = sanitizeDuration(
          _activePlayer.duration,
          expectedSec: _expectedDurationSec,
        );
        if (standbyDur > Duration.zero && standbyDur != _duration) {
          _duration = standbyDur;
          if (!_durationCtrl.isClosed) _durationCtrl.add(standbyDur);
        }
        _publishMediaItem(track, _duration);
        _broadcastState();
        try {
          await _withControlTimeout(_activePlayer.setVolume(targetVolume));
          if (initialPosition != null && initialPosition > Duration.zero) {
            await _withControlTimeout(_activePlayer.seek(initialPosition));
          }
          await _withControlTimeout(_activePlayer.setLoopMode(_loopMode));
          if ((_activePlayer.speed - _playbackSpeed).abs() > 0.001) {
            try {
              await _withControlTimeout(_activePlayer.setSpeed(_playbackSpeed));
            } catch (_) {}
          }
          if (openGen != _openGeneration || _disposed) return;
          _attachDspNow();
          _lastOpenAt = DateTime.now();
          _transitioningToNextTrack = false;
          _expectingPlay = true;
          _emitPlaying(true);
          _startExpectingPlayTimer();
          unawaited(
            _activePlayer.play().catchError((Object e) {
              if (openGen == _openGeneration && !_disposed) {
                _cancelStallWatchdog();
                _cancelExpectingPlayTimer();
                _transitioningToNextTrack = false;
                _expectingPlay = false;
                _emitBuffering(false);
                _emitPlaying(false);
                _broadcastState();
                unawaited(
                  recoverPlayerInstance(
                    recoverActive: true,
                    expectedGeneration: openGen,
                  ),
                );
                _emitFailureOnce(
                  openGen,
                  track,
                  'play_error:$e',
                  resumePosition:
                      _position > Duration.zero ? _position : null,
                );
              }
            }),
          );
          _lastPositionBroadcastAt = DateTime.fromMillisecondsSinceEpoch(0);
          _broadcastState();
          if (!standbyWasLocal && openGen == _openGeneration) {
            _startStallWatchdog(track, expectedGeneration: openGen);
          }
          unawaited(_withControlTimeout(outgoing.stop()).catchError((_) {}));
        } catch (e) {
          if (openGen == _openGeneration && !_disposed) {
            _cancelStallWatchdog();
            _cancelMidTrackStallTimer();
            _cancelExpectingPlayTimer();
            _transitioningToNextTrack = false;
            _expectingPlay = false;
            _emitBuffering(false);
            _emitPlaying(false);
            _broadcastState();
          }
          unawaited(_withControlTimeout(outgoing.stop()).catchError((_) {}));
          await _recoverPlayerInstanceLocked(
            recoverActive: true,
            expectedGeneration: openGen,
          );
          _emitFailureOnce(
            openGen,
            track,
            e is PlayerException ? (e.message ?? e.toString()) : e.toString(),
          );
        }
        return;
      }

      _publishMediaItem(track, _duration);
      _broadcastState();

      try {
        await _withControlTimeout(_standbyPlayer.stop());
      } catch (_) {
        await _recoverPlayerInstanceLocked(
          recoverActive: false,
          expectedGeneration: openGen,
        );
      }
      _standbyTrackId = null;
      _standbyReady = false;
      _standbyIsLocal = false;

      if (!isLocal && proxyUri == null && (audioUrl == null || audioUrl.isEmpty)) {
        _cancelStallWatchdog();
        _cancelExpectingPlayTimer();
        _transitioningToNextTrack = false;
        _expectingPlay = false;
        _emitBuffering(false);
        _emitPlaying(false);
        _broadcastState();
        _emitFailureOnce(openGen, track, 'missing_audio_source');
        return;
      }

      final active = _activePlayer;
      try {
        await _withControlTimeout(active.setVolume(targetVolume));
        if (openGen != _openGeneration || _disposed) return;

        final source = _buildAudioSource(
          audioUrl: audioUrl,
          proxyUri: proxyUri,
          localFilePath: localFilePath,
          headers: headers,
        );
        final playlist = ConcatenatingAudioSource(
          useLazyPreparation: true,
          children: [source],
        );
        if (_isPlayerAActive) {
          _playlistA = playlist;
          _playlistTracksA
            ..clear()
            ..add(track);
        } else {
          _playlistB = playlist;
          _playlistTracksB
            ..clear()
            ..add(track);
        }
        if (!isLocal && openGen == _openGeneration) {
          _startStallWatchdog(
            track,
            timeout: const Duration(seconds: 18),
            expectedGeneration: openGen,
          );
        }
        await active
            .setAudioSource(playlist, preload: true)
            .timeout(const Duration(seconds: 15));
        if (openGen != _openGeneration || _disposed) return;
        if (initialPosition != null && initialPosition > Duration.zero) {
          await _withControlTimeout(active.seek(initialPosition));
        }
        await _withControlTimeout(active.setLoopMode(_loopMode));
        if ((active.speed - _playbackSpeed).abs() > 0.001) {
          try {
            await _withControlTimeout(active.setSpeed(_playbackSpeed));
          } catch (_) {}
        }
        if (openGen != _openGeneration || _disposed) return;
        _attachDspNow();
        _lastOpenAt = DateTime.now();
        _transitioningToNextTrack = false;
        _expectingPlay = true;
        _emitPlaying(true);
        _startExpectingPlayTimer();
        unawaited(
          active.play().catchError((Object e) {
            if (openGen == _openGeneration && !_disposed) {
              _cancelStallWatchdog();
              _cancelExpectingPlayTimer();
              _transitioningToNextTrack = false;
              _expectingPlay = false;
              _emitBuffering(false);
              _emitPlaying(false);
              _broadcastState();
              unawaited(
                recoverPlayerInstance(
                  recoverActive: true,
                  expectedGeneration: openGen,
                ),
              );
              _emitFailureOnce(
                openGen,
                track,
                'play_error:$e',
                resumePosition: _position > Duration.zero ? _position : null,
              );
            }
          }),
        );
        if (!isLocal && openGen == _openGeneration) {
          _startStallWatchdog(
            track,
            timeout: const Duration(seconds: 10),
            expectedGeneration: openGen,
          );
        }
      } on PlayerException catch (e) {
        if (openGen == _openGeneration && !_disposed) {
          _cancelStallWatchdog();
          _cancelMidTrackStallTimer();
          _cancelExpectingPlayTimer();
          _transitioningToNextTrack = false;
          _expectingPlay = false;
          _emitBuffering(false);
          _emitPlaying(false);
          _broadcastState();
        }
        await _recoverPlayerInstanceLocked(
          recoverActive: true,
          expectedGeneration: openGen,
        );
        _emitFailureOnce(openGen, track, e.message ?? e.toString());
      } catch (e) {
        if (openGen == _openGeneration && !_disposed) {
          _cancelStallWatchdog();
          _cancelMidTrackStallTimer();
          _cancelExpectingPlayTimer();
          _transitioningToNextTrack = false;
          _expectingPlay = false;
          _emitBuffering(false);
          _emitPlaying(false);
          _broadcastState();
        }
        await _recoverPlayerInstanceLocked(
          recoverActive: true,
          expectedGeneration: openGen,
        );
        _emitFailureOnce(openGen, track, e.toString());
      }
    });
  }

  bool _activeDeckHasActiveAudio() {
    return _activePlayer.playing && _position > Duration.zero;
  }

  void _runDualDeckCrossfade({
    required AudioPlayer outgoing,
    required AudioPlayer incoming,
    required double outgoingStartVol,
    required double targetVol,
    required int durationMs,
    void Function()? onCompleteSwap,
  }) {
    _crossfadeTimer?.cancel();
    const tickMs = 50;
    final sw = Stopwatch()..start();

    _crossfadeTimer = Timer.periodic(
      const Duration(milliseconds: tickMs),
      (timer) {
        if (_disposed) {
          timer.cancel();
          return;
        }
        final t = (sw.elapsedMilliseconds / max(1, durationMs)).clamp(0.0, 1.0);
        final outVol = (outgoingStartVol * Curves.easeInOut.transform(1.0 - t))
            .clamp(0.0, 1.0);
        final inVol =
            (targetVol * Curves.easeInOut.transform(t)).clamp(0.0, targetVol);

        unawaited(outgoing.setVolume(outVol));
        unawaited(incoming.setVolume(inVol));

        if (t >= 1.0) {
          timer.cancel();
          sw.stop();
          _crossfadeTimer = null;
          _fadingOutPlayer = null;
          _fadingInPlayer = null;
          unawaited(
            outgoing.stop().then((_) => outgoing.setVolume(1.0)).catchError((_) {}),
          );
          unawaited(incoming.setVolume(targetVol));
          onCompleteSwap?.call();
        }
      },
    );
  }

  void cancelSleepFade({double restoreVolume = 1.0}) {
    _sleepFadeGen++;
    _sleepFadeTimer?.cancel();
    _sleepFadeTimer = null;
    final wasActive = _sleepFadeActive;
    _sleepFadeActive = false;
    if (!_disposed && wasActive) {
      unawaited(_activePlayer.setVolume(restoreVolume));
      if (_standbyPlayer.playing) {
        unawaited(_standbyPlayer.setVolume(restoreVolume));
      }
    }
  }

  Future<void> gentleFadeOutAndPause({
    Duration duration = const Duration(seconds: 5),
    double restoreVolume = 1.0,
    void Function()? onCompleted,
  }) async {
    final int fadeGen = ++_sleepFadeGen;
    _sleepFadeTimer?.cancel();
    _sleepFadeTimer = null;
    if (_disposed) return;

    _sleepFadeActive = true;
    _sleepFadeRestoreVol = restoreVolume;

    // Abort crossfade timer without abruptly stopping audible decks so both fade out gently.
    if (_crossfadeInProgress || _crossfadeTimer != null) {
      _crossfadeTimer?.cancel();
      _crossfadeTimer = null;
      _crossfadeInProgress = false;
      _crossfadeIncomingTrack = null;
      _onCrossfadeFailed = null;
      _fadingOutPlayer = null;
      _fadingInPlayer = null;
    }

    final totalMs = max(1, duration.inMilliseconds);
    final fadeStandby = _standbyPlayer.playing && !identical(_standbyPlayer, _activePlayer);
    final startVolActive = _activePlayer.volume > 0
        ? _activePlayer.volume
        : (fadeStandby ? 0.0 : restoreVolume);
    final startVolStandby = fadeStandby
        ? (_standbyPlayer.volume > 0 ? _standbyPlayer.volume : restoreVolume)
        : 0.0;
    final sw = Stopwatch()..start();

    final completer = Completer<void>();
    _sleepFadeTimer = Timer.periodic(
      const Duration(milliseconds: 50),
      (timer) {
        if (_disposed || fadeGen != _sleepFadeGen) {
          timer.cancel();
          sw.stop();
          if (!completer.isCompleted) completer.complete();
          return;
        }
        final t = (sw.elapsedMilliseconds / totalMs).clamp(0.0, 1.0);
        final eased = Curves.easeOut.transform(t);
        final volActive = (startVolActive * (1.0 - eased)).clamp(0.0, 1.0);
        unawaited(_activePlayer.setVolume(volActive));
        if (fadeStandby) {
          final volStandby = (startVolStandby * (1.0 - eased)).clamp(0.0, 1.0);
          unawaited(_standbyPlayer.setVolume(volStandby));
        }

        if (t >= 1.0) {
          timer.cancel();
          sw.stop();
          _sleepFadeTimer = null;
          _sleepFadeActive = false;
          unawaited(() async {
            try {
              await _pauseImpl(manual: false);
              await _activePlayer.setVolume(restoreVolume);
              if (fadeStandby) {
                await _standbyPlayer.setVolume(restoreVolume);
              }
            } catch (_) {}
            if (fadeGen == _sleepFadeGen) {
              onCompleted?.call();
            }
            if (!completer.isCompleted) completer.complete();
          }());
        }
      },
    );

    return completer.future;
  }

  Future<void> setNormalizedVolume(bool normalize) async {
    await _activePlayer.setVolume(normalize ? 0.85 : 1.0);
  }

  Future<void> setNativeLoopMode(RepeatMode mode) async {
    _loopMode = mode == RepeatMode.one ? LoopMode.one : LoopMode.off;
    try {
      await _playerA.setLoopMode(_loopMode);
    } catch (_) {}
    try {
      await _playerB.setLoopMode(_loopMode);
    } catch (_) {}
  }

  void syncLockScreenState() {
    if (_disposed || _activeTrack == null) return;
    _publishMediaItem(_activeTrack!, _duration);
    _lastPositionBroadcastAt = DateTime.fromMillisecondsSinceEpoch(0);
    _broadcastState();
  }

  void _broadcastState() {
    if (_disposed) return;
    final proc = _activePlayer.processingState;
    final AudioProcessingState processingState;
    if (_isBuffering ||
        proc == ProcessingState.loading ||
        proc == ProcessingState.buffering) {
      processingState = AudioProcessingState.buffering;
    } else if (_activeTrack == null) {
      processingState = AudioProcessingState.idle;
    } else if (proc == ProcessingState.completed &&
        !_hasMoreInHardwareQueue &&
        !_isPlaying &&
        !_expectingPlay) {
      processingState = AudioProcessingState.completed;
    } else {
      processingState = AudioProcessingState.ready;
    }

    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          if (_isPlaying) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: processingState,
        playing: _isPlaying,
        updatePosition: _position,
        bufferedPosition: _buffered,
        speed: _isPlaying ? _playbackSpeed : 0.0,
      ),
    );
  }

  double get playbackSpeed => _playbackSpeed;

  Future<void> setPlaybackSpeed(double speed) async {
    final clamped = speed.clamp(0.5, 2.0);
    _playbackSpeed = clamped;
    try {
      await _playerA.setSpeed(clamped);
    } catch (_) {}
    try {
      await _playerB.setSpeed(clamped);
    } catch (_) {}
    _broadcastState();
  }

  Duration get currentDuration => _duration;

  @override
  Future<void> play() async {
    cancelSleepFade(restoreVolume: _sleepFadeRestoreVol);
    _pausedDuringOpen = false;
    _transitioningToNextTrack = false;
    _completedDispatched = false;
    _expectingPlay = true;
    _startExpectingPlayTimer();
    _emitPlaying(true);
    _broadcastState();
    if (!Platform.isWindows) {
      try {
        final session = await _withControlTimeout(_ensureAudioSession());
        if (_disposed || !_expectingPlay) return;
        if (session != null) {
          await _withControlTimeout(session.setActive(true));
        }
      } catch (_) {}
    }
    if (_disposed || !_expectingPlay) return;
    final int gen = _openGeneration;
    try {
      await _activePlayer.play();
    } catch (e) {
      if (_disposed || gen != _openGeneration) return;
      _cancelStallWatchdog();
      _cancelMidTrackStallTimer();
      _cancelExpectingPlayTimer();
      _transitioningToNextTrack = false;
      _completedDispatched = false;
      _expectingPlay = false;
      _emitBuffering(false);
      _emitPlaying(false);
      _broadcastState();
      unawaited(
        recoverPlayerInstance(
          recoverActive: true,
          expectedGeneration: gen,
        ),
      );
      final active = _activeTrack;
      if (active != null) {
        _emitFailureOnce(
          gen,
          active,
          'play_error:$e',
          resumePosition: _position > Duration.zero ? _position : null,
        );
      }
    }
  }

  Future<void> _pauseImpl({required bool manual}) async {
    if (manual) _wasPlayingBeforeInterruption = false;
    _pausedDuringOpen = true;
    _transitioningToNextTrack = false;
    if (_sleepFadeTimer != null || _sleepFadeActive) {
      _sleepFadeGen++;
      _sleepFadeTimer?.cancel();
      _sleepFadeTimer = null;
      _sleepFadeActive = false;
    }
    _cancelStallWatchdog();
    _cancelMidTrackStallTimer();
    _cancelExpectingPlayTimer();
    _expectingPlay = false;
    _emitPlaying(false);
    _broadcastState();
    try {
      await _withControlTimeout(_activePlayer.pause());
    } catch (_) {}
    if (_standbyPlayer.playing) {
      try {
        await _withControlTimeout(_standbyPlayer.pause());
      } catch (_) {}
    }
  }

  @override
  Future<void> pause() => _pauseImpl(manual: true);

  @override
  Future<void> seek(Duration position) {
    _completedDispatched = false;
    return _withControlTimeout(_activePlayer.seek(position));
  }

  @override
  Future<void> stop() {
    final int gen = ++_openGeneration;
    _wasPlayingBeforeInterruption = false;
    _pausedDuringOpen = false;
    _transitioningToNextTrack = false;
    _completedDispatched = false;
    _sleepFadeGen++;
    _sleepFadeTimer?.cancel();
    _sleepFadeTimer = null;
    _sleepFadeActive = false;
    _cancelStallWatchdog();
    _cancelMidTrackStallTimer();
    _cancelExpectingPlayTimer();
    _expectingPlay = false;
    return _runSerialized(() async {
      if (_disposed || gen != _openGeneration) return;
      await _cancelActiveCrossfade();
      if (_disposed || gen != _openGeneration) return;
      _expectingPlay = false;
      _standbyTrackId = null;
      _standbyReady = false;
      _standbyIsLocal = false;
      _emitBuffering(false);
      _emitPlaying(false);
      _broadcastState();
      bool recoverA = false;
      bool recoverB = false;
      await Future.wait([
        () async {
          try {
            await _withControlTimeout(_playerA.stop());
          } catch (_) {
            recoverA = true;
          }
        }(),
        () async {
          try {
            await _withControlTimeout(_playerB.stop());
          } catch (_) {
            recoverB = true;
          }
        }(),
      ]);
      if (recoverA && !_disposed && gen == _openGeneration) {
        await _recoverPlayerInstanceLocked(
          recoverActive: _isPlayerAActive,
          expectedGeneration: gen,
          skipStop: true,
        );
      }
      if (recoverB && !_disposed && gen == _openGeneration) {
        await _recoverPlayerInstanceLocked(
          recoverActive: !_isPlayerAActive,
          expectedGeneration: gen,
          skipStop: true,
        );
      }
      if (!_disposed && gen == _openGeneration) {
        _expectingPlay = false;
        _emitBuffering(false);
        _emitPlaying(false);
        _broadcastState();
      }
    });
  }

  static const MethodChannel _bgTaskChannel =
      MethodChannel('khang_music/bg_task');

  void beginBackgroundTransition() {
    if (!Platform.isIOS || _disposed) return;
    unawaited(_bgTaskChannel.invokeMethod<void>('begin').catchError((_) {}));
  }

  void endBackgroundTransition() {
    if (!Platform.isIOS || _disposed) return;
    unawaited(_bgTaskChannel.invokeMethod<void>('end').catchError((_) {}));
  }

  @override
  Future<void> skipToNext() async {
    onSkipNextCallback?.call();
  }

  @override
  Future<void> skipToPrevious() async {
    onSkipPreviousCallback?.call();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _cancelStallWatchdog();
    _cancelMidTrackStallTimer();
    _cancelExpectingPlayTimer();
    _crossfadeInProgress = false;
    _crossfadeIncomingTrack = null;
    _onCrossfadeFailed = null;
    _crossfadeTimer?.cancel();
    _crossfadeTimer = null;
    _sleepFadeTimer?.cancel();
    _sleepFadeTimer = null;
    _fadingOutPlayer = null;
    _fadingInPlayer = null;
    for (final sub in [..._sessionSubs, ..._subsA, ..._subsB]) {
      await sub.cancel();
    }
    _sessionSubs.clear();
    _subsA.clear();
    _subsB.clear();
    await _playingCtrl.close();
    await _positionCtrl.close();
    await _durationCtrl.close();
    await _bufferedCtrl.close();
    await _bufferingCtrl.close();
    await _playerA.dispose();
    await _playerB.dispose();
  }
}
