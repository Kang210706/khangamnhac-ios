import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DspConfig {
  final bool eqEnabled;
  final String eqPreset;
  final List<double> eqBands;
  final bool reverbEnabled;
  final String reverbMode; // 'room' | 'hall' | 'plate'
  final int bassBoost; // 0..1000
  final bool audio8DEnabled;
  final int loudnessGainMb; // 0..600

  const DspConfig({
    this.eqEnabled = false,
    this.eqPreset = 'Flat',
    this.eqBands = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    this.reverbEnabled = false,
    this.reverbMode = 'room',
    this.bassBoost = 0,
    this.audio8DEnabled = false,
    this.loudnessGainMb = 0,
  });

  bool get hasAnyActive =>
      eqEnabled || reverbEnabled || bassBoost > 0 || audio8DEnabled || loudnessGainMb > 0;

  DspConfig copyWith({
    bool? eqEnabled,
    String? eqPreset,
    List<double>? eqBands,
    bool? reverbEnabled,
    String? reverbMode,
    int? bassBoost,
    bool? audio8DEnabled,
    int? loudnessGainMb,
  }) {
    return DspConfig(
      eqEnabled: eqEnabled ?? this.eqEnabled,
      eqPreset: eqPreset ?? this.eqPreset,
      eqBands: eqBands ?? List<double>.from(this.eqBands),
      reverbEnabled: reverbEnabled ?? this.reverbEnabled,
      reverbMode: reverbMode ?? this.reverbMode,
      bassBoost: bassBoost ?? this.bassBoost,
      audio8DEnabled: audio8DEnabled ?? this.audio8DEnabled,
      loudnessGainMb: loudnessGainMb ?? this.loudnessGainMb,
    );
  }

  Map<String, dynamic> toJson() => {
        'eqEnabled': eqEnabled,
        'eqPreset': eqPreset,
        'eqBands': eqBands,
        'reverbEnabled': reverbEnabled,
        'reverbMode': reverbMode,
        'bassBoost': bassBoost,
        'audio8DEnabled': audio8DEnabled,
        'loudnessGainMb': loudnessGainMb,
      };

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! DspConfig) return false;
    if (eqEnabled != other.eqEnabled ||
        eqPreset != other.eqPreset ||
        reverbEnabled != other.reverbEnabled ||
        reverbMode != other.reverbMode ||
        bassBoost != other.bassBoost ||
        audio8DEnabled != other.audio8DEnabled ||
        loudnessGainMb != other.loudnessGainMb ||
        eqBands.length != other.eqBands.length) {
      return false;
    }
    for (var i = 0; i < eqBands.length; i++) {
      if (eqBands[i] != other.eqBands[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
        eqEnabled,
        eqPreset,
        Object.hashAll(eqBands),
        reverbEnabled,
        reverbMode,
        bassBoost,
        audio8DEnabled,
        loudnessGainMb,
      );

  factory DspConfig.fromJson(Map<String, dynamic> json) {
    final rawBands = (json['eqBands'] as List?) ?? const [];
    final bands = rawBands.length == 10
        ? rawBands
            .map((v) => ((v as num?)?.toDouble() ?? 0.0).clamp(-12.0, 12.0))
            .toList()
        : List<double>.filled(10, 0.0);
    final mode = json['reverbMode']?.toString() ?? 'room';
    return DspConfig(
      eqEnabled: json['eqEnabled'] == true,
      eqPreset: json['eqPreset']?.toString() ?? 'Flat',
      eqBands: bands,
      reverbEnabled: json['reverbEnabled'] == true,
      reverbMode:
          (mode == 'hall' || mode == 'plate') ? mode : 'room',
      bassBoost: ((json['bassBoost'] as num?)?.toInt() ?? 0).clamp(0, 1000),
      audio8DEnabled: json['audio8DEnabled'] == true,
      loudnessGainMb:
          ((json['loudnessGainMb'] as num?)?.toInt() ?? 0).clamp(0, 600),
    );
  }
}

class DspService {
  DspService._();
  static final DspService instance = DspService._();

  static const String _storageKey = 'khang_dsp_config_v1';
  static const MethodChannel _channel = MethodChannel('khang_music/dsp');

  static const List<String> eqLabels = [
    '32', '64', '125', '250', '500', '1K', '2K', '4K', '8K', '16K',
  ];

  static const Map<String, List<double>> eqPresets = {
    'Flat': [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    'Acoustic': [4, 4, 3, 1, 2, 2, 3, 4, 3, 2],
    'Bass booster': [9, 8, 6, 3, 0, 0, 0, 0, 0, 0],
    'Bass reducer': [-8, -7, -5, -3, 0, 0, 0, 1, 2, 2],
    'Classical': [4, 3, 2, 1, -1, -1, 0, 2, 3, 4],
    'Dance': [7, 6, 4, 0, 1, 3, 4, 3, 5, 6],
    'Deep': [8, 7, 5, 2, 0, -2, -2, -1, 1, 2],
    'Electronic': [6, 5, 2, 0, -2, 2, 1, 3, 5, 6],
    'HipHop': [8, 7, 5, 2, -1, -1, 2, 1, 3, 4],
    'Jazz': [3, 2, 1, 2, -1, -1, 0, 2, 3, 4],
    'Latin': [4, 3, 0, 0, -1, -1, 0, 2, 4, 5],
    'Loudness': [7, 5, 2, 0, -2, 0, -1, 1, 5, 7],
    'Lounge': [-2, -1, 0, 2, 4, 3, 1, 0, 2, 1],
    'Piano': [3, 2, 0, 2, 3, 2, 4, 4, 3, 3],
    'Pop': [-1, 1, 4, 4, 2, 0, -1, 2, 3, 4],
    'RnB': [5, 7, 5, 1, -2, -1, 2, 3, 4, 4],
    'Rock': [5, 4, 2, 1, -1, -1, 2, 4, 5, 5],
    'Small speakers': [6, 5, 4, 2, 1, 0, -1, -2, -3, -4],
    'Spoken word': [-4, -3, -1, 2, 5, 6, 5, 3, -1, -3],
    'Treble booster': [0, 0, 0, 0, 0, 1, 3, 6, 8, 9],
  };

  DspConfig _config = const DspConfig();
  int? _activeSessionId;
  final List<int> _knownSessionIds = <int>[];
  Map<String, dynamic>? _lastStatus;
  int? _lastAppliedSessionId;
  DspConfig? _lastAppliedConfig;

  bool? _debugIsAndroid;
  bool? _debugIsIos;

  DspConfig get config => _config;
  int? get activeSessionId => _activeSessionId;
  List<int> get knownSessionIds => List.unmodifiable(_knownSessionIds);
  Map<String, dynamic>? get lastStatus => _lastStatus;

  bool get _isAndroid => _debugIsAndroid ?? Platform.isAndroid;
  bool get _isIos => _debugIsIos ?? Platform.isIOS;

  @visibleForTesting
  void setPlatformForTest({bool? isAndroid, bool? isIos}) {
    _debugIsAndroid = isAndroid;
    _debugIsIos = isIos;
  }

  Future<void> loadSavedConfig() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          _config = DspConfig.fromJson(Map<String, dynamic>.from(decoded));
        }
      }
    } catch (_) {}
  }

  Future<void> updateConfig(DspConfig next) async {
    _config = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_storageKey, jsonEncode(next.toJson()));
    } catch (_) {}
    await applyToCurrentSession(force: true);
  }

  Future<void> attachToSession(int? sessionId) async {
    if (sessionId == null || sessionId <= 0) return;
    _activeSessionId = sessionId;
    _knownSessionIds.remove(sessionId);
    _knownSessionIds.add(sessionId);
    while (_knownSessionIds.length > 2) {
      _knownSessionIds.removeAt(0);
    }
    await applyToCurrentSession();
  }

  Future<void> applyToCurrentSession({bool force = false}) async {
    if (!_isAndroid && !_isIos) return;
    final wasActive =
        _lastStatus != null || (_lastAppliedConfig?.hasAnyActive ?? false);
    if (!_config.hasAnyActive && !wasActive) return;
    final sid = _isIos ? 1 : _activeSessionId;
    if (sid == null || sid <= 0) return;
    if (!force &&
        sid == _lastAppliedSessionId &&
        _lastAppliedConfig == _config) {
      return;
    }
    final appliedConfig = _config;
    _lastAppliedSessionId = sid;
    _lastAppliedConfig = appliedConfig;
    try {
      final res = await _channel.invokeMethod<dynamic>('applyDsp', {
        'sessionId': sid,
        'eqEnabled': appliedConfig.eqEnabled,
        'eqBands': appliedConfig.eqBands,
        'reverbEnabled': appliedConfig.reverbEnabled,
        'reverbMode': appliedConfig.reverbMode,
        'bassBoost': appliedConfig.bassBoost,
        'audio8DEnabled': appliedConfig.audio8DEnabled,
        'loudnessGainMb': appliedConfig.loudnessGainMb,
      });
      if (res is Map) {
        _lastStatus = Map<String, dynamic>.from(res);
      }
    } catch (_) {
      if (_lastAppliedSessionId == sid &&
          _lastAppliedConfig == appliedConfig) {
        _lastAppliedSessionId = null;
        _lastAppliedConfig = null;
      }
    }
  }

  Future<void> releaseAll() async {
    _activeSessionId = null;
    _knownSessionIds.clear();
    _lastStatus = null;
    _lastAppliedSessionId = null;
    _lastAppliedConfig = null;
    if (!_isAndroid && !_isIos) return;
    try {
      await _channel.invokeMethod<dynamic>('releaseAll');
    } catch (_) {}
  }
}
