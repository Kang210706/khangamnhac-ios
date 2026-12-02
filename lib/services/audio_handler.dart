import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:media_kit/media_kit.dart' hide Track;
import '../models/music_models.dart';
import 'youtube_stream_service.dart';

class KhangAudioHandler extends BaseAudioHandler with SeekHandler {
  final Player _playerA = Player(
    configuration: const PlayerConfiguration(bufferSize: 1048576),
  );
  final Player _playerB = Player(
    configuration: const PlayerConfiguration(bufferSize: 1048576),
  );

  bool _isPlayerAActive = true;
  String? _standbyTrackId;
  bool _standbyReady = false;
  Player? _fadingOutPlayer;

  final StreamController<bool> _playingCtrl =
      StreamController<bool>.broadcast();
  final StreamController<Duration> _positionCtrl =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _durationCtrl =
      StreamController<Duration>.broadcast();
  final StreamController<bool> _bufferingCtrl =
      StreamController<bool>.broadcast();

  void Function()? onSkipNextCallback;
  void Function()? onSkipPreviousCallback;
  void Function()? onTrackCompletedCallback;
  void Function(Track track, String reason)? onPlaybackFailureCallback;

  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _stallWatchdog;
  Timer? _crossfadeTimer;
  Track? _activeTrack;
  bool _wasPlayingBeforeInterruption = false;
  bool _sessionConfigured = false;
  bool _decksConfigured = false;
  bool _isBuffering = false;
  bool _isPlaying = false;
  bool _expectingPlay = false;
  int _openGeneration = 0;
  DateTime _lastOpenAt = DateTime.fromMillisecondsSinceEpoch(0);
  Duration _position = Duration.zero;
  Duration _buffered = Duration.zero;
  Duration _duration = Duration.zero;
  bool _disposed = false;

  KhangAudioHandler() {
    _init();
  }

  Player get _activePlayer => _isPlayerAActive ? _playerA : _playerB;
  Player get _standbyPlayer => _isPlayerAActive ? _playerB : _playerA;
  Player get player => _activePlayer;

  bool get isPlaying => _isPlaying;
  bool get isBuffering => _isBuffering;
  bool get isCrossfading => _crossfadeTimer != null;

  bool isStandbyReadyFor(String trackId) {
    return _standbyTrackId == trackId &&
        _standbyReady &&
        _standbyPlayer.state.duration > Duration.zero;
  }

  Stream<bool> get playingStream => _playingCtrl.stream;
  Stream<Duration> get positionStream => _positionCtrl.stream;
  Stream<Duration> get durationStream => _durationCtrl.stream;
  Stream<bool> get bufferingStream => _bufferingCtrl.stream;

  Future<void> _configureMpvDeck(Player deck) async {
    final platform = deck.platform;
    if (platform is NativePlayer) {
      try {
        await Future.wait([
          platform.setProperty('cache', 'yes'),
          platform.setProperty('cache-secs', '10'),
          platform.setProperty('demuxer-max-bytes', '1048576'),
          platform.setProperty('demuxer-readahead-secs', '2'),
          platform.setProperty('audio-buffer', '0.2'),
          platform.setProperty('network-timeout', '8'),
          platform.setProperty('cache-pause-initial', 'no'),
          platform.setProperty('tls-verify', 'no'),
        ]);
      } catch (_) {}
    }
  }

  Future<void> _ensureDecksConfigured() async {
    if (_decksConfigured) return;
    _decksConfigured = true;
    await Future.wait([
      _configureMpvDeck(_playerA),
      _configureMpvDeck(_playerB),
    ]);
  }

