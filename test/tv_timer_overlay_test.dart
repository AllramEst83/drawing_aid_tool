import 'dart:io';

import 'package:drawing_aid_tool/tv/db/hub_database.dart';
import 'package:drawing_aid_tool/tv/library/image_store.dart';
import 'package:drawing_aid_tool/tv/scene/scene_module.dart';
import 'package:drawing_aid_tool/tv/scene/viewer.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_aid_tool/tv/settings/tv_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_phone_harness.dart';
import 'support/fake_timers.dart';

void main() {
  late HubDatabase db;
  late Directory dir;
  late FakeClock clock;
  late FakeTimerScheduler timers;
  late SceneModule module;
  late TvSettingsController settings;
  var alerts = 0;

  setUp(() async {
    alerts = 0;
    db = HubDatabase.inMemory();
    dir = await Directory.systemTemp.createTemp('drawaid_overlay_');
    clock = FakeClock();
    timers = FakeTimerScheduler(clock);
    module = SceneModule(
      db: db,
      images: ImageStore(db: db, dir: dir),
      now: clock.now,
      timerScheduler: timers.call,
    );
    settings = TvSettingsController(
      initial: const TvSettings(pictureTipShown: true),
    );
  });

  Future<void> addImages(WidgetTester t, List<String> ids) => t.runAsync(
    () async {
      for (final id in ids) {
        await db.insertImage(
          id: id,
          name: id,
          w: 10,
          h: 10,
          sha256: id.padRight(64, '0'),
          bytes: 1,
          nowMs: 1,
        );
        ImageStore(db: db, dir: dir).fileFor(id, 'full').writeAsBytesSync([1]);
      }
    },
  );

  Future<void> request(
    WidgetTester t,
    String type,
    Map<String, dynamic> args,
  ) => t.runAsync(() async {
    await module.handlers[type]!.handler(
      HubCall(type: type, device: DeviceInfo.tv, args: args, connectionId: 'x'),
    );
    // Image selection runs in the real zone.
    await Future<void>.delayed(const Duration(milliseconds: 20));
  });

  Future<void> pumpViewer(WidgetTester t) => t.pumpWidget(
    MaterialApp(
      home: TvViewer(
        module: module,
        settings: settings,
        decoder: (_) async => null,
        playAlert: () => alerts++,
      ),
    ),
  );

  /// Advances the TV clock and the widget tree by [d] together.
  Future<void> advance(WidgetTester t, Duration d) async {
    timers.advance(d);
    await t.pump(d);
  }

  /// Moves only the TV clock (no widget time), so a timed overlay that the
  /// transition starts is still up when the frame is drawn.
  Future<void> fire(WidgetTester t, Duration d) async {
    timers.advance(d);
    await t.pump();
  }

  String text(String key) =>
      (find.byKey(ValueKey(key)).evaluate().single.widget as Text).data!;

  const playlist = {
    'mode': 'gesture',
    'seconds': 30,
    'breakSeconds': 10,
    'playlist': ['a', 'b', 'c'],
  };

  testWidgets('nothing shows while the timer is off', (t) async {
    await pumpViewer(t);
    expect(find.byKey(const ValueKey('timer-corner')), findsNothing);
    expect(find.byKey(const ValueKey('break-screen')), findsNothing);
  });

  testWidgets('corner timer: mm:ss, pose number, progress, pause icon', (
    t,
  ) async {
    await addImages(t, ['a', 'b', 'c']);
    await pumpViewer(t);
    await request(t, 'timer.start', playlist);
    await t.pump();
    expect(text('timer-time'), '0:30');
    expect(text('timer-pose'), 'Pose 1 of 3');
    expect(
      (t.widget(
        find.byKey(const ValueKey('timer-progress')),
      ) as LinearProgressIndicator).value,
      0,
    );
    await advance(t, const Duration(seconds: 6));
    expect(text('timer-time'), '0:24');
    expect(
      (t.widget(
        find.byKey(const ValueKey('timer-progress')),
      ) as LinearProgressIndicator).value,
      closeTo(0.2, 0.001),
    );
    expect(find.byKey(const ValueKey('timer-paused')), findsNothing);

    await request(t, 'timer.pause', {});
    await t.pump();
    expect(find.byKey(const ValueKey('timer-paused')), findsOneWidget);
    await advance(t, const Duration(seconds: 20));
    expect(text('timer-time'), '0:24', reason: 'frozen while paused');
    await request(t, 'timer.resume', {});
    await advance(t, const Duration(seconds: 4));
    expect(text('timer-time'), '0:20');
  });

  testWidgets('stopwatch counts up with no pose line', (t) async {
    await pumpViewer(t);
    await request(t, 'timer.start', {'mode': 'stopwatch'});
    await t.pump();
    expect(text('timer-time'), '0:00');
    await advance(t, const Duration(seconds: 65));
    expect(text('timer-time'), '1:05');
    expect(find.byKey(const ValueKey('timer-pose')), findsNothing);
    expect(find.byKey(const ValueKey('timer-progress')), findsNothing);
  });

  testWidgets('break screen with the next-pose countdown, then the image '
      'returns; "Session complete" for 6 s', (t) async {
    await addImages(t, ['a', 'b']);
    await pumpViewer(t);
    await request(t, 'timer.start', {
      ...playlist,
      'playlist': ['a', 'b'],
    });
    await advance(t, const Duration(seconds: 30));
    await t.pump();
    expect(find.byKey(const ValueKey('break-screen')), findsOneWidget);
    expect(find.byKey(const ValueKey('timer-corner')), findsNothing);
    expect(text('break-countdown'), 'Next pose in 0:10');
    expect(text('break-pose'), 'Pose 2 of 2');
    await advance(t, const Duration(seconds: 4));
    expect(text('break-countdown'), 'Next pose in 0:06');
    await advance(t, const Duration(seconds: 6));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump();
    expect(find.byKey(const ValueKey('break-screen')), findsNothing);
    expect(text('timer-pose'), 'Pose 2 of 2');

    await advance(t, const Duration(seconds: 30));
    expect(find.byKey(const ValueKey('session-complete')), findsOneWidget);
    expect(find.text('Session complete'), findsOneWidget);
    await advance(t, const Duration(seconds: 6));
    expect(find.byKey(const ValueKey('session-complete')), findsNothing);
    expect(find.byKey(const ValueKey('timer-corner')), findsNothing);
  });

  testWidgets('reminder banner shows for 10 s', (t) async {
    await pumpViewer(t);
    await request(t, 'timer.reminder', {'minutes': 20});
    await fire(t, const Duration(minutes: 20));
    expect(find.text('Rest your eyes for 20 seconds'), findsOneWidget);
    await advance(t, const Duration(seconds: 9));
    expect(find.byKey(const ValueKey('reminder-banner')), findsOneWidget);
    await advance(t, const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('reminder-banner')), findsNothing);
  });

  group('end of pose signal', () {
    Future<void> runPose(WidgetTester t) async {
      await addImages(t, ['a', 'b']);
      await pumpViewer(t);
      await request(t, 'timer.start', {
        ...playlist,
        'playlist': ['a', 'b'],
      });
      await fire(t, const Duration(seconds: 30));
    }

    testWidgets('flash: a white edge for 400 ms, no sound', (t) async {
      await runPose(t);
      expect(find.byKey(const ValueKey('pose-flash')), findsOneWidget);
      expect(alerts, 0);
      await t.pump(const Duration(milliseconds: 399));
      expect(find.byKey(const ValueKey('pose-flash')), findsOneWidget);
      await t.pump(const Duration(milliseconds: 2));
      expect(find.byKey(const ValueKey('pose-flash')), findsNothing);
    });

    testWidgets('sound: the system alert once, no flash', (t) async {
      await settings.change((s) => s.copyWith(endOfPose: EndOfPose.sound));
      await runPose(t);
      expect(alerts, 1);
      expect(find.byKey(const ValueKey('pose-flash')), findsNothing);
    });

    testWidgets('none: neither', (t) async {
      await settings.change((s) => s.copyWith(endOfPose: EndOfPose.none));
      await runPose(t);
      expect(alerts, 0);
      expect(find.byKey(const ValueKey('pose-flash')), findsNothing);
    });
  });
}
