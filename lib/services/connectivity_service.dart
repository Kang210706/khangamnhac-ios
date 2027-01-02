import 'dart:async';
import 'dart:io';

typedef HostLookupFn = Future<List<InternetAddress>> Function(String host);

/// Lightweight zero-dependency connectivity monitor.
/// Probes periodically (every 20s) ONLY while offline to avoid battery drain.
class ConnectivityService {
  final HostLookupFn _lookup;
  final Duration _retryInterval;
  final StreamController<bool> _offlineCtrl =
      StreamController<bool>.broadcast();

  bool _isOffline = false;
  bool _checking = false;
  bool _disposed = false;
  Timer? _retryTimer;
  Timer? _timeoutTimer;
  Completer<List<InternetAddress>>? _activeLookupCompleter;

  ConnectivityService({
    HostLookupFn? lookup,
    Duration retryInterval = const Duration(seconds: 20),
  })  : _lookup = lookup ?? InternetAddress.lookup,
        _retryInterval = retryInterval;

  bool get isOffline => _isOffline;
  Stream<bool> get offlineStream => _offlineCtrl.stream;

  Future<List<InternetAddress>> _lookupWithTimeout(String host) {
    final completer = Completer<List<InternetAddress>>();
    _activeLookupCompleter = completer;
    _timeoutTimer?.cancel();
    _timeoutTimer = Timer(const Duration(seconds: 3), () {
      if (!completer.isCompleted) {
        completer.complete(const []);
      }
    });
    _lookup(host).then(
      (res) {
        if (!completer.isCompleted) completer.complete(res);
      },
      onError: (_, __) {
        if (!completer.isCompleted) completer.complete(const []);
      },
    ).whenComplete(() {
      _timeoutTimer?.cancel();
      _timeoutTimer = null;
      if (identical(_activeLookupCompleter, completer)) {
        _activeLookupCompleter = null;
      }
    });
    return completer.future;
  }

  Future<bool> checkNow() async {
    if (_disposed) return _isOffline;
    if (_checking) return _isOffline;
    _checking = true;
    try {
      bool online = false;
      for (final host in const ['one.one.one.one', 'dns.google']) {
        if (_disposed) return _isOffline;
        try {
          final res = await _lookupWithTimeout(host);
          if (_disposed) return _isOffline;
          if (res.isNotEmpty && res.first.rawAddress.isNotEmpty) {
            online = true;
            break;
          }
        } catch (_) {}
      }
      _setOffline(!online);
    } finally {
      _checking = false;
    }
    return _isOffline;
  }

  /// Marks connectivity as potentially offline after a network error and verifies.
  void markOfflineHint() {
    if (_disposed) return;
    unawaited(checkNow());
  }

  void _setOffline(bool offline) {
    if (_disposed) return;
    final changed = _isOffline != offline;
    _isOffline = offline;
    if (offline) {
      _startRetryTimer();
    } else {
      _retryTimer?.cancel();
      _retryTimer = null;
    }
    if (changed && !_offlineCtrl.isClosed) {
      _offlineCtrl.add(offline);
    }
  }

  void _startRetryTimer() {
    if (_retryTimer != null || _disposed) return;
    _retryTimer = Timer.periodic(_retryInterval, (_) {
      if (_disposed || !_isOffline) {
        _retryTimer?.cancel();
        _retryTimer = null;
        return;
      }
      unawaited(checkNow());
    });
  }

  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    _timeoutTimer?.cancel();
    _timeoutTimer = null;
    final pending = _activeLookupCompleter;
    _activeLookupCompleter = null;
    if (pending != null && !pending.isCompleted) {
      pending.complete(const []);
    }
    _offlineCtrl.close();
  }
}
