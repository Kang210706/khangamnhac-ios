import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:media_kit/media_kit.dart' hide Track;
import '../models/music_models.dart';
import 'youtube_stream_service.dart';

class KhangAudioHandler extends BaseAudioHandler with SeekHandler {
  final List<Player> _decks = [
    Player(configuration: const PlayerConfiguration(bufferSize: 1048576)),
    Player(configuration: const PlayerConfiguration(bufferSize: 1048576)),
  ];

  int _activeDeckIndex = 0;
  String? _standbyTrackId;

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
  bool _isBuffering = false;
  bool _isPlaying = false;
  Duration _position = Duration.zero;
  Duration _buffered = Duration.zero;
  Duration _duration = Duration.zero;
  bool _disposed = false;

  KhangAudioHandler() {
    _init();
  }

  Player get player => _decks[_activeDeckIndex];
  Player get _standbyPlayer => _decks[1 - _activeDeckIndex];

  Stream<bool> get playingStream => _playingCtrl.stream;
  Stream<Duration> get positionStream => _positionCtrl.stream;
  Stream<Duration> get durationStream => _durationCtrl.stream;
  Stream<bool> get bufferingStream => _bufferingCtrl.stream;

  Future<void> _configureMpvDeck(Player deck) async {
    final platform = deck.platform;
    if (platform is NativePlayer) {
      try {
        await Future.wait([
          platform.setProperty('demuxer-max-bytes', '1048576'),
          platform.setProperty('demuxer-readahead-secs', '3'),
          platform.setProperty('cache', 'yes'),
          platform.setProperty('cache-pause-initial', 'no'),
          platform.setProperty('tls-verify', 'no'),
          platform.setProperty('network-timeout', '10'),
        ]);
      } catch (_) {}
    }
  }

