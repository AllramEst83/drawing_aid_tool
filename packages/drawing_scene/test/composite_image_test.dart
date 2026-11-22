import 'dart:ui' as ui;

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter_test/flutter_test.dart';

Future<ui.Image> solid(int w, int h, int argb) async {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  c.drawRect(
    ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    ui.Paint()..color = ui.Color(argb),
  );
  return rec.endRecording().toImage(w, h);
}

/// Left half green, right half red.
Future<ui.Image> twoHalves(int w, int h) async {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  c.drawRect(
    ui.Rect.fromLTWH(0, 0, w / 2, h.toDouble()),
    ui.Paint()..color = const ui.Color(0xFF00FF00),
  );
  c.drawRect(
    ui.Rect.fromLTWH(w / 2, 0, w / 2, h.toDouble()),
    ui.Paint()..color = const ui.Color(0xFFFF0000),
  );
  return rec.endRecording().toImage(w, h);
}

Future<int> pixel(ui.Image img, int x, int y) async {
  final data = (await img.toByteData())!;
  final i = (y * img.width + x) * 4;
  return (data.getUint8(i + 3) << 24) |
      (data.getUint8(i) << 16) |
      (data.getUint8(i + 1) << 8) |
      data.getUint8(i + 2);
}

void main() {
  testWidgets('a direct scene returns the layer image, not a copy', (t) async {
    await t.runAsync(() async {
      final img = await solid(40, 30, 0xFFFF0000);
      final r = CompositeRenderer();
      final layers = [Layer.fit('L1', 'a', 40, 30)];
      expect(r.update(layers: layers, images: {'a': img}), isTrue);
      expect(identical(r.image, img), isTrue);
      expect(r.isComposite, isFalse);
      expect(r.frame, isNull);
      expect(r.update(layers: layers, images: {'a': img}), isFalse);
      r.dispose();
    });
  });

  testWidgets('two layers composite into one image of the frame', (t) async {
    await t.runAsync(() async {
      final red = await solid(40, 30, 0xFFFF0000);
      final blue = await solid(20, 20, 0xFF0000FF);
      final base = Layer.fit('L1', 'a', 40, 30);
      // 20x20 blue centred at (30, 20): covers x 20..40, y 10..30.
      final top = Layer.fit('L2', 'b', 20, 20).copyWith(x: 30, y: 20);
      final r = CompositeRenderer();
      r.update(layers: [base, top], images: {'a': red, 'b': blue});
      expect(r.isComposite, isTrue);
      expect(r.frame, const ui.Rect.fromLTWH(0, 0, 40, 30));
      final out = r.image!;
      expect((out.width, out.height), (40, 30));
      expect(await pixel(out, 5, 5), 0xFFFF0000);
      expect(await pixel(out, 30, 20), 0xFF0000FF);
      // Reordering changes who is on top.
      r.update(layers: [top, base], images: {'a': red, 'b': blue});
      expect(await pixel(r.image!, 30, 20), 0xFFFF0000);
      r.dispose();
    });
  });

  testWidgets('hidden layers are skipped and a flipped layer mirrors', (
    t,
  ) async {
    await t.runAsync(() async {
      final two = await twoHalves(20, 10);
      final hidden = await solid(5, 5, 0xFF0000FF);
      final base = Layer.fit('L1', 'a', 20, 10).copyWith(flipH: true);
      final r = CompositeRenderer();
      r.update(
        layers: [
          base,
          Layer.fit('L2', 'b', 5, 5).copyWith(visible: false),
        ],
        images: {'a': two, 'b': hidden},
      );
      final out = r.image!;
      expect(await pixel(out, 2, 5), 0xFFFF0000); // mirrored: red on the left
      expect(await pixel(out, 17, 5), 0xFF00FF00);
      r.dispose();
    });
  });

  testWidgets('a cropped layer shows only its region', (t) async {
    await t.runAsync(() async {
      final two = await twoHalves(20, 10);
      final l = Layer.fit(
        'L1',
        'a',
        20,
        10,
      ).copyWith(crop: const Crop(x: 0.5, w: 0.5), x: 5, y: 5);
      final r = CompositeRenderer();
      r.update(layers: [l], images: {'a': two});
      final out = r.image!;
      expect((out.width, out.height), (10, 10));
      expect(await pixel(out, 5, 5), 0xFFFF0000);
      r.dispose();
    });
  });

  testWidgets('density follows the sharpest layer and the edge cap', (
    t,
  ) async {
    await t.runAsync(() async {
      final a = await solid(2000, 1000, 0xFFFFFFFF);
      final layers = [Layer.fit('L1', 'a', 4000, 2000)];
      const frame = ui.Rect.fromLTWH(0, 0, 4000, 2000);
      // Decoded at half the stored size: 0.5 pixel per unit.
      expect(
        compositeDensity(
          layers: layers,
          images: {'a': a},
          frame: frame,
          maxEdge: 3840,
        ),
        0.5,
      );
      expect(
        compositeDensity(
          layers: layers,
          images: {'a': a},
          frame: frame,
          maxEdge: 1000,
        ),
        0.25,
      );
    });
  });
}
