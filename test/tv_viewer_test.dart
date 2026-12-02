import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drawing_aid_tool/tv/db/hub_database.dart';
import 'package:drawing_aid_tool/tv/library/image_store.dart';
import 'package:drawing_aid_tool/tv/scene/scene_module.dart';
import 'package:drawing_aid_tool/tv/scene/viewer.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HubDatabase db;
  late Directory dir;
  late SceneModule module;

  setUp(() async {
    db = HubDatabase.inMemory();
    dir = await Directory.systemTemp.createTemp('drawaid_viewer_');
    module = SceneModule(
      db: db,
      images: ImageStore(db: db, dir: dir),
      now: DateTime.now,
    );
  });

  Future<void> select(WidgetTester t, String id) async {
    await t.runAsync(() async {
      await module.handlers['image.select']!.handler(
        HubCall(
          type: 'image.select',
          device: DeviceInfo.tv,
          args: {'imageId': id},
          connectionId: 'x',
        ),
      );
    });
    await t.pump();
  }

  /// Decodes started inside `runAsync` finish in the real zone.
  Future<void> flush(WidgetTester t) async {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump();
  }

  Future<void> addImages(WidgetTester t, List<String> ids) =>
      t.runAsync(() async {
        for (final id in ids) {
          await db.insertImage(
            id: id,
            name: id,
            w: 10,
            h: 10,
            sha256: id.padRight(64, '0'),
            bytes: 1,
            nowMs: 1,
          );
          await ImageStore(
            db: db,
            dir: dir,
          ).fileFor(id, 'full').writeAsBytes([1]);
        }
      });

  testWidgets('welcome card while empty, image once decoded', (t) async {
    await addImages(t, ['a']);
    final img = (await t.runAsync(() => createTestImage(width: 8, height: 4)))!;
    final gate = Completer<ui.Image?>();
    await t.pumpWidget(
      MaterialApp(
        home: TvViewer(module: module, decoder: (_) => gate.future),
      ),
    );
    expect(find.byKey(const ValueKey('welcome-card')), findsOneWidget);
    await select(t, 'a');
    expect(find.byKey(const ValueKey('welcome-card')), findsNothing);
    expect(find.byType(FilteredImage), findsNothing);
    gate.complete(img);
    await t.pump();
    await t.pump();
    expect(find.byType(FilteredImage), findsOneWidget);
  });

  testWidgets('a composite decodes every layer image and shows one picture', (
    t,
  ) async {
    await addImages(t, ['a', 'b']);
    final decoded = <String>[];
    final img = (await t.runAsync(
      () => createTestImage(width: 10, height: 10),
    ))!;
    final imgB = (await t.runAsync(
      () => createTestImage(width: 10, height: 10),
    ))!;
    await t.pumpWidget(
      MaterialApp(
        home: TvViewer(
          module: module,
          decoder: (id) async {
            decoded.add(id);
            return id == 'a' ? img : imgB;
          },
        ),
      ),
    );
    await select(t, 'a');
    await flush(t);
    expect(decoded, ['a']);
    // The decoded image is the picture itself while there is one unmoved layer.
    await t.runAsync(() async {
      await module.handlers['layer.add']!.handler(
        HubCall(
          type: 'layer.add',
          device: DeviceInfo.tv,
          args: {'imageId': 'b'},
          connectionId: 'x',
        ),
      );
    });
    await t.pump();
    await flush(t);
    await flush(t);
    expect(decoded, ['a', 'b']);
    expect(module.current.layers.length, 2);
    expect(find.byType(FilteredImage), findsOneWidget);
    final shown = t.widget<FilteredImage>(find.byType(FilteredImage)).image;
    expect(identical(shown, img), isFalse); // a composite, not a layer image
    // The composite is the fixed 16:9 canvas, drawn at the sharpest density.
    expect(shown.width / shown.height, closeTo(16 / 9, 0.05));
    // Removing the second layer goes back to the layer's own image.
    await t.runAsync(() async {
      await module.handlers['layer.remove']!.handler(
        HubCall(
          type: 'layer.remove',
          device: DeviceInfo.tv,
          args: {'id': 'L2'},
          connectionId: 'x',
        ),
      );
    });
    await t.pump();
    await flush(t);
    expect(
      identical(t.widget<FilteredImage>(find.byType(FilteredImage)).image, img),
      isTrue,
    );
  });

  testWidgets('crop and background show on the TV', (t) async {
    await addImages(t, ['a']);
    final img = (await t.runAsync(() => createTestImage(width: 8, height: 4)))!;
    await t.pumpWidget(
      MaterialApp(
        home: TvViewer(module: module, decoder: (_) async => img),
      ),
    );
    await select(t, 'a');
    await flush(t);
    final cs = t.getSize(find.byType(SceneCanvas));
    double fitOf(double iw, double ih) =>
        cs.width / iw < cs.height / ih ? cs.width / iw : cs.height / ih;
    expect(
      t.getRect(find.byType(FilteredImage)).width,
      closeTo(8 * fitOf(8, 4), 1e-6),
    );
    await t.runAsync(() async {
      for (final h in [
        ('crop.set', {'x': 0.0, 'y': 0.0, 'w': 0.5, 'h': 1.0}),
        ('background.set', {'color': 'white'}),
      ]) {
        await module.handlers[h.$1]!.handler(
          HubCall(
            type: h.$1,
            device: DeviceInfo.tv,
            args: h.$2,
            connectionId: 'x',
          ),
        );
      }
    });
    await t.pump();
    // The visible region is the left 4x4 square, fitted to the screen.
    final shown = t.getRect(find.byType(FilteredImage));
    expect(shown.width, closeTo(8 * fitOf(4, 4), 1e-6));
    expect(
      shown.left,
      closeTo(
        t.getTopLeft(find.byType(SceneCanvas)).dx +
            (cs.width - 4 * fitOf(4, 4)) / 2,
        1e-6,
      ),
    );
    final box = t.widget<ColoredBox>(
      find
          .descendant(
            of: find.byType(SceneCanvas),
            matching: find.byType(ColoredBox),
          )
          .first,
    );
    expect(box.color, const Color(0xFFFFFFFF));
  });

  testWidgets('out-of-order decode: A finishes, only the newest is decoded '
      'and shown', (t) async {
    await addImages(t, ['a', 'b', 'c']);
    final images = {
      for (final id in ['a', 'b', 'c'])
        id: (await t.runAsync(() => createTestImage(width: 8, height: 4)))!,
    };
    final gates = <String, Completer<ui.Image?>>{};
    final calls = <String>[];
    await t.pumpWidget(
      MaterialApp(
        home: TvViewer(
          module: module,
          decoder: (id) {
            calls.add(id);
            return (gates[id] = Completer<ui.Image?>()).future;
          },
        ),
      ),
    );
    await select(t, 'a');
    expect(calls, ['a']);
    await select(t, 'b');
    await select(t, 'c');
    expect(calls, ['a'], reason: 'one decode at a time');

    gates['a']!.complete(images['a']);
    await flush(t);
    expect(calls, ['a', 'c'], reason: 'b was superseded, never decoded');
    expect(find.byType(FilteredImage), findsNothing, reason: 'a is not shown');

    gates['c']!.complete(images['c']);
    await flush(t);
    final raw = t.widget<FilteredImage>(find.byType(FilteredImage));
    expect(raw.image, images['c']);
  });

  testWidgets('a live view change does not rebuild the viewer', (t) async {
    await addImages(t, ['a']);
    final img = (await t.runAsync(() => createTestImage(width: 8, height: 4)))!;
    var decodes = 0;
    await t.pumpWidget(
      MaterialApp(
        home: TvViewer(
          module: module,
          decoder: (_) async {
            decodes++;
            return img;
          },
        ),
      ),
    );
    await select(t, 'a');
    await t.pump();
    await t.pump();
    final before = t.widget<SceneCanvas>(find.byType(SceneCanvas));
    module.view.value = const ViewState(scale: 2, cx: 0.4);
    await t.pump();
    expect(
      identical(t.widget<SceneCanvas>(find.byType(SceneCanvas)), before),
      isTrue,
    );
    final tr = t.widget<Transform>(
      find.descendant(
        of: find.byType(SceneCanvas),
        matching: find.byType(Transform),
      ),
    );
    expect(tr.transform.storage[0].abs(), greaterThan(0));
    expect(decodes, 1);
  });

  group('filters', () {
    Future<void> setFilters(WidgetTester t, Map<String, Object?> args) =>
        t.runAsync(() async {
          await module.handlers['filters.set']!.handler(
            HubCall(
              type: 'filters.set',
              device: DeviceInfo.tv,
              args: args,
              connectionId: 'x',
            ),
          );
        });

    Future<void> peek(WidgetTester t, bool on, {String device = 'p1'}) =>
        t.runAsync(() async {
          await module.handlers['filters.peek']!.handler(
            HubCall(
              type: 'filters.peek',
              device: DeviceInfo(
                id: device,
                name: device,
                role: DeviceRole.controller,
                online: true,
              ),
              args: {'on': on},
              connectionId: device,
            ),
          );
        });

    testWidgets('the scene filters reach the image, peek flips them off', (
      t,
    ) async {
      await addImages(t, ['a']);
      final img = (await t.runAsync(
        () => createTestImage(width: 8, height: 4),
      ))!;
      await t.pumpWidget(
        MaterialApp(
          home: TvViewer(module: module, decoder: (_) async => img),
        ),
      );
      await select(t, 'a');
      await flush(t);
      expect(
        t.widget<FilteredImage>(find.byType(FilteredImage)).filters.isOff,
        isTrue,
      );
      await setFilters(t, {'posterize': 3, 'blur': 6});
      await t.pump();
      final shown = t.widget<FilteredImage>(find.byType(FilteredImage));
      expect(shown.filters.posterize, 3);
      expect(shown.filters.blur, 6);
      expect(shown.peek, same(module.peeking));
      expect(shown.peek!.value, isFalse);
      await peek(t, true);
      await t.pump();
      expect(shown.peek!.value, isTrue);
      await peek(t, false);
      await t.pump();
      expect(shown.peek!.value, isFalse);
    });

    testWidgets('peek and a view change rebuild nothing and decode nothing', (
      t,
    ) async {
      await addImages(t, ['a']);
      final img = (await t.runAsync(
        () => createTestImage(width: 8, height: 4),
      ))!;
      var decodes = 0;
      await t.pumpWidget(
        MaterialApp(
          home: TvViewer(
            module: module,
            decoder: (_) async {
              decodes++;
              return img;
            },
          ),
        ),
      );
      await select(t, 'a');
      await flush(t);
      await setFilters(t, {'greyscale': true, 'posterize': 3});
      await t.pump();
      final canvas = t.widget<SceneCanvas>(find.byType(SceneCanvas));
      final image = t.widget<FilteredImage>(find.byType(FilteredImage));
      module.view.value = const ViewState(scale: 2, cx: 0.4);
      await t.pump();
      await peek(t, true);
      await t.pump();
      module.view.value = const ViewState(scale: 3, cx: 0.5);
      await t.pump();
      expect(
        identical(t.widget<SceneCanvas>(find.byType(SceneCanvas)), canvas),
        isTrue,
      );
      expect(
        identical(t.widget<FilteredImage>(find.byType(FilteredImage)), image),
        isTrue,
        reason: 'the filtered image is not rebuilt',
      );
      expect(decodes, 1);
    });

    testWidgets('split draws inside the transformed frame', (t) async {
      await addImages(t, ['a']);
      final img = (await t.runAsync(
        () => createTestImage(width: 8, height: 4),
      ))!;
      await t.pumpWidget(
        MaterialApp(
          home: TvViewer(module: module, decoder: (_) async => img),
        ),
      );
      await select(t, 'a');
      await flush(t);
      await setFilters(t, {'split': true, 'invert': true});
      await t.pump();
      expect(
        t.widget<FilteredImage>(find.byType(FilteredImage)).filters.split,
        isTrue,
      );
      // The split lives in the image widget, which the view transform wraps.
      expect(
        find.descendant(
          of: find.byType(Transform),
          matching: find.byType(FilteredImage),
        ),
        findsOneWidget,
      );
    });

    testWidgets('overlays are not filtered: they sit above the image', (
      t,
    ) async {
      await addImages(t, ['a']);
      final img = (await t.runAsync(
        () => createTestImage(width: 8, height: 4),
      ))!;
      await t.pumpWidget(
        MaterialApp(
          home: TvViewer(module: module, decoder: (_) async => img),
        ),
      );
      await select(t, 'a');
      await flush(t);
      await setFilters(t, {'invert': true});
      await t.pump();
      expect(
        find.descendant(
          of: find.byType(FilteredImage),
          matching: find.byType(CustomPaint),
        ),
        findsOneWidget,
        reason: 'only the image itself draws inside the filtered widget',
      );
    });
  });
}
