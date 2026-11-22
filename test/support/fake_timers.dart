import 'dart:async';

import 'fake_phone_harness.dart';

class _FakeTimer implements Timer {
  _FakeTimer(this.due, this.callback);

  final DateTime due;
  final void Function() callback;
  bool cancelled = false;
  bool fired = false;

  @override
  bool get isActive => !cancelled && !fired;

  @override
  int get tick => fired ? 1 : 0;

  @override
  void cancel() => cancelled = true;
}

/// One-shot timers driven by a [FakeClock]: nothing fires until [advance].
class FakeTimerScheduler {
  FakeTimerScheduler(this.clock);

  final FakeClock clock;
  final List<_FakeTimer> _pending = [];

  /// Timers that would still fire.
  int get pendingCount => _pending.where((t) => t.isActive).length;

  /// Time until the next pending timer, or null.
  Duration? get nextIn {
    final active = _pending.where((t) => t.isActive).toList()
      ..sort((a, b) => a.due.compareTo(b.due));
    return active.isEmpty ? null : active.first.due.difference(clock.now());
  }

  Timer call(Duration delay, void Function() run) {
    final t = _FakeTimer(clock.now().add(delay), run);
    _pending.add(t);
    return t;
  }

  /// Moves the clock forward by [delta], firing due timers in order (each at
  /// its own moment) and any timers they arm that are also due.
  void advance(Duration delta) {
    final target = clock.now().add(delta);
    while (true) {
      final due =
          _pending.where((t) => t.isActive && !t.due.isAfter(target)).toList()
            ..sort((a, b) => a.due.compareTo(b.due));
      if (due.isEmpty) break;
      final t = due.first;
      if (t.due.isAfter(clock.now())) {
        clock.advance(t.due.difference(clock.now()));
      }
      t.fired = true;
      t.callback();
    }
    final rest = target.difference(clock.now());
    if (rest > Duration.zero) clock.advance(rest);
    _pending.removeWhere((t) => !t.isActive);
  }
}
