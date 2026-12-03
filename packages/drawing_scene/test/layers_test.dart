import 'dart:ui';

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter_test/flutter_test.dart';

Layer fit(String id, String image, int w, int h) => Layer.fit(id, image, w, h);

void main() {
  group('Scene layers', () {
    test('imageId is the base layer and the shorthand makes one layer', () {
      const empty = Scene();
      expect(empty.layers, isEmpty);
      expect(empty.imageId, isNull);
      final one = Scene(imageId: 'a');
      expect(one.layers.single.imageId, 'a');
      expect(one.imageId, 'a');
      final two = Scene(
        layers: [fit('L1', 'a', 400, 300), fit('L2', 'b', 10, 10)],
      );
      expect(two.imageId, 'a');
    });

    test('json round-trips layers and reads a legacy imageId scene', () {
      final s = Scene(
        layers: [
          fit('L1', 'a', 400, 300),
          fit('L2', 'b', 200, 100).copyWith(
            x: 50,
            y: 60,
            scale: 0.5,
            rot: 15,
            flipH: true,
            crop: const Crop(x: 0.1, y: 0.2, w: 0.5, h: 0.6),
            visible: false,
          ),
        ],
        canvas: const Rect.fromLTWH(-60, 0, 520, 292.5),
      );
      expect(Scene.fromJson(s.toJson()), s);
      final legacy = Scene.fromJson({'imageId': 'old'});
      expect(legacy.layers.single.imageId, 'old');
      expect(legacy.layers.single.sized, isFalse);
    });

    test('too many layers and bad layers are rejected', () {
      final many = [
        for (var i = 0; i < kMaxLayers + 1; i++)
          fit('L$i', 'i$i', 10, 10).toJson(),
      ];
      expect(() => Scene.fromJson({'layers': many}), throwsFormatException);
      expect(
        () => Scene.fromJson({
          'layers': [
            {'id': 'L1'},
          ],
        }),
        throwsFormatException,
      );
      expect(() => Scene.fromJson({'layers': 5}), throwsFormatException);
    });

    test('copyWith imageId replaces the canvas by one base layer', () {
      final s = Scene(layers: [fit('L1', 'a', 4, 3), fit('L2', 'b', 4, 3)]);
      expect(s.copyWith(imageId: 'z').layers.length, 1);
      expect(s.copyWith(clearImage: true).layers, isEmpty);
      expect(s.copyWith(rev: 3).layers, s.layers);
    });

    test('snapshots compare layers and purge by any layer image', () {
      final a = Scene(layers: [fit('L1', 'a', 4, 3), fit('L2', 'b', 4, 3)]);
      final snap = SceneSnapshot.of(a);
      expect(snap.showsImage('b'), isTrue);
      expect(snap.showsImage('c'), isFalse);
      expect(
        snap,
        isNot(SceneSnapshot.of(a.copyWith(layers: [fit('L1', 'a', 4, 3)]))),
      );
      final h = SceneHistory()..push(snap, 'x');
      expect(h.purgeImage('b'), isTrue);
      expect(h.undoCount, 0);
    });
  });

  group('layer geometry', () {
    test('a fitted unmoved layer is direct and its frame is its image', () {
      final l = fit('L1', 'a', 400, 300);
      expect(isDirectScene([l]), isTrue);
      expect(compositeFrame([l]), const Rect.fromLTWH(0, 0, 400, 300));
    });

    test(
      'moved, scaled, rotated, cropped or flipped layers are composites',
      () {
        final l = fit('L1', 'a', 400, 300);
        expect(isDirectScene([l.copyWith(x: 1)]), isFalse);
        expect(isDirectScene([l.copyWith(scale: 2)]), isFalse);
        expect(isDirectScene([l.copyWith(rot: 90)]), isFalse);
        expect(isDirectScene([l.copyWith(flipH: true)]), isFalse);
        expect(isDirectScene([l.copyWith(crop: const Crop(w: 0.5))]), isFalse);
        expect(isDirectScene([l, fit('L2', 'b', 4, 4)]), isFalse);
        expect(isDirectScene([l.copyWith(visible: false)]), isFalse);
      },
    );

    test('hidden layers do not count and an unsized base is direct', () {
      final l = fit('L1', 'a', 400, 300);
      final hidden = fit('L2', 'b', 100, 100).copyWith(visible: false);
      expect(isDirectScene([l, hidden]), isTrue);
      expect(compositeFrame([l, hidden]), const Rect.fromLTWH(0, 0, 400, 300));
      expect(isDirectScene([const Layer.base('a')]), isTrue);
      expect(compositeFrame([const Layer.base('a')]), isNull);
      expect(compositeFrame([]), isNull);
    });

    test('frame is the union of rotated bounds', () {
      final a = fit('L1', 'a', 400, 300);
      final b = fit('L2', 'b', 100, 100).copyWith(x: 500, y: 50, scale: 2);
      expect(compositeFrame([a, b]), const Rect.fromLTRB(0, -50, 600, 300));
      final r = a.copyWith(rot: 90);
      final bounds = layerBounds(r);
      expect(bounds.width, closeTo(300, 1e-9));
      expect(bounds.height, closeTo(400, 1e-9));
      expect(bounds.center, const Offset(200, 150));
      final c = fit(
        'L3',
        'c',
        100,
        100,
      ).copyWith(crop: const Crop(w: 0.5, h: 0.5));
      expect(c.size, const Size(50, 50));
    });

    test('a new layer fits in half the frame and stays inside it', () {
      const frame = Rect.fromLTWH(0, 0, 800, 600);
      final (x, y, s) = placeNewLayer(frame, 1000, 1000, 1);
      expect(s, closeTo(0.3, 1e-9)); // 300 / 1000
      final b = Rect.fromCenter(
        center: Offset(x, y),
        width: 1000 * s,
        height: 1000 * s,
      );
      expect(frame.contains(b.topLeft), isTrue);
      expect(frame.inflate(1e-6).contains(b.bottomRight), isTrue);
      final (x0, y0, _) = placeNewLayer(frame, 1000, 1000, 0);
      expect(Offset(x0, y0), frame.center);
    });

    test('layer ids are the first free L<n>', () {
      final a = fit('L1', 'a', 4, 4);
      final c = fit('L3', 'c', 4, 4);
      expect(nextLayerId([]), 'L1');
      expect(nextLayerId([a, c]), 'L2');
      expect(nextLayerId([a, fit('L2', 'b', 4, 4), c]), 'L4');
    });
  });
}
