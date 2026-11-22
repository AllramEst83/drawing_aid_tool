import 'dart:async';

import 'package:drawing_scene/drawing_scene.dart';

/// `m:ss` (`h:mm:ss` from one hour), for a count of [ms] milliseconds. A
/// countdown shows whole seconds rounded up (so 0:00 means finished), a
/// stopwatch rounds down.
String formatClock(int ms, {required bool countdown}) {
  final clamped = ms < 0 ? 0 : ms;
  final total = countdown ? (clamped + 999) ~/ 1000 : clamped ~/ 1000;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  final ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
}

/// The number to show for [t] at [tvNowMs]: milliseconds left of the pose or
/// break (gesture), the elapsed time (stopwatch), null when there is none.
int? timerDisplayMs(TimerState t, int tvNowMs) {
  if (t.isStopwatch) return t.elapsedAt(tvNowMs);
  if (t.isGesture) return t.remainingMs(tvNowMs);
  return null;
}

/// Milliseconds until the displayed second of [t] changes, or null when the
/// display is still (off, paused, or a countdown that reached zero). Both
/// screens derive it from the same absolute times, so their seconds roll over
/// together.
int? msUntilNextSecond(TimerState t, int tvNowMs) {
  if (t.isOff || t.isPaused) return null;
  if (t.isStopwatch) {
    return (1000 - t.elapsedAt(tvNowMs) % 1000 + 1).clamp(1, 1000);
  }
  final left = t.remainingMs(tvNowMs);
  if (left == null || left <= 0) return null;
  final part = left % 1000;
  return ((part == 0 ? 1000 : part) + 1).clamp(1, 1000);
}

/// A display ticker with no polling: one timer, armed for the moment the
/// shown second changes, re-armed from [onTick].
class SecondTicker {
  SecondTicker({required this.delay, required this.onTick});

  /// Milliseconds to the next tick, or null for none.
  final int? Function() delay;
  final void Function() onTick;
  Timer? _timer;

  /// Cancels the pending tick and arms the next one.
  void rearm() {
    _timer?.cancel();
    _timer = null;
    final ms = delay();
    if (ms == null) return;
    _timer = Timer(Duration(milliseconds: ms), () {
      _timer = null;
      onTick();
      rearm();
    });
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}
