import 'dart:io';

import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_aid_tool/tv/scene/scene_module.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_phone_harness.dart';

Future<void> settle([int ms = 150]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

List<Map<String, dynamic>> peekFrames(TestPhone p) =>
    p.receivedHistory.where((m) => m['t'] == 'filters.peek').toList();

void main() {
  late Directory dir;
  late TestHubRig rig;
  late TestPhone a;
  late TestPhone b;

  SceneModule scene() => rig.scene!;

  Future<void> start({Duration? peekTimeout}) async {
    dir = await Directory.systemTemp.createTemp('drawaid_filters_');
    rig = await TestHubRig.start(
      imageDir: dir,
      withScene: true,
      peekTimeout: peekTimeout,
    );
    await rig.addImage('img_a');
    a = await rig.onboardPhone('A');
    b = await rig.onboardPhone('B');
    await a.request('image.select', {'imageId': 'img_a'});
    await settle();
  }

  setUp(() => start());
  tearDown(() async {
    await rig.dispose();
    await dir.delete(recursive: true);
  });

  Map<String, dynamic> filtersOf(Map<String, dynamic> ev) =>
      (ev['data'] as Map)['filters'] as Map<String, dynamic>;

  group('filters.set', () {
    test('greyscale: ok, event to every phone, TV scene follows', () async {
      final r = await a.request('filters.set', {'greyscale': true});
      expect(r['t'], HubMsg.ok);
      for (final p in [a, b]) {
        final ev = await p.expectEvent('filters.changed');
        expect(filtersOf(ev)['greyscale'], true);
        expect((ev['data'] as Map)['by'], a.deviceId);
        expect((ev['data'] as Map)['rev'], isA<int>());
      }
      expect(scene().current.filters.greyscale, isTrue);
      expect(scene().sceneState.value.filters.greyscale, isTrue);
    });

    test('any role may set filters', () async {
      expect(b.role, 'controller');
      final r = await b.request('filters.set', {'invert': true});
      expect(r['t'], HubMsg.ok);
      expect(scene().current.filters.invert, isTrue);
    });

    test('notan, thresholds, squint, colour and outline are stored', () async {
      await a.request('filters.set', {'posterize': 3});
      expect(scene().current.filters.effectiveThresholds, [1 / 3, 2 / 3]);
      await a.request('filters.set', {
        'thresholds': [0.2, 0.7],
      });
      expect(scene().current.filters.thresholds, [0.2, 0.7]);
      await a.request('filters.set', {'blur': 12});
      await a.request('filters.set', {
        'brightness': 0.3,
        'contrast': 1.4,
        'saturation': 0,
      });
      await a.request('filters.set', {'edge': 0.8});
      final f = scene().current.filters;
      expect(f.posterize, 3);
      expect(f.thresholds, [0.2, 0.7]);
      expect(f.blur, 12);
      expect(f.brightness, 0.3);
      expect(f.contrast, 1.4);
      expect(f.saturation, 0);
      expect(f.edge, 0.8);
    });

    test('a partial set merges and keeps the other filters', () async {
      await a.request('filters.set', {'greyscale': true, 'blur': 6});
      await a.request('filters.set', {'blur': 9});
      final f = scene().current.filters;
      expect(f.greyscale, isTrue);
      expect(f.blur, 9);
    });

    test('bad values are invalid and change nothing', () async {
      await a.request('filters.set', {'greyscale': true});
      final rev = scene().current.rev;
      for (final bad in <Map<String, Object?>>[
        {'posterize': 1},
        {'posterize': 6},
        {'blur': 50},
        {'edge': 2},
        {'contrast': 5},
        {'brightness': -2},
        {'saturation': -1},
        {'invert': 'yes'},
        {
          'posterize': 3,
          'thresholds': [0.2],
        },
        {
          'posterize': 3,
          'thresholds': [0.7, 0.2],
        },
        // A good key next to a bad one must not be applied either.
        {'blur': 5, 'edge': 9},
      ]) {
        final r = await a.request('filters.set', bad);
        expect(r['t'], HubMsg.err, reason: '$bad');
        expect(r['code'], HubErrorCode.invalid, reason: '$bad');
      }
      expect(scene().current.rev, rev);
      expect(scene().current.filters, const Filters(greyscale: true));
    });

    test('an empty set or all defaults equals off', () async {
      await a.request('filters.set', {'greyscale': true, 'posterize': 4});
      final r = await a.request('filters.set', {
        'greyscale': false,
        'posterize': 0,
        'blur': 0,
        'brightness': 0,
        'contrast': 1,
        'saturation': 1,
        'invert': false,
        'edge': 0,
        'split': false,
      });
      expect(r['t'], HubMsg.ok);
      expect(scene().current.filters.isOff, isTrue);
      final rev = scene().current.rev;
      final again = await a.request('filters.set', {'greyscale': false});
      expect(again['t'], HubMsg.ok);
      expect(scene().current.rev, rev, reason: 'nothing changed');
    });

    test('no image shown: the filters are stored all the same', () async {
      await scene().clearImage('img_a');
      expect(scene().current.imageId, isNull);
      final r = await b.request('filters.set', {'blur': 4});
      expect(r['t'], HubMsg.ok);
      expect(scene().current.filters.blur, 4);
    });

    test('split is a filter key', () async {
      await a.request('filters.set', {'split': true});
      expect(scene().current.filters.split, isTrue);
      expect(scene().current.filters.isOff, isFalse);
    });
  });

  group('history', () {
    test('one filters.set is one undo step labelled Filters changed', () async {
      final r = await a.request('filters.set', {'posterize': 3});
      expect(r['t'], HubMsg.ok);
      final undo = await a.request('scene.undo');
      expect(undo['t'], HubMsg.ok);
      expect((undo['result'] as Map)['label'], 'Filters changed');
      expect(scene().current.filters.isOff, isTrue);
      final ev = await b.expectEvent('scene.restored');
      expect(
        (((ev['data'] as Map)['scene'] as Map)['filters'] as Map)['posterize'],
        0,
      );
      await a.request('scene.redo');
      expect(scene().current.filters.posterize, 3);
    });

    test('a slider drag of sets within 1.5 s is one undo step', () async {
      final before = scene().current.filters;
      for (final v in [2.0, 5.0, 8.0, 12.0]) {
        final r = await a.request('filters.set', {'blur': v});
        expect(r['t'], HubMsg.ok);
        rig.clock.advance(const Duration(milliseconds: 400));
      }
      expect(scene().current.filters.blur, 12);
      final ev = await a.request('scene.undo');
      expect(ev['t'], HubMsg.ok);
      expect(scene().current.filters, before);
      final more = await a.request('scene.undo');
      expect(
        more['t'],
        HubMsg.ok,
        reason: 'the image selection is the step before',
      );
      expect(scene().current.imageId, isNull);
    });

    test('a pause longer than 1.5 s starts a new step', () async {
      await a.request('filters.set', {'blur': 2});
      rig.clock.advance(const Duration(milliseconds: 2000));
      await a.request('filters.set', {'blur': 9});
      await a.request('scene.undo');
      expect(scene().current.filters.blur, 2);
      await a.request('scene.undo');
      expect(scene().current.filters.blur, 0);
    });

    test(
      'another device or another change in between breaks the step',
      () async {
        await a.request('filters.set', {'blur': 2});
        await b.request('filters.set', {'blur': 4});
        await a.request('scene.undo');
        expect(scene().current.filters.blur, 2, reason: 'B had its own step');
        await a.request('scene.undo');
        expect(scene().current.filters.blur, 0);

        await a.request('filters.set', {'blur': 3});
        await a.request('view.set', {'v': const ViewState(scale: 2).toJson()});
        await a.request('filters.set', {'blur': 6});
        await a.request('scene.undo');
        expect(scene().current.filters.blur, 3, reason: 'view change between');
      },
    );

    test(
      'the history counts in the event include the coalesced step',
      () async {
        await a.request('filters.set', {'blur': 2});
        final first = await b.expectEvent('filters.changed');
        final undo1 = ((first['data'] as Map)['history'] as Map)['undo'];
        await a.request('filters.set', {'blur': 4});
        final second = await b.expectEvent('filters.changed');
        expect(((second['data'] as Map)['history'] as Map)['undo'], undo1);
      },
    );
  });

  group('persistence', () {
    test('restart: the filters come back with the scene', () async {
      await a.request('filters.set', {
        'greyscale': true,
        'posterize': 3,
        'thresholds': [0.2, 0.7],
        'blur': 6,
        'edge': 0.5,
      });
      await scene().flush();
      final again = SceneModule(
        db: rig.db,
        images: rig.imageStore!,
        now: rig.clock.now,
      );
      await again.restore();
      expect(again.current.filters, scene().current.filters);
      expect(again.current.filters.thresholds, [0.2, 0.7]);
      await again.dispose();
    });

    test('corrupt saved filters give defaults', () async {
      await a.request('filters.set', {'blur': 6});
      await scene().flush();
      final raw = (await rig.db.loadSceneJson())!;
      final damaged = raw.replaceFirst(
        RegExp(r'"filters":\{[^}]*\}'),
        '"filters":{"greyscale":"nope","blur":"x","posterize":99,"invert":true}',
      );
      expect(damaged, isNot(raw));
      await rig.db.saveSceneJson(damaged, 1);
      final again = SceneModule(
        db: rig.db,
        images: rig.imageStore!,
        now: rig.clock.now,
      );
      await again.restore();
      expect(again.current.imageId, 'img_a');
      expect(again.current.filters.greyscale, isFalse);
      expect(again.current.filters.blur, 0);
      expect(again.current.filters.posterize, 0);
      expect(again.current.filters.invert, isTrue);
      await again.dispose();
    });

    test('a snapshot carries the filters to a phone that joins', () async {
      await a.request('filters.set', {'invert': true});
      final c = await rig.connectPhone();
      rig.server.openPairingSession();
      final qr = rig.server.currentQrUri('127.0.0.1')!;
      await c.pairWithQr(qr, client: 'C');
      final snap = await c.waitFor((m) => m['t'] == HubMsg.snapshot);
      final sceneJson =
          (((snap['modules'] as Map)['scene'] as Map)['scene']) as Map;
      expect((sceneJson['filters'] as Map)['invert'], true);
    });
  });

  group('filters.peek', () {
    test('held: the TV shows the original; others are told', () async {
      expect(scene().peeking.value, isFalse);
      a.send('filters.peek', {'on': true});
      final frame = await b.waitFor((m) => m['t'] == 'filters.peek');
      expect(frame['by'], a.deviceId);
      expect(frame['on'], true);
      expect(scene().peeking.value, isTrue);
      expect(peekFrames(a), isEmpty, reason: 'not echoed to the sender');

      a.send('filters.peek', {'on': false});
      await b.waitFor((m) => m['t'] == 'filters.peek' && m['on'] == false);
      expect(scene().peeking.value, isFalse);
    });

    test('every on:true refresh is relayed, so others can expire it', () async {
      for (var i = 0; i < 3; i++) {
        a.send('filters.peek', {'on': true});
        await settle(30);
      }
      await settle();
      expect(peekFrames(b), hasLength(3));
      expect(scene().peeking.value, isTrue);
    });

    test('peek is not a scene change: no rev, no history step', () async {
      final rev = scene().current.rev;
      a.send('filters.peek', {'on': true});
      await settle();
      expect(scene().current.rev, rev);
      final undo = await a.request('scene.undo');
      expect((undo['result'] as Map)['label'], 'Image changed');
    });

    test('two phones: it stays on until both let go', () async {
      a.send('filters.peek', {'on': true});
      b.send('filters.peek', {'on': true});
      await settle();
      expect(scene().peeking.value, isTrue);
      a.send('filters.peek', {'on': false});
      await settle();
      expect(scene().peeking.value, isTrue);
      b.send('filters.peek', {'on': false});
      await settle();
      expect(scene().peeking.value, isFalse);
    });

    test('the holder disconnecting releases it', () async {
      a.send('filters.peek', {'on': true});
      await b.waitFor((m) => m['t'] == 'filters.peek' && m['on'] == true);
      await a.close();
      final off = await b.waitFor(
        (m) => m['t'] == 'filters.peek' && m['on'] == false,
      );
      expect(off['by'], a.deviceId);
      expect(scene().peeking.value, isFalse);
    });

    test('a bad frame is ignored', () async {
      a.send('filters.peek', {'on': 'yes'});
      a.send('filters.peek', {});
      await settle();
      expect(scene().peeking.value, isFalse);
    });

    test('a snapshot says whether someone is peeking', () async {
      expect((await scene().snapshotFor(DeviceInfo.tv))['peeking'], false);
      a.send('filters.peek', {'on': true});
      await settle();
      expect((await scene().snapshotFor(DeviceInfo.tv))['peeking'], true);
    });
  });

  group('peek timeout', () {
    test('no refresh for the timeout releases it', () async {
      await rig.dispose();
      await dir.delete(recursive: true);
      await start(peekTimeout: const Duration(milliseconds: 100));
      a.send('filters.peek', {'on': true});
      await b.waitFor((m) => m['t'] == 'filters.peek' && m['on'] == true);
      expect(scene().peeking.value, isTrue);
      rig.clock.advance(const Duration(milliseconds: 200));
      final off = await b.waitFor(
        (m) => m['t'] == 'filters.peek' && m['on'] == false,
      );
      expect(off['by'], a.deviceId);
      expect(scene().peeking.value, isFalse);
    });

    test('a refresh keeps it held', () async {
      await rig.dispose();
      await dir.delete(recursive: true);
      await start(peekTimeout: const Duration(milliseconds: 300));
      a.send('filters.peek', {'on': true});
      await settle(50);
      for (var i = 0; i < 4; i++) {
        rig.clock.advance(const Duration(milliseconds: 150));
        a.send('filters.peek', {'on': true});
        await settle(120);
      }
      expect(scene().peeking.value, isTrue);
    });
  });

  group('review fixes', () {
    test('unknown or misspelled keys and empty requests are invalid', () async {
      for (final bad in <Map<String, Object?>>[
        {'blurr': 5},
        {'greyscale': true, 'zzz': 1},
        <String, Object?>{},
      ]) {
        final r = await a.request('filters.set', bad);
        expect(r['t'], HubMsg.err, reason: '$bad');
        expect(r['code'], HubErrorCode.invalid, reason: '$bad');
      }
      expect(scene().current.filters.isOff, isTrue);
    });

    test(
      'brightness then contrast are two steps; the same key is one',
      () async {
        await a.request('filters.set', {'brightness': 0.3});
        await a.request('filters.set', {'contrast': 1.4});
        await a.request('scene.undo');
        expect(scene().current.filters.brightness, 0.3);
        expect(scene().current.filters.contrast, 1.0);
        await a.request('scene.undo');
        expect(scene().current.filters.brightness, 0.0);

        await a.request('filters.set', {'blur': 3});
        await a.request('filters.set', {'blur': 6});
        await a.request('filters.set', {'blur': 9});
        await a.request('scene.undo');
        expect(
          scene().current.filters.blur,
          0,
          reason: 'one step for the drag',
        );
      },
    );

    test('live view drift is not folded into the filters step', () async {
      await a.request('filters.set', {'blur': 2});
      final rev = scene().current.rev;
      a.send('view.live', {
        'seq': 1,
        'sceneRev': rev,
        'v': const ViewState(scale: 2).toJson(),
      });
      await settle();
      expect(scene().current.view.scale, 2);
      await a.request('filters.set', {'blur': 4});
      await a.request('scene.undo');
      expect(scene().current.filters.blur, 2, reason: 'the filters step only');
      expect(scene().current.view.scale, 2, reason: 'the drift is kept');
    });
  });

  group('peek expiry per holder', () {
    test('a stale holder lapses on time while another stays', () async {
      await rig.dispose();
      await dir.delete(recursive: true);
      await start(peekTimeout: const Duration(milliseconds: 400));
      a.send('filters.peek', {'on': true});
      await b.waitFor((m) => m['t'] == 'filters.peek' && m['on'] == true);
      rig.clock.advance(const Duration(milliseconds: 300));
      b.send('filters.peek', {'on': true});
      await a.waitFor((m) => m['t'] == 'filters.peek' && m['on'] == true);
      rig.clock.advance(const Duration(milliseconds: 150));
      final off = await b.waitFor(
        (m) => m['t'] == 'filters.peek' && m['on'] == false,
      );
      expect(off['by'], a.deviceId);
      expect(off['peeking'], true, reason: 'B still holds');
      expect(scene().peeking.value, isTrue);
    });

    test('the last release says nobody is peeking', () async {
      a.send('filters.peek', {'on': true});
      await b.waitFor((m) => m['t'] == 'filters.peek' && m['on'] == true);
      a.send('filters.peek', {'on': false});
      final off = await b.waitFor(
        (m) => m['t'] == 'filters.peek' && m['on'] == false,
      );
      expect(off['peeking'], false);
    });

    test('a timer firing after dispose does nothing', () async {
      await rig.dispose();
      await dir.delete(recursive: true);
      await start(peekTimeout: const Duration(milliseconds: 50));
      a.send('filters.peek', {'on': true});
      await b.waitFor((m) => m['t'] == 'filters.peek' && m['on'] == true);
      await scene().dispose();
      rig.clock.advance(const Duration(seconds: 1));
      await settle(200);
    });
  });
}
