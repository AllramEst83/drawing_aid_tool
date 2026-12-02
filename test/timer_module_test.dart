import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_aid_tool/tv/scene/scene_module.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_phone_harness.dart';

/// Lets the TV's async image selection (database and file checks) finish.
Future<void> settle([int ms = 120]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  late Directory dir;
  late TestHubRig rig;
  late TestPhone a;
  late TestPhone b;

  SceneModule scene() => rig.scene!;
  TimerState timer() => scene().current.timer;

  Future<void> advance(int seconds) async {
    rig.timers!.advance(Duration(seconds: seconds));
    await settle();
  }

  Map<String, Object?> gesture({
    List<String> playlist = const ['i1', 'i2', 'i3'],
    int seconds = 30,
    int breakSeconds = 10,
    bool shuffle = false,
    int? remind,
  }) => {
    'mode': 'gesture',
    'seconds': seconds,
    'breakSeconds': breakSeconds,
    'shuffle': shuffle,
    'playlist': playlist,
    'remindEveryMin': ?remind,
  };

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('drawaid_timer_');
    rig = await TestHubRig.start(
      imageDir: dir,
      withScene: true,
      fakeTimers: true,
      timerRandom: Random(3),
    );
    for (final id in ['i1', 'i2', 'i3', 'i4']) {
      await rig.addImage(id);
    }
    a = await rig.onboardPhone('A');
    b = await rig.onboardPhone('B');
  });
  tearDown(() async {
    await rig.dispose();
    await dir.delete(recursive: true);
  });

  group('requests', () {
    test(
      'gesture start: image 1 shown, endsAt absolute, event to all',
      () async {
        final now = rig.clock.now().millisecondsSinceEpoch;
        final r = await a.request('timer.start', gesture());
        expect(r['t'], HubMsg.ok);
        final ev = await b.expectEvent('timer.changed');
        final data = ev['data'] as Map;
        expect(data['by'], a.deviceId);
        expect(data['now'], now);
        final t = TimerState.fromJson(data['timer']);
        expect(t.mode, 'gesture');
        expect(t.endsAt, now + 30000);
        expect(t.playlist, ['i1', 'i2', 'i3']);
        await settle();
        expect(scene().current.imageId, 'i1');
        expect(scene().current.timer, t);
      },
    );

    test('invalid requests give err invalid and change nothing', () async {
      final bad = <Map<String, Object?>>[
        {'mode': 'nope'},
        {},
        gesture(playlist: []),
        gesture(seconds: 4),
        gesture(seconds: 3601),
        gesture(breakSeconds: 301),
        gesture(breakSeconds: -1),
        gesture(playlist: ['i1', 'ghost']),
        gesture(playlist: [for (var i = 0; i < 101; i++) 'i$i']),
        {...gesture(), 'seconds': 'ten'},
        {...gesture(), 'shuffle': 'yes'},
        {...gesture(), 'playlist': 'i1'},
        {
          ...gesture(),
          'playlist': [1, 2],
        },
        {...gesture(), 'seconds': null},
        {'mode': 'stopwatch', 'remindEveryMin': 5},
        gesture(remind: 121),
      ];
      for (final args in bad) {
        final r = await a.request('timer.start', args);
        expect(r['code'], HubErrorCode.invalid, reason: '$args');
      }
      expect(timer().isOff, isTrue);
      for (final t in ['timer.pause', 'timer.resume', 'timer.skip']) {
        expect((await a.request(t))['code'], HubErrorCode.invalid, reason: t);
      }
      expect(
        (await a.request('timer.reminder', {'minutes': 5}))['code'],
        HubErrorCode.invalid,
      );
      expect(
        (await a.request('timer.reminder', {'minutes': 'x'}))['code'],
        HubErrorCode.invalid,
      );
      expect((await a.request('timer.reminder'))['code'], HubErrorCode.invalid);
      expect(scene().current.rev, 0);
    });

    test('a controller may use every timer request', () async {
      expect(b.role, 'controller');
      expect((await b.request('timer.start', gesture()))['t'], HubMsg.ok);
      expect((await b.request('timer.pause'))['t'], HubMsg.ok);
      expect((await b.request('timer.resume'))['t'], HubMsg.ok);
      expect((await b.request('timer.skip'))['t'], HubMsg.ok);
      expect((await b.request('timer.reminder', {'minutes': 20}))['t'], 'ok');
      expect((await b.request('timer.stop'))['t'], HubMsg.ok);
    });

    test('duplicate playlist ids are used once', () async {
      await a.request('timer.start', gesture(playlist: ['i1', 'i1', 'i2']));
      expect(timer().playlist, ['i1', 'i2']);
    });
  });

  group('session', () {
    test(
      'three poses advance, break and complete with no phone connected',
      () async {
        await a.request('timer.start', gesture());
        await a.close();
        await b.close();
        await settle();
        expect(rig.server.readyClientCount, 0);
        expect(scene().current.imageId, 'i1');

        await advance(30);
        expect(timer().phase, 'break');
        expect(timer().index, 1);
        expect(scene().current.imageId, 'i1');
        await advance(10);
        expect(timer().phase, 'pose');
        expect(scene().current.imageId, 'i2');
        await advance(40);
        expect(scene().current.imageId, 'i3');
        await advance(30);
        expect(timer().phase, 'done');
        expect(timer().mode, 'gesture');
        await advance(6);
        expect(timer().isOff, isTrue);
        expect(scene().current.imageId, 'i3', reason: 'the image stays');
        expect(rig.timers!.pendingCount, 0);
      },
    );

    test('each pose end bumps the signal; skips do not', () async {
      final n = scene().poseEnded.value;
      await a.request('timer.start', gesture(breakSeconds: 0));
      await advance(30);
      expect(scene().poseEnded.value, n + 1);
      await a.request('timer.skip');
      expect(scene().poseEnded.value, n + 1);
    });

    test(
      'pause freezes everywhere, resume gives endsAt = now + remaining',
      () async {
        await a.request('timer.start', gesture());
        await advance(10);
        await a.request('timer.pause');
        final ev = TimerState.fromJson(
          ((await b.waitFor(
                (m) =>
                    m['kind'] == 'timer.changed' &&
                    (m['data'] as Map)['timer']['pausedAt'] != null,
              ))['data']
              as Map)['timer'],
        );
        final nowMs = rig.clock.now().millisecondsSinceEpoch;
        expect(ev.remainingMs(nowMs), 20000);
        await advance(120);
        expect(timer().phase, 'pose');
        expect(
          timer().remainingMs(rig.clock.now().millisecondsSinceEpoch),
          20000,
        );
        await a.request('timer.resume');
        expect(timer().endsAt, rig.clock.now().millisecondsSinceEpoch + 20000);
        await advance(20);
        expect(timer().phase, 'break');
      },
    );

    test('skip, skip from a break, and skip on the last pose', () async {
      await a.request('timer.start', gesture(playlist: ['i1', 'i2']));
      await a.request('timer.skip');
      await settle();
      expect(scene().current.imageId, 'i2');
      expect(timer().index, 1);
      await a.request('timer.skip');
      expect(timer().phase, 'done');
      await advance(6);
      expect(timer().isOff, isTrue);

      await a.request('timer.start', gesture());
      await advance(30);
      expect(timer().phase, 'break');
      await a.request('timer.skip');
      await settle();
      expect(timer().phase, 'pose');
      expect(scene().current.imageId, 'i2');
    });

    test('stop: timer off, the current image stays', () async {
      await a.request('timer.start', gesture());
      await advance(35);
      await a.request('timer.stop');
      expect(timer().isOff, isTrue);
      await advance(100);
      expect(scene().current.imageId, 'i1');
      expect(rig.timers!.pendingCount, 0);
    });

    test('images deleted mid-session are skipped; none left ends it', () async {
      await a.request('timer.start', gesture(breakSeconds: 0));
      await rig.imageStore!.fileFor('i2', 'full').delete();
      await advance(30);
      expect(timer().index, 2);
      await settle();
      expect(scene().current.imageId, 'i3');
      await a.request('timer.start', gesture(playlist: ['i1', 'i4']));
      await rig.imageStore!.fileFor('i4', 'full').delete();
      await advance(30);
      expect(timer().phase, 'done');
    });

    test(
      'shuffle uses each image once, deterministic with a seeded Random',
      () async {
        await a.request('timer.start', gesture(shuffle: true));
        final first = timer().order;
        expect(first.toSet(), {0, 1, 2});
        final seen = <String>[];
        for (var i = 0; i < 3; i++) {
          await settle();
          seen.add(scene().current.imageId!);
          await advance(40);
        }
        expect(seen.toSet(), {'i1', 'i2', 'i3'});
        // The same seed gives the same order again.
        final rig2 = await TestHubRig.start(
          imageDir: await Directory.systemTemp.createTemp('drawaid_timer2_'),
          withScene: true,
          fakeTimers: true,
          timerRandom: Random(3),
        );
        addTearDown(() => rig2.dispose());
        for (final id in ['i1', 'i2', 'i3']) {
          await rig2.addImage(id);
        }
        final c = await rig2.onboardPhone('C');
        await c.request('timer.start', gesture(shuffle: true));
        expect(rig2.scene!.current.timer.order, first);
      },
    );

    test('a manual image change does not stop the session', () async {
      await a.request('timer.start', gesture());
      await settle();
      await b.request('image.select', {'imageId': 'i4'});
      expect(scene().current.imageId, 'i4');
      expect(timer().mode, 'gesture');
      await advance(40);
      await settle();
      expect(scene().current.imageId, 'i2');
    });

    test(
      'each pose shows its own setup; an unprepared pose opens clean',
      () async {
        await a.request('timer.start', gesture(breakSeconds: 0));
        await settle();
        await a.request('filters.set', {'greyscale': true});
        await a.request('overlay.add', {
          'kind': 'thirds',
          'space': 'screen',
          'params': <String, Object?>{},
        });
        final prepared = const ViewState(scale: 2, rot: 90);
        await a.request('view.set', {'v': prepared.toJson()});
        await advance(30);
        // The next pose was never prepared: nothing carries over to it.
        expect(scene().current.imageId, 'i2');
        expect(scene().current.filters.greyscale, isFalse);
        expect(scene().current.overlays, isEmpty);
        expect(scene().current.view, ViewState.fit);
        // The first pose kept what it was given, and shows it again.
        await a.request('image.select', {'imageId': 'i1'});
        expect(scene().current.filters.greyscale, isTrue);
        expect(scene().current.overlays, hasLength(1));
        expect(scene().current.view, prepared);
      },
    );
  });

  group('stopwatch', () {
    test('elapsed excludes the pause and every change is an event', () async {
      final t0 = rig.clock.now().millisecondsSinceEpoch;
      await a.request('timer.start', {'mode': 'stopwatch'});
      await advance(20);
      await a.request('timer.pause');
      await advance(10);
      await a.request('timer.resume');
      await advance(5);
      expect(timer().elapsedAt(rig.clock.now().millisecondsSinceEpoch), 25000);
      expect(timer().startedAt, t0 + 30000);
      final kinds = [
        for (final m in b.receivedHistory)
          if (m['kind'] == 'timer.changed') m,
      ];
      expect(kinds, hasLength(3));
      expect(
        (await a.request('timer.skip'))['code'],
        HubErrorCode.invalid,
        reason: 'skip is for gesture sessions',
      );
    });
  });

  group('reminder', () {
    test('set alone, fires every N minutes, paused with the timer', () async {
      final r = await a.request('timer.reminder', {'minutes': 20});
      expect(r['t'], HubMsg.ok);
      expect(timer().remindEveryMin, 20);
      expect(timer().isOff, isTrue);
      final n = scene().reminderFired.value;
      await advance(20 * 60);
      expect(scene().reminderFired.value, n + 1);
      await a.request('timer.start', {'mode': 'stopwatch'});
      await a.request('timer.pause');
      await advance(3600);
      expect(scene().reminderFired.value, n + 1);
      await a.request('timer.resume');
      await advance(20 * 60);
      expect(scene().reminderFired.value, n + 2);
      await a.request('timer.reminder', {'minutes': 0});
      expect(timer().nextReminderAt, isNull);
    });

    test('start with remindEveryMin sets it', () async {
      await a.request('timer.start', gesture(remind: 30));
      expect(timer().remindEveryMin, 30);
      expect(timer().nextReminderAt, isNotNull);
    });
  });

  group('state outside the history and the saved scene', () {
    test(
      'undo never touches the timer and poses add no history step',
      () async {
        await a.request('image.select', {'imageId': 'i4'});
        await a.request('timer.start', gesture(breakSeconds: 0));
        await settle();
        final undoBefore =
            (await scene().snapshotFor(DeviceInfo.tv))['history'] as Map;
        await advance(30);
        await advance(30);
        final undoAfter =
            (await scene().snapshotFor(DeviceInfo.tv))['history'] as Map;
        expect(undoAfter, undoBefore, reason: 'poses are not undo steps');
        expect(scene().current.imageId, 'i3');
        await a.request('filters.set', {'invert': true});
        final before = timer();
        final undone = await a.request('scene.undo');
        expect(undone['t'], HubMsg.ok);
        expect(timer(), before);
        expect(scene().current.filters.invert, isFalse);
        final ev = await b.expectEvent('scene.restored');
        final restored = Scene.fromJson((ev['data'] as Map)['scene']);
        expect(restored.timer, before);
      },
    );

    test('the timer is not saved and is off after a restart', () async {
      await a.request('timer.start', gesture(remind: 10));
      await settle();
      await scene().flush();
      final raw = jsonDecode((await rig.db.loadSceneJson())!) as Map;
      expect(TimerState.fromJson(raw['timer']).isOff, isTrue);
      expect(TimerState.fromJson(raw['timer']).remindEveryMin, 0);
      expect(raw['imageId'], 'i1');

      // Even an old file with a running timer comes back off.
      await rig.db.saveSceneJson(
        jsonEncode(
          scene().current
              .copyWith(timer: const TimerState(mode: 'gesture', endsAt: 5))
              .toJson(),
        ),
        1,
      );
      final again = SceneModule(
        db: rig.db,
        images: rig.imageStore!,
        now: rig.clock.now,
      );
      await again.restore();
      expect(again.current.imageId, 'i1');
      expect(again.current.timer, TimerState.off);
      await again.dispose();
    });

    test('a named scene does not carry the timer', () async {
      await a.request('timer.start', gesture());
      await settle();
      await a.request('scene.save', {'name': 'x'});
      final rows = await rig.db.allSavedScenes();
      expect(jsonDecode(rows.single.json), isNot(contains('timer')));
    });
  });

  group('reconnect', () {
    test('the snapshot carries the timer, the countdown resumes', () async {
      await a.request('timer.start', gesture());
      await advance(12);
      final c = await rig.connectPhone();
      rig.server.openPairingSession();
      final qr = rig.server.currentQrUri('127.0.0.1')!;
      await c.pairWithQr(qr, client: 'C');
      final snap = await c.waitFor((m) => m['t'] == HubMsg.snapshot);
      final json = (((snap['modules'] as Map)['scene'] as Map)['scene']) as Map;
      final t = TimerState.fromJson(json['timer']);
      expect(t.mode, 'gesture');
      expect(
        t.remainingMs(snap['now'] as int),
        18000,
        reason: 'endsAt is absolute, so the phone can count on',
      );
    });
  });

  group('failures and resets', () {
    test(
      'factory reset clears a running timer on the TV and tells phones',
      () async {
        await a.request('timer.start', gesture(remind: 10));
        await settle();
        await b.expectEvent('timer.changed'); // the start
        await scene().resetScene();
        expect(timer(), TimerState.off);
        final ev = await b.waitFor(
          (m) =>
              m['kind'] == 'timer.changed' &&
              TimerState.fromJson((m['data'] as Map)['timer']).isOff,
        );
        expect((ev['data'] as Map)['by'], '__tv__');
        expect(rig.timers!.pendingCount, 0);
      },
    );

    test(
      'the current pose image deleted mid-pose skips to the next pose',
      () async {
        await a.request('timer.start', gesture(breakSeconds: 0));
        await settle();
        await scene().clearImage('i1');
        await settle();
        expect(timer().index, 1);
        expect(scene().current.imageId, 'i2');
      },
    );

    test('a pose whose image record is missing is skipped', () async {
      await a.request('timer.start', gesture(breakSeconds: 0));
      await settle();
      await rig.db.deleteImageRow('i2'); // the file is still there
      await advance(30);
      await settle();
      expect(timer().index, 2);
      expect(scene().current.imageId, 'i3');
    });

    test('with every remaining image missing the session ends', () async {
      await a.request('timer.start', gesture(breakSeconds: 0));
      await settle();
      await rig.db.deleteImageRow('i2');
      await rig.db.deleteImageRow('i3');
      await advance(30);
      await settle();
      expect(timer().phase, 'done');
      expect(scene().current.imageId, 'i1');
    });

    test(
      'a slow select of a pose that is no longer current is dropped',
      () async {
        await a.request('timer.start', gesture(breakSeconds: 0));
        await a.request('timer.skip');
        await a.request('timer.skip');
        await settle();
        expect(timer().index, 2);
        expect(scene().current.imageId, 'i3');
      },
    );

    test('stop is fine when nothing runs', () async {
      expect((await a.request('timer.stop'))['t'], HubMsg.ok);
      await a.request('timer.start', gesture());
      expect((await a.request('timer.stop'))['t'], HubMsg.ok);
      expect((await a.request('timer.stop'))['t'], HubMsg.ok);
    });
  });
}
