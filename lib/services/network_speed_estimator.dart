import 'package:flutter/foundation.dart';

class NetworkSpeedEstimator {
  NetworkSpeedEstimator._();
  static final NetworkSpeedEstimator instance = NetworkSpeedEstimator._();

  double _ewmaKbps = 1500.0;
  int _samples = 0;

  double get estimatedKbps => _ewmaKbps;
  bool get isSlowNetwork => _samples >= 1 && _ewmaKbps < 280.0;

  @visibleForTesting
  void resetForTest() {
    _ewmaKbps = 1500.0;
    _samples = 0;
  }

  void recordSample({required int bytes, required int elapsedMs}) {
    if (bytes <= 1024 || elapsedMs <= 0) return;
    final kbps = (bytes * 8.0) / elapsedMs; // kilobits per second
    if (kbps <= 0 || kbps > 500000) return;
    if (_samples == 0) {
      _ewmaKbps = kbps;
    } else {
      _ewmaKbps = (_ewmaKbps * 0.65) + (kbps * 0.35);
    }
    _samples++;
  }

  /// Target max audio bitrate in bps for adaptive codec selection.
  int targetMaxBitrateBps({bool lowEndMode = false}) {
    if (lowEndMode || isSlowNetwork) {
      return 140000;
    }
    if (_ewmaKbps < 650.0) {
      return 160000;
    }
    return 280000;
  }
}
