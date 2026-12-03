import 'dart:ui';

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter_test/flutter_test.dart';

Layer fit(String id, String image, int w, int h) => Layer.fit(id, image, w, h);

void main() {
  const canvas = Rect.fromLTWH(0, 0, 1600, 900);

  group('canvasAround', () {
    test('a 16:9 frame is its own canvas', () {
      expect(
        canvasAround(const Rect.fromLTWH(0, 0, 1600, 900)),
        const Rect.fromLTWH(0, 0, 1600, 900),
      );
    });

    test('a 4:3 frame gets side room, same centre and height', () {
      final c = canvasAround(const Rect.fromLTWH(0, 0, 400, 300));
      expect(c.height, closeTo(300, 1e-9));
      expect(c.width, closeTo(300 * 16 / 9, 1e-9));
      expect(c.center, const Offset(200, 150));
    });

    test('a tall frame gets side room, a wide one gets height', () {
      final tall = canvasAround(const Rect.fromLTWH(0, 0, 300, 600));
      expect(tall.height, closeTo(600, 1e-9));
      expect(tall.width / tall.height, closeTo(16 / 9, 1e-9));
      final wide = canvasAround(const Rect.fromLTWH(0, 0, 1600, 300));
      expect(wide.width, closeTo(1600, 1e-9));
      expect(wide.height, closeTo(900, 1e-9));
    });
  });

  group('centre rule', () {
    final l = fit('L1', 'a', 400, 200).copyWith(x: 800, y: 450);

    test('a layer on the canvas is untouched', () {
      expect(clampLayer(l, canvas), l);
      expect(centreOnCanvas(l, canvas), isTrue);
    });

    test('dragged far past an edge, it stops with its centre on the edge', () {
      final gone = l.copyWith(x: 9000, y: -400);
      expect(centreOnCanvas(gone, canvas), isFalse);
      final held = clampLayer(gone, canvas);
      expect(held.x, 1600);
      expect(held.y, 0);
      // Half of it hangs off the corner: a quarter stays in view.
      final b = layerBounds(held).intersect(canvas);
      final full = layerBounds(held);
      expect(
        (b.width * b.height) / (full.width * full.height),
        closeTo(0.25, 1e-9),
      );
    });

    test('sliding along an edge stays possible', () {
      final held = clampLayer(l.copyWith(x: 9000, y: 300), canvas);
      expect(held.x, 1600);
      expect(held.y, 300);
    });

    test('an unsized layer is left alone', () {
      const base = Layer.base('a');
      expect(clampLayer(base, canvas), base);
    });
  });

  group('bringInside', () {
    test('moves a hanging layer fully onto the canvas', () {
      final l = fit('L1', 'a', 400, 200).copyWith(x: 1700, y: -20);
      final inside = bringInside(l, canvas);
      final b = layerBounds(inside);
      expect(b.left, greaterThanOrEqualTo(0));
      expect(b.right, lessThanOrEqualTo(1600));
      expect(b.top, greaterThanOrEqualTo(0));
      expect(b.bottom, lessThanOrEqualTo(900));
      expect(inside.scale, l.scale);
    });

    test('shrinks a layer that is bigger than the canvas', () {
      final l = fit('L1', 'a', 400, 200).copyWith(scale: 10, x: 0, y: 0);
      final inside = bringInside(l, canvas);
      final b = layerBounds(inside);
      expect(b.width, lessThanOrEqualTo(1600 + 1e-6));
      expect(b.height, lessThanOrEqualTo(900 + 1e-6));
      expect(b.left, greaterThanOrEqualTo(-1e-6));
      expect(b.top, greaterThanOrEqualTo(-1e-6));
    });

    test('a rotated layer is measured by its turned bounds', () {
      final l = fit('L1', 'a', 400, 200).copyWith(rot: 90, x: 10, y: 10);
      final b = layerBounds(bringInside(l, canvas));
      expect(b.left, greaterThanOrEqualTo(-1e-6));
      expect(b.top, greaterThanOrEqualTo(-1e-6));
    });
  });

  group('Scene.canvas', () {
    test('is null for a plain image and survives json', () {
      expect(Scene(imageId: 'a').canvas, isNull);
      final s = Scene(
        layers: [fit('L1', 'a', 400, 300)],
        canvas: const Rect.fromLTWH(-10, 0, 533, 300),
      );
      expect(Scene.fromJson(s.toJson()).canvas, s.canvas);
      expect(s.toJson()['canvas'], isA<Map>());
      expect(Scene(imageId: 'a').toJson().containsKey('canvas'), isFalse);
    });

    test('a bad canvas is ignored', () {
      final s = Scene.fromJson({
        'layers': [fit('L1', 'a', 400, 300).toJson()],
        'canvas': {'x': 0, 'y': 0, 'w': -4, 'h': 10},
      });
      expect(s.canvas, isNull);
    });

    test('an image switch drops the canvas, a layer change keeps it', () {
      final s = Scene(
        layers: [fit('L1', 'a', 400, 300)],
        canvas: const Rect.fromLTWH(0, 0, 533, 300),
      );
      expect(s.copyWith(layers: [fit('L1', 'a', 400, 300)]).canvas, s.canvas);
      expect(s.copyWith(imageId: 'b').canvas, s.canvas);
      expect(s.copyWith(clearCanvas: true).canvas, isNull);
      expect(s.copyWith(clearImage: true).canvas, isNull);
    });

    test('canvas takes part in equality', () {
      final a = Scene(layers: [fit('L1', 'a', 400, 300)]);
      final b = a.copyWith(canvas: const Rect.fromLTWH(0, 0, 533, 300));
      expect(a == b, isFalse);
    });
  });

  group('migration of a composite saved without a canvas', () {
    test('gets a 16:9 canvas around its images, fit view, full crop', () {
      final old = {
        'layers': [
          fit('L1', 'a', 400, 300).toJson(),
          fit('L2', 'b', 200, 100).copyWith(x: 350, y: 120).toJson(),
        ],
        'view': {
          'scale': 3.0,
          'cx': 0.2,
          'cy': 0.2,
          'rot': 0.0,
          'flipH': false,
          'flipV': false,
        },
        'crop': {'x': 0.1, 'y': 0.1, 'w': 0.5, 'h': 0.5},
      };
      final s = Scene.fromJson(old);
      final union = compositeFrame(s.layers)!;
      expect(s.canvas, isNotNull);
      expect(s.canvas!.width / s.canvas!.height, closeTo(16 / 9, 1e-9));
      expect(s.canvas!.inflate(1e-6).contains(union.topLeft), isTrue);
      expect(s.canvas!.inflate(1e-6).contains(union.bottomRight), isTrue);
      expect(s.view, ViewState.fit);
      expect(s.crop, Crop.full);
    });

    test('a layer whose centre was off the canvas is clamped on load', () {
      final s = Scene.fromJson({
        'layers': [
          fit('L1', 'a', 400, 300).toJson(),
          fit('L2', 'b', 200, 100).copyWith(x: 350, y: 120).toJson(),
        ],
        'canvas': {'x': 0, 'y': 0, 'w': 400, 'h': 225},
      });
      for (final l in s.layers) {
        expect(centreOnCanvas(l, s.canvas!), isTrue);
      }
      expect(s.layers.last.x, 350);
      expect(s.layers.last.y, 120);
      final far = Scene.fromJson({
        'layers': [
          fit('L1', 'a', 400, 300).toJson(),
          fit('L2', 'b', 200, 100).copyWith(x: 5000, y: -900).toJson(),
        ],
        'canvas': {'x': 0, 'y': 0, 'w': 400, 'h': 225},
      });
      expect(far.layers.last.x, 400);
      expect(far.layers.last.y, 0);
    });

    test('a single image is not given a canvas', () {
      expect(
        Scene.fromJson({
          'layers': [fit('L1', 'a', 400, 300).toJson()],
        }).canvas,
        isNull,
      );
    });
  });

  group('sceneFrame', () {
    test('the canvas wins, else the bounds of the images', () {
      final layers = [fit('L1', 'a', 400, 300)];
      expect(sceneFrame(layers, null), const Rect.fromLTWH(0, 0, 400, 300));
      expect(sceneFrame(layers, canvas), canvas);
    });
  });
}