  Future<void> _init() async {
    for (int i = 0; i < _decks.length; i++) {
      unawaited(_configureMpvDeck(_decks[i]));
      _bindDeckStreams(i, _decks[i]);
    }

    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
    _sessionConfigured = true;

    _subs.add(
      session.interruptionEventStream.listen((event) {
        if (event.begin) {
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

  void _bindDeckStreams(int deckIndex, Player deck) {
    _subs.add(
      deck.stream.playing.listen((playing) {
        if (deckIndex != _activeDeckIndex || _disposed) return;
        _isPlaying = playing;
        if (!_playingCtrl.isClosed) _playingCtrl.add(playing);
        _broadcastState();
      }),
    );

    _subs.add(
      deck.stream.buffering.listen((buffering) {
        if (deckIndex != _activeDeckIndex || _disposed) return;
        _isBuffering = buffering;
        if (!_bufferingCtrl.isClosed) _bufferingCtrl.add(buffering);
        _broadcastState();
      }),
    );

    _subs.add(
      deck.stream.position.listen((pos) {
        if (deckIndex != _activeDeckIndex || _disposed) return;
        _position = pos;
        if (pos > Duration.zero) {
          _cancelStallWatchdog();
        }
        if (!_positionCtrl.isClosed) _positionCtrl.add(pos);
        _broadcastState();
      }),
    );

    _subs.add(
      deck.stream.buffer.listen((buf) {
        if (deckIndex != _activeDeckIndex || _disposed) return;
        _buffered = buf;
        _broadcastState();
      }),
    );

    _subs.add(
      deck.stream.duration.listen((dur) {
        if (deckIndex != _activeDeckIndex || _disposed) return;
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
        if (deckIndex != _activeDeckIndex || _disposed) return;
        if (completed) {
          _cancelStallWatchdog();
          onTrackCompletedCallback?.call();
        }
      }),
    );

    _subs.add(
      deck.stream.error.listen((err) {
        if (deckIndex != _activeDeckIndex || _disposed) return;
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
    _stallWatchdog = Timer(const Duration(seconds: 4), () {
      if (_disposed) return;
      if (_activeTrack?.id == track.id &&
          _isPlaying &&
          _position == Duration.zero) {
        onPlaybackFailureCallback?.call(track, 'stall_at_zero');
      }
    });
  }

  void _cancelStallWatchdog() {
    _stallWatchdog?.cancel();
    _stallWatchdog = null;
  }

  Future<void> preloadStandby({
    required Track track,
    String? audioUrl,
    String? localFilePath,
  }) async {
    if (_disposed || _standbyTrackId == track.id) return;
    if (_crossfadeTimer != null) return;
    try {
      final standby = _standbyPlayer;
      await standby.setVolume(0.0);
      if (localFilePath != null && File(localFilePath).existsSync()) {
        await standby.open(Media(localFilePath), play: false);
        _standbyTrackId = track.id;
      } else if (audioUrl != null && audioUrl.isNotEmpty) {
        await standby.open(
          Media(
            audioUrl,
            httpHeaders: YoutubeStreamService.iosPlaybackHeaders,
          ),
          play: false,
        );
        _standbyTrackId = track.id;
      }
    } catch (_) {
      _standbyTrackId = null;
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
    _activeTrack = track;
    _position = Duration.zero;
    _buffered = Duration.zero;
    _cancelStallWatchdog();

    final session = await AudioSession.instance;
    if (!_sessionConfigured) {
      await session.configure(const AudioSessionConfiguration.music());
      _sessionConfigured = true;
    }
    unawaited(session.setActive(true));

    final targetVolume = normalizeVolume ? 85.0 : 100.0;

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

    final shouldCrossfade = crossfadeEnabled && _isPlaying;

    if (shouldCrossfade) {
      _crossfadeTimer?.cancel();
      final outgoing = player;
      final incoming = _standbyPlayer;
      final incomingWasPreloaded = _standbyTrackId == track.id;
      _activeDeckIndex = 1 - _activeDeckIndex;
      _standbyTrackId = null;

      await incoming.setVolume(0.0);
      if (incomingWasPreloaded) {
        await incoming.play();
      } else if (localFilePath != null && File(localFilePath).existsSync()) {
        await incoming.open(Media(localFilePath), play: true);
      } else if (audioUrl != null && audioUrl.isNotEmpty) {
        await incoming.open(
          Media(
            audioUrl,
            httpHeaders: YoutubeStreamService.iosPlaybackHeaders,
          ),
          play: true,
        );
        _startStallWatchdog(track);
      } else {
        return;
      }

      final fadeDurationMs = isManualSwitch
          ? 1600
          : (crossfadeSeconds * 1000).clamp(1500, 10000);
      _runDualDeckCrossfade(
        outgoing: outgoing,
        incoming: incoming,
        outgoingStartVol: outgoing.state.volume,
        targetVol: targetVolume,
        durationMs: fadeDurationMs,
      );
      return;
    }

    _crossfadeTimer?.cancel();
    _crossfadeTimer = null;
    await _standbyPlayer.stop();
    _standbyTrackId = null;

    final active = player;
    await active.setVolume(targetVolume);
    if (localFilePath != null && File(localFilePath).existsSync()) {
      await active.open(Media(localFilePath), play: true);
    } else if (audioUrl != null && audioUrl.isNotEmpty) {
      await active.open(
        Media(
          audioUrl,
          httpHeaders: YoutubeStreamService.iosPlaybackHeaders,
        ),
        play: true,
      );
      _startStallWatchdog(track);
    }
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
        final easeOut = 1.0 - pow(1.0 - t, 2).toDouble();
        final easeIn = pow(t, 1.6).toDouble();

        final outVol = (outgoingStartVol * (1.0 - easeOut)).clamp(0.0, 100.0);
        final inVol = (targetVol * easeIn).clamp(0.0, targetVol);

        unawaited(outgoing.setVolume(outVol));
        unawaited(incoming.setVolume(inVol));

        if (step >= totalSteps) {
          timer.cancel();
          _crossfadeTimer = null;
          unawaited(outgoing.stop());
          unawaited(incoming.setVolume(targetVol));
        }
      },
    );
  }

  Future<void> setNormalizedVolume(bool normalize) async {
    await player.setVolume(normalize ? 85.0 : 100.0);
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
  Future<void> play() => player.play();

  @override
  Future<void> pause() => player.pause();

  @override
  Future<void> seek(Duration position) => player.seek(position);

  @override
  Future<void> stop() async {
    _cancelStallWatchdog();
    _crossfadeTimer?.cancel();
    await _decks[0].stop();
    await _decks[1].stop();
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
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
    await _playingCtrl.close();
    await _positionCtrl.close();
    await _durationCtrl.close();
    await _bufferingCtrl.close();
    await _decks[0].dispose();
    await _decks[1].dispose();
  }
}
