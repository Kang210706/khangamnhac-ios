import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

typedef _StartNative = Uint16 Function(Pointer<Utf8> dataDir, Pointer<Utf8> cacheDir);
typedef _StartDart = int Function(Pointer<Utf8> dataDir, Pointer<Utf8> cacheDir);

typedef _PortNative = Uint16 Function();
typedef _PortDart = int Function();

typedef _EnsureAliveNative = Uint16 Function();
typedef _EnsureAliveDart = int Function();

typedef _TokenNative = IntPtr Function(Pointer<Utf8> buf, IntPtr bufLen);
typedef _TokenDart = int Function(Pointer<Utf8> buf, int bufLen);

typedef _StopNative = Void Function();
typedef _StopDart = void Function();

/// Thin C-FFI loader for the embedded pure-Rust `khang_core` engine.
/// On iOS symbols are statically linked via `-force_load libkhang_core.a`
/// and resolved via `DynamicLibrary.process()`.
class RustCoreBridge {
  RustCoreBridge._();

  static final RustCoreBridge instance = RustCoreBridge._();

  int _port = 0;
  String _token = '';
  String _baseUrl = '';
  String? _lastError;
  Future<bool>? _startFuture;
  bool _testConfigured = false;
  DynamicLibrary? _lib;

  int get port => _port;
  String get token => _token;
  String get baseUrl => _baseUrl;
  String? get lastError => _lastError;
  bool get isReady => _port > 0 && _baseUrl.isNotEmpty && _token.isNotEmpty;

  @visibleForTesting
  void configureForTest({required String baseUrl, required String token, int port = 0}) {
    _testConfigured = true;
    _baseUrl = baseUrl;
    _token = token;
    _port = port;
  }

  @visibleForTesting
  void resetForTest() {
    _testConfigured = false;
    _baseUrl = '';
    _token = '';
    _port = 0;
    _startFuture = null;
  }

  DynamicLibrary _openLibrary() {
    if (_lib != null) return _lib!;
    if (Platform.isIOS) {
      _lib = DynamicLibrary.process();
      return _lib!;
    }
    if (Platform.isAndroid) {
      _lib = DynamicLibrary.open('libkhang_core.so');
      return _lib!;
    }
    if (Platform.isWindows) {
      final candidates = <String>[
        'khang_core.dll',
        '${File(Platform.resolvedExecutable).parent.path}\\khang_core.dll',
        '${Directory.current.path}\\rust\\khang_core\\target\\release\\khang_core.dll',
      ];
      for (final path in candidates) {
        if (path == 'khang_core.dll' || File(path).existsSync()) {
          try {
            _lib = DynamicLibrary.open(path);
            return _lib!;
          } catch (_) {}
        }
      }
      throw UnsupportedError('Could not locate khang_core.dll');
    }
    throw UnsupportedError('Unsupported platform for khang_core');
  }

  Future<bool> ensureStarted() {
    if (_testConfigured || isReady) return Future<bool>.value(isReady);
    final inflight = _startFuture;
    if (inflight != null) return inflight;
    final task = _startInternal();
    _startFuture = task;
    return task.whenComplete(() {
      if (identical(_startFuture, task)) _startFuture = null;
    });
  }

  Future<bool> ensureAlive() async {
    if (_testConfigured) return isReady;
    if (!isReady) return ensureStarted();
    try {
      final lib = _lib ?? _openLibrary();
      final ensureFn = lib.lookupFunction<_EnsureAliveNative, _EnsureAliveDart>(
        'khang_core_ensure_alive',
      );
      final alivePort = ensureFn();
      if (alivePort > 0) {
        if (alivePort != _port) {
          debugPrint('[RustCore] Rebound loopback engine from :$_port to :$alivePort');
        }
        _port = alivePort;
        _baseUrl = 'http://127.0.0.1:$_port';
        _lastError = null;
        return true;
      }
    } catch (e) {
      _lastError = 'ensure_alive:$e';
    }
    _port = 0;
    _baseUrl = '';
    return ensureStarted();
  }

  Future<bool> _startInternal() async {
    try {
      final lib = _openLibrary();
      final startFn = lib.lookupFunction<_StartNative, _StartDart>('khang_core_start');
      final tokenFn = lib.lookupFunction<_TokenNative, _TokenDart>('khang_core_token');

      String dataPath;
      String cachePath;
      try {
        final dirs = await Future.wait([
          getApplicationSupportDirectory(),
          getTemporaryDirectory(),
        ]);
        dataPath = '${dirs[0].path}${Platform.pathSeparator}khang_core';
        cachePath = '${dirs[1].path}${Platform.pathSeparator}khang_core_cache';
      } catch (_) {
        dataPath = '${Directory.systemTemp.path}${Platform.pathSeparator}khang_core';
        cachePath = '${Directory.systemTemp.path}${Platform.pathSeparator}khang_core_cache';
      }

      final dataPtr = dataPath.toNativeUtf8();
      final cachePtr = cachePath.toNativeUtf8();
      final bufPtr = calloc<Uint8>(128).cast<Utf8>();
      try {
        final boundPort = startFn(dataPtr, cachePtr);
        if (boundPort <= 0) {
          _lastError = 'start_returned_0';
          debugPrint('[RustCore] khang_core_start returned 0');
          return false;
        }
        final tokLen = tokenFn(bufPtr, 128);
        if (tokLen <= 0) {
          _lastError = 'token_returned_0';
          debugPrint('[RustCore] khang_core_token returned 0');
          return false;
        }
        _port = boundPort;
        _token = bufPtr.toDartString(length: tokLen);
        _baseUrl = 'http://127.0.0.1:$_port';
        _lastError = null;
        debugPrint('[RustCore] Started loopback engine on port $_port');
        return true;
      } finally {
        calloc.free(dataPtr);
        calloc.free(cachePtr);
        calloc.free(bufPtr);
      }
    } catch (e) {
      _lastError = e.toString();
      debugPrint('[RustCore] Failed to initialize native engine: $e');
      return false;
    }
  }

  int readPort() {
    if (_port > 0) return _port;
    try {
      final lib = _openLibrary();
      final portFn = lib.lookupFunction<_PortNative, _PortDart>('khang_core_port');
      return portFn();
    } catch (_) {
      return 0;
    }
  }

  void stop() {
    if (_testConfigured) return;
    try {
      final lib = _lib;
      if (lib == null) return;
      final stopFn = lib.lookupFunction<_StopNative, _StopDart>('khang_core_stop');
      stopFn();
    } catch (_) {}
  }
}
