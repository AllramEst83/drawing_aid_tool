import 'dart:io';
import 'dart:ui' show Rect;

import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_phone_harness.dart';

Future<void> settle([int ms = 150]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

List<Map<String, dynamic>> liveFrames(TestPhone p) =>
    p.receivedHistory.where((m) => m['t'] == 'layer.live').toList();

void main() {
  late Directory dir;
  late TestHubRig rig;
  late TestPhone a;
  late TestPhone b;

  List<Layer> layers() => rig.scene!.current.layers;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('drawaid_layers_');
    rig = await TestHubRig.start(imageDir: dir, withScene: true);
    await rig.addImage('img_a'); // 400x300
    await rig.addImage('img_b', w: 200, h: 200);
    await rig.addImage('img_c', w: 100, h: 50);
    a = await rig.onboardPhone('A');
    b = await rig.onboardPhone('B');
  });
  tearDown(() async {
    await rig.dispose();
    await dir.delete(recursive: true);
  });

  test('select makes one sized base layer, imageId stays the base', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    expect(layers().length, 1);
    final l = layers().single;
    expect((l.id, l.imageId, l.iw, l.ih), ('L1', 'img_a', 400, 300));
    expect(l.isIdentity, isTrue);
    expect(rig.scene!.current.imageId, 'img_a');
    expect(compositeFrame(layers()), const Rect.fromLTWH(0, 0, 400, 300));
  });

  test(
    'add: event to all, fitted in half the frame, inside the frame',
    () async {
      await a.request('image.select', {'imageId': 'img_a'});
      final r = await a.request('layer.add', {'imageId': 'img_b'});
      expect(r['t'], HubMsg.ok);
      expect((r['result'] as Map)['id'], 'L2');
      final ev = await b.expectEvent('scene.layers');
      expect(((ev['data'] as Map)['layers'] as List).length, 2);
      expect(layers().map((l) => l.id), ['L1', 'L2']);
      final added = layers()[1];
      expect(added.scale, closeTo(0.75, 1e-9)); // 150 / 200
      final frame = compositeFrame(layers())!;
      expect(frame, const Rect.fromLTWH(0, 0, 400, 300)); // unchanged
      expect(frame.inflate(1e-6).contains(layerBounds(added).topLeft), isTrue);
      expect(
        frame.inflate(1e-6).contains(layerBounds(added).bottomRight),
        isTrue,
      );
      expect(rig.scene!.current.imageId, 'img_a');
    },
  );

  test('add on an empty canvas shows the image as the base layer', () async {
    final r = await a.request('layer.add', {'imageId': 'img_b'});
    expect(r['t'], HubMsg.ok);
    expect(layers().single.imageId, 'img_b');
  });

  test('a 7th layer is refused with a message', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    for (var i = 0; i < 5; i++) {
      final r = await a.request('layer.add', {'imageId': 'img_b'});
      expect(r['t'], HubMsg.ok);
    }
    expect(layers().length, kMaxLayers);
    final r = await a.request('layer.add', {'imageId': 'img_c'});
    expect(r['code'], HubErrorCode.conflict);
    expect(r['msg'], contains('6'));
    expect(layers().length, kMaxLayers);
  });

  test('add of an unknown or deleted image is not_found', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    expect(
      (await a.request('layer.add', {'imageId': 'nope'}))['code'],
      HubErrorCode.notFound,
    );
    expect(
      (await a.request('layer.add', {'imageId': ''}))['code'],
      HubErrorCode.invalid,
    );
  });

  test('set: validated, one undo step, others untouched', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    await a.request('layer.add', {'imageId': 'img_b'});
    final before = layers();
    final r = await a.request('layer.set', {
      'id': 'L2',
      'x': 100,
      'y': 120,
      'scale': 0.5,
      'rot': 30,
      'flipH': true,
      'crop': {'x': 0, 'y': 0, 'w': 0.5, 'h': 0.5},
    });
    expect(r['t'], HubMsg.ok);
    final l2 = layers()[1];
    expect((l2.x, l2.y, l2.scale, l2.rot, l2.flipH), (100, 120, 0.5, 30, true));
    expect(l2.crop.w, 0.5);
    expect(layers()[0], before[0]);
    final undo = await a.request('scene.undo', {});
    expect(undo['t'], HubMsg.ok);
    expect(layers(), before);
  });

  test('set rejects bad values and unknown layers, changing nothing', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    await a.request('layer.add', {'imageId': 'img_b'});
    final before = layers();
    for (final bad in <Map<String, Object?>>[
      {'id': 'L2', 'scale': 0},
      {'id': 'L2', 'scale': 1000},
      {'id': 'L2', 'x': 'left'},
      {'id': 'L2', 'x': 1e9},
      {'id': 'L2', 'flipH': 1},
      {'id': 'L2', 'visible': 'yes'},
      {
        'id': 'L2',
        'crop': {'x': 0, 'y': 0, 'w': 0.01, 'h': 1},
      },
      {'id': 'L2', 'crop': 3},
    ]) {
      expect(
        (await a.request('layer.set', bad))['code'],
        HubErrorCode.invalid,
        reason: '$bad',
      );
    }
    expect(
      (await a.request('layer.set', {'id': 'L9', 'x': 1}))['code'],
      HubErrorCode.notFound,
    );
    expect(layers(), before);
  });

  test('hide and show a layer is a step; reorder moves it', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    await a.request('layer.add', {'imageId': 'img_b'});
    await a.request('layer.add', {'imageId': 'img_c'});
    await a.request('layer.set', {'id': 'L2', 'visible': false});
    expect(layers()[1].visible, isFalse);
    await a.request('layer.reorder', {'id': 'L3', 'to': 0});
    expect(layers().map((l) => l.id), ['L3', 'L1', 'L2']);
    // The base image is the back layer now.
    expect(rig.scene!.current.imageId, 'img_c');
    expect(
      (await a.request('layer.reorder', {'id': 'L3', 'to': 9}))['code'],
      HubErrorCode.invalid,
    );
    await a.request('scene.undo', {});
    expect(layers().map((l) => l.id), ['L1', 'L2', 'L3']);
  });

  test('remove drops a layer, never the last one', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    await a.request('layer.add', {'imageId': 'img_b'});
    expect((await a.request('layer.remove', {'id': 'L2'}))['t'], HubMsg.ok);
    expect(layers().length, 1);
    expect(
      (await a.request('layer.remove', {'id': 'L1'}))['code'],
      HubErrorCode.invalid,
    );
    expect(layers().length, 1);
  });

  test('live frames: relayed in order to the other phone, TV follows, no DB '
      'writes, then set commits', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    await a.request('layer.add', {'imageId': 'img_b'});
    await settle();
    final writes = rig.counter.writes;
    for (var i = 1; i <= 200; i++) {
      a.send('layer.live', {'id': 'L2', 'seq': i, 'x': 10.0 + i, 'y': 50});
    }
    await b.waitFor((m) => m['t'] == 'layer.live' && m['seq'] == 200);
    expect(
      [for (final m in liveFrames(b)) m['seq']],
      [for (var i = 1; i <= 200; i++) i],
    );
    expect(liveFrames(a), isEmpty);
    expect(rig.counter.writes, writes);
    expect(rig.scene!.layersLive.value[1].x, 210);
    // Not committed yet.
    expect(rig.scene!.current.layers[1].x, isNot(210));
    await a.request('layer.set', {'id': 'L2', 'x': 210, 'y': 50});
    expect(rig.scene!.current.layers[1].x, 210);
    expect(rig.scene!.layersLive.value[1].x, 210);
  });

  test('live: stale seq and malformed frames are dropped silently', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    await a.request('layer.add', {'imageId': 'img_b'});
    a.send('layer.live', {'id': 'L2', 'seq': 5, 'x': 1});
    a.send('layer.live', {'id': 'L2', 'seq': 5, 'x': 2});
    a.send('layer.live', {'id': 'L2', 'seq': 4, 'x': 3});
    a.send('layer.live', {'id': 'L2', 'seq': 'x', 'x': 4});
    a.send('layer.live', {'id': 'L9', 'seq': 7, 'x': 5});
    a.send('layer.live', {'id': 'L2', 'seq': 8, 'scale': -3});
    a.send('layer.live', {'id': 'L2', 'seq': 9, 'x': 6});
    await b.waitFor((m) => m['t'] == 'layer.live' && m['seq'] == 9);
    expect([for (final m in liveFrames(b)) m['seq']], [5, 9]);
    expect(a.closed, isFalse);
  });

  test('live: another phone is held off within the claim window', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    await a.request('layer.add', {'imageId': 'img_b'});
    a.send('layer.live', {'id': 'L2', 'seq': 1, 'x': 11});
    b.send('layer.live', {'id': 'L2', 'seq': 1, 'x': 99});
    await settle();
    expect(rig.scene!.layersLive.value[1].x, 11);
    rig.clock.advance(const Duration(milliseconds: 350));
    b.send('layer.live', {'id': 'L2', 'seq': 2, 'x': 55});
    await settle();
    expect(rig.scene!.layersLive.value[1].x, 55);
  });

  test('a dragged layer with no closing set snaps back', () async {
    await rig.dispose();
    await dir.delete(recursive: true);
    dir = await Directory.systemTemp.createTemp('drawaid_layers_');
    rig = await TestHubRig.start(
      imageDir: dir,
      withScene: true,
      liveGuideTimeout: const Duration(milliseconds: 100),
    );
    await rig.addImage('img_a');
    await rig.addImage('img_b', w: 200, h: 200);
    a = await rig.onboardPhone('A');
    await a.request('image.select', {'imageId': 'img_a'});
    await a.request('layer.add', {'imageId': 'img_b'});
    final committed = layers()[1].x;
    a.send('layer.live', {'id': 'L2', 'seq': 1, 'x': 7});
    await a.request('layer.reorder', {'id': 'L2', 'to': 1}); // barrier, no-op
    expect(rig.scene!.layersLive.value[1].x, 7);
    rig.clock.advance(const Duration(milliseconds: 200));
    await settle(400);
    expect(rig.scene!.layersLive.value[1].x, committed);
  });

  test('deleting an image removes its layer and keeps the rest', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    await a.request('layer.add', {'imageId': 'img_b'});
    await a.request('layer.add', {'imageId': 'img_c'});
    await rig.scene!.clearImage('img_b');
    expect(layers().map((l) => l.imageId), ['img_a', 'img_c']);
    expect(rig.scene!.current.imageId, 'img_a');
    // Deleting the base promotes the next layer.
    await rig.scene!.clearImage('img_a');
    expect(rig.scene!.current.imageId, 'img_c');
    // Deleting the last one empties the canvas.
    await rig.scene!.clearImage('img_c');
    expect(layers(), isEmpty);
    expect(rig.scene!.current.imageId, isNull);
  });

  test('named scenes keep layers; a missing image stays as a layer', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    await a.request('layer.add', {'imageId': 'img_b'});
    await a.request('layer.set', {'id': 'L2', 'x': 120, 'rot': 20});
    final saved = layers();
    final r = await a.request('scene.save', {'name': 'Composite'});
    final sceneId = (r['result'] as Map)['id'] as String;
    await a.request('image.select', {'imageId': 'img_c'});
    expect(layers().length, 1);
    final load = await a.request('scene.load', {'id': sceneId});
    expect(load['t'], HubMsg.ok);
    expect(layers(), saved);
    final list = await a.request('scene.list', {});
    final item = ((list['result'] as Map)['scenes'] as List).single as Map;
    expect(item['layers'], 2);
    expect(item['missing'], isFalse);
    // Delete img_b from the library side and load again: the layer stays.
    await a.request('image.select', {'imageId': 'img_c'});
    await rig.imageStore!.fileFor('img_b', 'full').delete();
    final list2 = await a.request('scene.list', {});
    expect(
      (((list2['result'] as Map)['scenes'] as List).single as Map)['missing'],
      isTrue,
    );
    final load2 = await a.request('scene.load', {'id': sceneId});
    expect(load2['t'], HubMsg.ok);
    expect(layers().length, 2);
  });

  test('the composite survives a restart', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    await a.request('layer.add', {'imageId': 'img_b'});
    await a.request('layer.set', {'id': 'L2', 'x': 150, 'scale': 0.4});
    final saved = layers();
    await rig.scene!.flush();
    await rig.scene!.restore();
    expect(layers(), saved);
  });
}
