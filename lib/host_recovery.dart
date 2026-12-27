import 'dart:async';

/// One restart budget per running host. A short-lived successful launch still
/// counts, so a host that crashes right after becoming ready cannot loop.
class HostRecovery {
  static const _delays = [2, 5, 15, 30, 60];
  static const stablePeriod = Duration(minutes: 2);

  Timer? _stable;
  Completer<bool>? _cancel;
  int _attempts = 0;

  int? get attempt => _cancel == null ? null : _attempts;
  int get limit => _delays.length;

  // null means exhausted. Explicit stop resolves an outstanding delay at once.
  Future<bool>? schedule() {
    _stable?.cancel();
    if (_attempts == limit) return null;
    final delay = Duration(seconds: _delays[_attempts++]);
    _cancel = Completer<bool>();
    return _cancel!.future.timeout(delay, onTimeout: () => true);
  }

  void ready() {
    _cancel = null;
    if (_attempts > 0) _stable = Timer(stablePeriod, cancel);
  }

  void cancel() {
    _stable?.cancel();
    _stable = null;
    _cancel?.complete(false);
    _cancel = null;
    _attempts = 0;
  }
}
