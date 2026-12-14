import 'dart:async';
import 'package:flutter/foundation.dart';

enum SleepTimerMode { off, countdown, endOfTrack }

class SleepTimerState {
  final SleepTimerMode mode;
  final Duration remaining;
  final bool isFadingOut;

  const SleepTimerState({
    this.mode = SleepTimerMode.off,
    this.remaining = Duration.zero,
    this.isFadingOut = false,
  });

  bool get isActive => mode != SleepTimerMode.off;

  String get formattedLabel {
    if (mode == SleepTimerMode.endOfTrack) return 'Hết bài';
    if (mode == SleepTimerMode.off) return '';
    final totalSec = remaining.inSeconds.clamp(0, 86400);
    final m = totalSec ~/ 60;
    final s = totalSec % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
}

class SleepTimerService {
  Timer? _tickTimer;
  DateTime? _endTime;
  SleepTimerState _state = const SleepTimerState();
  bool _fadeTriggered = false;
  bool _fadeMayBeRunning = false;

  void Function(SleepTimerState state)? onStateChanged;
  void Function()? onStartGentleFadeOut;
  void Function()? onCancelGentleFadeOut;
  void Function()? onTimerCompleted;

  SleepTimerState get state => _state;

  @visibleForTesting
  void setEndTimeForTest(DateTime? endTime) {
    _endTime = endTime;
  }

  void _emit(SleepTimerState next) {
    _state = next;
    onStateChanged?.call(next);
  }

  void startMinutes(int minutes) {
    final clamped = minutes.clamp(1, 180);
    _tickTimer?.cancel();
    if (_fadeTriggered || _fadeMayBeRunning) {
      _fadeTriggered = false;
      _fadeMayBeRunning = false;
      onCancelGentleFadeOut?.call();
    }
    _endTime = DateTime.now().add(Duration(minutes: clamped));
    _emit(
      SleepTimerState(
        mode: SleepTimerMode.countdown,
        remaining: Duration(minutes: clamped),
      ),
    );
    _startTicker();
  }

  void startEndOfTrack() {
    _tickTimer?.cancel();
    _endTime = null;
    if (_fadeTriggered || _fadeMayBeRunning) {
      _fadeTriggered = false;
      _fadeMayBeRunning = false;
      onCancelGentleFadeOut?.call();
    }
    _emit(
      const SleepTimerState(
        mode: SleepTimerMode.endOfTrack,
        remaining: Duration.zero,
      ),
    );
  }

  void addMinutes(int extraMinutes) {
    if (_state.mode != SleepTimerMode.countdown || _endTime == null) {
      startMinutes(extraMinutes);
      return;
    }
    if (_fadeTriggered || _fadeMayBeRunning) {
      _fadeTriggered = false;
      _fadeMayBeRunning = false;
      onCancelGentleFadeOut?.call();
    }
    _endTime = _endTime!.add(Duration(minutes: extraMinutes));
    final rem = _endTime!.difference(DateTime.now());
    _emit(
      SleepTimerState(
        mode: SleepTimerMode.countdown,
        remaining: rem.isNegative ? Duration.zero : rem,
      ),
    );
  }

  bool handleTrackCompleted() {
    if (_state.mode != SleepTimerMode.endOfTrack) return false;
    _tickTimer?.cancel();
    _endTime = null;
    _fadeTriggered = false;
    _fadeMayBeRunning = false;
    _emit(const SleepTimerState());
    onTimerCompleted?.call();
    return true;
  }

  void cancel() {
    _tickTimer?.cancel();
    _tickTimer = null;
    _endTime = null;
    if (_fadeTriggered || _fadeMayBeRunning) {
      _fadeTriggered = false;
      _fadeMayBeRunning = false;
      onCancelGentleFadeOut?.call();
    }
    _emit(const SleepTimerState());
  }

  void checkCountdown() {
    final end = _endTime;
    if (end == null || _state.mode != SleepTimerMode.countdown) {
      _tickTimer?.cancel();
      _tickTimer = null;
      return;
    }
    final rem = end.difference(DateTime.now());
    if (rem <= Duration.zero) {
      _tickTimer?.cancel();
      _tickTimer = null;
      _endTime = null;
      final hadFade = _fadeTriggered;
      _fadeTriggered = false;
      _emit(const SleepTimerState());
      if (!hadFade ||
          onStartGentleFadeOut == null ||
          rem <= const Duration(seconds: -1)) {
        _fadeMayBeRunning = false;
        onTimerCompleted?.call();
      }
      return;
    }
    if (rem <= const Duration(seconds: 5) && !_fadeTriggered) {
      _fadeTriggered = true;
      _fadeMayBeRunning = true;
      onStartGentleFadeOut?.call();
    }
    _emit(
      SleepTimerState(
        mode: SleepTimerMode.countdown,
        remaining: rem,
        isFadingOut: _fadeTriggered,
      ),
    );
  }

  void _startTicker() {
    _tickTimer?.cancel();
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      checkCountdown();
    });
  }

  void dispose() {
    _tickTimer?.cancel();
    _tickTimer = null;
  }
}
