import 'dart:async';
import 'dart:io';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';
import '../models/music_models.dart';

class KhangAudioHandler extends BaseAudioHandler with SeekHandler {
  final AudioPlayer _player = AudioPlayer();
  void Function()? onSkipNextCallback;
  void Function()? onSkipPreviousCallback;
  void Function()? onTrackCompletedCallback;

  KhangAudioHandler() {
    _init();
  }

  AudioPlayer get player => _player;

  Future<void> _init() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());

    _player.playbackEventStream.listen(_broadcastState);
    _player.processingStateStream.listen((state) {
      if (state == ProcessingState.completed) {
        onTrackCompletedCallback?.call();
      }
    });
  }

  Future<void> loadAndPlay({
    required Track track,
    Uri? streamUri,
    String? localFilePath,
    bool crossfadeEnabled = false,
    int crossfadeSeconds = 3,
    bool normalizeVolume = false,
  }) async {
    final targetVolume = normalizeVolume ? 0.85 : 1.0;

    mediaItem.add(
      MediaItem(
        id: track.id,
        title: track.title,
        artist: track.artist,
        album: track.album,
        duration: track.duration > 0 ? Duration(seconds: track.duration) : null,
        artUri: Uri.tryParse(track.artworkUrl),
      ),
    );

    if (crossfadeEnabled && _player.playing) {
      await _fadeVolume(from: _player.volume, to: 0.0, ms: 350);
    }

    if (localFilePath != null && await File(localFilePath).exists()) {
      await _player.setFilePath(localFilePath);
    } else if (streamUri != null) {
      await _player.setAudioSource(AudioSource.uri(streamUri));
    } else {
      return;
    }

    if (crossfadeEnabled) {
      await _player.setVolume(0.0);
      unawaited(_player.play());
      await _fadeVolume(
        from: 0.0,
        to: targetVolume,
        ms: (crossfadeSeconds * 250).clamp(400, 1800),
      );
    } else {
      await _player.setVolume(targetVolume);
      await _player.play();
    }
  }

  Future<void> setNormalizedVolume(bool normalize) async {
    await _player.setVolume(normalize ? 0.85 : 1.0);
  }

  Future<void> _fadeVolume({
    required double from,
    required double to,
    required int ms,
  }) async {
    const steps = 10;
    final stepDelay = Duration(milliseconds: (ms / steps).round());
    for (int i = 1; i <= steps; i++) {
      final v = from + (to - from) * (i / steps);
      await _player.setVolume(v.clamp(0.0, 1.0));
      await Future.delayed(stepDelay);
    }
  }

  void _broadcastState(PlaybackEvent event) {
    final playing = _player.playing;
    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: const {
          ProcessingState.idle: AudioProcessingState.idle,
          ProcessingState.loading: AudioProcessingState.loading,
          ProcessingState.buffering: AudioProcessingState.buffering,
          ProcessingState.ready: AudioProcessingState.ready,
          ProcessingState.completed: AudioProcessingState.completed,
        }[_player.processingState]!,
        playing: playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        queueIndex: event.currentIndex,
      ),
    );
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> skipToNext() async {
    onSkipNextCallback?.call();
  }

  @override
  Future<void> skipToPrevious() async {
    onSkipPreviousCallback?.call();
  }
}
