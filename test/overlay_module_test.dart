import 'dart:convert';
import 'dart:io';

import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_aid_tool/tv/scene/scene_module.dart';
import 'package:drawing_aid_tool/tv/settings/tv_settings.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_phone_harness.dart';

Future<void> settle([int ms = 150]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

List<Map<String, dynamic>> liveFrames(TestPhone p) =>
    p.receivedHistory.where((m) => m['t'] == 'overlay.live').toList();

void main() {
  late Directory dir;
  late TestHubRig rig;
  late TestPhone a;
  late TestPhone b;
  late TvSettingsController tv;

  SceneModule scene() => rig.scene!;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('drawaid_overlay_');
    tv = TvSettingsController();
    rig = await TestHubRig.start(
      imageDir: dir,
      withScene: true,
      sceneSettings: tv,
    );
    await rig.addImage('img_a');
    a = await rig.onboardPhone('A');
    b = await rig.onboardPhone('B');
    await a.request('image.select', {'imageId': 'img_a'});
    await settle();
  });
  tearDown(() async {
    await rig.dispose();
    await dir.delete(recursive: true);
  });

  Future<String> addGrid([Map<String, Object?> params = const {}]) async {
    final r = await a.request('overlay.add', {
      'kind': 'grid',
      'space': 'image',
      'params': {'cols': 4, 'rows': 4, ...params},
    });
    expect(r['t'], HubMsg.ok);
    return r['result']['id'] as String;
  }

  test('add grid: id, event to all phones, TV scene has it', () async {
    final id = await addGrid();
    for (final p in [a, b]) {
      final ev = await p.expectEvent('overlay.added');
      final o = (ev['data'] as Map)['overlay'] as Map;
      expect(o['id'], id);
      expect(o['kind'], 'grid');
      expect(o['space'], 'image');
      expect((o['params'] as Map)['cols'], 4);
    }
    expect(scene().current.overlays.single.id, id);
    expect(scene().overlays.value.single.id, id);
  });

  test('defaults come from the TV settings, given params win', () async {
    await tv.change((s) => s.copyWith(overlayColor: '#FF0000'));
    await tv.change((s) => s.copyWith(overlayOpacity: 80));
    final id = await addGrid();
    final p = scene().current.overlays.single.params;
    expect(p['color'], '#FF0000');
    expect(p['opacity'], 0.8);
    await a.request('overlay.remove', {'id': id});
    final r = await a.request('overlay.add', {
      'kind': 'thirds',
      'space': 'screen',
      'params': {'color': '#00ffff'},
    });
    expect(r['t'], HubMsg.ok);
    final o = scene().current.overlays.single;
    expect(o.params['color'], '#00FFFF');
    expect(o.space, OverlaySpace.screen);
  });

  test('update merges and validates; remove and clear', () async {
    final id = await addGrid();
    final r = await a.request('overlay.update', {
      'id': id,
      'params': {'cols': 6, 'labels': true},
    });
    expect(r['t'], HubMsg.ok);
    final ev = await b.expectEvent('overlay.updated');
    expect((ev['data'] as Map)['id'], id);
    expect(((ev['data'] as Map)['params'] as Map)['cols'], 6);
    final p = scene().current.overlays.single.params;
    expect(p['rows'], 4, reason: 'merged, not replaced');
    expect(p['labels'], true);

    final bad = await a.request('overlay.update', {
      'id': id,
      'params': {'cols': 0},
    });
    expect(bad['code'], HubErrorCode.invalid);
    expect(scene().current.overlays.single.params['cols'], 6);
    final missing = await a.request('overlay.update', {
      'id': 'nope',
      'params': {},
    });
    expect(missing['code'], HubErrorCode.notFound);

    await a.request('overlay.remove', {'id': id});
    await b.expectEvent('overlay.removed');
    expect(scene().current.overlays, isEmpty);
    await addGrid();
    await addGrid();
    await a.request('overlay.clear');
    await b.expectEvent('overlay.cleared');
    expect(scene().current.overlays, isEmpty);
  });

  test('bad input is invalid and leaves the scene unchanged', () async {
    final rev = scene().current.rev;
    for (final args in <Map<String, Object?>>[
      {'kind': 'nope', 'space': 'image', 'params': {}},
      {'kind': 'grid', 'space': 'moon', 'params': {}},
      {
        'kind': 'grid',
        'space': 'image',
        'params': {'cols': 0},
      },
      {
        'kind': 'grid',
        'space': 'image',
        'params': {'opacity': 5},
      },
      {
        'kind': 'grid',
        'space': 'image',
        'params': {'color': 'blue'},
      },
    ]) {
      final r = await a.request('overlay.add', args);
      expect(r['code'], HubErrorCode.invalid, reason: '$args');
    }
    expect(scene().current.rev, rev);
    expect(scene().current.overlays, isEmpty);
  });

  test('13th guide is refused with "Too many guides"', () async {
    for (var i = 0; i < 12; i++) {
      await addGrid();
    }
    final rev = scene().current.rev;
    final r = await a.request('overlay.add', {
      'kind': 'thirds',
      'space': 'image',
      'params': {},
    });
    expect(r['code'], HubErrorCode.invalid);
    expect(r['msg'], 'Too many guides');
    expect(scene().current.overlays.length, 12);
    expect(scene().current.rev, rev);
  });

  test('custom lines: 20 fit, 21 are invalid', () async {
    List<Map<String, Object?>> lines(int n) => [
      for (var i = 0; i < n; i++) {'x1': 0.1, 'y1': 0.1, 'x2': 0.9, 'y2': 0.9},
    ];
    final ok = await a.request('overlay.add', {
      'kind': 'custom_lines',
      'space': 'image',
      'params': {'lines': lines(3)},
    });
    expect(ok['t'], HubMsg.ok);
    final id = ok['result']['id'];
    expect(
      (await a.request('overlay.update', {
        'id': id,
        'params': {'lines': lines(20)},
      }))['t'],
      HubMsg.ok,
    );
    expect(
      (await a.request('overlay.update', {
        'id': id,
        'params': {'lines': lines(21)},
      }))['code'],
      HubErrorCode.invalid,
    );
  });

  test('undo reverts add, update and remove exactly', () async {
    final id = await addGrid();
    final added = scene().current.overlays;
    await a.request('overlay.update', {
      'id': id,
      'params': {'cols': 9},
    });
    final updated = scene().current.overlays;
    await a.request('overlay.remove', {'id': id});
    expect(scene().current.overlays, isEmpty);

    var r = await a.request('scene.undo');
    expect(r['result']['label'], 'Guide removed');
    expect(scene().current.overlays, updated);
    r = await a.request('scene.undo');
    expect(r['result']['label'], 'Guide changed');
    expect(scene().current.overlays, added);
    r = await a.request('scene.undo');
    expect(r['result']['label'], 'Guide added');
    expect(scene().current.overlays, isEmpty);

    await addGrid();
    await a.request('overlay.clear');
    r = await a.request('scene.undo');
    expect(r['result']['label'], 'Guides cleared');
    expect(scene().current.overlays.length, 1);
  });

  test('hide: flag set, overlays kept, event, no history step', () async {
    await addGrid();
    final before = (await a.request('scene.undo'))['t'];
    expect(before, HubMsg.ok);
    await a.request('scene.redo');
    final r = await a.request('guides.set', {'hidden': true});
    expect(r['t'], HubMsg.ok);
    final ev = await b.expectEvent('guides.changed');
    expect((ev['data'] as Map)['hidden'], true);
    expect(scene().current.guidesHidden, isTrue);
    expect(scene().current.overlays.length, 1);
    // Undo goes to the guide, not to the toggle, and keeps the flag.
    await a.request('scene.undo');
    expect(scene().current.guidesHidden, isTrue);
    expect(scene().current.overlays, isEmpty);
    expect(
      (await a.request('guides.set', {'hidden': 'x'}))['code'],
      HubErrorCode.invalid,
    );
  });

  group('overlay.live', () {
    test('500 frames relayed in order, no DB writes, one undo step', () async {
      final id = await addGrid();
      await settle();
      final writes = rig.counter.writes;
      for (var i = 1; i <= 500; i++) {
        a.send('overlay.live', {
          'id': id,
          'seq': i,
          'params': {'opacity': 0.1 + 0.9 * i / 500},
        });
      }
      await b.waitFor((m) => m['t'] == 'overlay.live' && m['seq'] == 500);
      expect(
        [for (final m in liveFrames(b)) m['seq']],
        [for (var i = 1; i <= 500; i++) i],
      );
      expect(liveFrames(a), isEmpty);
      expect(rig.counter.writes, writes);
      expect(liveFrames(b).first['by'], a.deviceId);
      // The TV paints the live value; the scene itself is untouched.
      expect(scene().overlays.value.single.params['opacity'], closeTo(1, 1e-9));
      expect(scene().current.overlays.single.params['opacity'], isNot(1));

      await a.request('overlay.update', {
        'id': id,
        'params': {'opacity': 1.0},
      });
      expect(scene().current.overlays.single.params['opacity'], 1.0);
      final r = await a.request('scene.undo');
      expect(r['result']['label'], 'Guide changed');
      final r2 = await a.request('scene.undo');
      expect(r2['result']['label'], 'Guide added');
    });

    test('stale seq dropped, bad frames dropped, unknown id dropped', () async {
      final id = await addGrid();
      a.send('overlay.live', {
        'id': id,
        'seq': 5,
        'params': {'width': 3},
      });
      a.send('overlay.live', {
        'id': id,
        'seq': 5,
        'params': {'width': 4},
      });
      a.send('overlay.live', {
        'id': id,
        'seq': 4,
        'params': {'width': 4},
      });
      a.send('overlay.live', {
        'id': id,
        'seq': 6,
        'params': {'width': 99},
      });
      a.send('overlay.live', {
        'id': 'nope',
        'seq': 7,
        'params': {'width': 2},
      });
      a.send('overlay.live', {
        'id': id,
        'seq': 8,
        'params': {'width': 5},
      });
      await b.waitFor((m) => m['t'] == 'overlay.live' && m['seq'] == 8);
      expect([for (final m in liveFrames(b)) m['seq']], [5, 8]);
      expect(a.closed, isFalse);
    });

    test('another phone is dropped within 300 ms of the claim', () async {
      final id = await addGrid();
      final c = await rig.onboardPhone('C');
      a.send('overlay.live', {
        'id': id,
        'seq': 1,
        'params': {'width': 3},
      });
      await c.waitFor((m) => m['t'] == 'overlay.live' && m['seq'] == 1);
      rig.clock.advance(const Duration(milliseconds: 299));
      b.send('overlay.live', {
        'id': id,
        'seq': 1,
        'params': {'width': 6},
      });
      await b.request('guides.set', {'hidden': false}); // ordering barrier
      expect([for (final m in liveFrames(c)) m['by']], [a.deviceId]);
      rig.clock.advance(const Duration(milliseconds: 2));
      b.send('overlay.live', {
        'id': id,
        'seq': 2,
        'params': {'width': 6},
      });
      await c.waitFor((m) => m['t'] == 'overlay.live' && m['by'] == b.deviceId);
    });
  });

  test('persist: overlays restored, invalid saved overlay dropped', () async {
    await addGrid();
    await a.request('overlay.add', {
      'kind': 'thirds',
      'space': 'screen',
      'params': {},
    });
    await a.request('guides.set', {'hidden': true});
    await scene().flush();
    final again = SceneModule(
      db: rig.db,
      images: rig.imageStore!,
      now: rig.clock.now,
    );
    await again.restore();
    expect(again.current.overlays.map((o) => o.kind), ['grid', 'thirds']);
    expect(again.current.guidesHidden, isTrue);
    expect(again.overlays.value.length, 2);

    final json = jsonDecode((await rig.db.loadSceneJson())!) as Map;
    (json['overlays'] as List).add({
      'id': 'bad',
      'kind': 'grid',
      'space': 'image',
      'params': {'cols': 99},
    });
    await rig.db.saveSceneJson(jsonEncode(json), 1);
    final third = SceneModule(
      db: rig.db,
      images: rig.imageStore!,
      now: rig.clock.now,
    );
    await third.restore();
    expect(third.current.overlays.map((o) => o.id), isNot(contains('bad')));
    expect(third.current.overlays.length, 2);
  });

  test('crop: image-space guides use the cropped frame', () async {
    await addGrid();
    await a.request('crop.set', {'x': 0.0, 'y': 0.0, 'w': 0.5, 'h': 0.5});
    expect(scene().current.overlays.length, 1);
    final frame = croppedSize(const Size(400, 300), scene().current.crop);
    expect(frame, const Size(200, 150));
    final lines = OverlayGeometry.lines(
      'grid',
      scene().current.overlays.single.params,
      frame,
    );
    expect(lines.first.a, const Offset(50, 0));
  });

  test('invalid TV defaults fall back to white and 0.6', () async {
    await tv.change((s) => s.copyWith(overlayColor: 'junk', overlayOpacity: 5));
    await addGrid();
    final p = scene().current.overlays.single.params;
    expect(p['color'], '#FFFFFF');
    expect(p['opacity'], 0.6);
  });

  test('update with unchanged params is a no-op', () async {
    final id = await addGrid();
    final before = scene().current.rev;
    final r = await a.request('overlay.update', {
      'id': id,
      'params': {'cols': 4},
    });
    expect(r['t'], HubMsg.ok);
    await b.request('guides.set', {'hidden': false}); // ordering barrier
    expect(
      b.receivedHistory.where((m) => m['kind'] == 'overlay.updated'),
      isEmpty,
    );
    // guides.set bumped the rev once; the update did not.
    expect(scene().current.rev, before + 1);
    expect((await a.request('scene.undo'))['result']['label'], 'Guide added');
  });

  group('live drags that never close', () {
    Future<String> drag(TestPhone p, double opacity) async {
      final id = await addGrid();
      p.send('overlay.live', {
        'id': id,
        'seq': 1,
        'params': {'opacity': opacity},
      });
      await b.waitFor((m) => m['t'] == 'overlay.live');
      return id;
    }

    double shown() => scene().overlays.value.single.params['opacity'] as double;
    double committed() =>
        scene().current.overlays.single.params['opacity'] as double;

    test('a commit from another phone keeps the dragged guide', () async {
      await drag(a, 0.9);
      expect(shown(), 0.9);
      await b.request('guides.set', {'hidden': true});
      expect(shown(), 0.9);
      expect(committed(), isNot(0.9));
    });

    test('the claimant disconnecting restores the committed guide', () async {
      await drag(a, 0.9);
      expect(shown(), 0.9);
      await a.close();
      for (var i = 0; i < 40 && shown() == 0.9; i++) {
        await settle(50);
      }
      expect(shown(), committed());
    });
  });

  test('no frame or update for the timeout restores the guide', () async {
    await rig.dispose();
    await dir.delete(recursive: true);
    dir = await Directory.systemTemp.createTemp('drawaid_overlay_');
    rig = await TestHubRig.start(
      imageDir: dir,
      withScene: true,
      sceneSettings: tv,
      liveGuideTimeout: const Duration(milliseconds: 100),
    );
    await rig.addImage('img_a');
    a = await rig.onboardPhone('A');
    await a.request('image.select', {'imageId': 'img_a'});
    final id = await addGrid();
    a.send('overlay.live', {
      'id': id,
      'seq': 1,
      'params': {'opacity': 0.9},
    });
    await a.request('guides.set', {'hidden': false}); // barrier
    expect(scene().overlays.value.single.params['opacity'], 0.9);
    rig.clock.advance(const Duration(milliseconds: 200));
    await settle(400);
    expect(
      scene().overlays.value.single.params['opacity'],
      scene().current.overlays.single.params['opacity'],
    );
  });
}
