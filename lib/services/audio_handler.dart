import 'dart:async';
import 'dart:io';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:media_kit/media_kit.dart' hide Track;
import '../models/music_models.dart';
import 'youtube_stream_service.dart';

class KhangAudioHandler extends BaseAudioHandler with SeekHandler {
  final Player _player = Player(
    configuration: const PlayerConfiguration(
      bufferSize: 1500000,
    ),
  );

  void Function()? onSkipNextCallback;
  void Function()? onSkipPreviousCallback;
  void Function()? onTrackCompletedCallback;
  void Function(Track track, String reason)? onPlaybackFailureCallback;

  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _stallWatchdog;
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

  Player get player => _player;

  Stream<bool> get playingStream => _player.stream.playing;
  Stream<Duration> get positionStream => _player.stream.position;
  Stream<Duration> get durationStream => _player.stream.duration;
  Stream<bool> get bufferingStream => _player.stream.buffering;

  Future<void> _configureMpvForInstantStart() async {
    final platform = _player.platform;
    if (platform is NativePlayer) {
      try {
        await Future.wait([
          platform.setProperty('demuxer-max-bytes', '1500000'),
          platform.setProperty('demuxer-readahead-secs', '5'),
          platform.setProperty('cache', 'yes'),
          platform.setProperty('cache-pause-initial', 'no'),
          platform.setProperty('network-timeout', '10'),
        ]);
      } catch (_) {}
    }
  }

  Future<void> _init() async {
    unawaited(_configureMpvForInstantStart());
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

    _subs.add(
      _player.stream.playing.listen((playing) {
        _isPlaying = playing;
        _broadcastState();
      }),
    );

    _subs.add(
      _player.stream.buffering.listen((buffering) {
        _isBuffering = buffering;
        _broadcastState();
      }),
    );

    _subs.add(
      _player.stream.position.listen((pos) {
        _position = pos;
        if (pos > Duration.zero) {
          _cancelStallWatchdog();
        }
        _broadcastState();
      }),
    );

    _subs.add(
      _player.stream.buffer.listen((buf) {
        _buffered = buf;
        _broadcastState();
      }),
    );

    _subs.add(
      _player.stream.duration.listen((dur) {
        _duration = dur;
        final current = mediaItem.value;
        if (current != null && dur > Duration.zero && current.duration != dur) {
          mediaItem.add(current.copyWith(duration: dur));
        }
      }),
    );

    _subs.add(
      _player.stream.completed.listen((completed) {
        if (completed) {
          _cancelStallWatchdog();
          onTrackCompletedCallback?.call();
        }
      }),
    );

    _subs.add(
      _player.stream.error.listen((err) {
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

  Future<void> loadAndPlay({
    required Track track,
    String? audioUrl,
    String? localFilePath,
    bool crossfadeEnabled = false,
    int crossfadeSeconds = 3,
    bool normalizeVolume = false,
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

    if (crossfadeEnabled && _isPlaying) {
      await _fadeVolume(from: _player.state.volume, to: 0.0, ms: 300);
    }

    if (localFilePath != null && await File(localFilePath).exists()) {
      await _player.open(Media(localFilePath), play: true);
    } else if (audioUrl != null && audioUrl.isNotEmpty) {
      await _player.open(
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

    if (crossfadeEnabled) {
      await _player.setVolume(0.0);
      await _fadeVolume(
        from: 0.0,
        to: targetVolume,
        ms: (crossfadeSeconds * 240).clamp(400, 1600),
      );
    } else {
      await _player.setVolume(targetVolume);
    }
  }

  Future<void> setNormalizedVolume(bool normalize) async {
    await _player.setVolume(normalize ? 85.0 : 100.0);
  }

  Future<void> _fadeVolume({
    required double from,
    required double to,
    required int ms,
  }) async {
    const steps = 10;
    final stepDelay = Duration(milliseconds: (ms / steps).round());
    for (int i = 1; i <= steps; i++) {
      if (_disposed) return;
      final v = from + (to - from) * (i / steps);
      await _player.setVolume(v.clamp(0.0, 100.0));
      await Future.delayed(stepDelay);
    }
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
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> stop() async {
    _cancelStallWatchdog();
    await _player.stop();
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
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
    await _player.dispose();
  }
}
