import 'dart:async';
import 'dart:math';

import 'package:drawing_scene/drawing_scene.dart';

/// Creates the one-shot timer for the next transition. Tests pass a fake.
typedef TimerScheduler = Timer Function(Duration delay, void Function() run);

/// What a `timer.start` asks for, already validated.
class TimerStartRequest {
  const TimerStartRequest({
    required this.mode,
    this.seconds = 0,
    this.breakSeconds = 0,
    this.shuffle = false,
    this.playlist = const [],
    this.remindEveryMin,
  });

  final String mode;
  final int seconds;
  final int breakSeconds;
  final bool shuffle;
  final List<String> playlist;

  /// Null keeps the current reminder.
  final int? remindEveryMin;
}

/// The TV's session timer: a stopwatch or a gesture-drawing playlist, plus the
/// eye-rest reminder.
///
/// Pure state machine over [TimerState]: it never reads the wall clock (it
/// uses [nowMs]) and arms one [TimerScheduler] timer for the next transition
/// (end of a pose or break, the end of the "done" message, the next
/// reminder). It has no polling loop. It reports through callbacks:
/// [onChanged] with every new state, [onShowImage] when a pose starts,
/// [onPoseEnd] when a pose ran out (the end-of-pose signal) and [onReminder].
class TimerEngine {
  TimerEngine({
    required this.nowMs,
    required this.imageExists,
    required this.onChanged,
    this.onShowImage,
    this.onPoseEnd,
    this.onReminder,
    TimerScheduler? schedule,
    Random? random,
    this.autoBy = '__tv__',
    this.doneHold = const Duration(seconds: 6),
  }) : _schedule = schedule ?? Timer.new,
       _random = random ?? Random();

  /// Current TV epoch milliseconds.
  final int Function() nowMs;

  /// Whether a playlist image can still be shown (deleted ones are skipped).
  final bool Function(String imageId) imageExists;

  final void Function(TimerState state, String by) onChanged;
  final void Function(String imageId)? onShowImage;
  final void Function()? onPoseEnd;
  final void Function()? onReminder;

  /// The `by` of changes the engine makes on its own.
  final String autoBy;

  /// How long "Session complete" stays up.
  final Duration doneHold;

  final TimerScheduler _schedule;
  final Random _random;
  Timer? _timer;
  bool _disposed = false;

  /// Playlist images that failed to show in this session.
  final Set<String> _bad = {};

  TimerState _state = TimerState.off;
  TimerState get state => _state;

  // ---- Requests ----

  /// Starts a stopwatch or a gesture session, replacing any running one.
  /// Returns false when a gesture session has no image left to show.
  bool start(TimerStartRequest r, {required String by}) {
    final now = nowMs();
    // The reminder carries over (a paused session held it).
    final old = _offKeepingReminder(_state);
    final remind = r.remindEveryMin ?? old.remindEveryMin;
    var next = TimerState(
      mode: r.mode,
      startedAt: now,
      remindEveryMin: old.remindEveryMin,
      nextReminderAt: old.nextReminderAt,
    );
    next = _reminded(next, now, remind, keep: true);
    if (r.mode == TimerState.modeStopwatch) {
      _set(next, by);
      return true;
    }
    _bad.clear();
    final order = [for (var i = 0; i < r.playlist.length; i++) i];
    if (r.shuffle) order.shuffle(_random);
    next = next.copyWith(
      poseSeconds: r.seconds,
      breakSeconds: r.breakSeconds,
      shuffle: r.shuffle,
      playlist: r.playlist,
      order: order,
    );
    final first = _firstAvailable(next, 0);
    if (first == null) return false;
    _beginPose(next, first, by, now);
    return true;
  }

  /// Freezes the countdown (or stopwatch) and the reminder.
  bool pause({required String by}) {
    // A pose that already ran out must end before it can be paused.
    _fire();
    final s = _state;
    if (s.isOff || s.isPaused || s.phase == TimerState.phaseDone) return false;
    _set(s.copyWith(pausedAt: nowMs()), by);
    return true;
  }

