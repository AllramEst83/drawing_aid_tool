import 'dart:async';
import 'dart:ui' as ui;

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/phone/scene/scene_preview.dart';
import 'package:drawing_aid_tool/phone/tools/layers_section.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

Layer _layer(String id, String image, int w, int h) =>
    Layer.fit(id, image, w, h);

/// The fixed canvas on the phone: events, the drag limit and Bring inside.
void main() {
  const board = ui.Rect.fromLTWH(0, 0, 640, 360);
  late List<Map<String, Object?>> sent;
  late List<Map<String, Object?>> requests;
  late PhoneAppController c;

  Scene composite() => Scene(
    layers: [
      _layer('L1', 'a', 400, 300),
      _layer('L2', 'b', 200, 200).copyWith(x: 100, y: 100, scale: 0.5),
    ],
    canvas: board,
    rev: 3,
  );

  setUp(() {
    sent = [];
    requests = [];
    final client = HubClient(
      tokenStore: MemoryHubTokenStore(),
      clientName: 'UI',
      scanner: _NoScan(),
    );
    c = PhoneAppController(
      client: client,
      sendFrame: (type, fields) => sent.add({'t': type, ...fields}),
      sendRequest: (type, args) async {
        requests.add({'t': type, ...args});
        return {'id': 'L3'};
      },
    );
    c.scene = composite();
    addTearDown(() async {
      c.dispose();
      await client.dispose();
    });
  });

  group('events', () {
    test('scene.layers carries the canvas and a fresh view', () {
      c.scene = Scene(layers: [_layer('L1', 'a', 400, 300)]);
      c.view.value = const ViewState(scale: 2, cx: 0.3, cy: 0.3);
      c.debugHandleEvent({
        't': 'event',
        'module': 'scene',
        'kind': 'scene.layers',
        'data': {
          'layers': [
            _layer('L1', 'a', 400, 300).toJson(),
            _layer('L2', 'b', 200, 200).toJson(),
          ],
          'canvas': rectToJson(board),
          'v': ViewState.fit.toJson(),
          'rev': 4,
        },
      });
      expect(c.scene.canvas, board);
      expect(c.view.value, ViewState.fit);
    });

    test('a later scene.layers without a canvas keeps the one we have', () {
      c.debugHandleEvent({
        't': 'event',
        'module': 'scene',
        'kind': 'scene.layers',
        'data': {
          'layers': [
            _layer('L1', 'a', 400, 300).toJson(),
            _layer('L2', 'b', 200, 200).toJson(),
          ],
          'rev': 5,
        },
      });
      expect(c.scene.canvas, board);
    });

    test('scene.layers with a null canvas says the board is gone', () {
      c.debugHandleEvent({
        't': 'event',
        'module': 'scene',
        'kind': 'scene.layers',
        'data': {
          'layers': [_layer('L1', 'a', 400, 300).toJson()],
          'canvas': null,
          'v': ViewState.fit.toJson(),
          'rev': 7,
        },
      });
      expect(c.scene.canvas, isNull);
      expect(c.scene.layers.length, 1);
    });

    test('scene.image drops the canvas', () {
      c.debugHandleEvent({
        't': 'event',
        'module': 'scene',
        'kind': 'scene.image',
        'data': {
          'imageId': 'z',
          'layers': [_layer('L1', 'z', 10, 10).toJson()],
          'v': ViewState.fit.toJson(),
          'rev': 6,
        },
      });
      expect(c.scene.canvas, isNull);
    });

    test('a snapshot with a canvas is kept', () {
      final s = Scene.fromJson(composite().toJson());
      expect(s.canvas, board);
    });
  });

  group('bring inside', () {
    test('a layer on the canvas does not hang over', () {
      expect(c.layerHangsOver('L1'), isFalse);
      expect(c.layerHangsOver('L2'), isFalse);
    });

    test(
      'half off the edge hangs over; bring inside sets x, y and scale',
      () async {
        c.scene = Scene(
          layers: [
            _layer('L1', 'a', 400, 300),
            _layer('L2', 'b', 200, 200).copyWith(x: 640, y: 100, scale: 0.5),
          ],
          canvas: board,
          rev: 4,
        );
        expect(c.layerHangsOver('L2'), isTrue);
        expect(await c.bringLayerInside('L2'), isNull);
        final set = requests.lastWhere((r) => r['t'] == 'layer.set');
        expect(set['id'], 'L2');
        expect(set['x'], 590); // 100 wide: right edge on 640
        expect(set['y'], 100);
        expect(set['scale'], 0.5);
      },
    );

    test('a layer bigger than the canvas is shrunk to fit it', () async {
      c.scene = Scene(
        layers: [
          _layer('L1', 'a', 400, 300),
          _layer('L2', 'b', 200, 200).copyWith(x: 300, y: 180, scale: 4),
        ],
        canvas: board,
        rev: 4,
      );
      await c.bringLayerInside('L2');
      final set = requests.lastWhere((r) => r['t'] == 'layer.set');
      expect(set['scale'] as double, closeTo(1.8, 1e-9)); // 360 / 200
    });

    test('with no canvas there is nothing to do', () async {
      c.scene = Scene(layers: [_layer('L1', 'a', 400, 300)]);
      expect(c.layerHangsOver('L1'), isFalse);
      expect(await c.bringLayerInside('L1'), isNull);
      expect(requests, isEmpty);
    });
  });

  group('preview', () {
    late ui.Image imgA;
    late ui.Image imgB;

    Future<void> pumpPreview(WidgetTester t) async {
      imgA = (await t.runAsync(() => createTestImage(width: 40, height: 30)))!;
      imgB = (await t.runAsync(() => createTestImage(width: 20, height: 20)))!;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 320,
                child: ScenePreview(
                  controller: c,
                  loader: (id) async => id == 'a' ? imgA : imgB,
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      await t.pump();
      await t.pump();
    }

    Offset origin(WidgetTester t) =>
        t.getTopLeft(find.byKey(const ValueKey('scene-preview')));

    // The preview is 320 x 180 and the canvas 640 x 360: scale 0.5, no bars.
    Offset toScreen(Offset canvas) => canvas * 0.5;

    testWidgets('the canvas fills the preview', (t) async {
      await pumpPreview(t);
      final size = t.getSize(find.byKey(const ValueKey('scene-preview')));
      expect(size.width / size.height, closeTo(16 / 9, 0.01));
    });

    testWidgets('dragging far past the edge stops with the centre on it', (
      t,
    ) async {
      await pumpPreview(t);
      final o = origin(t);
      c.selectedLayer.value = 'L2';
      requests.clear();
      final g = await t.startGesture(o + toScreen(const Offset(100, 100)));
      // 3000 screen px to the right and 3000 up: far outside any screen.
      await g.moveBy(const Offset(1500, -1500));
      await t.pump(const Duration(milliseconds: 20));
      await g.moveBy(const Offset(1500, -1500));
      await t.pump(const Duration(milliseconds: 20));
      // Nothing was sent outside the board while dragging.
      for (final f in sent.where((f) => f['t'] == 'layer.live')) {
        expect(f['x'] as double, lessThanOrEqualTo(640));
        expect(f['y'] as double, greaterThanOrEqualTo(0));
      }
      await g.up();
      await t.pump();
      final set = requests.lastWhere((r) => r['t'] == 'layer.set');
      expect(set['x'], 640);
      expect(set['y'], 0);
    });

    testWidgets('after hanging over, a drag from anywhere brings it back', (
      t,
    ) async {
      c.scene = Scene(
        layers: [
          _layer('L1', 'a', 400, 300),
          _layer('L2', 'b', 200, 200).copyWith(x: 640, y: 0, scale: 0.5),
        ],
        canvas: board,
        rev: 4,
      );
      await pumpPreview(t);
      final o = origin(t);
      c.selectedLayer.value = 'L2';
      requests.clear();
      // The finger starts on empty canvas, far from the layer.
      final g = await t.startGesture(o + toScreen(const Offset(200, 300)));
      await g.moveBy(const Offset(-60, 60));
      await t.pump(const Duration(milliseconds: 20));
      await g.moveBy(const Offset(-60, 60));
      await t.pump(const Duration(milliseconds: 20));
      await g.up();
      await t.pump();
      final set = requests.lastWhere((r) => r['t'] == 'layer.set');
      expect(set['x'] as double, closeTo(640 - 240, 1));
      expect(set['y'] as double, closeTo(240, 1));
    });

    testWidgets('a handle of a guide on the small image is read in its frame', (
      t,
    ) async {
      c.scene = c.scene.copyWith(
        overlays: [
          const OverlaySpec(
            id: 'g',
            kind: 'custom_lines',
            layerId: 'L2',
            params: {
              'lines': [
                {'x1': 0.0, 'y1': 0.5, 'x2': 1.0, 'y2': 0.5},
              ],
            },
          ),
        ],
      );
      c.liveOverlays.value = c.scene.overlays;
      await pumpPreview(t);
      c.startEditingGuide('g');
      final o = origin(t);
      requests.clear();
      // Image 2 covers canvas 50..150, so screen 25..75; the line's left end
      // is its left edge, halfway down: screen (25, 50).
      final g = await t.startGesture(o + toScreen(const Offset(50, 100)));
      // Drag it to the right edge of that image (50 screen px wide).
      await g.moveBy(const Offset(50, 0));
      await t.pump(const Duration(milliseconds: 20));
      await g.up();
      await t.pump();
      final update = requests.lastWhere((r) => r['t'] == 'overlay.update');
      final line = ((update['params'] as Map)['lines'] as List).first as Map;
      expect(line['x1'] as double, closeTo(1.0, 0.05));
      expect(line['y1'] as double, closeTo(0.5, 0.05));
    });

    testWidgets('the layer row offers Bring inside only when it hangs over', (
      t,
    ) async {
      c.scene = Scene(
        layers: [
          _layer('L1', 'a', 400, 300),
          _layer('L2', 'b', 200, 200).copyWith(x: 640, y: 100, scale: 0.5),
        ],
        canvas: board,
        rev: 4,
      );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: LayersSection(controller: c, online: true),
            ),
          ),
        ),
      );
      await t.pump();
      final l2 = find.byKey(const ValueKey('layer-inside-L2'));
      final l1 = find.byKey(const ValueKey('layer-inside-L1'));
      expect(t.widget<IconButton>(l2).onPressed, isNotNull);
      expect(t.widget<IconButton>(l1).onPressed, isNull);
      await t.tap(l2);
      await t.pump();
      expect(requests.where((r) => r['t'] == 'layer.set'), isNotEmpty);
    });
  });
}
