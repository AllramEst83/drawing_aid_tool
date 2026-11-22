import 'dart:ui';

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('croppedSize', () {
    expect(
      croppedSize(const Size(4000, 3000), const Crop(w: 0.5, h: 0.25)),
      const Size(2000, 750),
    );
  });

  group('clampCrop', () {
    test('accepts valid and clamps rounding', () {
      expect(
        clampCrop(0.25, 0.25, 0.5, 0.5),
        const Crop(x: 0.25, y: 0.25, w: 0.5, h: 0.5),
      );
      final c = clampCrop(1.0000001 - 0.5, 0, 0.5, 1.0000001)!;
      expect(c.x + c.w, lessThanOrEqualTo(1.0));
      expect(c.h, 1.0);
    });
    test('rejects bad values', () {
      expect(clampCrop(0, 0, 0.01, 1), isNull);
      expect(clampCrop(double.nan, 0, 1, 1), isNull);
      expect(clampCrop(1.2, 0, 0.5, 0.5), isNull);
      expect(clampCrop(0.6, 0, 0.5, 0.5), isNull);
      expect(clampCrop(-0.1, 0, 0.5, 0.5), isNull);
    });
  });

  test('presetRect 1:1 on 4000x3000 is a centred 3000 square', () {
    final c = presetRect(const Size(4000, 3000), 1)!;
    expect(c.w, closeTo(0.75, 1e-12));
    expect(c.h, 1.0);
    expect(c.x, closeTo(0.125, 1e-12));
    expect(c.y, 0.0);
  });

  test('presetRect wider than image keeps full width', () {
    final c = presetRect(const Size(3000, 3000), 2)!;
    expect(c.w, 1.0);
    expect(c.h, closeTo(0.5, 1e-12));
    expect(c.y, closeTo(0.25, 1e-12));
  });

  group('fillScale', () {
    test('4:3 on 16:9', () {
      expect(
        fillScale(const Size(400, 300), const Size(1600, 900)),
        closeTo((16 / 9) / (4 / 3), 1e-9),
      );
    });
    test('wider than screen: fill is fit', () {
      expect(
        fillScale(const Size(2000, 500), const Size(1600, 900)),
        closeTo(1.0 * (900 / 500) / (1600 / 2000), 1e-9),
      );
    });
    test('rotated 90 covers the screen', () {
      final s = fillScale(const Size(400, 300), const Size(1600, 900), rot: 90);
      final fit = fitScale(const Size(400, 300), const Size(1600, 900));
      // Rotated image is 300 wide x 400 tall at scale 1; needs 1600/300.
      expect(s * fit, closeTo(1600 / 300, 1e-9));
    });
  });

  group('dragCrop', () {
    const img = Size(4000, 3000);
    test('free corner drag, clamped to the image and the minimum', () {
      final c = dragCrop(
        Crop.full,
        CropHandle.topLeft,
        const Offset(0.3, 0.2),
        img,
      );
      expect(c.x, closeTo(0.3, 1e-12));
      expect(c.y, closeTo(0.2, 1e-12));
      expect(c.w, closeTo(0.7, 1e-12));
      expect(c.h, closeTo(0.8, 1e-12));
      final big = dragCrop(
        Crop.full,
        CropHandle.bottomRight,
        const Offset(5, 5),
        img,
      );
      expect(big, Crop.full);
      final tiny = dragCrop(
        Crop.full,
        CropHandle.right,
        const Offset(-5, 0),
        img,
      );
      expect(tiny.w, closeTo(kMinCropSize, 1e-12));
    });
    test('move stays inside', () {
      final c = dragCrop(
        const Crop(x: 0.25, y: 0.25, w: 0.5, h: 0.5),
        CropHandle.move,
        const Offset(0.9, -0.9),
        img,
      );
      expect(c, const Crop(x: 0.5, y: 0, w: 0.5, h: 0.5));
    });
    test('aspect lock on a corner holds the ratio and stays inside', () {
      final start = presetRect(img, 1.0)!;
      final c = dragCrop(
        start,
        CropHandle.bottomRight,
        const Offset(0.5, 0.05),
        img,
        ratio: 1.0,
      );
      expect((c.w * img.width) / (c.h * img.height), closeTo(1.0, 1e-9));
      expect(c.x + c.w, lessThanOrEqualTo(1 + 1e-9));
      expect(c.y + c.h, lessThanOrEqualTo(1 + 1e-9));
      expect(c.x, closeTo(start.x, 1e-9));
      expect(c.y, closeTo(start.y, 1e-9));
    });
    test('aspect lock on an edge keeps ratio and centre', () {
      const start = Crop(
        x: 0.25,
        y: 0.25,
        w: 0.375,
        h: 0.5,
      ); // 4:3 on 4000x3000
      final c = dragCrop(
        start,
        CropHandle.right,
        const Offset(0.1, 0),
        img,
        ratio: 4 / 3,
      );
      expect((c.w * img.width) / (c.h * img.height), closeTo(4 / 3, 1e-9));
      expect(c.y + c.h / 2, closeTo(0.5, 1e-9));
      expect(c.x, closeTo(0.25, 1e-9));
    });
  });

  test('extreme ratios: panorama and tall image', () {
    const pano = Size(10000, 500);
    expect(presetRect(pano, 1.0)!.w, closeTo(0.05, 1e-12));
    expect(presetRect(pano, 0.5), isNull); // would be 0.025 wide
    const tall = Size(500, 10000);
    expect(presetRect(tall, 1.0)!.h, closeTo(0.05, 1e-12));
    expect(presetRect(tall, 4 / 3), isNull); // would be 0.0375 tall
  });

  test('locked drag on extreme images stays valid or is refused', () {
    const pano = Size(10000, 500);
    final start = presetRect(pano, 1.0)!;
    final c = dragCrop(
      start,
      CropHandle.bottomRight,
      const Offset(0.5, 0.5),
      pano,
      ratio: 1.0,
    );
    expect(clampCrop(c.x, c.y, c.w, c.h), isNotNull);
    // Ratio 40:1 cannot reach the minimum height on a 500 px tall image.
    final r = dragCrop(
      Crop.full,
      CropHandle.left,
      const Offset(0.5, 0),
      pano,
      ratio: 40,
    );
    expect(clampCrop(r.x, r.y, r.w, r.h), isNotNull);
  });
}