  /// Continues after [pause]; `endsAt` and the reminder move by the pause.
  bool resume({required String by}) {
    final s = _state;
    final at = s.pausedAt;
    if (s.isOff || at == null || s.phase == TimerState.phaseDone) return false;
    final now = nowMs();
    final held = now - at;
    var next = s.copyWith(clearPausedAt: true);
    if (s.isStopwatch) {
      next = next.copyWith(
        elapsedMs: s.elapsedMs + (at - (s.startedAt ?? at)),
        startedAt: now,
      );
    } else if (s.endsAt != null) {
      next = next.copyWith(endsAt: s.endsAt! + held);
    }
    if (s.nextReminderAt != null) {
      next = next.copyWith(nextReminderAt: s.nextReminderAt! + held);
    }
    _set(next, by);
    return true;
  }

  /// Gesture: the next pose now (also during a break). After the last pose
  /// the session is complete. False for a stopwatch, off or a finished one.
  bool skip({required String by}) {
    final s = _state;
    if (!s.isGesture || s.phase == TimerState.phaseDone) return false;
    final now = nowMs();
    // During a break `index` already names the next pose; during a pose the
    // next one follows it.
    final from = s.phase == TimerState.phaseBreak ? s.index : s.index + 1;
    _moveOn(s, from, by, now);
    return true;
  }

  /// A playlist image cannot be shown (deleted, or its select failed). When
  /// it is the current pose, the next pose starts at once; later poses with
  /// it are skipped when their turn comes.
  void imageUnavailable(String imageId) {
    final s = _state;
    if (!s.isGesture || s.phase == TimerState.phaseDone) return;
    _bad.add(imageId);
    if (s.phase == TimerState.phasePose && s.currentImageId == imageId) {
      _moveOn(s, s.index + 1, autoBy, nowMs());
    }
  }

  /// The pose at or after [from], or the end of the session.
  void _moveOn(TimerState s, int from, String by, int now) {
    final next = _firstAvailable(s, from);
    if (next == null) {
      _complete(s, by, now);
    } else {
      _beginPose(s, next, by, now, keepPaused: s.isPaused);
    }
  }

  /// Ends the session; the reminder setting stays.
  bool stop({required String by}) {
    final s = _state;
    if (s.isOff) return false;
    _set(_offKeepingReminder(s), by);
    return true;
  }

  /// Sets or clears (0) the reminder alone.
  void setReminder(int minutes, {required String by}) {
    final now = nowMs();
    _set(_reminded(_state, now, minutes, keep: false), by);
  }

  /// Drops everything without a notification (TV start, factory reset).
  void reset() {
    _timer?.cancel();
    _timer = null;
    _state = TimerState.off;
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
  }

  // ---- Internals ----

  TimerState _offKeepingReminder(TimerState s) => TimerState(
    remindEveryMin: s.remindEveryMin,
    nextReminderAt: s.pausedAt != null && s.nextReminderAt != null
        // A paused session held the reminder: let it run on from now.
        ? s.nextReminderAt! + (nowMs() - s.pausedAt!)
        : s.nextReminderAt,
  );

  /// [s] with the reminder set to [minutes]. With [keep] an already running
  /// schedule for the same interval is not restarted.
  TimerState _reminded(
    TimerState s,
    int now,
    int minutes, {
    required bool keep,
  }) {
    if (minutes == 0) {
      return s.copyWith(remindEveryMin: 0, clearNextReminderAt: true);
    }
    if (keep && s.remindEveryMin == minutes && s.nextReminderAt != null) {
      return s;
    }
    // While paused the interval counts from the pause, as resume shifts it.
    final base = s.pausedAt ?? now;
    return s.copyWith(
      remindEveryMin: minutes,
      nextReminderAt: base + minutes * 60000,
    );
  }

  /// First pose at or after position [from] whose image still exists.
  int? _firstAvailable(TimerState s, int from) {
    for (var i = from < 0 ? 0 : from; i < s.poseCount; i++) {
      final at = s.order.isNotEmpty ? s.order[i] : i;
      if (at >= 0 &&
          at < s.playlist.length &&
          !_bad.contains(s.playlist[at]) &&
          imageExists(s.playlist[at])) {
        return i;
      }
    }
    return null;
  }

