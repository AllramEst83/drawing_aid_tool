import 'dart:async';

import 'package:flutter/foundation.dart';

/// Decides when the TV dims: after [minutes] with nothing to show
/// ([isIdle]: no image and no phone). [poke] (any key) wakes it and restarts
/// the wait. Call [evaluate] whenever an input changes.
class IdleDimmer extends ChangeNotifier {
  IdleDimmer({required this.minutes, required this.isIdle});

  /// Current setting, 0 for off.
  final int Function() minutes;
  final bool Function() isIdle;

  Timer? _timer;
  int _timerMinutes = 0;
  bool _dimmed = false;
  bool _disposed = false;

  bool get dimmed => _dimmed;

  void _setDimmed(bool v) {
    if (_dimmed == v || _disposed) return;
    _dimmed = v;
    notifyListeners();
  }

  /// Re-checks the conditions: starts the countdown when idle, and wakes and
  /// stops it when an image or phone is present or dimming is off.
  void evaluate() {
    final m = minutes();
    if (m <= 0 || !isIdle()) {
      _timer?.cancel();
      _timer = null;
      _setDimmed(false);
      return;
    }
    if (_dimmed) return;
    if (_timer != null) {
      // The setting changed while waiting: start over with the new delay.
      if (_timerMinutes == m) return;
      _timer!.cancel();
    }
    _timerMinutes = m;
    _timer = Timer(Duration(minutes: m), () {
      _timer = null;
      if (minutes() > 0 && isIdle()) _setDimmed(true);
    });
  }

  /// A key was pressed: wake up and restart the wait.
  void poke() {
    _timer?.cancel();
    _timer = null;
    _setDimmed(false);
    evaluate();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
