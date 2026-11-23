import 'dart:async';
import 'dart:ui' as ui;

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/phone/picker/picker_panel.dart';
import 'package:drawing_aid_tool/phone/picker/pixel_source.dart';
import 'package:drawing_aid_tool/phone/scene/scene_preview.dart';
import 'package:drawing_aid_tool/phone/screens/main_screen.dart';
import 'package:drawing_aid_tool/phone/images/share_intake.dart';
import 'package:drawing_aid_tool/phone/images/uploader.dart';
import 'package:drawing_aid_tool/phone/settings/phone_settings.dart';
import 'package:drawing_aid_tool/phone/tools/tool_panel_registry.dart';
import 'package:drawing_aid_tool/phone/tools/values_panel.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

const _w = 160;
const _h = 90;

/// Pixel (x, y) is R=x, G=y, B=50.
PixelSource synthetic() {
  final b = Uint8List(_w * _h * 4);
  for (var y = 0; y < _h; y++) {
    for (var x = 0; x < _w; x++) {
      final i = (y * _w + x) * 4;
      b[i] = x;
      b[i + 1] = y;
      b[i + 2] = 50;
      b[i + 3] = 255;
    }
  }
  return PixelSource(b, _w, _h);
}

class _NoShare extends ShareIntake {
  @override
  void listen() {}

  @override
  void stop() {}

  @override
  Future<List<UploadSource>> takePending() async => [];
}

