import 'dart:io';
import 'dart:math' as math;

import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_phone_harness.dart';

Future<void> settle([int ms = 150]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

/// Guides belong to an image: they move, scale and turn on it, follow it, and
/// leave with it.
void main() {
  group('guide order', reorderTests);
  late Directory dir;
  late TestHubRig rig;
  late TestPhone a;
  late TestPhone b;

  Scene scene() => rig.scene!.current;
  OverlaySpec guide(String id) =>
      scene().overlays.firstWhere((o) => o.id == id);

  Future<String> add(
    String kind, {
    String? layerId,
    Map<String, Object?>? p,
  }) async {
    final r = await a.request('overlay.add', {
      'kind': kind,
      'space': 'image',
      'params': p ?? <String, Object?>{},
      'layerId': ?layerId,
    });
    expect(r['t'], HubMsg.ok, reason: 'add $kind: $r');
    return (r['result'] as Map)['id'] as String;
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('drawaid_guidelayers_');
    rig = await TestHubRig.start(imageDir: dir, withScene: true);
    await rig.addImage('img_a'); // 400x300
    await rig.addImage('img_b', w: 200, h: 200);
    a = await rig.onboardPhone('A');
    b = await rig.onboardPhone('B');
    await a.request('image.select', {'imageId': 'img_a'});
  });
  tearDown(() async {
    await rig.dispose();
    await dir.delete(recursive: true);
  });

  group('owner', () {
    test(
      'a new guide belongs to the first image unless one is named',
      () async {
        final g1 = await add('thirds');
        expect(guide(g1).layerId, 'L1');
        await a.request('layer.add', {'imageId': 'img_b'});
        final g2 = await add('centre', layerId: 'L2');
        expect(guide(g2).layerId, 'L2');
        final g3 = await add('grid');
        expect(guide(g3).layerId, 'L1');
      },
    );

    test('an unknown image is refused', () async {
      final r = await a.request('overlay.add', {
        'kind': 'thirds',
        'space': 'image',
        'params': <String, Object?>{},
        'layerId': 'L9',
      });
      expect(r['t'], HubMsg.err);
      expect(r['code'], HubErrorCode.invalid);
    });

    test('the limit of 12 is per image, not for the whole canvas', () async {
      await a.request('layer.add', {'imageId': 'img_b'});
      for (var i = 0; i < kMaxGuides; i++) {
        await add('thirds', layerId: 'L1');
      }
      final over = await a.request('overlay.add', {
        'kind': 'thirds',
        'space': 'image',
        'params': <String, Object?>{},
        'layerId': 'L1',
      });
      expect(over['msg'], 'Too many guides');
      // The other image still has all twelve.
      for (var i = 0; i < kMaxGuides; i++) {
        await add('thirds', layerId: 'L2');
      }
      expect(scene().overlays.length, 2 * kMaxGuides);
      // And a restart keeps them all.
      await rig.scene!.flush();
      await rig.scene!.restore();
      expect(scene().overlays.length, 2 * kMaxGuides);
    });
  });

  group('placement', () {
    test(
      'moves, scales and turns a guide: one undo step, all phones told',
      () async {
        final g = await add('thirds');
        final r = await a.request('overlay.place', {
          'id': g,
          'tx': 0.2,
          'ty': -0.1,
          's': 1.5,
          'r': 30,
        });
        expect(r['t'], HubMsg.ok);
        expect(
          guide(g).placement,
          const GuidePlacement(tx: 0.2, ty: -0.1, ts: 1.5, tr: 30),
        );
        final ev = await b.expectEvent('overlay.placed');
        final sent = OverlaySpec.fromJson((ev['data'] as Map)['overlay']);
        expect(sent.placement.ts, 1.5);
        await a.request('scene.undo');
        expect(guide(g).placement, GuidePlacement.identity);
        await a.request('scene.redo');
        expect(guide(g).placement.ts, 1.5);
      },
    );

    test('numbers are held to sane limits and bad ones refused', () async {
      final g = await add('thirds');
      await a.request('overlay.place', {'id': g, 's': 9999, 'tx': -500});
      expect(guide(g).placement.ts, GuidePlacement.maxScale);
      expect(guide(g).placement.tx, -10);
      final bad = await a.request('overlay.place', {'id': g, 's': 'big'});
      expect(bad['t'], HubMsg.err);
      expect(bad['code'], HubErrorCode.invalid);
      final bad2 = await a.request('overlay.place', {'id': g, 'locked': 3});
      expect(bad2['t'], HubMsg.err);
    });

    test('lock and hide are saved with the guide', () async {
      final g = await add('thirds');
      await a.request('overlay.place', {'id': g, 'locked': true});
      await a.request('overlay.place', {'id': g, 'visible': false});
      expect(guide(g).locked, isTrue);
      expect(guide(g).visible, isFalse);
      await rig.scene!.flush();
      await rig.scene!.restore();
      expect(guide(g).locked, isTrue);
      expect(guide(g).visible, isFalse);
    });

    test('editing a guide keeps where it was put', () async {
      final g = await add('grid', p: {'cols': 4, 'rows': 4});
      await a.request('overlay.place', {'id': g, 'tx': 0.3});
      await a.request('overlay.update', {
        'id': g,
        'params': {'cols': 6},
      });
      expect(guide(g).placement.tx, 0.3);
      expect(guide(g).params['cols'], 6);
    });

    test('a guide that was not changed is not a history step', () async {
      final g = await add('thirds');
      final before = rig.scene!.current.rev;
      await a.request('overlay.place', {'id': g, 'tx': 0});
      expect(rig.scene!.current.rev, before);
    });
  });

  group('measuring tools keep their readings true', () {
    double length(OverlaySpec o) {
      final size = guideLocalSize(scene(), o);
      final seg = (o.params['segments'] as List).first as Map;
      final dx = ((seg['x2'] as num) - (seg['x1'] as num)) * size.width;
      final dy = ((seg['y2'] as num) - (seg['y1'] as num)) * size.height;
      return math.sqrt(dx * dx + dy * dy);
    }

    test('a ruler carries a move and a scale into its points', () async {
      final g = await add(
        'ruler',
        p: {
          'segments': [
            {'x1': 0.2, 'y1': 0.5, 'x2': 0.6, 'y2': 0.5},
          ],
        },
      );
      final before = length(guide(g));
      await a.request('overlay.place', {'id': g, 'tx': 0.1, 's': 2});
      final o = guide(g);
      expect(o.placement, GuidePlacement.identity, reason: 'baked into points');
      expect(length(o), closeTo(before * 2, 1e-6));
      // About the middle of the picture: 0.2 -> 0.5 - (0.3 * 2) + 0.1 = 0.0.
      final seg = (o.params['segments'] as List).first as Map;
      expect(seg['x1'] as num, closeTo(0.0, 1e-9));
      expect(seg['x2'] as num, closeTo(0.8, 1e-9));
    });

    test('an angle turned keeps its reading', () async {
      final g = await add(
        'angle',
        p: {
          'points': [
            {'x': 0.7, 'y': 0.5},
            {'x': 0.5, 'y': 0.5},
            {'x': 0.5, 'y': 0.2},
          ],
        },
      );
      final size = guideLocalSize(scene(), guide(g));
      double degrees(OverlaySpec o) {
        final pts = [
          for (final p in (o.params['points'] as List))
            Offset(
              ((p as Map)['x'] as num).toDouble() * size.width,
              (p['y'] as num).toDouble() * size.height,
            ),
        ];
        final v1 = pts[0] - pts[1];
        final v2 = pts[2] - pts[1];
        final cos =
            (v1.dx * v2.dx + v1.dy * v2.dy) / (v1.distance * v2.distance);
        return math.acos(cos.clamp(-1.0, 1.0)) * 180 / math.pi;
      }

      final before = degrees(guide(g));
      await a.request('overlay.place', {'id': g, 'r': 37});
      expect(guide(g).placement, GuidePlacement.identity);
      expect(degrees(guide(g)), closeTo(before, 1e-6));
    });

    test('other kinds keep their placement as placement', () async {
      final g = await add('thirds');
      await a.request('overlay.place', {'id': g, 's': 2});
      expect(guide(g).placement.ts, 2);
    });
  });

  group('live placement', () {
    test(
      'is relayed to the others and shown on the TV, then released',
      () async {
        final g = await add('thirds');
        a.send('overlay.xlive', {'id': g, 'seq': 1, 'tx': 0.4, 's': 1.2});
        await settle();
        expect(rig.scene!.overlays.value.single.placement.tx, 0.4);
        expect(scene().overlays.single.placement, GuidePlacement.identity);
        final seen = b.receivedHistory.where((m) => m['t'] == 'overlay.xlive');
        expect(seen, isNotEmpty);
        expect((seen.last['xf'] as Map)['tx'], 0.4);
      },
    );

    test('a locked guide does not move live', () async {
      final g = await add('thirds');
      await a.request('overlay.place', {'id': g, 'locked': true});
      a.send('overlay.xlive', {'id': g, 'seq': 1, 'tx': 0.4});
      await settle();
      expect(rig.scene!.overlays.value.single.placement.tx, 0);
    });
  });

  group('a guide goes with its image', () {
    test('removing an image removes its guides and keeps the others', () async {
      await a.request('layer.add', {'imageId': 'img_b'});
      final keep = await add('thirds', layerId: 'L1');
      final lose = await add('centre', layerId: 'L2');
      final r = await a.request('layer.remove', {'id': 'L2'});
      expect(r['t'], HubMsg.ok);
      expect(scene().overlays.map((o) => o.id), [keep]);
      expect(scene().overlays.any((o) => o.id == lose), isFalse);
      final ev = await b.waitFor(
        (m) =>
            m['t'] == 'event' &&
            m['kind'] == 'scene.layers' &&
            (m['data'] as Map).containsKey('overlays'),
      );
      expect(((ev['data'] as Map)['overlays'] as List).length, 1);
      // One undo brings the image and its guide back together.
      await a.request('scene.undo');
      expect(scene().layers.length, 2);
      expect(scene().overlays.map((o) => o.id).toSet(), {keep, lose});
    });

    test('guides stay with their image when the order changes', () async {
      await a.request('layer.add', {'imageId': 'img_b'});
      final g = await add('thirds', layerId: 'L1');
      await a.request('layer.reorder', {'id': 'L1', 'to': 1});
      expect(scene().layers.first.id, 'L2');
      expect(guide(g).layerId, 'L1');
      expect(scene().overlays.length, 1);
    });

    test('deleting an image from the library takes its guides too', () async {
      await a.request('layer.add', {'imageId': 'img_b'});
      final keep = await add('thirds', layerId: 'L1');
      await add('centre', layerId: 'L2');
      await rig.scene!.clearImage('img_b');
      expect(scene().layers.length, 1);
      expect(scene().overlays.map((o) => o.id), [keep]);
    });
  });
}

