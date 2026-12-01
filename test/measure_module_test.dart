import 'dart:io';
import 'dart:ui' show Size;

import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_aid_tool/tv/scene/scene_module.dart';
import 'package:drawing_aid_tool/tv/settings/tv_settings.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_phone_harness.dart';

Future<void> settle([int ms = 150]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

Map<String, double> pt(double x, double y) => {'x': x, 'y': y};

void main() {
  late Directory dir;
  late TestHubRig rig;
  late TestPhone a;
  late TestPhone b;

  SceneModule scene() => rig.scene!;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('drawaid_measure_');
    rig = await TestHubRig.start(
      imageDir: dir,
      withScene: true,
      sceneSettings: TvSettingsController(),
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

  Future<Map<String, dynamic>> add(
    String kind, [
    Map<String, Object?>? params,
  ]) => a.request('overlay.add', {
    'kind': kind,
    'space': 'image',
    'params': ?params,
  });

  test(
    'every measuring kind adds with defaults and is usable at once',
    () async {
      for (final kind in kMeasureKinds) {
        final r = await add(kind);
        expect(r['t'], HubMsg.ok, reason: kind);
      }
      final o = scene().current.overlays;
      expect(o.map((e) => e.kind), kMeasureKinds);
      final angle = o[0].params;
      expect(
        OverlayGeometry.angleDegrees(angle, const Size(1920, 1080)),
        90.0,
        reason: 'a visible right-angle corner',
      );
      expect(o[1].params['orientation'], 'vertical');
      expect(o[1].params['pos'], 0.5);
      expect((o[2].params['segments'] as List).length, 1);
      expect(o[2].params['unit'], 0);
      expect(o[3].params['pins'], isEmpty);
      for (final e in o) {
        expect(e.params['color'], '#FFFFFF', reason: 'style defaults apply');
      }
      final ev = await b.expectEvent('overlay.added');
      expect((ev['data'] as Map)['overlay']['kind'], 'angle');
    },
  );

  test('horizontal angle mode gets two default points', () async {
    final r = await add('angle', {'mode': 'horizontal'});
    expect(r['t'], HubMsg.ok);
    expect(
      (scene().current.overlays.single.params['points'] as List).length,
      2,
    );
  });

  test('add with given params, update merges, undo reverts each', () async {
    final r = await add('angle', {
      'points': [pt(0.1, 0.1), pt(0.5, 0.5), pt(0.9, 0.1)],
    });
    final id = r['result']['id'] as String;
    final added = scene().current.overlays;
    final u = await a.request('overlay.update', {
      'id': id,
      'params': {
        'points': [pt(0.2, 0.2), pt(0.5, 0.5), pt(0.9, 0.1)],
      },
    });
    expect(u['t'], HubMsg.ok);
    final updated = scene().current.overlays;
    await a.request('overlay.remove', {'id': id});
    expect(scene().current.overlays, isEmpty);
    await a.request('scene.undo');
    expect(scene().current.overlays, updated);
    await a.request('scene.undo');
    expect(scene().current.overlays, added);
    await a.request('scene.undo');
    expect(scene().current.overlays, isEmpty);
  });

  test('limits: 7th ruler segment, 21st pin, 13th guide', () async {
    final seg = {'x1': 0.1, 'y1': 0.1, 'x2': 0.9, 'y2': 0.9};
    final ok = await add('ruler', {
      'segments': [for (var i = 0; i < 6; i++) seg],
      'unit': 0,
    });
    expect(ok['t'], HubMsg.ok);
    final id = ok['result']['id'];
    final rev = scene().current.rev;
    final before = scene().current.overlays;
    final bad = await a.request('overlay.update', {
      'id': id,
      'params': {
        'segments': [for (var i = 0; i < 7; i++) seg],
      },
    });
    expect(bad['code'], HubErrorCode.invalid);

    final pins = await add('pins', {
      'pins': [for (var i = 0; i < 20; i++) pt(0.5, 0.5)],
    });
    expect(pins['t'], HubMsg.ok);
    final tooMany = await a.request('overlay.update', {
      'id': pins['result']['id'],
      'params': {
        'pins': [for (var i = 0; i < 21; i++) pt(0.5, 0.5)],
      },
    });
    expect(tooMany['code'], HubErrorCode.invalid);
    expect(
      (await add('pins', {
        'pins': [for (var i = 0; i < 21; i++) pt(0.5, 0.5)],
      }))['code'],
      HubErrorCode.invalid,
    );
    expect(scene().current.overlays.length, 2);
    expect(scene().current.overlays.first, before.first);
    expect(scene().current.rev, greaterThan(rev));

    for (var i = 0; i < 10; i++) {
      expect((await add('plumb'))['t'], HubMsg.ok);
    }
    final full = await add('plumb');
    expect(full['code'], HubErrorCode.invalid);
    expect(full['msg'], 'Too many guides');
    expect(scene().current.overlays.length, 12);
  });

  test('bad params: err invalid and the scene is unchanged', () async {
    final base = await add('angle');
    final id = base['result']['id'];
    final rev = scene().current.rev;
    final overlays = scene().current.overlays;
    final bads = <String, Map<String, Object?>>{
      'angle': {
        'points': [pt(0, 0), pt(1, 1)],
      },
      'plumb': {'orientation': 'vertical', 'pos': 1.5},
      'ruler': {
        'segments': [
          {'x1': 0.0, 'y1': 0.0, 'x2': 1.0},
        ],
      },
      'pins': {'pins': 'x'},
    };
    for (final e in bads.entries) {
      expect(
        (await add(e.key, e.value))['code'],
        HubErrorCode.invalid,
        reason: e.key,
      );
    }
    expect(
      (await add('angle', {
        'points': [
          pt(0, 0),
          {'x': 'q', 'y': 0},
          pt(1, 1),
        ],
      }))['code'],
      HubErrorCode.invalid,
    );
    expect(
      (await a.request('overlay.update', {
        'id': id,
        'params': {
          'points': [pt(0, 0), pt(9, 9), pt(1, 1)],
        },
      }))['code'],
      HubErrorCode.invalid,
    );
    expect(scene().current.rev, rev);
    expect(scene().current.overlays, overlays);
  });

  test('plumb: pos outside 0..1 is rejected, inside is stored', () async {
    final id = (await add('plumb'))['result']['id'];
    expect(
      (await a.request('overlay.update', {
        'id': id,
        'params': {'pos': 0.25},
      }))['t'],
      HubMsg.ok,
    );
    expect(scene().current.overlays.single.params['pos'], 0.25);
    expect(
      (await a.request('overlay.update', {
        'id': id,
        'params': {'pos': -0.2},
      }))['code'],
      HubErrorCode.invalid,
    );
    expect(scene().current.overlays.single.params['pos'], 0.25);
  });

  test('live: relayed, the TV paints the live points, one undo step', () async {
    final id = (await add('angle'))['result']['id'] as String;
    await settle();
    final writes = rig.counter.writes;
    final moved = {
      'points': [pt(0.4, 0.1), pt(0.4, 0.7), pt(0.7, 0.7)],
    };
    a.send('overlay.live', {'id': id, 'seq': 1, 'params': moved});
    await b.waitFor((m) => m['t'] == 'overlay.live' && m['seq'] == 1);
    expect(rig.counter.writes, writes);
    expect(
      (scene().overlays.value.single.params['points'] as List).first,
      pt(0.4, 0.1),
    );
    expect(
      (scene().current.overlays.single.params['points'] as List).first,
      isNot(pt(0.4, 0.1)),
    );
    // A bad live frame is dropped, never painted.
    a.send('overlay.live', {
      'id': id,
      'seq': 2,
      'params': {
        'points': [pt(0, 0)],
      },
    });
    await settle();
    expect((scene().overlays.value.single.params['points'] as List).length, 3);

    await a.request('overlay.update', {'id': id, 'params': moved});
    final r = await a.request('scene.undo');
    expect(r['result']['label'], 'Guide changed');
    expect(
      (scene().current.overlays.single.params['points'] as List).first,
      isNot(pt(0.4, 0.1)),
    );
  });

  test('restore drops an invalid saved measure guide and keeps valid', () {
    final cleaned = SceneModule.cleanOverlays([
      const OverlaySpec(
        id: 'ok',
        kind: 'plumb',
        params: {'orientation': 'vertical', 'pos': 0.5},
      ),
      const OverlaySpec(id: 'bad', kind: 'angle', params: {'points': []}),
    ]);
    expect(cleaned.map((o) => o.id), ['ok']);
  });

  test('angle mode alone swaps to the other mode points on the TV', () async {
    final id = (await add('angle'))['result']['id'];
    var r = await a.request('overlay.update', {
      'id': id,
      'params': {'mode': 'horizontal'},
    });
    expect(r['t'], HubMsg.ok);
    var p = scene().current.overlays.single.params;
    expect(p['mode'], 'horizontal');
    expect((p['points'] as List).length, 2);
    r = await a.request('overlay.update', {
      'id': id,
      'params': {'mode': 'three'},
    });
    expect(r['t'], HubMsg.ok);
    p = scene().current.overlays.single.params;
    expect((p['points'] as List).length, 3);
    // Mode and points together.
    r = await a.request('overlay.update', {
      'id': id,
      'params': {
        'mode': 'horizontal',
        'points': [pt(0.1, 0.9), pt(0.9, 0.1)],
      },
    });
    expect(r['t'], HubMsg.ok);
    p = scene().current.overlays.single.params;
    expect((p['points'] as List).first, pt(0.1, 0.9));
    // A wrong count for the mode is still rejected.
    r = await a.request('overlay.update', {
      'id': id,
      'params': {
        'points': [pt(0, 0), pt(1, 1), pt(1, 0)],
      },
    });
    expect(r['code'], HubErrorCode.invalid);
  });

  test('pins: an update with the points alias replaces the pins', () async {
    final id = (await add('pins', {
      'points': [pt(0.1, 0.1)],
    }))['result']['id'];
    expect((scene().current.overlays.single.params['pins'] as List).length, 1);
    final r = await a.request('overlay.update', {
      'id': id,
      'params': {
        'points': [pt(0.2, 0.2), pt(0.3, 0.3)],
      },
    });
    expect(r['t'], HubMsg.ok);
    final p = scene().current.overlays.single.params;
    expect((p['pins'] as List).length, 2);
    expect(p.containsKey('points'), isFalse);
  });

  test('undo with a live claim shows the committed geometry', () async {
    final id = (await add('angle'))['result']['id'] as String;
    final first = scene().current.overlays.single.params['points'];
    await a.request('overlay.update', {
      'id': id,
      'params': {
        'points': [pt(0.1, 0.1), pt(0.5, 0.5), pt(0.9, 0.1)],
      },
    });
    a.send('overlay.live', {
      'id': id,
      'seq': 1,
      'params': {
        'points': [pt(0.2, 0.2), pt(0.5, 0.5), pt(0.9, 0.1)],
      },
    });
    await settle();
    expect(
      (scene().overlays.value.single.params['points'] as List).first,
      pt(0.2, 0.2),
    );
    final r = await a.request('scene.undo');
    expect(r['t'], HubMsg.ok);
    expect(scene().overlays.value.single.params['points'], first);
  });

  test(
    'a failed redo releases a live drag to the committed geometry',
    () async {
      final id = (await add('angle'))['result']['id'] as String;
      final committed = scene().current.overlays.single.params['points'];
      a.send('overlay.live', {
        'id': id,
        'seq': 1,
        'params': {
          'points': [pt(0.2, 0.2), pt(0.5, 0.5), pt(0.9, 0.1)],
        },
      });
      await settle();
      expect(scene().overlays.value.single.params['points'], isNot(committed));
      final r = await a.request('scene.redo');
      expect(r['code'], HubErrorCode.invalid);
      expect(scene().overlays.value.single.params['points'], committed);
    },
  );
}