void main() {
  late List<Map<String, Object?>> sent;
  late List<Map<String, Object?>> requests;
  late List<String> toasts;
  late PhoneAppController c;
  late HubClient client;
  late int paletteRuns;
  Object? failWith;

  setUp(() {
    sent = [];
    requests = [];
    toasts = [];
    paletteRuns = 0;
    failWith = null;
    client = HubClient(
      tokenStore: MemoryHubTokenStore(),
      clientName: 'UI',
      scanner: _NoScan(),
    );
    client.state.value = const HubClientState(
      phase: HubConnectionPhase.connected,
      hubName: 'TV',
      device: DeviceInfo(
        id: 'me',
        name: 'Me',
        role: DeviceRole.owner,
        online: true,
      ),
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
    c.picker.decoder = (_) async => synthetic();
    c.picker.paletteRunner = (s, crop) async {
      paletteRuns++;
      return paletteOfImage(s.rgba, s.width, s.height, crop);
    };
    c.toasts.listen(toasts.add);
    addTearDown(() async {
      c.dispose();
      await client.dispose();
    });
  });

  Future<void> pumpPreview(WidgetTester t, {Crop crop = Crop.full}) async {
    final img = (await t.runAsync(
      () => createTestImage(width: _w, height: _h),
    ))!;
    c.scene = Scene(imageId: 'img_1', rev: 4, crop: crop);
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
    await t.pump();
    expect(c.picker.ready, isTrue);
  }

  Offset origin(WidgetTester t) =>
      t.getTopLeft(find.byKey(const ValueKey('scene-preview')));

  const canvas = Size(320, 180);

  /// Holds a finger where image pixel ([px], [py]) of the cropped frame is
  /// on screen with the current view.
  Future<TestGesture> holdAtPixel(
    WidgetTester t,
    double px,
    double py, {
    Size frame = const Size(160, 90),
  }) async {
    final at = imageToScreen(
      c.view.value,
      frame,
      canvas,
      Offset(px / frame.width, py / frame.height),
    );
    return t.startGesture(origin(t) + at);
  }

  group('picking', () {
    testWidgets('hold reads the pixel, loupe shows, release keeps it', (
      t,
    ) async {
      await pumpPreview(t);
      c.picker.enter();
      await t.pump();
      expect(find.byKey(const ValueKey('picker-loupe')), findsNothing);
      final g = await holdAtPixel(t, 50.5, 30.5);
      await t.pump();
      expect(find.byKey(const ValueKey('picker-loupe')), findsOneWidget);
      expect(c.picker.reading!.hex, '#321E32');
      expect(c.picker.reading!.rgb, 'R 50 G 30 B 50');
      await g.moveTo(origin(t) + const Offset(2 * 60.5, 2 * 40.5));
      await t.pump();
      expect(c.picker.reading!.hex, '#3C2832');
      await g.up();
      await t.pump();
      expect(find.byKey(const ValueKey('picker-loupe')), findsNothing);
      expect(c.picker.reading!.hex, '#3C2832');
      expect(sent, isEmpty, reason: 'picking sends no frame');
      expect(requests, isEmpty, reason: 'picking sends no request');
    });

    testWidgets('pan and pinch are off while picking', (t) async {
      await pumpPreview(t);
      c.picker.enter();
      final g = await t.startGesture(origin(t) + const Offset(160, 90));
      await g.moveBy(const Offset(40, 20));
      await t.pump();
      final h = await t.startGesture(origin(t) + const Offset(200, 90));
      await h.moveBy(const Offset(30, 0));
      await t.pump();
      expect(c.view.value, ViewState.fit);
      await g.up();
      await h.up();
      await t.pump();
      expect(c.view.value, ViewState.fit);
      expect(sent, isEmpty);
      expect(requests, isEmpty);
    });

    for (final view in const {
      'zoom and pan': ViewState(scale: 2.5, cx: 0.4, cy: 0.6),
      'rotate 90': ViewState(rot: 90),
      'rotate 90 and zoom': ViewState(rot: 90, scale: 0.6, cx: 0.45),
      'mirror H': ViewState(flipH: true),
      'mirror V and rotate': ViewState(flipV: true, rot: 180),
      'all': ViewState(scale: 1.7, cx: 0.55, cy: 0.45, rot: 90, flipH: true),
    }.entries) {
      testWidgets('reading matches the pixel under the finger: ${view.key}', (
        t,
      ) async {
        await pumpPreview(t);
        c.view.value = view.value;
        c.picker.enter();
        await t.pump();
        final x = (view.value.cx * 160).floor() + 3;
        final y = (view.value.cy * 90).floor() + 2;
        final g = await holdAtPixel(t, x + 0.5, y + 0.5);
        await t.pump();
        final r = c.picker.reading!;
        expect([r.r, r.g, r.b], [x, y, 50]);
        await g.up();
      });
    }

    testWidgets('crop: reads the cropped frame', (t) async {
      const crop = Crop(x: 0.25, y: 0.5, w: 0.5, h: 0.5);
      await pumpPreview(t, crop: crop);
      c.picker.enter();
      await t.pump();
      // Frame is 80x45 px; frame pixel (10, 5) is image pixel (50, 50).
      final frame = croppedSize(const Size(160, 90), crop);
      final g = await holdAtPixel(t, 10.5, 5.5, frame: frame);
      await t.pump();
      expect(c.picker.reading!.rgb, 'R 50 G 50 B 50');
      await g.up();
    });

    testWidgets('finger outside the image: no reading, loupe hidden', (
      t,
    ) async {
      await pumpPreview(t);
      c.view.value = const ViewState(scale: 0.5);
      c.picker.enter();
      await t.pump();
      final g = await t.startGesture(origin(t) + const Offset(160, 90));
      await t.pump();
      final kept = c.picker.reading!.hex;
      expect(find.byKey(const ValueKey('picker-loupe')), findsOneWidget);
      await g.moveTo(origin(t) + const Offset(5, 5));
      await t.pump();
      expect(find.byKey(const ValueKey('picker-loupe')), findsNothing);
      expect(c.picker.reading!.hex, kept);
      await g.up();
    });

    testWidgets('outside picker mode a touch pans as before', (t) async {
      await pumpPreview(t);
      final g = await t.startGesture(origin(t) + const Offset(160, 90));
      await g.moveBy(const Offset(30, 0));
      await t.pump();
      expect(c.view.value.cx, isNot(0.5));
      await g.up();
      expect(c.picker.reading, isNull);
    });
  });

  group('state', () {
    testWidgets('image change resets reading, palette and mode', (t) async {
      await pumpPreview(t);
      await t.pump();
      c.picker.enter();
      c.picker.pick(const Offset(0.5, 0.5));
      expect(c.picker.palette, isNotNull);
      c.picker.imageChanged(null);
      expect(c.picker.mode, isFalse);
      expect(c.picker.reading, isNull);
      expect(c.picker.palette, isNull);
      expect(c.picker.ready, isFalse);
    });

    testWidgets('palette recomputes when the crop changes, old list stays', (
      t,
    ) async {
      await pumpPreview(t);
      await t.pump();
      expect(paletteRuns, 1);
      final done = Completer<List<PaletteEntry>>();
      final old = c.picker.palette;
      c.picker.paletteRunner = (s, crop) {
        paletteRuns++;
        return done.future;
      };
      c.scene = c.scene.copyWith(crop: const Crop(w: 0.5));
      c.picker.syncCrop();
      expect(paletteRuns, 2);
      expect(c.picker.palette, same(old), reason: 'old list until ready');
      c.picker.syncCrop();
      expect(paletteRuns, 2, reason: 'same crop is not recomputed');
      done.complete(const [
        PaletteEntry(r: 1, g: 2, b: 3, count: 1, percent: 100),
      ]);
      await t.pump();
      expect(c.picker.palette!.single.hex, '#010203');
    });

    test('pixel source: palette runs in an isolate', () async {
      final p = await synthetic().palette(Crop.full);
      expect(p, isNotEmpty);
      expect(p.length, lessThanOrEqualTo(8));
      expect(p.fold<int>(0, (a, e) => a + e.percent), 100);
    });

    test('pixel source: colourAt maps through the crop', () {
      final s = synthetic();
      final r = s.colourAt(
        const Offset(0, 0),
        const Crop(x: 0.5, y: 0.5, w: 0.5, h: 0.5),
      )!;
      expect(r.rgb, 'R 80 G 45 B 50');
      expect(s.colourAt(const Offset(1.01, 0.5), Crop.full), isNull);
      expect(s.colourAt(const Offset(-0.01, 0.5), Crop.full), isNull);
    });
  });

  group('mark on TV', () {
    Future<void> pick(WidgetTester t) async {
      await pumpPreview(t);
      c.picker.pick(const Offset(0.25, 0.75));
      requests.clear();
    }

    testWidgets('no pins guide yet: adds one with the pin', (t) async {
      await pick(t);
      expect(await c.markPickOnTv(), isTrue);
      expect(requests.single['t'], 'overlay.add');
      expect(requests.single['kind'], 'pins');
      expect((requests.single['params'] as Map)['pins'], [
        {'x': 0.25, 'y': 0.75},
      ]);
    });

    testWidgets('a pins guide exists: updates it', (t) async {
      await pick(t);
      c.scene = c.scene.copyWith(
        overlays: [
          OverlaySpec(
            id: 'p1',
            kind: 'pins',
            params: {
              'pins': [
                {'x': 0.1, 'y': 0.1},
              ],
            },
          ),
        ],
      );
      expect(await c.markPickOnTv(), isTrue);
      expect(requests.single['t'], 'overlay.update');
      expect(requests.single['id'], 'p1');
      expect(((requests.single['params'] as Map)['pins'] as List).length, 2);
    });

    testWidgets('pin limit shows the message and sends nothing', (t) async {
      await pick(t);
      c.scene = c.scene.copyWith(
        overlays: [
          OverlaySpec(
            id: 'p1',
            kind: 'pins',
            params: {
              'pins': [
                for (var i = 0; i < kMaxPins; i++) {'x': 0.1, 'y': 0.1},
              ],
            },
          ),
        ],
      );
      expect(await c.markPickOnTv(), isFalse);
      await t.pump();
      expect(requests, isEmpty);
      expect(toasts, ['Pin limit reached ($kMaxPins)']);
    });

    testWidgets('guide limit shows the message and sends nothing', (t) async {
      await pick(t);
      c.scene = c.scene.copyWith(
        overlays: [
          for (var i = 0; i < kMaxGuides; i++)
            OverlaySpec(id: 'g$i', kind: 'grid', params: const {}),
        ],
      );
      expect(await c.markPickOnTv(), isFalse);
      await t.pump();
      expect(requests, isEmpty);
      expect(toasts, ['Guide limit reached ($kMaxGuides)']);
    });
  });

  group('panel', () {
    Future<void> pumpPanel(WidgetTester t, {VoidCallback? close}) async {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ValuesPanel(
                tools: ToolPanelContext(
                  controller: c,
                  settings: PhoneSettingsController(),
                  online: true,
                  close: close ?? () {},
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();
    }

    testWidgets('Pick colour is disabled until the preview is ready', (
      t,
    ) async {
      await pumpPanel(t);
      final button = find.byKey(const ValueKey('values-pick-colour'));
      await t.ensureVisible(button);
      expect(t.widget<FilledButton>(button).onPressed, isNull);
      expect(find.byKey(const ValueKey('values-pick-wait')), findsOneWidget);
      expect(find.text('Waiting for the image'), findsWidgets);
    });

    testWidgets('palette shows swatches, steps and shares; tap reads one', (
      t,
    ) async {
      final b = Uint8List(10 * 10 * 4);
      for (var i = 0; i < 100; i++) {
        final red = i < 60;
        b[i * 4] = red ? 200 : 0;
        b[i * 4 + 1] = red ? 30 : 0;
        b[i * 4 + 2] = red ? 30 : 0;
        b[i * 4 + 3] = 255;
      }
      c.picker.decoder = (_) async => PixelSource(b, 10, 10);
      await pumpPreview(t);
      await pumpPanel(t);
      await t.ensureVisible(find.byKey(const ValueKey('palette-0')));
      expect(find.byKey(const ValueKey('palette-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('palette-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('palette-2')), findsNothing);
      expect(find.text('60 %'), findsOneWidget);
      expect(find.text('40 %'), findsOneWidget);
      expect(find.text('#C81E1E'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('palette-0')));
      await t.pump();
      expect(find.byKey(const ValueKey('picker-hex')), findsOneWidget);
      expect(find.text('#C81E1E'), findsWidgets);
      expect(requests, isEmpty, reason: 'palette taps send nothing');
      // A swatch has no spot: Mark on TV stays off.
      final mark = find.byKey(const ValueKey('picker-mark'));
      await t.ensureVisible(mark);
      expect(t.widget<OutlinedButton>(mark).onPressed, isNull);
    });

    testWidgets('Pick colour enters picker mode and closes the sheet', (
      t,
    ) async {
      await pumpPreview(t);
      var closed = false;
      await pumpPanel(t, close: () => closed = true);
      final button = find.byKey(const ValueKey('values-pick-colour'));
      await t.ensureVisible(button);
      await t.tap(button);
      await t.pump();
      expect(c.picker.mode, isTrue);
      expect(closed, isTrue);
      expect(requests, isEmpty);
    });

    testWidgets('readout: value strip, filter note, copy hex', (t) async {
      String? copied;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await pumpPreview(t);
      c.picker.pick(const Offset(120.5 / 160, 80.5 / 90));
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PickerReadout(controller: c, online: true, onDone: () {}),
          ),
        ),
      );
      expect(find.text('#78503C'), findsNothing);
      expect(find.byKey(const ValueKey('picker-hex')), findsOneWidget);
      expect(find.byKey(const ValueKey('picker-original-note')), findsNothing);
      for (var i = 1; i <= 10; i++) {
        expect(find.byKey(ValueKey('picker-strip-$i')), findsOneWidget);
      }
      c.scene = c.scene.copyWith(filters: const Filters(greyscale: true));
      c.picker.showSwatch(
        const PaletteEntry(r: 120, g: 80, b: 60, count: 1, percent: 100),
      );
      await t.pump();
      expect(find.text('#78503C'), findsOneWidget);
      expect(find.text('R 120 G 80 B 60'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('picker-original-note')),
        findsOneWidget,
      );
      await t.tap(find.byKey(const ValueKey('picker-copy')));
      await t.pump();
      expect(copied, '#78503C');
      expect(find.text('Copied #78503C'), findsOneWidget);
    });
  });

  group('main screen', () {
    testWidgets('Pick colour, Done and Back leave picker mode', (t) async {
      t.view.physicalSize = const Size(800, 1600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final img = (await t.runAsync(
        () => createTestImage(width: _w, height: _h),
      ))!;
      await t.pumpWidget(
        MaterialApp(
          home: MainScreen(
            controller: c,
            settings: PhoneSettingsController(),
            shareIntake: _NoShare(),
          ),
        ),
      );
      c.picker.imageChanged(img);
      await t.pump();
      await t.pump();
      await t.tap(find.byKey(const ValueKey('tab-values')));
      await t.pumpAndSettle();
      final button = find.byKey(const ValueKey('values-pick-colour'));
      await t.ensureVisible(button);
      await t.pump();
      await t.tap(button);
      await t.pumpAndSettle();
      expect(c.picker.mode, isTrue);
      expect(find.byKey(const ValueKey('picker-done')), findsOneWidget);
      expect(find.byKey(const ValueKey('tab-values')), findsNothing);
      await t.tap(find.byKey(const ValueKey('picker-done')));
      await t.pumpAndSettle();
      expect(c.picker.mode, isFalse);
      expect(find.byKey(const ValueKey('tab-values')), findsOneWidget);

      c.picker.enter();
      await t.pump();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(c.picker.mode, isFalse);
      // Picking is local; only the Recent strip may ask the TV for its list.
      expect(requests.where((r) => r['t'] != 'library.list'), isEmpty);
    });
  });

  group('review fixes', () {
    Future<void> pumpPanelOnly(WidgetTester t) async {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ValuesPanel(
                tools: ToolPanelContext(
                  controller: c,
                  settings: PhoneSettingsController(),
                  online: true,
                  close: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();
    }

    Future<ui.Image> testImage(WidgetTester t) async =>
        (await t.runAsync(() => createTestImage(width: _w, height: _h)))!;

    testWidgets('crop change recomputes the palette and clears the reading', (
      t,
    ) async {
      await pumpPreview(t);
      expect(paletteRuns, 1);
      c.picker.pick(const Offset(0.5, 0.5));
      expect(c.picker.reading, isNotNull);
      c.scene = c.scene.copyWith(crop: const Crop(w: 0.5));
      // ignore: invalid_use_of_protected_member
      c.notifyListeners();
      await t.pump();
      expect(paletteRuns, 2);
      expect(c.picker.reading, isNull);
    });

    testWidgets('another image while picking resets everything', (t) async {
      final images = [await testImage(t), await testImage(t)];
      var next = 0;
      c.scene = const Scene(imageId: 'img_1', rev: 4);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              child: ScenePreview(
                controller: c,
                loader: (_) async => images[next++],
              ),
            ),
          ),
        ),
      );
      await t.pump();
      await t.pump();
      await t.pump();
      expect(c.picker.ready, isTrue);
      c.picker.enter();
      c.picker.pick(const Offset(0.5, 0.5));
      expect(c.picker.palette, isNotNull);
      c.scene = const Scene(imageId: 'img_2', rev: 5);
      // ignore: invalid_use_of_protected_member
      c.notifyListeners();
      expect(c.picker.mode, isFalse);
      expect(c.picker.reading, isNull);
      expect(c.picker.palette, isNull);
      expect(c.picker.ready, isFalse);
      await t.pump();
      await t.pump();
      await t.pump();
      expect(c.picker.ready, isTrue);
    });

    testWidgets('stale decode and palette results are ignored', (t) async {
      final img = await testImage(t);
      final decode = Completer<PixelSource?>();
      c.picker.decoder = (_) => decode.future;
      c.picker.imageChanged(img);
      c.picker.imageChanged(null);
      decode.complete(synthetic());
      await t.pump();
      expect(c.picker.ready, isFalse);

      c.picker.decoder = (_) async => synthetic();
      final runs = <Completer<List<PaletteEntry>>>[];
      c.picker.paletteRunner = (s, crop) {
        final r = Completer<List<PaletteEntry>>();
        runs.add(r);
        return r.future;
      };
      c.picker.imageChanged(img);
      await t.pump();
      expect(runs.length, 1);
      c.scene = c.scene.copyWith(crop: const Crop(w: 0.5));
      c.picker.syncCrop();
      expect(runs.length, 2);
      runs[1].complete(const [
        PaletteEntry(r: 1, g: 1, b: 1, count: 1, percent: 100),
      ]);
      await t.pump();
      runs[0].complete(const [
        PaletteEntry(r: 9, g: 9, b: 9, count: 1, percent: 100),
      ]);
      await t.pump();
      expect(c.picker.palette!.single.hex, '#010101');
    });

    testWidgets('value strip marks only the picked step', (t) async {
      final sem = t.ensureSemantics();
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(body: PickerReadout(controller: c, online: true)),
        ),
      );
      c.picker.showSwatch(
        const PaletteEntry(r: 0x78, g: 0x50, b: 0x3C, count: 1, percent: 100),
      );
      await t.pump();
      for (var i = 1; i <= 10; i++) {
        final box = t.widget<Container>(
          find.byKey(ValueKey('picker-strip-$i')),
        );
        final marked = (box.decoration! as BoxDecoration).border != null;
        expect(marked, i == 4, reason: 'step $i');
      }
      expect(
        find.bySemanticsLabel('Value scale, step 4 of 10'),
        findsOneWidget,
      );
      sem.dispose();
    });

    testWidgets('decode failure shows a message and Try again recovers', (
      t,
    ) async {
      final img = await testImage(t);
      c.picker.decoder = (_) async => null;
      c.picker.imageSource = () => img;
      c.picker.imageChanged(img);
      await pumpPanelOnly(t);
      await t.pump();
      expect(c.picker.decodeFailed, isTrue);
      expect(find.text('Could not read this image'), findsWidgets);
      c.picker.decoder = (_) async => synthetic();
      final retry = find.byKey(const ValueKey('picker-retry'));
      await t.ensureVisible(retry);
      await t.pump();
      await t.tap(retry);
      await t.pump();
      await t.pump();
      expect(c.picker.decodeFailed, isFalse);
      expect(c.picker.ready, isTrue);
      expect(find.byKey(const ValueKey('palette-0')), findsOneWidget);
    });

    testWidgets('palette failure shows a message and Try again recovers', (
      t,
    ) async {
      final img = await testImage(t);
      c.picker.paletteRunner = (s, crop) async => throw StateError('boom');
      c.picker.imageChanged(img);
      await pumpPanelOnly(t);
      await t.pump();
      expect(c.picker.paletteFailed, isTrue);
      expect(find.text('Could not find the colours'), findsOneWidget);
      c.picker.paletteRunner = (s, crop) async =>
          paletteOfImage(s.rgba, s.width, s.height, crop);
      await t.ensureVisible(find.byKey(const ValueKey('picker-retry')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('picker-retry')));
      await t.pump();
      await t.pump();
      expect(c.picker.paletteFailed, isFalse);
      expect(c.picker.palette, isNotNull);
    });

    testWidgets('tiny shares read <1 %', (t) async {
      final img = await testImage(t);
      c.picker.paletteRunner = (s, crop) async => const [
        PaletteEntry(r: 9, g: 9, b: 9, count: 1, percent: 0),
      ];
      c.picker.imageChanged(img);
      await pumpPanelOnly(t);
      await t.pump();
      await t.ensureVisible(find.byKey(const ValueKey('palette-0')));
      expect(find.text('<1 %'), findsOneWidget);
      expect(find.text('0 %'), findsNothing);
    });

    testWidgets('copy failure says so', (t) async {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            throw PlatformException(code: 'nope');
          }
          return null;
        },
      );
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(body: PickerReadout(controller: c, online: true)),
        ),
      );
      c.picker.showSwatch(
        const PaletteEntry(r: 1, g: 2, b: 3, count: 1, percent: 100),
      );
      await t.pump();
      await t.tap(find.byKey(const ValueKey('picker-copy')));
      await t.pump();
      expect(find.text('Could not copy'), findsOneWidget);
    });

    testWidgets('entering picker mode with a finger down drops the gesture', (
      t,
    ) async {
      await pumpPreview(t);
      final g = await t.startGesture(origin(t) + const Offset(160, 90));
      await g.moveBy(const Offset(30, 0));
      await t.pump();
      expect(c.gestureActive, isTrue);
      c.picker.enter();
      expect(c.gestureActive, isFalse);
      await g.up();
      await t.pump();
      expect(requests, isEmpty, reason: 'its release sends no view.set');
    });

    group('mark on TV', () {
      Future<void> picked(WidgetTester t) async {
        await pumpPreview(t);
        c.picker.pick(const Offset(0.25, 0.75));
        requests.clear();
      }

      testWidgets('two quick taps send one request; success says so', (
        t,
      ) async {
        await picked(t);
        final a = c.markPickOnTv();
        final b = c.markPickOnTv();
        expect(await a, isTrue);
        expect(await b, isFalse);
        await t.pump();
        expect(requests.length, 1);
        expect(toasts, contains('Pin added'));
      });

      testWidgets('failure says so and is not a success', (t) async {
        await picked(t);
        failWith = StateError('down');
        expect(await c.markPickOnTv(), isFalse);
        await t.pump();
        expect(toasts, contains("Couldn't reach the TV"));
        expect(toasts, isNot(contains('Pin added')));
      });

      testWidgets('uses the first pins guide that has room', (t) async {
        await picked(t);
        c.scene = c.scene.copyWith(
          overlays: [
            OverlaySpec(
              id: 'full',
              kind: 'pins',
              params: {
                'pins': [
                  for (var i = 0; i < kMaxPins; i++) {'x': 0.1, 'y': 0.1},
                ],
              },
            ),
            OverlaySpec(id: 'roomy', kind: 'pins', params: {'pins': []}),
          ],
        );
        expect(await c.markPickOnTv(), isTrue);
        expect(requests.single['id'], 'roomy');
      });

      testWidgets('a swatch tap keeps the last pick point', (t) async {
        await picked(t);
        c.picker.showSwatch(
          const PaletteEntry(r: 1, g: 2, b: 3, count: 1, percent: 100),
        );
        expect(await c.markPickOnTv(), isTrue);
        expect(requests.single['t'], 'overlay.add');
      });
    });
  });
}