  Future<void> _init() async {
    _bindDeckStreams(true, _playerA);
    _bindDeckStreams(false, _playerB);
    unawaited(_ensureDecksConfigured());

    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
    _sessionConfigured = true;

    _subs.add(
      session.interruptionEventStream.listen((event) {
        if (event.begin) {
          final sinceOpen =
              DateTime.now().difference(_lastOpenAt).inMilliseconds;
          if (sinceOpen < 600) return;
          _wasPlayingBeforeInterruption = _isPlaying;
          if (_isPlaying) {
            unawaited(pause());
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

    _subs.add(
      session.becomingNoisyEventStream.listen((_) {
        if (_isPlaying) {
          unawaited(pause());
        }
      }),
    );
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

  void _bindDeckStreams(bool isDeckA, Player deck) {
    bool isActive() => isDeckA == _isPlayerAActive && !_disposed;

    _subs.add(
      deck.stream.playing.listen((playing) {
        if (!isActive()) return;
        if (playing) {
          _expectingPlay = false;
          _emitPlaying(true);
          _broadcastState();
          return;
        }
        final sinceOpen = DateTime.now().difference(_lastOpenAt).inMilliseconds;
        if (_expectingPlay && sinceOpen < 1200) {
          return;
        }
        _emitPlaying(false);
        _broadcastState();
      }),
    );

    _subs.add(
      deck.stream.buffering.listen((buffering) {
        if (!isActive()) return;
        if (!buffering || _position == Duration.zero) {
          _emitBuffering(buffering);
          _broadcastState();
        }
      }),
    );

    _subs.add(
      deck.stream.position.listen((pos) {
        if (!isActive()) return;
        _position = pos;
        if (pos > Duration.zero) {
          _cancelStallWatchdog();
          if (_isBuffering) {
            _emitBuffering(false);
          }
          if (!_isPlaying && deck.state.playing) {
            _expectingPlay = false;
            _emitPlaying(true);
          }
        }
        if (!_positionCtrl.isClosed) _positionCtrl.add(pos);
        _broadcastState();
      }),
    );

    _subs.add(
      deck.stream.buffer.listen((buf) {
        if (!isActive()) return;
        _buffered = buf;
        _broadcastState();
      }),
    );

    _subs.add(
      deck.stream.duration.listen((dur) {
        if (_disposed) return;
        if (isDeckA != _isPlayerAActive) {
          if (dur > Duration.zero && _standbyTrackId != null) {
            _standbyReady = true;
          }
          return;
        }
        _duration = dur;
        if (!_durationCtrl.isClosed) _durationCtrl.add(dur);
        final current = mediaItem.value;
        if (current != null && dur > Duration.zero && current.duration != dur) {
          mediaItem.add(current.copyWith(duration: dur));
        }
      }),
    );

    _subs.add(
      deck.stream.completed.listen((completed) {
        if (!isActive()) return;
        if (completed) {
          _cancelStallWatchdog();
          onTrackCompletedCallback?.call();
        }
      }),
    );

    _subs.add(
      deck.stream.error.listen((err) {
        if (!isActive()) return;
        if (err.trim().isEmpty) return;
        _cancelStallWatchdog();
        final track = _activeTrack;
        if (track != null) {
          onPlaybackFailureCallback?.call(track, err);
        }
      }),
    );
  }

  void _startStallWatchdog(Track track) {
    _cancelStallWatchdog();
    _stallWatchdog = Timer(const Duration(seconds: 5), () {
      if (_disposed) return;
      if (_activeTrack?.id == track.id &&
          (_isPlaying || _expectingPlay) &&
          _position == Duration.zero) {
        onPlaybackFailureCallback?.call(track, 'stall_at_zero');
      }
    });
  }

  void _cancelStallWatchdog() {
    _stallWatchdog?.cancel();
    _stallWatchdog = null;
  }

  Future<void> _cancelActiveCrossfade({double restoreActiveVolume = 100.0}) async {
    _crossfadeTimer?.cancel();
    _crossfadeTimer = null;
    final fading = _fadingOutPlayer;
    _fadingOutPlayer = null;
    if (fading != null) {
      try {
        await fading.stop();
        await fading.setVolume(100.0);
      } catch (_) {}
    }
    try {
      await _activePlayer.setVolume(restoreActiveVolume);
    } catch (_) {}
  }

  Future<bool> preloadStandby({
    required Track track,
    String? audioUrl,
    String? localFilePath,
  }) async {
    if (_disposed || _crossfadeTimer != null) return false;
    if (isStandbyReadyFor(track.id)) return true;

    await _ensureDecksConfigured();
    final standby = _standbyPlayer;
    _standbyTrackId = track.id;
    _standbyReady = false;

    try {
      await standby.setVolume(0.0);
      if (localFilePath != null && File(localFilePath).existsSync()) {
        await standby.open(Media(localFilePath), play: false);
      } else if (audioUrl != null && audioUrl.isNotEmpty) {
        await standby.open(
          Media(
            audioUrl,
            httpHeaders: YoutubeStreamService.iosPlaybackHeaders,
          ),
          play: false,
        );
      } else {
        _standbyTrackId = null;
        return false;
      }

      if (standby.state.duration > Duration.zero) {
        _standbyReady = true;
        return true;
      }

      await standby.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 6));
      if (_standbyTrackId == track.id && !_disposed) {
        _standbyReady = true;
        return true;
      }
      return false;
    } catch (_) {
      if (_standbyTrackId == track.id) {
        _standbyTrackId = null;
        _standbyReady = false;
      }
      return false;
    }
  }

  Future<void> stopForSwitch({
    bool preserveForCrossfade = false,
    double restoreVolume = 100.0,
  }) async {
    _openGeneration++;
    _cancelStallWatchdog();
    await _cancelActiveCrossfade(restoreActiveVolume: restoreVolume);
    if (preserveForCrossfade && _activeDeckHasActiveAudio()) {
      return;
    }
    _expectingPlay = false;
    _standbyTrackId = null;
    _standbyReady = false;
    await _activePlayer.stop();
    unawaited(_standbyPlayer.stop());
  }

  Future<bool> beginTrueCrossfade({
    required Track track,
    String? audioUrl,
    String? localFilePath,
    required int crossfadeSeconds,
    required bool normalizeVolume,
    required bool isManualSwitch,
    required void Function() onAudibleSwap,
  }) async {
    final int openGen = ++_openGeneration;
    await _ensureDecksConfigured();
    if (openGen != _openGeneration || _disposed) return false;

    final targetVolume = normalizeVolume ? 85.0 : 100.0;
    await _cancelActiveCrossfade(restoreActiveVolume: targetVolume);
    if (openGen != _openGeneration || _disposed) return false;

    if (!_activeDeckHasActiveAudio()) return false;

    if (!isStandbyReadyFor(track.id)) {
      final ready = await preloadStandby(
        track: track,
        audioUrl: audioUrl,
        localFilePath: localFilePath,
      );
      if (!ready || openGen != _openGeneration || _disposed) return false;
    }

    final session = await AudioSession.instance;
    if (openGen != _openGeneration || _disposed) return false;
    if (!_sessionConfigured) {
      await session.configure(const AudioSessionConfiguration.music());
      _sessionConfigured = true;
    }
    unawaited(session.setActive(true));

    final outgoing = _activePlayer;
    final incoming = _standbyPlayer;

    try {
      await incoming.setVolume(0.0);
      if (openGen != _openGeneration || _disposed) return false;

      await incoming.play();
      if (incoming.state.position == Duration.zero) {
        try {
          await incoming.stream.position
              .firstWhere((p) => p > Duration.zero)
              .timeout(const Duration(milliseconds: 900));
        } catch (_) {}
      }
      if (openGen != _openGeneration || _disposed) {
        unawaited(incoming.stop());
        return false;
      }

      _isPlayerAActive = !_isPlayerAActive;
      _fadingOutPlayer = outgoing;
      _standbyTrackId = null;
      _standbyReady = false;
      _activeTrack = track;
      _expectingPlay = true;
      _lastOpenAt = DateTime.now();
      _position = incoming.state.position;
      _duration = incoming.state.duration > Duration.zero
          ? incoming.state.duration
          : (track.duration > 0
              ? Duration(seconds: track.duration)
              : Duration.zero);
      _buffered = Duration.zero;
      _cancelStallWatchdog();
      _emitBuffering(false);
      _emitPlaying(true);

      mediaItem.add(
        MediaItem(
          id: track.id,
          title: track.title,
          artist: track.artist,
          album: track.album,
          duration: _duration > Duration.zero ? _duration : null,
          artUri: Uri.tryParse(track.artworkUrl),
        ),
      );
      if (!_positionCtrl.isClosed) _positionCtrl.add(_position);
      if (_duration > Duration.zero && !_durationCtrl.isClosed) {
        _durationCtrl.add(_duration);
      }
      _broadcastState();

      onAudibleSwap();

      final fadeDurationMs = isManualSwitch
          ? 1500
          : (crossfadeSeconds * 1000).clamp(1500, 10000);
      final outgoingStartVol =
          outgoing.state.volume > 0 ? outgoing.state.volume : targetVolume;

      _runDualDeckCrossfade(
        outgoing: outgoing,
        incoming: incoming,
        outgoingStartVol: outgoingStartVol,
        targetVol: targetVolume,
        durationMs: fadeDurationMs,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> loadAndPlay({
    required Track track,
    String? audioUrl,
    String? localFilePath,
    bool crossfadeEnabled = false,
    int crossfadeSeconds = 3,
    bool normalizeVolume = false,
    bool isManualSwitch = false,
  }) async {
    final int openGen = ++_openGeneration;
    await _ensureDecksConfigured();
    if (openGen != _openGeneration || _disposed) return;

    final targetVolume = normalizeVolume ? 85.0 : 100.0;
    await _cancelActiveCrossfade(restoreActiveVolume: targetVolume);
    if (openGen != _openGeneration || _disposed) return;

    _activeTrack = track;
    _position = Duration.zero;
    _buffered = Duration.zero;
    _expectingPlay = true;
    _lastOpenAt = DateTime.now();
    _cancelStallWatchdog();

    final isLocal = localFilePath != null && File(localFilePath).existsSync();
    _emitBuffering(!isLocal);
    _emitPlaying(true);

    final session = await AudioSession.instance;
    if (openGen != _openGeneration || _disposed) return;
    if (!_sessionConfigured) {
      await session.configure(const AudioSessionConfiguration.music());
      _sessionConfigured = true;
    }
    if (openGen != _openGeneration || _disposed) return;
    unawaited(session.setActive(true));

    mediaItem.add(
      MediaItem(
        id: track.id,
        title: track.title,
        artist: track.artist,
        album: track.album,
        duration:
            track.duration > 0 ? Duration(seconds: track.duration) : null,
        artUri: Uri.tryParse(track.artworkUrl),
      ),
    );
    _broadcastState();

    unawaited(_standbyPlayer.stop());
    _standbyTrackId = null;
    _standbyReady = false;

    final active = _activePlayer;
    await active.setVolume(targetVolume);
    if (openGen != _openGeneration || _disposed) return;

    if (isLocal) {
      await active.open(Media(localFilePath), play: true);
    } else if (audioUrl != null && audioUrl.isNotEmpty) {
      await active.open(
        Media(
          audioUrl,
          httpHeaders: YoutubeStreamService.iosPlaybackHeaders,
        ),
        play: true,
      );
      if (openGen == _openGeneration) {
        _startStallWatchdog(track);
      }
    }
  }

  bool _activeDeckHasActiveAudio() {
    return _activePlayer.state.playing && _position > Duration.zero;
  }

  void _runDualDeckCrossfade({
    required Player outgoing,
    required Player incoming,
    required double outgoingStartVol,
    required double targetVol,
    required int durationMs,
  }) {
    _crossfadeTimer?.cancel();
    const tickMs = 50;
    final totalSteps = max(1, (durationMs / tickMs).round());
    int step = 0;

    _crossfadeTimer = Timer.periodic(
      const Duration(milliseconds: tickMs),
      (timer) {
        if (_disposed) {
          timer.cancel();
          return;
        }
        step++;
        final t = (step / totalSteps).clamp(0.0, 1.0);
        final oneMinusT = 1.0 - t;
        final outCurve = oneMinusT * oneMinusT;
        final inCurve = 1.0 - outCurve;

        final outVol = (outgoingStartVol * outCurve).clamp(0.0, 100.0);
        final inVol = (targetVol * inCurve).clamp(0.0, targetVol);

        unawaited(outgoing.setVolume(outVol));
        unawaited(incoming.setVolume(inVol));

        if (step >= totalSteps) {
          timer.cancel();
          _crossfadeTimer = null;
          _fadingOutPlayer = null;
          unawaited(
            outgoing.stop().then((_) => outgoing.setVolume(100.0)),
          );
          unawaited(incoming.setVolume(targetVol));
        }
      },
    );
  }

  Future<void> setNormalizedVolume(bool normalize) async {
    await _activePlayer.setVolume(normalize ? 85.0 : 100.0);
  }

  void _broadcastState() {
    if (_disposed) return;
    final processingState = _isBuffering
        ? AudioProcessingState.buffering
        : (_activeTrack == null
            ? AudioProcessingState.idle
            : AudioProcessingState.ready);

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
        speed: _isPlaying ? 1.0 : 0.0,
      ),
    );
  }

  Duration get currentDuration => _duration;

  @override
  Future<void> play() {
    _expectingPlay = true;
    _emitPlaying(true);
    _broadcastState();
    return _activePlayer.play();
  }

  @override
  Future<void> pause() {
    _expectingPlay = false;
    _emitPlaying(false);
    _broadcastState();
    return _activePlayer.pause();
  }

  @override
  Future<void> seek(Duration position) => _activePlayer.seek(position);

  @override
  Future<void> stop() async {
    _openGeneration++;
    _expectingPlay = false;
    _cancelStallWatchdog();
    await _cancelActiveCrossfade();
    _standbyTrackId = null;
    _standbyReady = false;
    _emitBuffering(false);
    _emitPlaying(false);
    _broadcastState();
    await _playerA.stop();
    await _playerB.stop();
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
    _crossfadeTimer?.cancel();
    _crossfadeTimer = null;
    _fadingOutPlayer = null;
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
    await _playingCtrl.close();
    await _positionCtrl.close();
    await _durationCtrl.close();
    await _bufferingCtrl.close();
    await _playerA.dispose();
    await _playerB.dispose();
  }
}