  void _beginPose(
    TimerState s,
    int index,
    String by,
    int now, {
    bool keepPaused = false,
  }) {
    // A paused session keeps its pause time, so resume shifts the reminder
    // by the whole pause.
    final at = keepPaused ? (s.pausedAt ?? now) : now;
    final next = s.copyWith(
      phase: TimerState.phasePose,
      index: index,
      endsAt: at + s.poseSeconds * 1000,
      pausedAt: keepPaused ? at : null,
      clearPausedAt: !keepPaused,
    );
    _set(next, by);
    final id = next.currentImageId;
    if (id != null) onShowImage?.call(id);
  }

  void _complete(TimerState s, String by, int now) {
    final held = s.pausedAt == null ? 0 : now - s.pausedAt!;
    _set(
      s.copyWith(
        phase: TimerState.phaseDone,
        endsAt: now + doneHold.inMilliseconds,
        clearPausedAt: true,
        nextReminderAt: s.nextReminderAt == null
            ? null
            : s.nextReminderAt! + held,
      ),
      by,
    );
  }

  void _set(TimerState next, String by) {
    _state = next;
    _arm();
    onChanged(next, by);
  }

  /// The earliest moment something has to happen, or null.
  int? _nextDue() {
    final s = _state;
    if (s.isOff) {
      return s.nextReminderAt;
    }
    int? due;
    void take(int? t) {
      if (t != null && (due == null || t < due!)) due = t;
    }

    if (!s.isPaused) {
      if (s.isGesture) take(s.endsAt);
      take(s.nextReminderAt);
    }
    return due;
  }

  void _arm() {
    _timer?.cancel();
    _timer = null;
    final due = _nextDue();
    if (due == null || _disposed) return;
    final wait = due - nowMs();
    _timer = _schedule(Duration(milliseconds: wait < 0 ? 0 : wait), _fire);
  }

  /// Handles everything that is due, then arms the next timer.
  void _fire() {
    if (_disposed) return;
    _timer = null;
    final now = nowMs();
    var guard = 0;
    while (guard++ < 1000) {
      final s = _state;
      final reminderAt = s.nextReminderAt;
      final paused = s.isPaused;
      final poseDue =
          !paused && s.isGesture && s.endsAt != null && s.endsAt! <= now;
      final reminderDue = !paused && reminderAt != null && reminderAt <= now;
      if (reminderDue && (!poseDue || reminderAt <= s.endsAt!)) {
        _remind(s, now);
      } else if (poseDue) {
        _advance(s, now);
      } else {
        break;
      }
    }
    _arm();
  }

  void _remind(TimerState s, int now) {
    final every = s.remindEveryMin * 60000;
    if (every <= 0) {
      _set(s.copyWith(clearNextReminderAt: true), autoBy);
      return;
    }
    var next = s.nextReminderAt! + every;
    while (next <= now) {
      next += every;
    }
    onReminder?.call();
    _set(s.copyWith(nextReminderAt: next), autoBy);
  }

  /// The pose, break or "done" message that [s] is in has run out.
  void _advance(TimerState s, int now) {
    switch (s.phase) {
      case TimerState.phaseDone:
        _set(_offKeepingReminder(s), autoBy);
      case TimerState.phaseBreak:
        final next = _firstAvailable(s, s.index);
        if (next == null) {
          _complete(s, autoBy, now);
        } else {
          _beginPose(s, next, autoBy, now);
        }
      default:
        onPoseEnd?.call();
        final next = _firstAvailable(s, s.index + 1);
        if (next == null) {
          _complete(s, autoBy, now);
        } else if (s.breakSeconds > 0) {
          _set(
            s.copyWith(
              phase: TimerState.phaseBreak,
              index: next,
              endsAt: now + s.breakSeconds * 1000,
            ),
            autoBy,
          );
        } else {
          _beginPose(s, next, autoBy, now);
        }
    }
  }
}