/// Reordering guides within their image.
void reorderTests() {
  late Directory dir;
  late TestHubRig rig;
  late TestPhone a;
  late TestPhone b;
  Scene scene() => rig.scene!.current;
  OverlaySpec guide(String id) =>
      scene().overlays.firstWhere((o) => o.id == id);

  Future<String> add(String kind, String layerId) async {
    final r = await a.request('overlay.add', {
      'kind': kind,
      'space': 'image',
      'params': <String, Object?>{},
      'layerId': layerId,
    });
    return (r['result'] as Map)['id'] as String;
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('drawaid_guideorder_');
    rig = await TestHubRig.start(imageDir: dir, withScene: true);
    await rig.addImage('img_a');
    await rig.addImage('img_b', w: 200, h: 200);
    a = await rig.onboardPhone('A');
    b = await rig.onboardPhone('B');
    await a.request('image.select', {'imageId': 'img_a'});
    await a.request('layer.add', {'imageId': 'img_b'});
  });
  tearDown(() async {
    await rig.dispose();
    await dir.delete(recursive: true);
  });

  test(
    'a guide moves within its image; other images keep their places',
    () async {
      final a1 = await add('thirds', 'L1');
      final b1 = await add('centre', 'L2');
      final a2 = await add('grid', 'L1');
      final a3 = await add('diagonals', 'L1');
      expect(scene().overlays.map((o) => o.id), [a1, b1, a2, a3]);
      final r = await a.request('overlay.reorder', {'id': a3, 'to': 0});
      expect(r['t'], HubMsg.ok);
      // Image 1's guides read a3, a1, a2 but image 2's guide stays in slot 1.
      expect(scene().overlays.map((o) => o.id), [a3, b1, a1, a2]);
      final ev = await b.expectEvent('overlay.reordered');
      expect(((ev['data'] as Map)['overlays'] as List).length, 4);
    },
  );

  test('a bad position is refused; the same place is not a step', () async {
    final a1 = await add('thirds', 'L1');
    await add('grid', 'L1');
    expect(
      (await a.request('overlay.reorder', {'id': a1, 'to': 5}))['t'],
      HubMsg.err,
    );
    expect(
      (await a.request('overlay.reorder', {'id': a1, 'to': -1}))['t'],
      HubMsg.err,
    );
    final rev = scene().rev;
    await a.request('overlay.reorder', {'id': a1, 'to': 0});
    expect(scene().rev, rev);
  });

  test('it is one undo step', () async {
    final a1 = await add('thirds', 'L1');
    final a2 = await add('grid', 'L1');
    await a.request('overlay.reorder', {'id': a2, 'to': 0});
    expect(scene().overlays.first.id, a2);
    await a.request('scene.undo');
    expect(scene().overlays.first.id, a1);
  });

  test(
    'stack.set puts a guide between images and an image past a guide',
    () async {
      final a1 = await add('thirds', 'L1');
      final b1 = await add('centre', 'L2');
      // Back first: L1, a1 under L2, L2, then b1 on top.
      var r = await a.request('stack.set', {
        'order': ['L1', a1, 'L2', b1],
      });
      expect(r['t'], HubMsg.ok);
      expect(guide(a1).under, 'L2');
      expect(guide(b1).under, isNull);
      // Image 2 goes below image 1: the guide under it follows it down.
      r = await a.request('stack.set', {
        'order': [a1, 'L2', 'L1', b1],
      });
      expect(r['t'], HubMsg.ok);
      expect(scene().layers.map((l) => l.id), ['L2', 'L1']);
      expect(guide(a1).under, 'L2');
      // One undo step.
      await a.request('scene.undo');
      expect(scene().layers.map((l) => l.id), ['L1', 'L2']);
    },
  );

  test('stack.set refuses an order that misses something', () async {
    final a1 = await add('thirds', 'L1');
    expect(
      (await a.request('stack.set', {
        'order': ['L1', a1],
      }))['t'],
      HubMsg.err,
    );
    expect((await a.request('stack.set', {'order': 'x'}))['t'], HubMsg.err);
  });

  test('removing the image a guide sits under puts it back on top', () async {
    final b1 = await add('centre', 'L2');
    final a1 = await add('thirds', 'L1');
    await a.request('stack.set', {
      'order': ['L1', a1, 'L2', b1],
    });
    expect(guide(a1).under, 'L2');
    await a.request('layer.remove', {'id': 'L2'});
    // b1 left with its image; a1 is on top of the one image left.
    expect(scene().overlays.map((o) => o.id), [a1]);
    expect(guide(a1).under, isNull);
  });
}
