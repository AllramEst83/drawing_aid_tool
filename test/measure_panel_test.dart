import 'dart:async';

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/phone/scene/scene_preview.dart';
import 'package:drawing_aid_tool/phone/settings/phone_settings.dart';
import 'package:drawing_aid_tool/phone/tools/active_tool_chips.dart';
import 'package:drawing_aid_tool/phone/tools/guide_editors.dart';
import 'package:drawing_aid_tool/phone/tools/guides_panel.dart';
import 'package:drawing_aid_tool/phone/tools/tool_panel_registry.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

Map<String, double> pt(double x, double y) => {'x': x, 'y': y};

OverlaySpec angleSpec([String id = 'an']) => OverlaySpec(
  id: id,
  kind: 'angle',
  params: {
    'points': [pt(0.4, 0.3), pt(0.4, 0.7), pt(0.7, 0.7)],
  },
);

void main() {
  late List<Map<String, Object?>> sent;
  late List<Map<String, Object?>> requests;
  late PhoneAppController c;
  late PhoneSettingsController settings;
  late List<String> toasts;
  Object? failWith;

  setUp(() {
    sent = [];
    requests = [];
    settings = PhoneSettingsController(const PhoneSettings());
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
        return {'id': 'new1'};
      },
    );
    toasts = [];
    failWith = null;
    c.toasts.listen(toasts.add);
    addTearDown(() async {
      c.dispose();
      await client.dispose();
    });
  });

  void setScene(List<OverlaySpec> overlays) {
    c.scene = Scene(imageId: 'img', overlays: overlays);
    c.liveOverlays.value = c.scene.overlays;
  }

  Future<void> pumpPanel(WidgetTester t) => t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListenableBuilder(
          listenable: c,
          builder: (context, _) => SingleChildScrollView(
            child: GuidesPanel(
              tools: ToolPanelContext(
                controller: c,
                settings: settings,
                online: true,
                close: () {},
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Future<Offset> pumpPreview(
    WidgetTester t, {
    int imageW = 160,
    int imageH = 90,
  }) async {
    final img = (await t.runAsync(
      () => createTestImage(width: imageW, height: imageH),
    ))!;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 320,
              child: ScenePreview(controller: c, loader: (_) async => img),
            ),
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump();
    return t.getTopLeft(find.byKey(const ValueKey('scene-preview')));
  }

  testWidgets('the Measure section has four explained tiles', (t) async {
    setScene(const []);
    await pumpPanel(t);
    expect(find.text('Measure'), findsOneWidget);
    expect(find.text('Measures the angle between two edges'), findsOneWidget);
    for (final k in kMeasureKinds) {
      expect(find.byKey(ValueKey('guide-add-$k')), findsOneWidget);
    }
    await t.ensureVisible(find.byKey(const ValueKey('guide-add-angle')));
    await t.tap(find.byKey(const ValueKey('guide-add-angle')));
    await t.pump();
    expect(requests.last['t'], 'overlay.add');
    expect(requests.last['kind'], 'angle');
    expect(requests.last['params'], isEmpty, reason: 'the TV adds defaults');
    expect(c.editingGuide.value, isNull);
    await t.ensureVisible(find.byKey(const ValueKey('guide-add-pins')));
    await t.tap(find.byKey(const ValueKey('guide-add-pins')));
    await t.pump();
    await t.pump();
    expect(requests.last['kind'], 'pins');
  });

  testWidgets('tiles are disabled at 12 guides', (t) async {
    setScene([
      for (var i = 0; i < 12; i++) OverlaySpec(id: 'g$i', kind: 'thirds'),
    ]);
    await pumpPanel(t);
    await t.tap(
      find.byKey(const ValueKey('guide-add-ruler')),
      warnIfMissed: false,
    );
    await t.pump();
    expect(requests, isEmpty);
  });

  testWidgets('chips read Angle 90.0, Ruler, Pins 2, Plumb', (t) async {
    c.imageSize = const Size(400, 300);
    setScene([
      angleSpec(),
      const OverlaySpec(
        id: 'ru',
        kind: 'ruler',
        params: {
          'segments': [
            {'x1': 0.1, 'y1': 0.1, 'x2': 0.3, 'y2': 0.1},
          ],
          'unit': 0,
        },
      ),
      OverlaySpec(
        id: 'pi',
        kind: 'pins',
        params: {
          'pins': [pt(0.1, 0.1), pt(0.2, 0.2)],
        },
      ),
      const OverlaySpec(
        id: 'pl',
        kind: 'plumb',
        params: {'orientation': 'horizontal', 'pos': 0.5},
      ),
    ]);
    final labels = [for (final ch in guideChips(c)) ch.label];
    expect(labels, ['Angle 90.0°', 'Ruler', 'Pins 2', 'Level']);
    c.startEditingGuide('an');
    expect(guideChips(c).last.label, 'Editing angle');
    guideChips(c).last.onClear();
    expect(c.editingGuide.value, isNull);
    c.startEditingGuide('pi', place: true);
    expect(c.placing.value, isTrue);
    c.startEditingGuide(null);
    expect(c.placing.value, isFalse);
  });

  testWidgets('the angle editor shows the live readout', (t) async {
    c.imageSize = const Size(400, 300);
    setScene([angleSpec()]);
    await pumpPanel(t);
    await t.tap(find.byKey(const ValueKey('guide-item-an')));
    await t.pump();
    expect(find.text('90.0°'), findsOneWidget);
    // A live drag changes the readout without a commit.
    c.liveGuide('an', {
      'points': [pt(0.4, 0.7), pt(0.4, 0.7), pt(0.7, 0.7)],
    });
    await t.pump();
    expect(find.text('-'), findsOneWidget);
  });

  testWidgets('the ruler editor lists ratios and sets the unit', (t) async {
    c.imageSize = const Size(1000, 1000);
    setScene([
      const OverlaySpec(
        id: 'ru',
        kind: 'ruler',
        params: {
          'segments': [
            {'x1': 0.0, 'y1': 0.0, 'x2': 0.1, 'y2': 0.0},
            {'x1': 0.0, 'y1': 0.1, 'x2': 0.24, 'y2': 0.1},
          ],
          'unit': 0,
        },
      ),
    ]);
    await pumpPanel(t);
    await t.tap(find.byKey(const ValueKey('guide-item-ru')));
    await t.pump();
    expect(find.text('Segment 1: 1.00'), findsOneWidget);
    expect(find.text('Segment 2: 2.40×'), findsOneWidget);
    await t.ensureVisible(find.byKey(const ValueKey('guide-segment-unit-1')));
    await t.tap(find.byKey(const ValueKey('guide-segment-unit-1')));
    await t.pump();
    expect(requests.last['t'], 'overlay.update');
    expect((requests.last['params'] as Map)['unit'], 1);
    await t.pump();
    expect(find.text('Segment 1: 0.42×'), findsOneWidget);
  });

  testWidgets('angle: three taps place three points, then one update', (
    t,
  ) async {
    setScene([angleSpec()]);
    c.startEditingGuide('an', place: true);
    final box = await pumpPreview(t);
    // 320 x 180 canvas, image fills it.
    await t.tapAt(box + const Offset(32, 18));
    await t.pump();
    await t.tapAt(box + const Offset(64, 90));
    await t.pump();
    expect(requests.where((r) => r['t'] == 'overlay.update'), isEmpty);
    expect(c.pendingPoints.value.length, 2);
    await t.tapAt(box + const Offset(160, 90));
    await t.pump();
    final u = requests.where((r) => r['t'] == 'overlay.update').single;
    final pts = (u['params'] as Map)['points'] as List;
    expect(pts.length, 3);
    expect(pts[0]['x'], closeTo(0.1, 1e-6));
    expect(pts[0]['y'], closeTo(0.1, 1e-6));
    expect(pts[1]['x'], closeTo(0.2, 1e-6));
    expect(pts[2]['x'], closeTo(0.5, 1e-6));
    expect(c.pendingPoints.value, isEmpty);
    expect(c.placing.value, isFalse);
    expect(sent.where((m) => m['t'] == 'view.live'), isEmpty);
    expect(c.view.value, ViewState.fit, reason: 'a tap never moves the image');
  });

  testWidgets('taps outside the image are ignored', (t) async {
    setScene([angleSpec()]);
    c.startEditingGuide('an', place: true);
    // A square image in a 16:9 canvas leaves bars on both sides.
    final box = await pumpPreview(t, imageW: 90, imageH: 90);
    await t.tapAt(box + const Offset(10, 90));
    await t.pump();
    expect(c.pendingPoints.value, isEmpty);
    await t.tapAt(box + const Offset(160, 90));
    await t.pump();
    expect(c.pendingPoints.value.length, 1);
    expect(c.pendingPoints.value.single.dx, closeTo(0.5, 1e-6));
  });

  testWidgets('pins: one tap per pin, numbered by order', (t) async {
    setScene([
      const OverlaySpec(id: 'pi', kind: 'pins', params: {'pins': <Object>[]}),
    ]);
    c.startEditingGuide('pi', place: true);
    final box = await pumpPreview(t);
    await t.tapAt(box + const Offset(80, 45));
    await t.pump();
    var u = requests.where((r) => r['t'] == 'overlay.update').toList();
    expect(((u.last['params'] as Map)['pins'] as List).length, 1);
    await t.pump();
    await t.tapAt(box + const Offset(240, 135));
    await t.pump();
    u = requests.where((r) => r['t'] == 'overlay.update').toList();
    final pins = (u.last['params'] as Map)['pins'] as List;
    expect(pins.length, 2);
    expect(pins[1]['x'], closeTo(0.75, 1e-6));
    expect(c.placing.value, isTrue, reason: 'pins keep placing');
  });

  testWidgets('ruler: two taps per segment', (t) async {
    setScene([
      const OverlaySpec(
        id: 'ru',
        kind: 'ruler',
        params: {
          'segments': [
            {'x1': 0.1, 'y1': 0.1, 'x2': 0.2, 'y2': 0.1},
          ],
          'unit': 0,
        },
      ),
    ]);
    c.startEditingGuide('ru', place: true);
    final box = await pumpPreview(t);
    await t.tapAt(box + const Offset(160, 90));
    await t.pump();
    expect(requests.where((r) => r['t'] == 'overlay.update'), isEmpty);
    await t.tapAt(box + const Offset(240, 90));
    await t.pump();
    final segs = (requests.last['params'] as Map)['segments'] as List<dynamic>;
    expect(segs.length, 2);
    expect(segs[1]['x1'], closeTo(0.5, 1e-6));
    expect(segs[1]['x2'], closeTo(0.75, 1e-6));
  });

  testWidgets('dragging a pin sends live frames, then one update', (t) async {
    setScene([
      OverlaySpec(
        id: 'pi',
        kind: 'pins',
        params: {
          'pins': [pt(0.25, 0.5), pt(0.75, 0.5)],
        },
      ),
    ]);
    c.startEditingGuide('pi');
    final box = await pumpPreview(t);
    final g = await t.startGesture(box + const Offset(82, 90));
    await g.moveTo(box + const Offset(160, 45));
    await t.pump();
    final live = sent.where((m) => m['t'] == 'overlay.live').toList();
    expect(live.length, 1);
    final pins = (live.single['params'] as Map)['pins'] as List;
    expect(pins[0]['x'], closeTo(0.5, 1e-6));
    expect(pins[0]['y'], closeTo(0.25, 1e-6));
    expect(pins[1], pt(0.75, 0.5));
    expect(c.view.value, ViewState.fit);
    expect(requests.where((r) => r['t'] == 'overlay.update'), isEmpty);
    await g.up();
    await t.pump();
    expect(requests.last['t'], 'overlay.update');
    expect(((requests.last['params'] as Map)['pins'] as List).length, 2);
  });

  testWidgets('a cancelled angle drag restores the original points', (t) async {
    setScene([angleSpec()]);
    c.startEditingGuide('an');
    final box = await pumpPreview(t);
    // The vertex is at (0.4, 0.7) -> (128, 126).
    final g = await t.startGesture(box + const Offset(130, 126));
    await g.moveTo(box + const Offset(200, 100));
    await t.pump();
    final moved =
        (c.liveOverlays.value.single.params['points'] as List)[1] as Map;
    expect(moved['x'], isNot(0.4));
    await g.cancel();
    await t.pump();
    expect(requests.last['t'], 'overlay.update');
    final back = ((requests.last['params'] as Map)['points'] as List)[1];
    expect(back, pt(0.4, 0.7));
    expect(
      (c.liveOverlays.value.single.params['points'] as List)[1],
      pt(0.4, 0.7),
    );
  });

  testWidgets('dragging the plumb handle moves its position', (t) async {
    setScene([
      const OverlaySpec(
        id: 'pl',
        kind: 'plumb',
        params: {'orientation': 'vertical', 'pos': 0.5},
      ),
    ]);
    c.startEditingGuide('pl');
    final box = await pumpPreview(t);
    final g = await t.startGesture(box + const Offset(160, 90));
    await g.moveTo(box + const Offset(80, 90));
    await t.pump();
    final live = sent.where((m) => m['t'] == 'overlay.live').single;
    expect((live['params'] as Map)['pos'], closeTo(0.25, 1e-6));
    await g.up();
    await t.pump();
    expect((requests.last['params'] as Map)['pos'], closeTo(0.25, 1e-6));
  });

  testWidgets('Delete point removes the selected pin and renumbers', (t) async {
    c.imageSize = const Size(400, 300);
    setScene([
      OverlaySpec(
        id: 'pi',
        kind: 'pins',
        params: {
          'pins': [for (var i = 1; i <= 5; i++) pt(i / 10, 0.5)],
        },
      ),
    ]);
    c.startEditingGuide('pi');
    final box = await pumpPreview(t);
    // Select the second pin (x = 0.2 -> 64, y = 90) with a tap.
    await t.tapAt(box + const Offset(64, 90));
    await t.pump();
    expect(c.selectedHandle.value, 1);
    expect(requests.where((r) => r['t'] == 'overlay.update'), isEmpty);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: GuideEditor(
              controller: c,
              guideId: 'pi',
              online: true,
              units: LengthUnits.cm,
              defaultPaper: const {},
            ),
          ),
        ),
      ),
    );
    await t.ensureVisible(find.byKey(const ValueKey('guide-delete-point')));
    await t.tap(find.byKey(const ValueKey('guide-delete-point')));
    await t.pump();
    final pins = (requests.last['params'] as Map)['pins'] as List;
    expect(pins.length, 4);
    expect(pins[1], pt(0.3, 0.5));
    expect(guideLabel(c.scene.overlays.single), 'Pins 4');
    expect(c.selectedHandle.value, isNull);
  });

  testWidgets('removing the edited guide ends editing', (t) async {
    setScene([angleSpec()]);
    c.startEditingGuide('an', place: true);
    c.debugHandleEvent({
      't': 'event',
      'module': 'scene',
      'kind': 'overlay.removed',
      'data': {'id': 'an', 'rev': 5},
    });
    expect(c.editingGuide.value, isNull);
    expect(c.placing.value, isFalse);
  });

  testWidgets('angle editor: the horizontal chip sends mode and 2 points', (
    t,
  ) async {
    c.imageSize = const Size(400, 300);
    setScene([angleSpec()]);
    await pumpPanel(t);
    await t.tap(find.byKey(const ValueKey('guide-item-an')));
    await t.pump();
    final chip = find.byKey(const ValueKey('guide-angle-mode-horizontal'));
    await t.ensureVisible(chip);
    await t.tap(chip);
    await t.pump();
    final u = requests.last;
    expect(u['t'], 'overlay.update');
    final params = u['params'] as Map;
    expect(params['mode'], 'horizontal');
    expect((params['points'] as List).length, 2);
  });

  testWidgets('horizontal placing: two taps send one update', (t) async {
    setScene([
      const OverlaySpec(
        id: 'an',
        kind: 'angle',
        params: {
          'mode': 'horizontal',
          'points': [
            {'x': 0.3, 'y': 0.6},
            {'x': 0.7, 'y': 0.4},
          ],
        },
      ),
    ]);
    c.startEditingGuide('an', place: true);
    final box = await pumpPreview(t);
    await t.tapAt(box + const Offset(32, 90));
    await t.pump();
    expect(requests.where((r) => r['t'] == 'overlay.update'), isEmpty);
    await t.tapAt(box + const Offset(160, 18));
    await t.pump();
    final u = requests.where((r) => r['t'] == 'overlay.update').single;
    expect(((u['params'] as Map)['points'] as List).length, 2);
  });

  testWidgets('switching the angle mode clears pending points', (t) async {
    setScene([angleSpec()]);
    c.startEditingGuide('an', place: true);
    c.pendingPoints.value = const [Offset(0.1, 0.1)];
    await c.updateGuide('an', {
      'mode': 'horizontal',
      'points': [pt(0.1, 0.1), pt(0.2, 0.2)],
    });
    expect(c.pendingPoints.value, isEmpty);
    c.pendingPoints.value = const [Offset(0.1, 0.1)];
    c.debugHandleEvent({
      't': 'event',
      'module': 'scene',
      'kind': 'overlay.updated',
      'data': {
        'id': 'an',
        'params': {'color': '#FF0000'},
        'rev': 9,
      },
    });
    expect(c.pendingPoints.value, isEmpty, reason: 'a remote change');
  });

  testWidgets('limits: 20 pins and 6 segments send nothing and end placing', (
    t,
  ) async {
    setScene([
      OverlaySpec(
        id: 'pi',
        kind: 'pins',
        params: {
          'pins': [for (var i = 0; i < 20; i++) pt(0.5, 0.5)],
        },
      ),
      OverlaySpec(
        id: 'ru',
        kind: 'ruler',
        params: {
          'segments': [
            for (var i = 0; i < 6; i++)
              {'x1': 0.1, 'y1': 0.1, 'x2': 0.2, 'y2': 0.1},
          ],
          'unit': 0,
        },
      ),
    ]);
    c.startEditingGuide('pi', place: true);
    await c.placePoint(const Offset(0.5, 0.5));
    expect(requests, isEmpty);
    expect(toasts.last, contains('Pin limit'));
    expect(c.placing.value, isFalse);
    c.startEditingGuide('ru', place: true);
    await c.placePoint(const Offset(0.5, 0.5));
    expect(requests, isEmpty);
    expect(toasts.last, contains('Segment limit'));
    expect(c.placing.value, isFalse);
  });

  testWidgets('a failed final tap restores the pending points', (t) async {
    setScene([angleSpec()]);
    c.startEditingGuide('an', place: true);
    await c.placePoint(const Offset(0.1, 0.1));
    await c.placePoint(const Offset(0.2, 0.2));
    failWith = StateError('down');
    await c.placePoint(const Offset(0.3, 0.3));
    expect(c.placing.value, isTrue);
    expect(c.pendingPoints.value.length, 2);
    failWith = null;
    await c.placePoint(const Offset(0.3, 0.3));
    expect(requests.last['t'], 'overlay.update');
    expect(c.placing.value, isFalse);
  });

  testWidgets('a tap near an existing handle while placing places a point', (
    t,
  ) async {
    setScene([
      OverlaySpec(
        id: 'pi',
        kind: 'pins',
        params: {
          'pins': [pt(0.5, 0.5)],
        },
      ),
    ]);
    c.startEditingGuide('pi', place: true);
    final box = await pumpPreview(t);
    await t.tapAt(box + const Offset(165, 92));
    await t.pump();
    final u = requests.where((r) => r['t'] == 'overlay.update').single;
    expect(((u['params'] as Map)['pins'] as List).length, 2);
    expect(c.selectedHandle.value, isNull);
  });

  testWidgets('a cropped frame changes the reading; unknown size shows -', (
    t,
  ) async {
    setScene([
      OverlaySpec(
        id: 'an',
        kind: 'angle',
        params: {
          'points': [pt(1, 0), pt(0, 0), pt(1, 1)],
        },
      ),
    ]);
    expect(c.frameSize, isNull);
    expect(guideChips(c).first.label, 'Angle -');
    await pumpPanel(t);
    await t.tap(find.byKey(const ValueKey('guide-item-an')));
    await t.pump();
    expect(find.byKey(const ValueKey('guide-angle-readout')), findsOneWidget);
    expect(
      t.widget<Text>(find.byKey(const ValueKey('guide-angle-readout'))).data,
      '-',
    );
    c.imageSize = const Size(400, 400);
    expect(guideChips(c).first.label, 'Angle 45.0°');
    c.scene = c.scene.copyWith(
      crop: const Crop(x: 0.25, y: 0.25, w: 0.5, h: 0.25),
    );
    expect(c.frameSize, const Size(200, 100));
    expect(guideChips(c).first.label, 'Angle 26.6°');
  });

  testWidgets('delete buttons are named for what they delete', (t) async {
    c.imageSize = const Size(400, 300);
    setScene([
      OverlaySpec(
        id: 'pi',
        kind: 'pins',
        params: {
          'pins': [pt(0.5, 0.5)],
        },
      ),
    ]);
    await pumpPanel(t);
    await t.tap(find.byKey(const ValueKey('guide-item-pi')));
    await t.pump();
    expect(find.text('Delete pin'), findsOneWidget);
  });
}
