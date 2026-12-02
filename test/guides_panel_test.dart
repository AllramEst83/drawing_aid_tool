import 'dart:async';
import 'dart:io';

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/layers/guide_thumb.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/phone/scene/scene_preview.dart';
import 'package:drawing_aid_tool/phone/settings/phone_settings.dart';
import 'package:drawing_aid_tool/phone/tools/active_tool_chips.dart';
import 'package:drawing_aid_tool/phone/tools/guide_editors.dart';
import 'package:drawing_aid_tool/phone/tools/guides_panel.dart';
import 'package:drawing_aid_tool/phone/tools/tool_panel_registry.dart';
import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_aid_tool/tv/db/hub_database.dart';
import 'package:drawing_aid_tool/tv/library/image_store.dart';
import 'package:drawing_aid_tool/tv/scene/scene_module.dart';
import 'package:drawing_aid_tool/tv/scene/viewer.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

const _grid = OverlaySpec(
  id: 'g1',
  kind: 'grid',
  params: {'cols': 4, 'rows': 4, 'color': '#FFFFFF', 'opacity': 0.6},
);

void main() {
  late List<Map<String, Object?>> sent;
  late List<Map<String, Object?>> requests;
  late PhoneAppController c;
  late PhoneSettingsController settings;
  Object? failWith;
  Completer<void>? gate;
  late List<String> toasts;

  setUp(() {
    sent = [];
    requests = [];
    settings = PhoneSettingsController(
      const PhoneSettings(
        paperSize: PaperSize.a3,
        paperLandscape: true,
        units: LengthUnits.cm,
      ),
    );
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
        if (gate != null) await gate!.future;
        if (failWith != null) throw failWith!;
        return {'id': 'new1'};
      },
    );
    failWith = null;
    gate = null;
    toasts = [];
    c.toasts.listen(toasts.add);
    c.scene = const Scene(imageId: 'img', overlays: [_grid]);
    c.liveOverlays.value = c.scene.overlays;
    addTearDown(() async {
      c.dispose();
      await client.dispose();
    });
  });

  Future<void> pumpPanel(WidgetTester t, {bool online = true}) => t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListenableBuilder(
          listenable: c,
          builder: (context, _) => SingleChildScrollView(
            child: GuidesPanel(
              tools: ToolPanelContext(
                controller: c,
                settings: settings,
                online: online,
                close: () {},
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Future<void> openGridEditor(WidgetTester t) async {
    await t.tap(find.byKey(const ValueKey('guide-item-g1')));
    await t.pump();
  }

  testWidgets('add tiles explain themselves and send overlay.add', (t) async {
    await pumpPanel(t);
    expect(find.text('Rule of thirds'), findsOneWidget);
    expect(
      find.text('Splits the picture into nine equal parts'),
      findsOneWidget,
    );
    for (final tile in kGuideTiles) {
      expect(find.byKey(ValueKey('guide-add-${tile.kind}')), findsOneWidget);
    }
    await t.tap(find.byKey(const ValueKey('guide-add-thirds')));
    await t.pump();
    expect(requests.last['t'], 'overlay.add');
    expect(requests.last['kind'], 'thirds');
    await t.tap(find.byKey(const ValueKey('guide-add-grid')));
    await t.pump();
    expect((requests.last['params'] as Map)['cols'], 4);
  });

  testWidgets('a new guide lands picked, ready to move', (t) async {
    await pumpPanel(t);
    expect(c.selectedGuide.value, isNull);
    await t.tap(find.byKey(const ValueKey('guide-add-thirds')));
    await t.pump();
    expect(c.selectedGuide.value, 'new1');
  });

  testWidgets('a new guide is added to the picked image', (t) async {
    c.scene = Scene(
      layers: [Layer.fit('L1', 'a', 400, 300), Layer.fit('L2', 'b', 200, 200)],
      canvas: const Rect.fromLTWH(0, 0, 640, 360),
      overlays: const [_grid],
    );
    c.selectedLayer.value = 'L2';
    await pumpPanel(t);
    await t.tap(find.byKey(const ValueKey('guide-add-thirds')));
    await t.pump();
    expect(requests.last['layerId'], 'L2');
  });

  testWidgets('the limit of 12 is per image', (t) async {
    final many = [
      for (var i = 0; i < kMaxGuides; i++)
        OverlaySpec(id: 'a$i', kind: 'thirds', layerId: 'L1'),
    ];
    c.scene = Scene(
      layers: [Layer.fit('L1', 'a', 400, 300), Layer.fit('L2', 'b', 200, 200)],
      canvas: const Rect.fromLTWH(0, 0, 640, 360),
      overlays: many,
    );
    c.liveOverlays.value = many;
    await pumpPanel(t);
    // Nothing picked: the new guide would go on image 1, which is full.
    expect(find.byKey(const ValueKey('guides-limit')), findsOneWidget);
    await t.ensureVisible(find.byKey(const ValueKey('guide-add-thirds')));
    await t.pump();
    await t.tap(
      find.byKey(const ValueKey('guide-add-thirds')),
      warnIfMissed: false,
    );
    await t.pump();
    expect(requests, isEmpty);
    // Pick the other image: it has room.
    c.selectedLayer.value = 'L2';
    await t.pump();
    expect(find.byKey(const ValueKey('guides-limit')), findsNothing);
    await t.ensureVisible(find.byKey(const ValueKey('guide-add-thirds')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('guide-add-thirds')));
    await t.pump();
    expect(requests.last['layerId'], 'L2');
  });

  testWidgets('the list shows each guide drawn, not just named', (t) async {
    await pumpPanel(t);
    expect(find.byType(GuideThumb), findsOneWidget);
  });

  testWidgets('picking a guide on the canvas opens its editor here', (t) async {
    await pumpPanel(t);
    expect(find.byKey(const ValueKey('guide-editor-g1')), findsNothing);
    c.selectedGuide.value = 'g1';
    await t.pump();
    expect(find.byKey(const ValueKey('guide-editor-g1')), findsOneWidget);
    // And tapping its row lets go of it.
    await t.tap(find.byKey(const ValueKey('guide-item-g1')));
    await t.pump();
    expect(c.selectedGuide.value, isNull);
  });

  testWidgets('offline: tiles are disabled', (t) async {
    await pumpPanel(t, online: false);
    await t.tap(find.byKey(const ValueKey('guide-add-thirds')));
    await t.pump();
    expect(requests, isEmpty);
  });

  testWidgets('list, remove, hide switch', (t) async {
    await pumpPanel(t);
    expect(find.text('Grid 4 x 4'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('guide-remove-g1')));
    await t.pump();
    expect(requests.last, {'t': 'overlay.remove', 'id': 'g1'});
    await t.tap(find.byKey(const ValueKey('guides-hidden')));
    await t.pump();
    expect(requests.last, {'t': 'guides.set', 'hidden': true});
    expect(c.scene.guidesHidden, isTrue);
  });

  testWidgets('colour preset sends an update', (t) async {
    await pumpPanel(t);
    await openGridEditor(t);
    await t.tap(find.byKey(const ValueKey('guide-color-red')));
    await t.pump();
    expect(requests.last['t'], 'overlay.update');
    expect((requests.last['params'] as Map)['color'], '#FF0000');
  });

  testWidgets('grid steppers and paper mode with the cell-size readout', (
    t,
  ) async {
    await pumpPanel(t);
    await openGridEditor(t);
    await t.tap(find.byKey(const ValueKey('guide-cols-plus')));
    await t.pump();
    expect((requests.last['params'] as Map)['cols'], 5);
    await t.tap(find.byKey(const ValueKey('guide-cols-minus')));
    await t.pump();
    expect(find.byKey(const ValueKey('guide-paper-readout')), findsNothing);
    await t.ensureVisible(find.byKey(const ValueKey('guide-paper')));
    await t.tap(find.byKey(const ValueKey('guide-paper')));
    await t.pump();
    // Defaults from the phone's paper settings.
    expect((requests.last['params'] as Map)['paper'], {
      'size': 'A3',
      'orientation': 'landscape',
    });
    expect(
      t.widget<Text>(find.byKey(const ValueKey('guide-paper-readout'))).data,
      'Draw A3 landscape, 4 x 4 cells of 10.5 x 7.4 cm',
    );
  });

  test('paper readout in inches', () {
    expect(
      paperReadout({
        'cols': 4,
        'rows': 4,
        'paper': {'size': 'A3', 'orientation': 'landscape'},
      }, LengthUnits.inch),
      'A3 landscape, 4 x 4 cells of 4.1 x 2.9 in',
    );
    expect(paperReadout({'cols': 4}, LengthUnits.cm), isNull);
  });

  testWidgets('slider: one live frame per display frame, update on release', (
    t,
  ) async {
    await pumpPanel(t);
    await openGridEditor(t);
    final slider = find.byKey(const ValueKey('guide-opacity'));
    await t.ensureVisible(slider);
    final g = await t.startGesture(t.getCenter(slider));
    for (var i = 0; i < 8; i++) {
      await g.moveBy(const Offset(5, 0));
    }
    expect(
      sent.where((m) => m['t'] == 'overlay.live'),
      isEmpty,
      reason: 'nothing is sent between display frames',
    );
    await t.pump();
    final live = sent.where((m) => m['t'] == 'overlay.live').toList();
    expect(live.length, 1);
    expect(live.single['id'], 'g1');
    expect(live.single['seq'], 1);
    expect(requests.where((r) => r['t'] == 'overlay.update'), isEmpty);
    await g.up();
    await t.pump();
    expect(requests.last['t'], 'overlay.update');
    expect((requests.last['params'] as Map).containsKey('opacity'), isTrue);
  });

  testWidgets('spiral, diagonals and centre editors', (t) async {
    c.scene = const Scene(
      imageId: 'img',
      overlays: [
        OverlaySpec(id: 's', kind: 'golden_spiral', params: {'rot': 3}),
        OverlaySpec(id: 'd', kind: 'diagonals'),
        OverlaySpec(id: 'm', kind: 'centre'),
      ],
    );
    c.liveOverlays.value = c.scene.overlays;
    await pumpPanel(t);
    await t.tap(find.byKey(const ValueKey('guide-item-s')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('guide-corner-br')));
    await t.pump();
    expect((requests.last['params'] as Map)['corner'], 'br');
    await t.tap(find.byKey(const ValueKey('guide-rotate')));
    await t.pump();
    expect((requests.last['params'] as Map)['rot'], 0);
    await t.tap(find.byKey(const ValueKey('guide-item-s')));
    await t.tap(find.byKey(const ValueKey('guide-item-d')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('guide-diagonals-mode-reciprocal')));
    await t.pump();
    expect((requests.last['params'] as Map)['mode'], 'reciprocal');
    await t.tap(find.byKey(const ValueKey('guide-item-d')));
    await t.tap(find.byKey(const ValueKey('guide-item-m')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('guide-centre-lines')));
    await t.pump();
    expect((requests.last['params'] as Map)['style'], 'lines');
  });

  test('chips show each guide with a remove action', () {
    c.scene = const Scene(
      imageId: 'img',
      overlays: [
        _grid,
        OverlaySpec(id: 't', kind: 'thirds'),
      ],
      guidesHidden: true,
    );
    final chips = guideChips(c);
    expect(chips.map((e) => e.label), [
      'Grid 4 x 4',
      'Thirds',
      'Guides hidden',
    ]);
    chips.first.onClear();
    expect(requests.last, {'t': 'overlay.remove', 'id': 'g1'});
  });

  test('remote events and live frames drive the painted overlays', () {
    c.debugHandleEvent({
      't': 'event',
      'module': 'scene',
      'kind': 'overlay.added',
      'data': {
        'overlay': const OverlaySpec(id: 'x', kind: 'thirds').toJson(),
        'rev': 9,
      },
    });
    expect(c.scene.overlays.map((o) => o.id), ['g1', 'x']);
    c.debugHandleEvent({
      't': 'overlay.live',
      'id': 'g1',
      'params': {'cols': 7},
    });
    expect(c.liveOverlays.value.first.params['cols'], 7);
    expect(c.scene.overlays.first.params['cols'], 4, reason: 'scene kept');
    c.debugHandleEvent({
      't': 'event',
      'module': 'scene',
      'kind': 'overlay.updated',
      'data': {
        'id': 'g1',
        'params': {'cols': 7},
        'rev': 10,
      },
    });
    expect(c.scene.overlays.first.params['cols'], 7);
    c.debugHandleEvent({
      't': 'event',
      'module': 'scene',
      'kind': 'guides.changed',
      'data': {'hidden': true, 'rev': 11},
    });
    expect(c.scene.guidesHidden, isTrue);
    c.debugHandleEvent({
      't': 'event',
      'module': 'scene',
      'kind': 'overlay.removed',
      'data': {'id': 'x', 'rev': 12},
    });
    c.debugHandleEvent({
      't': 'event',
      'module': 'scene',
      'kind': 'overlay.cleared',
      'data': {'rev': 13},
    });
    expect(c.scene.overlays, isEmpty);
    expect(c.liveOverlays.value, isEmpty);
  });

  testWidgets('custom lines: dragging a handle sends live, then one update', (
    t,
  ) async {
    c.scene = const Scene(
      imageId: 'img',
      overlays: [
        OverlaySpec(
          id: 'cl',
          kind: 'custom_lines',
          params: {
            'lines': [
              {'x1': 0.25, 'y1': 0.5, 'x2': 0.75, 'y2': 0.5},
            ],
          },
        ),
      ],
    );
    c.liveOverlays.value = c.scene.overlays;
    c.startEditingGuide('cl');
    final img = (await t.runAsync(
      () => createTestImage(width: 160, height: 90),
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
    final box = t.getTopLeft(find.byKey(const ValueKey('scene-preview')));
    // Fit view: 320 x 180; the first endpoint is at (80, 90).
    final g = await t.startGesture(box + const Offset(82, 90));
    await g.moveTo(box + const Offset(160, 45));
    await t.pump();
    final live = sent.where((m) => m['t'] == 'overlay.live').toList();
    expect(live.length, 1);
    final line =
        ((live.single['params'] as Map)['lines'] as List).single as Map;
    expect(line['x1'], closeTo(0.5, 1e-6));
    expect(line['y1'], closeTo(0.25, 1e-6));
    expect(line['x2'], 0.75);
    expect(c.view.value, ViewState.fit, reason: 'the image did not move');
    expect(requests.where((r) => r['t'] == 'overlay.update'), isEmpty);
    await g.up();
    await t.pump();
    expect(requests.last['t'], 'overlay.update');
  });

  group('failed requests roll back', () {
    for (final err in <Object>[
      const HubError(HubErrorCode.invalid, 'Nope'),
      StateError('socket'),
    ]) {
      test('updateGuide with ${err.runtimeType}', () async {
        failWith = err;
        final ok = await c.updateGuide('g1', {'cols': 9});
        await Future<void>.delayed(Duration.zero);
        expect(ok, isFalse);
        expect(c.scene.overlays.first.params['cols'], 4);
        expect(c.liveOverlays.value.first.params['cols'], 4);
        expect(toasts, hasLength(1));
        expect(
          toasts.single,
          err is HubError ? 'Nope' : "Couldn't reach the TV",
        );
      });

      test('setGuidesHidden with ${err.runtimeType}', () async {
        failWith = err;
        final ok = await c.setGuidesHidden(true);
        await Future<void>.delayed(Duration.zero);
        expect(ok, isFalse);
        expect(c.scene.guidesHidden, isFalse);
        expect(toasts, hasLength(1));
      });
    }

    test('a newer remote update is not overwritten by the rollback', () async {
      gate = Completer<void>();
      failWith = StateError('late');
      final f = c.updateGuide('g1', {'cols': 9});
      expect(c.scene.overlays.first.params['cols'], 9);
      c.debugHandleEvent({
        't': 'event',
        'module': 'scene',
        'kind': 'overlay.updated',
        'data': {
          'id': 'g1',
          'params': {'cols': 12, 'rows': 4},
          'rev': 20,
        },
      });
      gate!.complete();
      expect(await f, isFalse);
      expect(c.scene.overlays.first.params['cols'], 12);
    });

    test('remote live frames apply again after a restore', () {
      c.liveGuide('g1', {'cols': 5});
      c.debugHandleEvent({
        't': 'overlay.live',
        'id': 'g1',
        'params': {'cols': 8},
      });
      expect(c.liveOverlays.value.first.params['cols'], 5, reason: 'dragging');
      c.debugHandleEvent({
        't': 'event',
        'module': 'scene',
        'kind': 'scene.restored',
        'data': {'scene': c.scene.toJson(), 'rev': 30},
      });
      c.debugHandleEvent({
        't': 'overlay.live',
        'id': 'g1',
        'params': {'cols': 8},
      });
      expect(c.liveOverlays.value.first.params['cols'], 8);
    });
  });

  testWidgets('a cancelled handle drag sends the original lines', (t) async {
    const original = {'x1': 0.25, 'y1': 0.5, 'x2': 0.75, 'y2': 0.5};
    c.scene = const Scene(
      imageId: 'img',
      overlays: [
        OverlaySpec(
          id: 'cl',
          kind: 'custom_lines',
          params: {
            'lines': [original],
          },
        ),
      ],
    );
    c.liveOverlays.value = c.scene.overlays;
    c.startEditingGuide('cl');
    final img = (await t.runAsync(
      () => createTestImage(width: 160, height: 90),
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
    final box = t.getTopLeft(find.byKey(const ValueKey('scene-preview')));
    final g = await t.startGesture(box + const Offset(82, 90));
    await g.moveTo(box + const Offset(160, 45));
    await t.pump();
    final moved =
        (c.liveOverlays.value.single.params['lines'] as List).single as Map;
    expect(moved['x1'], isNot(0.25));
    await g.cancel();
    await t.pump();
    expect(requests.last['t'], 'overlay.update');
    expect(
      ((requests.last['params'] as Map)['lines'] as List).single,
      original,
    );
    final shown =
        (c.liveOverlays.value.single.params['lines'] as List).single as Map;
    expect(shown, original);
  });

  testWidgets('add tiles are disabled at 12 guides with the reason', (t) async {
    c.scene = Scene(
      imageId: 'img',
      overlays: [
        for (var i = 0; i < 12; i++) OverlaySpec(id: 'g$i', kind: 'thirds'),
      ],
    );
    await pumpPanel(t);
    expect(find.text('Guide limit reached (12)'), findsOneWidget);
    await t.tap(
      find.byKey(const ValueKey('guide-add-grid')),
      warnIfMissed: false,
    );
    await t.pump();
    expect(requests, isEmpty);
  });

  group('TV viewer', () {
    testWidgets('adopts overlays from the module and its live notifier', (
      t,
    ) async {
      final db = HubDatabase.inMemory();
      final dir = (await t.runAsync(
        () => Directory.systemTemp.createTemp('drawaid_ovadopt_'),
      ))!;
      final module = SceneModule(
        db: db,
        images: ImageStore(db: db, dir: dir),
        now: DateTime.now,
      );
      final img = (await t.runAsync(
        () => createTestImage(width: 8, height: 4),
      ))!;
      final counting = _Counting();
      await t.pumpWidget(
        MaterialApp(
          home: TvViewer(
            module: module,
            decoder: (_) async => img,
            registry: OverlayRendererRegistry({'grid': counting}),
          ),
        ),
      );
      expect(counting.paints, 0);
      module.overlays.value = const [
        OverlaySpec(id: 'a', kind: 'grid', params: {'cols': 3}),
      ];
      await t.pump();
      final first = counting.paints;
      expect(first, greaterThan(0));
      module.overlays.value = const [
        OverlaySpec(id: 'a', kind: 'grid', params: {'cols': 5}),
      ];
      await t.pump();
      expect(counting.paints, greaterThan(first));
      expect(counting.lastCols, 5);
    });

    testWidgets('a live overlay change repaints without scene notifications', (
      t,
    ) async {
      final db = HubDatabase.inMemory();
      final dir = (await t.runAsync(
        () => Directory.systemTemp.createTemp('drawaid_ovview_'),
      ))!;
      final module = SceneModule(
        db: db,
        images: ImageStore(db: db, dir: dir),
        now: DateTime.now,
      );
      final img = (await t.runAsync(
        () => createTestImage(width: 8, height: 4),
      ))!;
      await t.pumpWidget(
        MaterialApp(
          home: TvViewer(module: module, decoder: (_) async => img),
        ),
      );
      module.overlays.value = const [
        OverlaySpec(id: 'a', kind: 'grid', params: {'cols': 3, 'rows': 3}),
      ];
      await t.pump();
      var scenePings = 0;
      module.sceneState.addListener(() => scenePings++);
      final overlay = t.renderObject<RenderBox>(
        find
            .descendant(
              of: find.byType(SceneCanvas),
              matching: find.byType(CustomPaint),
            )
            .last,
      );
      expect(overlay, paints..path());
      module.overlays.value = const [
        OverlaySpec(id: 'a', kind: 'grid', params: {'cols': 6, 'rows': 3}),
      ];
      expect(
        overlay.debugNeedsPaint,
        isTrue,
        reason: 'the overlay layer is marked dirty',
      );
      await t.pump();
      expect(scenePings, 0);
      expect(overlay, paints..path());
    });
  });
}

class _Counting extends OverlayRenderer {
  int paints = 0;
  Object? lastCols;
  @override
  void paint(OverlayRenderContext context, OverlaySpec spec) {
    paints++;
    lastCols = spec.params['cols'];
  }
}
