import 'dart:async';
import 'dart:ui' as ui;

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/phone/scene/scene_preview.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

Layer _layer(String id, String image, int w, int h) =>
    Layer.fit(id, image, w, h);

OverlaySpec _thirds(String id, {bool locked = false, bool visible = true}) =>
    OverlaySpec(
      id: id,
      kind: 'thirds',
      layerId: 'L2',
      locked: locked,
      visible: visible,
    );

/// Tapping a guide's lines picks it; dragging anywhere then moves it.
void main() {
  late List<Map<String, Object?>> sent;
  late List<Map<String, Object?>> requests;
  late PhoneAppController c;
  late ui.Image imgA;
  late ui.Image imgB;

  // The preview is 320 x 180 for a 640 x 360 canvas: 0.5 screen px per unit.
  // Image 2 (200 px at scale 0.5) covers canvas 50..150, so screen 25..75; its
  // thirds are at local 66.7 and 133.3 px: screen x = 25 + (66.7 * 0.5 * 0.5).
  const lineX = 25 + 100 / 3 / 2; // 41.67

  Future<void> pumpPreview(WidgetTester t, List<OverlaySpec> guides) async {
    c.scene = Scene(
      layers: [
        _layer('L1', 'a', 400, 300),
        _layer('L2', 'b', 200, 200).copyWith(x: 100, y: 100, scale: 0.5),
      ],
      canvas: const ui.Rect.fromLTWH(0, 0, 640, 360),
      overlays: guides,
      rev: 3,
    );
    c.liveOverlays.value = guides;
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
                haptics: false,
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
        return const {};
      },
    );
    addTearDown(() async {
      c.dispose();
      await client.dispose();
    });
  });

  group('tap to pick', () {
    testWidgets('a finger on a guide line picks that guide', (t) async {
      await pumpPreview(t, [_thirds('g1')]);
      await t.tapAt(origin(t) + const Offset(lineX, 30));
      await t.pump();
      expect(c.selectedGuide.value, 'g1');
      expect(c.selectedLayer.value, isNull);
    });

    testWidgets('near is enough: the target is a fingertip, not the line', (
      t,
    ) async {
      await pumpPreview(t, [_thirds('g1')]);
      await t.tapAt(origin(t) + const Offset(lineX + 15, 30));
      await t.pump();
      expect(c.selectedGuide.value, 'g1');
    });

    testWidgets(
      'far from every line picks no guide; an image under it is picked',
      (t) async {
        await pumpPreview(t, [_thirds('g1')]);
        // Canvas (400, 300) corner of image 1: screen (200, 150).
        await t.tapAt(origin(t) + const Offset(190, 140));
        await t.pump();
        expect(c.selectedGuide.value, isNull);
        expect(c.selectedLayer.value, 'L1');
      },
    );

    testWidgets('empty canvas clears the pick', (t) async {
      await pumpPreview(t, [_thirds('g1')]);
      await t.tapAt(origin(t) + const Offset(lineX, 30));
      await t.pump();
      expect(c.selectedGuide.value, 'g1');
      await t.tapAt(origin(t) + const Offset(300, 170));
      await t.pump();
      expect(c.selectedGuide.value, isNull);
      expect(c.selectedLayer.value, isNull);
    });

    testWidgets('picking an image lets go of the guide, and the other way', (
      t,
    ) async {
      await pumpPreview(t, [_thirds('g1')]);
      c.selectedGuide.value = 'g1';
      c.selectedLayer.value = 'L1';
      expect(c.selectedGuide.value, isNull);
      c.selectedGuide.value = 'g1';
      expect(c.selectedLayer.value, isNull);
    });

    testWidgets('tapping the same place again moves to the next guide', (
      t,
    ) async {
      await pumpPreview(t, [_thirds('g1'), _thirds('g2')]);
      // Low on the line: the Done button sits at the top-left once picked.
      final at = origin(t) + const Offset(lineX, 68);
      await t.tapAt(at);
      await t.pump();
      final first = c.selectedGuide.value;
      expect(first, 'g2', reason: 'the topmost wins a tie');
      await t.tapAt(at);
      await t.pump();
      expect(c.selectedGuide.value, 'g1');
      await t.tapAt(at);
      await t.pump();
      expect(c.selectedGuide.value, 'g2');
    });

    testWidgets('locked, hidden and Hide-all guides cannot be picked by tap', (
      t,
    ) async {
      await pumpPreview(t, [
        _thirds('locked', locked: true),
        _thirds('hidden', visible: false),
      ]);
      await t.tapAt(origin(t) + const Offset(lineX, 30));
      await t.pump();
      expect(c.selectedGuide.value, isNull);
      c.scene = c.scene.copyWith(overlays: [_thirds('g1')], guidesHidden: true);
      c.liveOverlays.value = c.scene.overlays;
      await t.tapAt(origin(t) + const Offset(lineX, 30));
      await t.pump();
      expect(c.selectedGuide.value, isNull);
    });

    testWidgets('a single image with a guide: the guide can be picked', (
      t,
    ) async {
      c.scene = Scene(layers: [_layer('L1', 'a', 400, 300)]);
      imgA = (await t.runAsync(() => createTestImage(width: 40, height: 30)))!;
      final guides = [const OverlaySpec(id: 'g1', kind: 'thirds')];
      c.scene = c.scene.copyWith(overlays: guides);
      c.liveOverlays.value = guides;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 320,
                child: ScenePreview(
                  controller: c,
                  haptics: false,
                  loader: (id) async => imgA,
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      await t.pump();
      await t.pump();
      // 400 x 300 letterboxed in 320 x 180: scale 0.6, 40 px bar on the left.
      // The first vertical third is at x = 133.3: screen 40 + 133.3 * 0.6.
      await t.tapAt(origin(t) + const Offset(40 + 400 / 3 * 0.6, 60));
      await t.pump();
      expect(c.selectedGuide.value, 'g1');
    });
  });

  group('drag a picked guide', () {
    testWidgets('a drag from anywhere moves it and commits one placement', (
      t,
    ) async {
      await pumpPreview(t, [_thirds('g1')]);
      c.selectedGuide.value = 'g1';
      sent.clear();
      // The finger starts nowhere near the guide.
      final g = await t.startGesture(origin(t) + const Offset(250, 150));
      await g.moveBy(const Offset(25, 0));
      await t.pump(const Duration(milliseconds: 20));
      await g.moveBy(const Offset(25, 0));
      await t.pump(const Duration(milliseconds: 20));
      await g.up();
      await t.pump();
      // 50 screen px = 100 canvas units = 200 local px = one image width.
      final place = requests.lastWhere((r) => r['t'] == 'overlay.place');
      expect(place['id'], 'g1');
      expect(place['tx'] as double, closeTo(1.0, 0.05));
      expect(place['ty'] as double, closeTo(0.0, 0.05));
      expect(sent.where((f) => f['t'] == 'overlay.xlive'), isNotEmpty);
      // The view did not move, and neither did the image.
      expect(sent.where((f) => f['t'] == 'view.live'), isEmpty);
      expect(requests.where((r) => r['t'] == 'layer.set'), isEmpty);
    });

    testWidgets('two fingers spreading scale it', (t) async {
      await pumpPreview(t, [_thirds('g1')]);
      c.selectedGuide.value = 'g1';
      final centre = origin(t) + const Offset(160, 90);
      final a = await t.startGesture(centre + const Offset(-20, 0));
      final b = await t.startGesture(centre + const Offset(20, 0));
      await a.moveBy(const Offset(-20, 0));
      await b.moveBy(const Offset(20, 0));
      await t.pump(const Duration(milliseconds: 20));
      await a.up();
      await b.up();
      await t.pump();
      final place = requests.lastWhere((r) => r['t'] == 'overlay.place');
      expect(place['s'] as double, closeTo(2.0, 0.05));
    });

    testWidgets('a locked guide is not moved by a drag', (t) async {
      await pumpPreview(t, [_thirds('g1', locked: true)]);
      c.selectedGuide.value = 'g1';
      final g = await t.startGesture(origin(t) + const Offset(160, 90));
      await g.moveBy(const Offset(30, 0));
      await t.pump(const Duration(milliseconds: 20));
      await g.up();
      await t.pump();
      expect(requests.where((r) => r['t'] == 'overlay.place'), isEmpty);
    });

    testWidgets('Done lets go of the guide', (t) async {
      await pumpPreview(t, [_thirds('g1')]);
      expect(find.byKey(const ValueKey('layer-done')), findsNothing);
      c.selectedGuide.value = 'g1';
      await t.pump();
      expect(find.byKey(const ValueKey('layer-done')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('layer-done')));
      await t.pump();
      expect(c.selectedGuide.value, isNull);
      expect(find.byKey(const ValueKey('layer-done')), findsNothing);
    });

    testWidgets('with nothing picked a drag still pans the view', (t) async {
      await pumpPreview(t, [_thirds('g1')]);
      sent.clear();
      final g = await t.startGesture(origin(t) + const Offset(160, 90));
      await g.moveBy(const Offset(40, 20));
      await t.pump(const Duration(milliseconds: 20));
      await g.up();
      await t.pump();
      expect(sent.where((f) => f['t'] == 'view.live'), isNotEmpty);
      expect(requests.where((r) => r['t'] == 'overlay.place'), isEmpty);
    });
  });

  group('outline', () {
    testWidgets('the picked guide has its frame drawn', (t) async {
      await pumpPreview(t, [_thirds('g1')]);
      expect(find.byKey(const ValueKey('guide-outline')), findsOneWidget);
      c.selectedGuide.value = 'g1';
      await t.pump();
      expect(find.byKey(const ValueKey('guide-outline')), findsOneWidget);
    });
  });
}
