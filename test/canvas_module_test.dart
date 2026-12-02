import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Rect;

import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_phone_harness.dart';

Future<void> settle([int ms = 150]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

/// The fixed canvas on the TV: a 16:9 board that images cannot leave.
void main() {
  late Directory dir;
  late TestHubRig rig;
  late TestPhone a;
  late TestPhone b;

  Scene scene() => rig.scene!.current;
  List<Layer> layers() => scene().layers;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('drawaid_canvas_');
    rig = await TestHubRig.start(imageDir: dir, withScene: true);
    await rig.addImage('img_a'); // 400x300
    await rig.addImage('img_b', w: 200, h: 200);
    await rig.addImage('img_c', w: 100, h: 50);
    a = await rig.onboardPhone('A');
    b = await rig.onboardPhone('B');
    await a.request('image.select', {'imageId': 'img_a'});
  });
  tearDown(() async {
    await rig.dispose();
    await dir.delete(recursive: true);
  });

  test('a single image has no canvas and looks as it always did', () {
    expect(scene().canvas, isNull);
    expect(
      sceneFrame(layers(), scene().canvas),
      const Rect.fromLTWH(0, 0, 400, 300),
    );
  });

  test('the second image fixes a 16:9 canvas around the first', () async {
    final r = await a.request('layer.add', {'imageId': 'img_b'});
    expect(r['t'], HubMsg.ok);
    final canvas = scene().canvas!;
    expect(canvas.width / canvas.height, closeTo(16 / 9, 1e-9));
    expect(canvas.center, const Offset(200, 150));
    expect(canvas.height, closeTo(300, 1e-9));
    // The base image keeps its size and place.
    expect(layers().first.isIdentity, isTrue);
    // The view starts from fit, and everyone is told.
    expect(scene().view, ViewState.fit);
    final ev = await b.expectEvent('scene.layers');
    final data = ev['data'] as Map;
    expect(rectFromJson(data['canvas']), canvas);
    expect(data['v'], isA<Map>());
  });

  test('moving and adding never change the canvas or the view', () async {
    await a.request('layer.add', {'imageId': 'img_b'});
    final canvas = scene().canvas;
    await a.request('view.set', {
      'v': const ViewState(scale: 2, cx: 0.4, cy: 0.5).toJson(),
    });
    final view = scene().view;
    await a.request('layer.set', {'id': 'L2', 'x': 350, 'y': 120});
    await a.request('layer.add', {'imageId': 'img_c'});
    await a.request('layer.set', {'id': 'L3', 'x': 10, 'y': 10});
    expect(scene().canvas, canvas);
    expect(scene().view, view);
  });

  test('dragged far past the edge, the centre stops on the edge', () async {
    await a.request('layer.add', {'imageId': 'img_b'});
    final canvas = scene().canvas!;
    final r = await a.request('layer.set', {
      'id': 'L2',
      'x': 99999,
      'y': -99999,
    });
    expect(r['t'], HubMsg.ok);
    final l = layers()[1];
    expect(l.x, canvas.right);
    expect(l.y, canvas.top);
    expect(centreOnCanvas(l, canvas), isTrue);
  });

  test('along an edge the layer still slides', () async {
    await a.request('layer.add', {'imageId': 'img_b'});
    final canvas = scene().canvas!;
    await a.request('layer.set', {'id': 'L2', 'x': 99999, 'y': 200});
    final l = layers()[1];
    expect(l.x, canvas.right);
    expect(l.y, 200);
  });

  test('live frames are held to the canvas too', () async {
    await a.request('layer.add', {'imageId': 'img_b'});
    final canvas = scene().canvas!;
    a.send('layer.live', {'id': 'L2', 'seq': 1, 'x': 80000, 'y': 80000});
    await settle();
    final live = rig.scene!.layersLive.value[1];
    expect(live.x, canvas.right);
    expect(live.y, canvas.bottom);
    final relayed = b.receivedHistory.where((m) => m['t'] == 'layer.live');
    expect(relayed, isNotEmpty);
    expect(relayed.last['x'], canvas.right);
    expect(relayed.last['y'], canvas.bottom);
  });

  test('picking another image makes a plain single image again', () async {
    await a.request('layer.add', {'imageId': 'img_b'});
    expect(scene().canvas, isNotNull);
    await a.request('image.select', {'imageId': 'img_c'});
    expect(scene().canvas, isNull);
    expect(layers().length, 1);
  });

  test(
    'one image left is a plain image again: no canvas, view refits',
    () async {
      await a.request('layer.add', {'imageId': 'img_b'});
      expect(scene().canvas, isNotNull);
      final r = await a.request('layer.remove', {'id': 'L2'});
      expect(r['t'], HubMsg.ok);
      expect(layers().length, 1);
      expect(scene().canvas, isNull);
      expect(scene().view, ViewState.fit);
      final ev = await b.waitFor(
        (m) =>
            m['t'] == 'event' &&
            m['kind'] == 'scene.layers' &&
            (m['data'] as Map).containsKey('canvas') &&
            (m['data'] as Map)['canvas'] == null,
      );
      expect((ev['data'] as Map)['v'], isA<Map>());
    },
  );

  test('undoing the second image takes the canvas away again', () async {
    await a.request('layer.add', {'imageId': 'img_b'});
    expect(scene().canvas, isNotNull);
    await a.request('scene.undo');
    expect(layers().length, 1);
    expect(scene().canvas, isNull);
    await a.request('scene.redo');
    expect(scene().canvas, isNotNull);
  });

  test('the canvas survives a restart', () async {
    await a.request('layer.add', {'imageId': 'img_b'});
    await a.request('layer.set', {'id': 'L2', 'x': 99999, 'y': 100});
    final saved = scene().canvas;
    final savedLayers = layers();
    await rig.scene!.flush();
    await rig.scene!.restore();
    expect(scene().canvas, saved);
    expect(layers(), savedLayers);
  });

  test('a composite saved before the canvas gets one on restore', () async {
    await a.request('layer.add', {'imageId': 'img_b'});
    // Save it the way an older build did: no canvas in the stored scene.
    final json = scene().toJson()..remove('canvas');
    await rig.db.saveSceneJson(jsonEncode(json), 0);
    await rig.scene!.restore();
    expect(scene().canvas, isNotNull);
    expect(scene().layers.length, 2);
    for (final l in layers()) {
      expect(centreOnCanvas(l, scene().canvas!), isTrue);
    }
  });
}
