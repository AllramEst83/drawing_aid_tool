import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/phone/scene/scene_preview.dart';
import 'package:drawing_aid_tool/phone/settings/phone_settings.dart';
import 'package:drawing_aid_tool/phone/theme/phone_theme.dart';
import 'package:drawing_aid_tool/phone/tools/crop_editor.dart';
import 'package:drawing_aid_tool/phone/tools/frame_panel.dart';
import 'package:drawing_aid_tool/phone/tools/tool_panel_registry.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_phone_harness.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

Map<String, Object?> crop(double x, double y, double w, double h) => {
  'x': x,
  'y': y,
  'w': w,
  'h': h,
};

void main() {
  group('server', () {
    late Directory dir;
    late TestHubRig rig;
    late TestPhone a;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('drawaid_frame2_');
      rig = await TestHubRig.start(imageDir: dir, withScene: true);
      await rig.addImage('img_a');
      await rig.addImage('img_b');
      a = await rig.onboardPhone('A');
    });
    tearDown(() async {
      await rig.dispose();
      await dir.delete(recursive: true);
    });

    test('stale imageId is a conflict; matching id works', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      await a.request('image.select', {'imageId': 'img_b'});
      final stale = await a.request('crop.set', {
        ...crop(0, 0, 0.5, 0.5),
        'imageId': 'img_a',
      });
      expect(stale['code'], HubErrorCode.conflict);
      final staleReset = await a.request('crop.reset', {'imageId': 'img_a'});
      expect(staleReset['code'], HubErrorCode.conflict);
      expect(rig.scene!.current.crop, Crop.full);
      final ok = await a.request('crop.set', {
        ...crop(0, 0, 0.5, 0.5),
        'imageId': 'img_b',
      });
      expect(ok['t'], HubMsg.ok);
    });

    test('an equal crop is a no-op: no step, no revision', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      final rev = rig.scene!.current.rev;
      final r = await a.request('crop.set', crop(0, 0, 1, 1));
      expect(r['t'], HubMsg.ok);
      final r2 = await a.request('crop.reset');
      expect(r2['t'], HubMsg.ok);
      expect(rig.scene!.current.rev, rev);
      final u = await a.request('scene.undo');
      expect(u['result']['label'], 'Image changed');
    });

    test('clearImage and resetScene reset the crop', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      await a.request('crop.set', crop(0, 0, 0.5, 0.5));
      await rig.scene!.clearImage('img_a');
      expect(rig.scene!.current.crop, Crop.full);
      await a.request('image.select', {'imageId': 'img_b'});
      await a.request('crop.set', crop(0, 0, 0.5, 0.5));
      await rig.scene!.resetScene();
      expect(rig.scene!.current.crop, Crop.full);
    });

    test('an invalid restored crop falls back to the full image', () async {
      final bad = Scene(imageId: 'img_a', crop: const Crop(w: 0, h: 0));
      await rig.db.saveSceneJson(jsonEncode(bad.toJson()), 1);
      await rig.scene!.restore();
      expect(rig.scene!.current.imageId, 'img_a');
      expect(rig.scene!.current.crop, Crop.full);
    });

    test('an invalid saved-scene crop falls back when loaded', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      final json = jsonEncode(
        SceneSnapshot.of(
          Scene(imageId: 'img_a', crop: const Crop(x: 2, w: 0.5, h: 0)),
        ).toJson(),
      );
      await rig.db.insertSavedScene(
        id: 'scn_x',
        name: 'bad',
        json: json,
        nowMs: 1,
      );
      final r = await a.request('scene.load', {'id': 'scn_x'});
      expect(r['t'], HubMsg.ok);
      expect(rig.scene!.current.crop, Crop.full);
    });
  });

  group('phone', () {
    late List<Map<String, Object?>> requests;
    late PhoneAppController c;

    PhoneAppController controllerFor(WidgetTester t) {
      requests = [];
      final client = HubClient(
        tokenStore: MemoryHubTokenStore(),
        clientName: 'UI',
        scanner: _NoScan(),
      );
      client.state.value = const HubClientState(
        phase: HubConnectionPhase.connected,
        hubId: 'h1',
        hubName: 'TV',
        knownPairing: true,
        device: DeviceInfo(
          id: 'me',
          name: 'Me',
          role: DeviceRole.owner,
          online: true,
        ),
      );
      c = PhoneAppController(
        client: client,
        sendRequest: (type, args) async {
          requests.add({'t': type, ...args});
          return {};
        },
      );
      c.scene = const Scene(imageId: 'img_1', rev: 3);
      addTearDown(() async {
        c.dispose();
      });
      return c;
    }

    Future<ui.Image> image(WidgetTester t, int w, int h) async =>
        (await t.runAsync(() => createTestImage(width: w, height: h)))!;

    Future<void> pumpPanel(WidgetTester t, {bool online = true}) async {
      final tools = ToolPanelContext(
        controller: c,
        online: online,
        close: () {},
        settings: PhoneSettingsController(),
      );
      await t.pumpWidget(
        MaterialApp(
          theme: PhoneTheme.light(),
          home: Scaffold(
            body: ListenableBuilder(
              listenable: c,
              builder: (context, _) =>
                  SingleChildScrollView(child: FramePanel(tools: tools)),
            ),
          ),
        ),
      );
    }

    testWidgets('panel Reset: crop.reset, view.reset, background.set', (
      t,
    ) async {
      controllerFor(t);
      c.scene = c.scene.copyWith(
        crop: const Crop(w: 0.5, h: 0.5),
        background: const Background(color: '#FFFFFF'),
      );
      final tools = ToolPanelContext(controller: c, online: true, close: () {});
      await framePanel().onReset!(tools);
      expect(requests.map((r) => r['t']), [
        'crop.reset',
        'view.reset',
        'background.set',
      ]);
      expect(requests.last['color'], 'black');
      expect(requests.first['imageId'], 'img_1');
    });

    testWidgets('panel Reset stops at the first failure', (t) async {
      controllerFor(t);
      c.scene = c.scene.copyWith(crop: const Crop(w: 0.5, h: 0.5));
      c.gestureActive = true; // View resets refuse; crop reset goes through.
      final tools = ToolPanelContext(controller: c, online: true, close: () {});
      await expectLater(framePanel().onReset!(tools), throwsStateError);
      expect(requests.map((r) => r['t']), ['crop.reset']);
    });

    testWidgets('swatches send the colour, also without an image', (t) async {
      controllerFor(t);
      c.scene = const Scene();
      await pumpPanel(t);
      for (final name in ['white', 'grey18', 'black']) {
        await t.tap(find.byKey(ValueKey('frame-bg-$name')));
        await t.pump();
        expect(requests.last['t'], 'background.set');
        expect(requests.last['color'], name);
      }
      expect(find.text('Grey 18%'), findsOneWidget);
    });

    testWidgets('Crop opens the editor; Reset crop and Fill send requests', (
      t,
    ) async {
      controllerFor(t);
      c.imageSize = const ui.Size(400, 300);
      await pumpPanel(t);
      await t.tap(find.byKey(const ValueKey('frame-fill')));
      await t.pump();
      expect(requests.last['t'], 'view.set');
      await t.tap(find.byKey(const ValueKey('frame-reset-crop')));
      await t.pump();
      expect(requests.last['t'], 'crop.reset');
      await t.tap(find.byKey(const ValueKey('frame-crop')));
      await t.pumpAndSettle();
      expect(find.byType(CropEditor), findsOneWidget);
    });

    testWidgets('a failed action says so', (t) async {
      controllerFor(t);
      c.imageSize = null; // Fill has nothing to work with: false.
      await pumpPanel(t);
      await t.tap(find.byKey(const ValueKey('frame-fill')));
      await t.pump();
      expect(find.text('Could not reach the TV, try again'), findsOneWidget);
    });

    testWidgets('fill with a crop and rot 90', (t) async {
      controllerFor(t);
      c.imageSize = const ui.Size(400, 300);
      c.scene = c.scene.copyWith(crop: const Crop(w: 0.5, h: 1));
      c.view.value = const ViewState(rot: 90);
      await c.fill();
      final v = requests.last['v'] as Map;
      expect(v['rot'], 90);
      expect(
        v['scale'] as double,
        closeTo(
          fillScale(const ui.Size(200, 300), const ui.Size(1600, 900), rot: 90),
          1e-9,
        ),
      );
    });

    testWidgets('fill uses the overscan from the TV settings', (t) async {
      controllerFor(t);
      c.imageSize = const ui.Size(400, 300);
      c.debugHandleEvent({
        't': 'event',
        'module': 'settings',
        'kind': 'settings.changed',
        'data': {
          'settings': {
            'overscan': {'left': 5, 'right': 5, 'top': 0, 'bottom': 0},
            'background': 'grey18',
          },
        },
      });
      expect(c.defaultBackground, 'grey18');
      await c.fill();
      expect(
        (requests.last['v'] as Map)['scale'] as double,
        closeTo(
          fillScale(const ui.Size(400, 300), const ui.Size(1440, 900)),
          1e-9,
        ),
      );
    });

    testWidgets('refusals return false', (t) async {
      controllerFor(t);
      c.scene = const Scene();
      expect(await c.mirror(), isFalse);
      expect(await c.fitView(), isFalse);
      expect(await c.rotateBy(90), isFalse);
      expect(await c.resetView(), isFalse);
      expect(await c.setCrop(const Crop(w: 0.5)), isFalse);
      expect(await c.resetCrop(), isFalse);
      expect(await c.fill(), isFalse);
      expect(requests, isEmpty);
    });

    testWidgets('scene.image resets a held crop', (t) async {
      controllerFor(t);
      c.scene = c.scene.copyWith(crop: const Crop(w: 0.5, h: 0.5));
      c.debugHandleEvent({
        't': 'event',
        'module': 'scene',
        'kind': 'scene.image',
        'data': {
          'imageId': 'img_2',
          'v': ViewState.fit.toJson(),
          'rev': 5,
          'by': 'x',
        },
      });
      expect(c.scene.crop, Crop.full);
    });

    testWidgets('preview gestures on a cropped scene use the cropped size', (
      t,
    ) async {
      controllerFor(t);
      const cropRect = Crop(w: 0.25, h: 1);
      c.scene = c.scene.copyWith(crop: cropRect);
      final img = await image(t, 400, 300);
      await t.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 320,
              child: ScenePreview(
                controller: c,
                haptics: false,
                loader: (_) async => img.clone(),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      await t.pump();
      final box = find.byKey(const ValueKey('scene-preview'));
      final size = t.getSize(box);
      final centre = t.getCenter(box);
      final local = size.center(ui.Offset.zero);
      final g = await t.startGesture(centre);
      await g.moveBy(const Offset(40, 0));
      await t.pump();
      await t.pump(const Duration(milliseconds: 20));
      await g.up();
      final expected = viewFromGesture(
        ViewState.fit,
        croppedSize(const ui.Size(400, 300), cropRect),
        size,
        [local],
        [local + const Offset(40, 0)],
      );
      expect(c.view.value.cx, closeTo(expected.cx, 1e-9));
      expect(c.view.value.cy, closeTo(expected.cy, 1e-9));
    });

    testWidgets('a remote crop cancels a gesture: release sends nothing', (
      t,
    ) async {
      controllerFor(t);
      final img = await image(t, 400, 300);
      await t.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 320,
              child: ScenePreview(
                controller: c,
                haptics: false,
                loader: (_) async => img.clone(),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      await t.pump();
      final g = await t.startGesture(
        t.getCenter(find.byKey(const ValueKey('scene-preview'))),
      );
      await g.moveBy(const Offset(30, 0));
      await t.pump();
      c.debugHandleEvent({
        't': 'event',
        'module': 'scene',
        'kind': 'crop.changed',
        'data': {
          'crop': const Crop(w: 0.5, h: 0.5).toJson(),
          'view': ViewState.fit.toJson(),
          'rev': 9,
          'by': 'other',
        },
      });
      await t.pump();
      await g.up();
      await t.pump();
      expect(requests.where((r) => r['t'] == 'view.set'), isEmpty);
      expect(c.view.value, ViewState.fit);
    });

    Future<void> openEditor(WidgetTester t, {int w = 400, int h = 300}) async {
      final img = await image(t, w, h);
      await t.binding.setSurfaceSize(const Size(500, 700));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(
        MaterialApp(
          theme: PhoneTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                key: const ValueKey('open'),
                onPressed: () => CropEditor.open(
                  context,
                  controller: c,
                  loader: (_) async => img.clone(),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.byKey(const ValueKey('open')));
      await t.pumpAndSettle();
    }

    testWidgets('the editor closes when the image changes', (t) async {
      controllerFor(t);
      await openEditor(t);
      expect(find.byType(CropEditor), findsOneWidget);
      c.debugHandleEvent({
        't': 'event',
        'module': 'scene',
        'kind': 'scene.image',
        'data': {
          'imageId': 'img_2',
          'v': ViewState.fit.toJson(),
          'rev': 5,
          'by': 'x',
        },
      });
      await t.pumpAndSettle();
      expect(find.byType(CropEditor), findsNothing);
      expect(find.text('The image changed on the TV'), findsOneWidget);
    });

    testWidgets('handles of a small crop sit outside and can be hit', (
      t,
    ) async {
      controllerFor(t);
      await openEditor(t);
      // Shrink to the minimum from the bottom right and the top left.
      Future<void> drag(String key, Offset by) async {
        final g = await t.startGesture(t.getCenter(find.byKey(ValueKey(key))));
        await g.moveBy(const Offset(1, 1));
        await g.moveBy(by);
        await g.up();
        await t.pump();
      }

      await drag('crop-handle-bottomRight', const Offset(-2000, -2000));
      final move = t.getRect(find.byKey(const ValueKey('crop-move')));
      expect(move.width, lessThan(96));
      final left = t.getRect(find.byKey(const ValueKey('crop-handle-left')));
      expect(left.right, lessThanOrEqualTo(move.left + 24.5));
      expect(left.center.dx, lessThan(move.left));
      // Grow again from the outside handle: it must reach the gesture.
      await drag('crop-handle-bottomRight', const Offset(60, 60));
      final grown = t.getRect(find.byKey(const ValueKey('crop-move')));
      expect(grown.width, greaterThan(move.width));
      // Semantics labels exist.
      expect(find.bySemanticsLabel('Move crop area'), findsOneWidget);
      expect(find.bySemanticsLabel('Crop handle top left'), findsOneWidget);
    });

    testWidgets('a preset that does not fit leaves the crop alone', (t) async {
      controllerFor(t);
      await openEditor(t, w: 4000, h: 100);
      await t.tap(find.byKey(const ValueKey('crop-preset-square')));
      await t.pump();
      // 4000x100 is 40:1; 1:1 would be 0.025 wide: refused.
      expect(find.text('That shape does not fit this image.'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('crop-apply')));
      await t.pumpAndSettle();
      expect(requests.last['w'], 1.0);
    });
  });
}
