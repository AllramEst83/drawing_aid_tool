import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/phone/settings/phone_settings.dart';
import 'package:drawing_aid_tool/phone/theme/phone_theme.dart';
import 'package:drawing_aid_tool/phone/tools/active_tool_chips.dart';
import 'package:drawing_aid_tool/phone/tools/crop_editor.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_phone_harness.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

Map<String, Object?> cropArgs(double x, double y, double w, double h) => {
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
    late TestPhone b;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('drawaid_frame_');
      rig = await TestHubRig.start(imageDir: dir, withScene: true);
      await rig.addImage('img_a');
      a = await rig.onboardPhone('A');
      b = await rig.onboardPhone('B');
    });
    tearDown(() async {
      await rig.dispose();
      await dir.delete(recursive: true);
    });

    test('crop.set: event to all, view reset to fit keeping flips', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      await a.request('view.set', {
        'v': const ViewState(scale: 3, cx: 0.2, rot: 90, flipH: true).toJson(),
      });
      final r = await a.request('crop.set', cropArgs(0.25, 0.25, 0.5, 0.5));
      expect(r['t'], HubMsg.ok);
      final ev = await b.waitFor((m) => m['kind'] == 'crop.changed');
      final d = ev['data'] as Map;
      expect(d['crop'], const Crop(x: 0.25, y: 0.25, w: 0.5, h: 0.5).toJson());
      expect(d['view'], const ViewState(rot: 90, flipH: true).toJson());
      expect(
        rig.scene!.current.crop,
        const Crop(x: 0.25, y: 0.25, w: 0.5, h: 0.5),
      );
      expect(rig.scene!.view.value, const ViewState(rot: 90, flipH: true));
    });

    test('bad crops are invalid and leave the scene unchanged', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      final before = rig.scene!.current;
      for (final args in <Map<String, Object?>>[
        cropArgs(0, 0, 0.01, 1),
        {'x': null, 'y': 0, 'w': 1, 'h': 1},
        cropArgs(1.2, 0, 0.5, 0.5),
        {'x': 'a', 'y': 0, 'w': 1, 'h': 1},
        {'x': 0, 'y': 0},
      ]) {
        final r = await a.request('crop.set', args);
        expect(r['code'], HubErrorCode.invalid, reason: '$args');
      }
      expect(rig.scene!.current, before);
    });

    test('rounding error is clamped and accepted', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      final r = await a.request(
        'crop.set',
        cropArgs(0.5000001, 0, 0.5, 1.0000001),
      );
      expect(r['t'], HubMsg.ok);
      final c = rig.scene!.current.crop;
      expect(c.x + c.w, lessThanOrEqualTo(1.0));
      expect(c.h, 1.0);
    });

    test('undo crop restores the previous crop and view', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      await a.request('view.set', {'v': const ViewState(scale: 2).toJson()});
      await a.request('crop.set', cropArgs(0, 0, 0.5, 0.5));
      final u = await a.request('scene.undo');
      expect(u['result']['label'], 'Crop changed');
      expect(rig.scene!.current.crop, Crop.full);
      expect(rig.scene!.view.value.scale, 2);
    });

    test('crop.reset restores the full image; no image is invalid', () async {
      final none = await a.request('crop.set', cropArgs(0, 0, 0.5, 0.5));
      expect(none['code'], HubErrorCode.invalid);
      final none2 = await a.request('crop.reset');
      expect(none2['code'], HubErrorCode.invalid);
      await a.request('image.select', {'imageId': 'img_a'});
      await a.request('crop.set', cropArgs(0, 0, 0.5, 0.5));
      final r = await a.request('crop.reset');
      expect(r['t'], HubMsg.ok);
      expect(rig.scene!.current.crop, Crop.full);
    });

    test('selecting another image shows it uncropped', () async {
      await rig.addImage('img_b');
      await a.request('image.select', {'imageId': 'img_a'});
      await a.request('crop.set', cropArgs(0, 0, 0.5, 0.5));
      await a.request('image.select', {'imageId': 'img_b'});
      expect(rig.scene!.current.crop, Crop.full);
    });

    test('background.set: three colours, undoable, invalid rejected', () async {
      final w = await a.request('background.set', {'color': 'white'});
      expect(w['t'], HubMsg.ok);
      final ev = await b.waitFor((m) => m['kind'] == 'background.changed');
      expect((ev['data'] as Map)['color'], '#FFFFFF');
      expect(rig.scene!.current.background.color, '#FFFFFF');
      await a.request('background.set', {'color': 'grey18'});
      expect(rig.scene!.current.background.color, '#2E2E2E');
      for (final bad in ['red', '', null, 3]) {
        final r = await a.request('background.set', {'color': bad});
        expect(r['code'], HubErrorCode.invalid);
      }
      final u = await a.request('scene.undo');
      expect(u['result']['label'], 'Background changed');
      expect(rig.scene!.current.background.color, '#FFFFFF');
    });

    test('crop is saved with the scene', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      await a.request('crop.set', cropArgs(0.1, 0.2, 0.5, 0.6));
      await a.request('background.set', {'color': 'white'});
      await rig.scene!.flush();
      final saved = Scene.fromJson(jsonDecode((await rig.db.loadSceneJson())!));
      expect(saved.crop, const Crop(x: 0.1, y: 0.2, w: 0.5, h: 0.6));
      expect(saved.background.color, '#FFFFFF');
    });
  });

  group('phone', () {
    late List<Map<String, Object?>> requests;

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
      final c = PhoneAppController(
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

    Future<void> openEditor(
      WidgetTester t,
      PhoneAppController c, {
      PhoneSettings settings = const PhoneSettings(),
      int w = 400,
      int h = 300,
    }) async {
      final image = (await t.runAsync(
        () => createTestImage(width: w, height: h),
      ))!;
      await t.binding.setSurfaceSize(const Size(500, 700));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(
        MaterialApp(
          theme: PhoneTheme.light(),
          home: CropEditor(
            controller: c,
            settings: PhoneSettingsController(settings),
            loader: (_) async => image.clone(),
          ),
        ),
      );
      await t.pump();
      await t.pump();
    }

    Future<void> drag(WidgetTester t, String key, Offset by) async {
      final g = await t.startGesture(t.getCenter(find.byKey(ValueKey(key))));
      await g.moveBy(const Offset(1, 1));
      await g.moveBy(by);
      await g.up();
      await t.pump();
    }

    testWidgets('handles are at least 48 dp; apply sends the crop', (t) async {
      final c = controllerFor(t);
      await openEditor(t, c);
      for (final h in CropHandle.values.where((h) => h != CropHandle.move)) {
        final s = t.getSize(find.byKey(ValueKey('crop-handle-${h.name}')));
        expect(s.width, greaterThanOrEqualTo(48));
        expect(s.height, greaterThanOrEqualTo(48));
      }
      await drag(t, 'crop-handle-topLeft', const Offset(60, 40));
      await t.tap(find.byKey(const ValueKey('crop-apply')));
      await t.pump();
      expect(requests.last['t'], 'crop.set');
      expect(requests.last['x'] as double, greaterThan(0.1));
      expect(requests.last['w'] as double, lessThan(0.9));
      expect(c.scene.crop.x, requests.last['x']);
    });

    testWidgets('move, minimum size, cancel sends nothing', (t) async {
      final c = controllerFor(t);
      await openEditor(t, c);
      await drag(t, 'crop-handle-right', const Offset(-2000, 0));
      await drag(t, 'crop-handle-bottom', const Offset(0, -2000));
      await drag(t, 'crop-move', const Offset(100, 100));
      await t.tap(find.byKey(const ValueKey('crop-cancel')));
      await t.pumpAndSettle();
      expect(requests, isEmpty);
    });

    testWidgets('1:1 preset on a 4:3 image is a centred square', (t) async {
      final c = controllerFor(t);
      await openEditor(t, c);
      await t.tap(find.byKey(const ValueKey('crop-preset-square')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('crop-apply')));
      await t.pump();
      expect(requests.last['w'], closeTo(0.75, 1e-9));
      expect(requests.last['h'], 1.0);
    });

    testWidgets('aspect lock keeps the ratio on a corner drag', (t) async {
      final c = controllerFor(t);
      await openEditor(t, c);
      await t.tap(find.byKey(const ValueKey('crop-preset-threeTwo')));
      await t.pump();
      await drag(t, 'crop-handle-bottomRight', const Offset(-40, -10));
      await t.tap(find.byKey(const ValueKey('crop-apply')));
      await t.pump();
      final r = requests.last;
      expect(
        ((r['w'] as double) * 400) / ((r['h'] as double) * 300),
        closeTo(1.5, 1e-6),
      );
    });

    testWidgets('Free removes the lock', (t) async {
      final c = controllerFor(t);
      await openEditor(t, c);
      await t.tap(find.byKey(const ValueKey('crop-preset-square')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('crop-preset-free')));
      await t.pump();
      await drag(t, 'crop-handle-right', const Offset(-60, 0));
      await t.tap(find.byKey(const ValueKey('crop-apply')));
      await t.pump();
      expect(requests.last['h'], 1.0);
      expect(requests.last['w'] as double, lessThan(0.7));
    });

    testWidgets('Paper preset uses the phone settings', (t) async {
      final c = controllerFor(t);
      await openEditor(t, c);
      await t.ensureVisible(find.byKey(const ValueKey('crop-preset-paper')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('crop-preset-paper')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('crop-apply')));
      await t.pump();
      final r = requests.last;
      // Portrait A4 (the default) on a 400x300 image.
      expect(
        ((r['w'] as double) * 400) / ((r['h'] as double) * 300),
        closeTo(1 / 1.41421356, 1e-6),
      );
    });

    testWidgets('Reset crop sends crop.reset', (t) async {
      final c = controllerFor(t);
      c.scene = c.scene.copyWith(crop: const Crop(w: 0.5, h: 0.5));
      await openEditor(t, c);
      await t.tap(find.byKey(const ValueKey('crop-reset')));
      await t.pump();
      expect(requests.last['t'], 'crop.reset');
      expect(c.scene.crop, Crop.full);
    });

    testWidgets('chips for crop and background clear them', (t) async {
      final c = controllerFor(t);
      expect(sceneChips(c), isEmpty);
      c.scene = c.scene.copyWith(
        crop: const Crop(w: 0.5, h: 0.5),
        background: const Background(color: '#FFFFFF'),
      );
      final chips = sceneChips(c);
      expect(chips.map((e) => e.label), ['Crop', 'Background']);
      chips[0].onClear();
      chips[1].onClear();
      await t.pump();
      expect(requests.map((r) => r['t']), ['crop.reset', 'background.set']);
      expect(requests.last['color'], 'black');
    });

    testWidgets('Fill covers the screen; Fit shows the whole image', (t) async {
      final c = controllerFor(t);
      c.imageSize = const ui.Size(400, 300);
      await c.fill();
      expect(requests.last['t'], 'view.set');
      expect(
        (requests.last['v'] as Map)['scale'] as double,
        closeTo((16 / 9) / (4 / 3), 1e-9),
      );
      await c.fitView();
      expect((requests.last['v'] as Map)['scale'], 1);
    });

    testWidgets('crop.changed and background.changed update the scene', (
      t,
    ) async {
      final c = controllerFor(t);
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
      expect(c.scene.crop, const Crop(w: 0.5, h: 0.5));
      expect(c.scene.rev, 9);
      c.debugHandleEvent({
        't': 'event',
        'module': 'scene',
        'kind': 'background.changed',
        'data': {'color': '#FFFFFF', 'rev': 10, 'by': 'other'},
      });
      expect(c.scene.background.color, '#FFFFFF');
    });
  });
}
