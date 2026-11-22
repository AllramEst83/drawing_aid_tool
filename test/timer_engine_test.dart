import 'dart:math';

import 'package:drawing_aid_tool/tv/scene/timer_engine.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_phone_harness.dart';
import 'support/fake_timers.dart';

void main() {
  late FakeClock clock;
  late FakeTimerScheduler timers;
  late TimerEngine engine;
  late List<TimerState> states;
  late List<String> shown;
  late int poseEnds;
  late int reminders;
  late Set<String> missing;

  int nowMs() => clock.now().millisecondsSinceEpoch;

  setUp(() {
    clock = FakeClock();
    timers = FakeTimerScheduler(clock);
    states = [];
    shown = [];
    poseEnds = 0;
    reminders = 0;
    missing = {};
    engine = TimerEngine(
      nowMs: nowMs,
      imageExists: (id) => !missing.contains(id),
      onChanged: (s, by) => states.add(s),
      onShowImage: shown.add,
      onPoseEnd: () => poseEnds++,
      onReminder: () => reminders++,
      schedule: timers.call,
      random: Random(7),
    );
  });
  tearDown(() => engine.dispose());

  void advance(int ms) => timers.advance(Duration(milliseconds: ms));

  TimerStartRequest gesture({
    int seconds = 30,
    int breakSeconds = 10,
    bool shuffle = false,
    List<String> playlist = const ['a', 'b', 'c'],
    int? remind,
  }) => TimerStartRequest(
    mode: 'gesture',
    seconds: seconds,
    breakSeconds: breakSeconds,
    shuffle: shuffle,
    playlist: playlist,
    remindEveryMin: remind,
  );

  group('stopwatch', () {
    test('elapsed excludes the pause', () {
      engine.start(const TimerStartRequest(mode: 'stopwatch'), by: 'p');
      final t0 = nowMs();
      advance(20000);
      expect(engine.state.elapsedAt(nowMs()), 20000);
      engine.pause(by: 'p');
      advance(10000);
      expect(engine.state.isPaused, isTrue);
      expect(engine.state.elapsedAt(nowMs()), 20000);
      engine.resume(by: 'p');
      advance(5000);
      expect(engine.state.elapsedAt(nowMs()), 25000);
      expect(engine.state.startedAt, t0 + 30000);
      expect(states, hasLength(3));
      expect(timers.pendingCount, 0, reason: 'a stopwatch needs no timer');
    });

    test('pause and resume of the wrong kind are refused', () {
      expect(engine.pause(by: 'p'), isFalse);
      expect(engine.resume(by: 'p'), isFalse);
      engine.start(const TimerStartRequest(mode: 'stopwatch'), by: 'p');
      expect(engine.resume(by: 'p'), isFalse);
      expect(engine.skip(by: 'p'), isFalse);
      expect(engine.pause(by: 'p'), isTrue);
      expect(engine.pause(by: 'p'), isFalse);
    });
  });

  group('gesture', () {
    test('start shows the first image and sets endsAt', () {
      final now = nowMs();
      expect(engine.start(gesture(), by: 'p'), isTrue);
      expect(shown, ['a']);
      final s = engine.state;
      expect(s.mode, 'gesture');
      expect(s.phase, 'pose');
      expect(s.endsAt, now + 30000);
      expect(s.index, 0);
      expect(s.order, [0, 1, 2]);
    });

    test('poses and breaks advance by themselves, then complete and turn '
        'off after 6 s', () {
      engine.start(gesture(), by: 'p');
      advance(29999);
      expect(engine.state.index, 0);
      expect(poseEnds, 0);
      advance(1);
      expect(poseEnds, 1);
      expect(engine.state.phase, 'break');
      expect(engine.state.index, 1);
      expect(engine.state.endsAt, nowMs() + 10000);
      expect(shown, ['a'], reason: 'the image is hidden during a break');
      advance(10000);
      expect(shown, ['a', 'b']);
      expect(engine.state.phase, 'pose');
      advance(30000 + 10000);
      expect(shown, ['a', 'b', 'c']);
      expect(poseEnds, 2);
      advance(30000);
      expect(poseEnds, 3);
      expect(engine.state.phase, 'done');
      expect(engine.state.mode, 'gesture');
      advance(5999);
      expect(engine.state.phase, 'done');
      advance(1);
      expect(engine.state.isOff, isTrue);
      expect(timers.pendingCount, 0);
    });

    test('without a break the next pose follows at once', () {
      engine.start(gesture(breakSeconds: 0), by: 'p');
      advance(30000);
      expect(shown, ['a', 'b']);
      expect(engine.state.phase, 'pose');
      expect(engine.state.endsAt, nowMs() + 30000);
    });

    test('pause freezes the countdown, resume recomputes endsAt', () {
      engine.start(gesture(), by: 'p');
      advance(10000);
      engine.pause(by: 'p');
      expect(engine.state.remainingMs(nowMs()), 20000);
      advance(60000);
      expect(engine.state.remainingMs(nowMs()), 20000);
      expect(engine.state.index, 0, reason: 'a paused pose never ends');
      engine.resume(by: 'p');
      expect(engine.state.endsAt, nowMs() + 20000);
      expect(engine.state.isPaused, isFalse);
      advance(20000);
      expect(engine.state.phase, 'break');
    });

    test('skip: next pose now, from a break too, and the last pose ends the '
        'session', () {
      engine.start(gesture(), by: 'p');
      advance(5000);
      engine.skip(by: 'p');
      expect(shown, ['a', 'b']);
      expect(engine.state.index, 1);
      expect(engine.state.phase, 'pose');
      expect(engine.state.endsAt, nowMs() + 30000);
      expect(poseEnds, 0, reason: 'a skip gives no end-of-pose signal');
      advance(30000); // pose 2 ends, break before pose 3
      expect(engine.state.phase, 'break');
      engine.skip(by: 'p');
      expect(shown, ['a', 'b', 'c']);
      expect(engine.state.phase, 'pose');
      engine.skip(by: 'p'); // last pose
      expect(engine.state.phase, 'done');
      advance(6000);
      expect(engine.state.isOff, isTrue);
    });

    test('skip while paused starts the next pose paused', () {
      engine.start(gesture(), by: 'p');
      engine.pause(by: 'p');
      engine.skip(by: 'p');
      expect(engine.state.isPaused, isTrue);
      expect(engine.state.remainingMs(nowMs()), 30000);
      advance(100000);
      expect(engine.state.index, 1);
    });

    test('stop turns it off and keeps the current image alone', () {
      engine.start(gesture(), by: 'p');
      engine.stop(by: 'p');
      expect(engine.state.isOff, isTrue);
      expect(timers.pendingCount, 0);
      expect(engine.stop(by: 'p'), isFalse);
      expect(shown, ['a']);
    });

    test('deleted images are skipped, all gone ends the session', () {
      engine.start(gesture(), by: 'p');
      missing = {'b'};
      advance(30000); // pose ends; b is skipped, break then c
      expect(engine.state.index, 2);
      expect(engine.state.phase, 'break');
      missing = {'b', 'c'};
      advance(10000);
      expect(engine.state.phase, 'done');
      expect(shown, ['a']);
    });

    test('a start with no available image is refused', () {
      missing = {'a', 'b', 'c'};
      expect(engine.start(gesture(), by: 'p'), isFalse);
      expect(engine.state.isOff, isTrue);
    });

    test('shuffle is deterministic with a seeded Random and uses each image '
        'once', () {
      engine.start(gesture(shuffle: true), by: 'p');
      final order = engine.state.order;
      expect(order.toSet(), {0, 1, 2});
      final again = TimerEngine(
        nowMs: nowMs,
        imageExists: (_) => true,
        onChanged: (_, _) {},
        schedule: timers.call,
        random: Random(7),
      );
      addTearDown(again.dispose);
      again.start(gesture(shuffle: true), by: 'p');
      expect(again.state.order, order);
      expect(shown.single, ['a', 'b', 'c'][order.first]);
    });

    test('restarting replaces the running session', () {
      engine.start(gesture(), by: 'p');
      advance(10000);
      engine.start(gesture(playlist: ['x', 'y']), by: 'p');
      expect(shown, ['a', 'x']);
      expect(engine.state.playlist, ['x', 'y']);
      expect(engine.state.endsAt, nowMs() + 30000);
    });
  });

  group('reminder', () {
    test('fires every N minutes and is held while paused', () {
      engine.setReminder(20, by: 'p');
      expect(engine.state.isOff, isTrue);
      expect(engine.state.remindEveryMin, 20);
      advance(20 * 60000 - 1);
      expect(reminders, 0);
      advance(1);
      expect(reminders, 1);
      advance(20 * 60000);
      expect(reminders, 2);

      engine.start(const TimerStartRequest(mode: 'stopwatch'), by: 'p');
      final due = engine.state.nextReminderAt!;
      advance(5 * 60000);
      engine.pause(by: 'p');
      advance(60 * 60000);
      expect(reminders, 2, reason: 'paused holds the reminder');
      engine.resume(by: 'p');
      expect(engine.state.nextReminderAt, due + 60 * 60000);
      advance(due + 60 * 60000 - nowMs());
      expect(reminders, 3);
    });

    test('can be cleared and survives stop', () {
      engine.start(gesture(remind: 10), by: 'p');
      expect(engine.state.remindEveryMin, 10);
      engine.stop(by: 'p');
      expect(engine.state.remindEveryMin, 10);
      expect(engine.state.nextReminderAt, isNotNull);
      engine.setReminder(0, by: 'p');
      expect(engine.state.remindEveryMin, 0);
      expect(engine.state.nextReminderAt, isNull);
      advance(3 * 3600000);
      expect(reminders, 0);
      expect(timers.pendingCount, 0);
    });

    test('a start without remindEveryMin keeps the running reminder', () {
      engine.setReminder(30, by: 'p');
      final due = engine.state.nextReminderAt;
      advance(60000);
      engine.start(gesture(), by: 'p');
      expect(engine.state.remindEveryMin, 30);
      expect(engine.state.nextReminderAt, due);
    });

    test('a late tick catches up without firing a burst', () {
      engine.setReminder(10, by: 'p');
      clock.advance(const Duration(hours: 2)); // the TV was busy
      timers.advance(Duration.zero);
      expect(reminders, 1);
      expect(engine.state.nextReminderAt! > nowMs(), isTrue);
    });
  });

  test('reset drops everything silently', () {
    engine.start(gesture(), by: 'p');
    final n = states.length;
    engine.reset();
    expect(engine.state.isOff, isTrue);
    expect(states, hasLength(n));
    expect(timers.pendingCount, 0);
  });

  group('edge cases', () {
    test('pause right after endsAt lets the pose end first', () {
      engine.start(gesture(), by: 'p');
      clock.advance(const Duration(seconds: 31)); // due, not yet fired
      engine.pause(by: 'p');
      expect(engine.state.phase, 'break');
      expect(engine.state.index, 1);
      expect(poseEnds, 1);
      expect(engine.state.isPaused, isTrue);
    });

    test('pause, skip, resume keeps the reminder shifted by the whole '
        'pause', () {
      engine.start(gesture(seconds: 3600, remind: 20), by: 'p');
      final due = engine.state.nextReminderAt!;
      advance(5 * 60000);
      engine.pause(by: 'p');
      final pausedAt = engine.state.pausedAt!;
      advance(10 * 60000);
      engine.skip(by: 'p');
      expect(engine.state.pausedAt, pausedAt, reason: 'original pause kept');
      expect(engine.state.remainingMs(nowMs()), 3600000);
      advance(10 * 60000);
      engine.resume(by: 'p');
      expect(engine.state.nextReminderAt, due + 20 * 60000);
      expect(engine.state.endsAt, nowMs() + 3600000);
    });

    test('skipping the last pose while paused shifts the reminder and '
        'resume is ignored in the done phase', () {
      engine.start(
        gesture(seconds: 3600, playlist: ['a'], remind: 20),
        by: 'p',
      );
      final due = engine.state.nextReminderAt!;
      advance(60000);
      engine.pause(by: 'p');
      advance(120000);
      engine.skip(by: 'p');
      expect(engine.state.phase, 'done');
      expect(engine.state.isPaused, isFalse);
      expect(engine.state.nextReminderAt, due + 120000);
      expect(engine.resume(by: 'p'), isFalse);
      expect(engine.pause(by: 'p'), isFalse);
    });

    test('imageUnavailable skips the current pose at once, or ends it', () {
      engine.start(gesture(breakSeconds: 0), by: 'p');
      engine.imageUnavailable('a');
      expect(engine.state.index, 1);
      expect(shown, ['a', 'b']);
      engine.imageUnavailable('c'); // a later pose: skipped when due
      expect(engine.state.index, 1);
      advance(30000);
      expect(engine.state.phase, 'done');
    });

    test('stop twice is harmless', () {
      engine.start(gesture(), by: 'p');
      expect(engine.stop(by: 'p'), isTrue);
      expect(engine.stop(by: 'p'), isFalse);
      expect(engine.state.isOff, isTrue);
    });
  });
}
