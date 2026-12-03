import 'dart:io';

import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_phone_harness.dart';

/// Each image has its own set of guides and values, saved on the TV as they
/// are edited. Lock mode, library picks and timer poses play them back.
void main() {
  late Directory dir;
  late TestHubRig rig;
  late TestPhone a;
  late TestPhone b;

  Scene scene() => rig.scene!.current;

  Future<void> show(String id) async {
    final r = await a.request('image.select', {'imageId': id});
    expect(r['t'], HubMsg.ok, reason: 'select $id');
  }

  Future<void> grid(String kind) async {
    final r = await a.request('overlay.add', {
      'kind': kind,
      'space': 'image',
      'params': <String, Object?>{},
    });
    expect(r['t'], HubMsg.ok, reason: 'add $kind');
  }

  Future<void> values({bool grey = false, double? contrast}) async {
    final r = await a.request('filters.set', {
      if (grey) 'greyscale': true,
      'contrast': ?contrast,
    });
    expect(r['t'], HubMsg.ok, reason: 'filters');
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('drawaid_setups_');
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

  test(
    'the lock-mode walk: each image shows its own guides and values',
    () async {
      // Prepare image 1 and 2 differently; leave 3 alone.
      await show('img_a');
      await grid('thirds');
      await values(grey: true);
      await show('img_b');
      await grid('golden_spiral');
      await values(contrast: 1.8);
      await show('img_c');

      // Step forward through the library, as lock mode does.
      await show('img_a');
      expect(scene().overlays.map((o) => o.kind), ['thirds']);
      expect(scene().filters.greyscale, isTrue);
      expect(scene().filters.contrast, 1.0);

      final s1 = await a.request('scene.step', {'delta': 1});
      expect(s1['t'], HubMsg.ok);
      expect(scene().imageId, 'img_b');
      expect(scene().overlays.map((o) => o.kind), ['golden_spiral']);
      expect(scene().filters.greyscale, isFalse);
      expect(scene().filters.contrast, 1.8);

      await a.request('scene.step', {'delta': 1});
      expect(scene().imageId, 'img_c');
      expect(scene().overlays, isEmpty, reason: 'image 3 was never prepared');
      expect(scene().filters, Filters.off);

      // And back round (wraps to image 1).
      await a.request('scene.step', {'delta': 1});
      expect(scene().imageId, 'img_a');
      expect(scene().overlays.map((o) => o.kind), ['thirds']);
    },
  );

  test('a view, crop and mirror belong to the image too', () async {
    await show('img_a');
    final v = const ViewState(scale: 2.5, cx: 0.3, cy: 0.6, rot: 90);
    // A crop restarts pan and zoom, so the view is set after it.
    await a.request('crop.set', {'x': 0.1, 'y': 0.1, 'w': 0.5, 'h': 0.5});
    await a.request('view.set', {'v': v.toJson()});
    await show('img_b');
    expect(scene().view, ViewState.fit);
    expect(scene().crop, Crop.full);
    await show('img_a');
    expect(scene().view, v);
    expect(scene().crop.w, 0.5);
  });

  test(
    'guides can be added, edited and removed without touching others',
    () async {
      await show('img_a');
      await grid('thirds');
      await show('img_b');
      await grid('centre');
      final id = scene().overlays.single.id;
      await a.request('overlay.remove', {'id': id});
      expect(scene().overlays, isEmpty);
      await show('img_a');
      expect(scene().overlays.map((o) => o.kind), ['thirds']);
      await show('img_b');
      expect(scene().overlays, isEmpty, reason: 'the removal was saved');
    },
  );

  test('background, the timer and Hide all guides are global', () async {
    await show('img_a');
    await grid('thirds');
    await a.request('background.set', {'color': 'white'});
    await a.request('guides.set', {'hidden': true});
    await show('img_b');
    expect(scene().background.color, '#FFFFFF');
    expect(scene().guidesHidden, isTrue);
    await show('img_a');
    expect(scene().background.color, '#FFFFFF');
    expect(scene().guidesHidden, isTrue);
  });

  test('a composition belongs to the image it started from', () async {
    await show('img_a');
    await a.request('layer.add', {'imageId': 'img_b'});
    await grid('thirds');
    expect(scene().layers.length, 2);
    final canvas = scene().canvas;
    expect(canvas, isNotNull);

    await show('img_c');
    expect(scene().layers.length, 1);
    expect(scene().canvas, isNull);

    await show('img_a');
    expect(scene().layers.map((l) => l.imageId), ['img_a', 'img_b']);
    expect(scene().canvas, canvas);
    expect(scene().overlays.map((o) => o.kind), ['thirds']);
  });

  test('an image switch is one undo step that brings the setup back', () async {
    await show('img_a');
    await grid('thirds');
    await values(grey: true);
    await show('img_b');
    expect(scene().overlays, isEmpty);
    final r = await a.request('scene.undo');
    expect(r['t'], HubMsg.ok);
    expect(scene().imageId, 'img_a');
    expect(scene().overlays.map((o) => o.kind), ['thirds']);
    expect(scene().filters.greyscale, isTrue);
    // Redo goes forward to the clean image again.
    await a.request('scene.redo');
    expect(scene().imageId, 'img_b');
    expect(scene().overlays, isEmpty);
  });

  test('setups are saved on the TV and survive a restart', () async {
    await show('img_a');
    await grid('thirds');
    await values(grey: true);
    await show('img_b');
    await grid('diagonals');
    await rig.scene!.flush();
    await rig.scene!.restore();
    // img_b is on screen as left; img_a comes back from the saved setups.
    expect(scene().imageId, 'img_b');
    expect(scene().overlays.map((o) => o.kind), ['diagonals']);
    await show('img_a');
    expect(scene().overlays.map((o) => o.kind), ['thirds']);
    expect(scene().filters.greyscale, isTrue);
  });

  test('deleting an image deletes its setup', () async {
    await show('img_a');
    await grid('thirds');
    await show('img_b');
    await rig.scene!.clearImage('img_a');
    await rig.scene!.flush();
    // A new image with the same id (the library may reuse nothing, but the
    // setup must be gone from the saved set).
    final raw = await rig.db.loadSetupsJson();
    expect(raw == null || !raw.contains('img_a'), isTrue);
  });

  test('phones are told the whole setup with the image', () async {
    await show('img_a');
    await grid('thirds');
    await values(grey: true);
    await show('img_b');
    await show('img_a');
    final ev = await b.waitFor(
      (m) =>
          m['t'] == 'event' &&
          m['kind'] == 'scene.image' &&
          ((m['data'] as Map)['imageId'] == 'img_a') &&
          (m['data'] as Map).containsKey('scene') &&
          (((m['data'] as Map)['scene'] as Map)['overlays'] as List).isNotEmpty,
    );
    final full = Scene.fromJson((ev['data'] as Map)['scene']);
    expect(full.overlays.map((o) => o.kind), ['thirds']);
    expect(full.filters.greyscale, isTrue);
  });

  test(
    'the very first image keeps what was on screen before this feature',
    () async {
      // A scene saved by an older build: guides and values, no setups.
      await show('img_a');
      await grid('thirds');
      await values(grey: true);
      await rig.scene!.flush();
      // Forget every setup, as if they never existed, then switch.
      await rig.db.saveSetupsJson('{}', 0);
      await rig.scene!.restore();
      expect(scene().overlays.map((o) => o.kind), ['thirds']);
      await show('img_b');
      await show('img_a');
      expect(scene().overlays.map((o) => o.kind), ['thirds']);
      expect(scene().filters.greyscale, isTrue);
    },
  );
}
