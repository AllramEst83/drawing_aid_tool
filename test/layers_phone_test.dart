import 'dart:async';
import 'dart:ui' as ui;

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/phone/scene/scene_preview.dart';
import 'package:drawing_aid_tool/phone/tools/layers_section.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

Layer _layer(String id, String image, int w, int h) =>
    Layer.fit(id, image, w, h);

void main() {
  late List<Map<String, Object?>> sent;
  late List<Map<String, Object?>> requests;
  late PhoneAppController c;
  Object? failWith;

  Scene twoLayers() => Scene(
    layers: [
      _layer('L1', 'a', 400, 300),
      _layer('L2', 'b', 200, 200).copyWith(x: 100, y: 100, scale: 0.5),
    ],
    rev: 3,
  );

  setUp(() {
    sent = [];
    requests = [];
    failWith = null;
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
        if (failWith != null) throw failWith!;
        return {'id': 'L3'};
      },
    );
    c.scene = twoLayers();
    addTearDown(() async {
      c.dispose();
      await client.dispose();
    });
  });

  group('controller', () {
    test('scene.layers event replaces layers and resets live layers', () {
      final l3 = _layer('L3', 'c', 100, 100).toJson();
      c.debugHandleEvent({
        't': 'event',
        'module': 'scene',
        'kind': 'scene.layers',
        'data': {
          'layers': [..._layersJson(), l3],
          'rev': 9,
          'by': 'tv',
        },
      });
      expect(c.scene.layers.length, 3);
      expect(c.liveLayers.value.length, 3);
      expect(c.scene.rev, 9);
    });

    test('a malformed scene.layers asks the TV for a resync', () {
      c.debugHandleEvent({
        't': 'event',
        'module': 'scene',
        'kind': 'scene.layers',
        'data': {'layers': 'junk', 'rev': 9},
      });
      expect(c.scene.layers.length, 2);
      expect(sent.any((f) => f['t'] == 'sync'), isTrue);
    });

    test('scene.image carries the layers of the new image', () {
      c.debugHandleEvent({
        't': 'event',
        'module': 'scene',
        'kind': 'scene.image',
        'data': {
          'imageId': 'z',
          'layers': [_layer('L1', 'z', 10, 10).toJson()],
          'v': ViewState.fit.toJson(),
          'rev': 10,
        },
      });
      expect(c.scene.layers.single.imageId, 'z');
      expect(c.liveLayers.value.single.imageId, 'z');
    });

    test('another phone dragging a layer moves it in liveLayers only', () {
      c.debugHandleEvent({
        't': 'layer.live',
        'id': 'L2',
        'x': 222.0,
        'y': 111.0,
        'scale': 0.9,
        'rot': 15.0,
      });
      final live = c.liveLayers.value[1];
      expect((live.x, live.y, live.scale, live.rot), (222, 111, 0.9, 15));
      expect(c.scene.layers[1].x, 100); // not committed
      // The committed layers win again when the TV sends them.
      c.debugHandleEvent({
        't': 'event',
        'module': 'scene',
        'kind': 'scene.layers',
        'data': {'layers': _layersJson(), 'rev': 11},
      });
      expect(c.liveLayers.value[1].x, 100);
    });

    test('addToCanvas sends layer.add, selects the new layer', () async {
      final r = c.addToCanvas('c');
      // The TV answers, then its event adds the layer.
      c.debugHandleEvent({
        't': 'event',
        'module': 'scene',
        'kind': 'scene.layers',
        'data': {
          'layers': [..._layersJson(), _layer('L3', 'c', 10, 10).toJson()],
          'rev': 12,
        },
      });
      expect(await r, isNull);
      expect(requests.single, {'t': 'layer.add', 'imageId': 'c'});
      expect(c.scene.layers.length, 3);
    });

    test('addToCanvas returns the TV message when it is refused', () async {
      failWith = const HubError(
        HubErrorCode.conflict,
        'A composite holds up to 6 images',
      );
      expect(await c.addToCanvas('c'), 'A composite holds up to 6 images');
      failWith = StateError('socket');
      expect(await c.addToCanvas('c'), contains("Couldn't"));
    });

    test('setLayer failure puts the dragged picture back', () async {
      c.liveLayers.value = [
        c.scene.layers[0],
        c.scene.layers[1].copyWith(x: 7),
      ];
      failWith = const HubError(HubErrorCode.invalid, 'Invalid layer');
      expect(await c.setLayer('L2', {'x': 7}), 'Invalid layer');
      expect(c.liveLayers.value[1].x, 100);
    });

    test('sendLayerLive sends a hot frame with a rising seq and shows it', () {
      final l = c.scene.layers[1].copyWith(x: 150);
      c.sendLayerLive(l);
      c.sendLayerLive(l.copyWith(x: 160));
      final frames = sent.where((f) => f['t'] == 'layer.live').toList();
      expect(frames.map((f) => f['seq']), [1, 2]);
      expect(frames.last['x'], 160);
      expect(frames.last['id'], 'L2');
      expect(c.liveLayers.value[1].x, 160);
      expect(c.scene.layers[1].x, 100);
    });

    test('the selection clears when the layer goes or only one is left', () {
      c.selectedLayer.value = 'L2';
      c.scene = c.scene.copyWith(layers: [c.scene.layers[0]]);
      expect(c.selectedLayer.value, isNull);
      c.scene = twoLayers();
      c.selectedLayer.value = 'L2';
      c.scene = c.scene.copyWith(
        layers: [_layer('L1', 'a', 400, 300), _layer('L9', 'x', 10, 10)],
      );
      expect(c.selectedLayer.value, isNull);
    });
  });

  group('layers panel', () {
    Future<void> pumpPanel(WidgetTester t, {bool online = true}) =>
        t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: LayersSection(controller: c, online: online),
              ),
            ),
          ),
        );

    testWidgets('lists layers top first and shows the count', (t) async {
      await pumpPanel(t);
      expect(find.text('On the canvas (2 of 6)'), findsOneWidget);
      final top = t.getTopLeft(find.byKey(const ValueKey('layer-row-L2')));
      final bottom = t.getTopLeft(find.byKey(const ValueKey('layer-row-L1')));
      expect(top.dy, lessThan(bottom.dy));
    });

    testWidgets('hide, mirror, turn and order send layer requests', (t) async {
      await pumpPanel(t);
      await t.tap(find.byKey(const ValueKey('layer-visible-L2')));
      await t.pump();
      expect(requests.last, {'t': 'layer.set', 'id': 'L2', 'visible': false});
      await t.tap(find.byKey(const ValueKey('layer-flip-L2')));
      await t.pump();
      expect(requests.last, {'t': 'layer.set', 'id': 'L2', 'flipH': true});
      await t.tap(find.byKey(const ValueKey('layer-rotate-L2')));
      await t.pump();
      expect(requests.last['rot'], 90);
      // The old arrows are gone: every row has a drag handle instead.
      expect(find.byKey(const ValueKey('layer-up-L2')), findsNothing);
      expect(find.byKey(const ValueKey('layer-down-L2')), findsNothing);
      expect(find.byKey(const ValueKey('layer-handle')), findsNWidgets(2));
      // Drag the top image (L2) below the other one.
      await t.timedDrag(
        find.descendant(
          of: find.byKey(const ValueKey('layer-row-L2')),
          matching: find.byKey(const ValueKey('layer-handle')),
        ),
        const Offset(0, 120),
        const Duration(milliseconds: 400),
      );
      await t.pumpAndSettle();
      expect(requests.last, {'t': 'layer.reorder', 'id': 'L2', 'to': 0});
      await t.tap(find.byKey(const ValueKey('layer-remove-L1')));
      await t.pump();
      expect(requests.last, {'t': 'layer.remove', 'id': 'L1'});
    });

    testWidgets('crop presets send a centred crop of the layer image', (
      t,
    ) async {
      await pumpPanel(t);
      await t.tap(find.byKey(const ValueKey('layer-crop-L1')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('layer-crop-1:1-L1')));
      await t.pump();
      final crop = requests.last['crop']! as Map;
      // 1:1 of a 400x300 image: 0.75 wide, whole height, centred.
      expect(crop['w'], closeTo(0.75, 1e-9));
      expect(crop['h'], 1.0);
      expect(crop['x'], closeTo(0.125, 1e-9));
      await t.tap(find.byKey(const ValueKey('layer-crop-L1')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('layer-crop-Whole image-L1')));
      await t.pump();
      expect(requests.last['crop'], Crop.full.toJson());
    });

    testWidgets('tapping a row selects the layer; again clears it', (t) async {
      await pumpPanel(t);
      // The thumbnail, away from the buttons.
      final tapAt =
          t.getTopLeft(find.byKey(const ValueKey('layer-row-L1'))) +
          const Offset(30, 30);
      await t.tapAt(tapAt);
      await t.pump();
      expect(c.selectedLayer.value, 'L1');
      await t.tapAt(tapAt);
      await t.pump();
      expect(c.selectedLayer.value, isNull);
    });

    testWidgets('at six layers add is off and says why', (t) async {
      c.scene = Scene(
        layers: [for (var i = 1; i <= 6; i++) _layer('L$i', 'i$i', 10, 10)],
      );
      await pumpPanel(t);
      expect(
        t
            .widget<OutlinedButton>(find.byKey(const ValueKey('add-to-canvas')))
            .onPressed,
        isNull,
      );
      expect(find.byKey(const ValueKey('layers-limit')), findsOneWidget);
    });

    testWidgets('offline, every button is off', (t) async {
      await pumpPanel(t, online: false);
      expect(
        t
            .widget<IconButton>(find.byKey(const ValueKey('layer-flip-L1')))
            .onPressed,
        isNull,
      );
    });

    testWidgets('one image alone shows only the add button, no list', (
      t,
    ) async {
      c.scene = Scene(layers: [_layer('L1', 'a', 400, 300)]);
      await pumpPanel(t);
      expect(find.byKey(const ValueKey('add-to-canvas')), findsOneWidget);
      expect(find.byKey(const ValueKey('layer-row-L1')), findsNothing);
    });

    testWidgets('two images: the bottom one can be removed', (t) async {
      await pumpPanel(t);
      expect(
        t
            .widget<IconButton>(find.byKey(const ValueKey('layer-remove-L1')))
            .onPressed,
        isNotNull,
      );
    });
  });

  group('preview gestures', () {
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

    // The preview is 320 x 180 and the frame 400 x 300, so the frame is
    // letterboxed: scale 0.6, centred horizontally (x offset 40).
    Offset toScreen(Offset canvas) =>
        Offset(40 + canvas.dx * 0.6, canvas.dy * 0.6);

    testWidgets('a tap on the smaller layer selects it, empty space clears', (
      t,
    ) async {
      await pumpPreview(t);
      final o = origin(t);
      // L2 covers canvas 75..125 x 75..125.
      final tap = o + toScreen(const Offset(100, 100));
      await t.tapAt(tap);
      await t.pump();
      expect(c.selectedLayer.value, 'L2');
      // Part of L1 only.
      await t.tapAt(o + toScreen(const Offset(300, 250)));
      await t.pump();
      expect(c.selectedLayer.value, 'L1');
      // Letterbox bar outside the frame.
      await t.tapAt(o + const Offset(10, 90));
      await t.pump();
      expect(c.selectedLayer.value, isNull);
    });

    testWidgets('with a selection, a drag moves the layer, not the view', (
      t,
    ) async {
      await pumpPreview(t);
      final o = origin(t);
      c.selectedLayer.value = 'L2';
      sent.clear();
      final g = await t.startGesture(o + toScreen(const Offset(100, 100)));
      await g.moveBy(const Offset(30, 0));
      await t.pump(const Duration(milliseconds: 20));
      await g.moveBy(const Offset(30, 0));
      await t.pump(const Duration(milliseconds: 20));
      await g.up();
      await t.pump();
      // 60 screen px = 100 canvas units at scale 0.6.
      final committed = requests.lastWhere((r) => r['t'] == 'layer.set');
      expect(committed['id'], 'L2');
      expect(committed['x'], closeTo(200, 1));
      expect(committed['y'], closeTo(100, 1));
      expect(sent.where((f) => f['t'] == 'layer.live'), isNotEmpty);
      expect(sent.where((f) => f['t'] == 'view.live'), isEmpty);
      expect(requests.where((r) => r['t'] == 'view.set'), isEmpty);
    });

    testWidgets('a pinch on the selected layer resizes it', (t) async {
      await pumpPreview(t);
      final o = origin(t);
      c.selectedLayer.value = 'L2';
      final centre = o + toScreen(const Offset(100, 100));
      final a = await t.startGesture(centre + const Offset(-10, 0));
      final b = await t.startGesture(centre + const Offset(10, 0));
      await a.moveBy(const Offset(-10, 0));
      await b.moveBy(const Offset(10, 0));
      await t.pump(const Duration(milliseconds: 20));
      await a.up();
      await b.up();
      await t.pump();
      final committed = requests.lastWhere((r) => r['t'] == 'layer.set');
      expect(committed['scale'], closeTo(1.0, 0.05)); // 0.5 doubled
    });

    testWidgets('with no selection a drag moves the view as before', (t) async {
      await pumpPreview(t);
      final o = origin(t);
      sent.clear();
      final g = await t.startGesture(o + const Offset(160, 90));
      await g.moveBy(const Offset(40, 20));
      await t.pump(const Duration(milliseconds: 20));
      await g.up();
      await t.pump();
      expect(sent.where((f) => f['t'] == 'view.live'), isNotEmpty);
      expect(requests.where((r) => r['t'] == 'layer.set'), isEmpty);
    });

    testWidgets('Done clears the selection', (t) async {
      await pumpPreview(t);
      expect(find.byKey(const ValueKey('layer-done')), findsNothing);
      c.selectedLayer.value = 'L2';
      await t.pump();
      expect(find.byKey(const ValueKey('layer-done')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('layer-done')));
      await t.pump();
      expect(c.selectedLayer.value, isNull);
    });

    testWidgets('a single image cannot be selected by a tap', (t) async {
      c.scene = Scene(layers: [_layer('L1', 'a', 400, 300)]);
      await pumpPreview(t);
      await t.tapAt(origin(t) + const Offset(160, 90));
      await t.pump();
      expect(c.selectedLayer.value, isNull);
    });
  });
}

List<Map<String, dynamic>> _layersJson() => [
  _layer('L1', 'a', 400, 300).toJson(),
  _layer('L2', 'b', 200, 200).copyWith(x: 100, y: 100, scale: 0.5).toJson(),
];
