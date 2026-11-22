import 'dart:typed_data';

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List solid(List<List<int>> colours, List<int> counts) {
  final total = counts.fold<int>(0, (a, b) => a + b);
  final out = Uint8List(total * 4);
  var i = 0;
  for (var k = 0; k < colours.length; k++) {
    for (var n = 0; n < counts[k]; n++) {
      out[i++] = colours[k][0];
      out[i++] = colours[k][1];
      out[i++] = colours[k][2];
      out[i++] = 255;
    }
  }
  return out;
}

void main() {
  group('L* and value step', () {
    test('known colours', () {
      expect(srgbToLabL(0, 0, 0), 0);
      expect(srgbToLabL(255, 255, 255), closeTo(100, 0.01));
      expect(srgbToLabL(119, 119, 119), closeTo(50, 0.2));
      expect(srgbToLabL(255, 0, 0), closeTo(53.24, 0.1));
      expect(srgbToLabL(0x78, 0x50, 0x3C), closeTo(37.0, 1.0));
    });

    test('step boundaries', () {
      expect(valueStep(0), 1);
      expect(valueStep(0.01), 1);
      expect(valueStep(10), 1);
      expect(valueStep(10.01), 2);
      expect(valueStep(50), 5);
      expect(valueStep(50.01), 6);
      expect(valueStep(90.01), 10);
      expect(valueStep(100), 10);
    });

    test('black, mid grey, white', () {
      expect(valueStepOf(0, 0, 0), 1);
      expect(valueStepOf(128, 128, 128), anyOf(5, 6));
      expect(valueStepOf(255, 255, 255), 10);
    });
  });

  test('formatting', () {
    expect(hexOf(0x78, 0x50, 0x3C), '#78503C');
    expect(hexOf(0, 0, 10), '#00000A');
    expect(rgbLabel(120, 80, 60), 'R 120 G 80 B 60');
  });

  group('palette', () {
    test('three flat colours', () {
      final px = solid(
        [
          [200, 30, 30],
          [30, 200, 30],
          [30, 30, 200],
        ],
        [50, 30, 20],
      );
      final p = extractPalette(px, 10, 10);
      expect(p.length, 3);
      expect(p.map((e) => e.hex), ['#C81E1E', '#1EC81E', '#1E1EC8']);
      expect(p.map((e) => e.percent), [50, 30, 20]);
      expect(p.fold<int>(0, (a, e) => a + e.percent), 100);
    });

    test('single colour gives one swatch', () {
      final p = extractPalette(
        solid(
          [
            [10, 20, 30],
          ],
          [64],
        ),
        8,
        8,
      );
      expect(p.length, 1);
      expect(p.single.percent, 100);
      expect(p.single.hex, '#0A141E');
    });

    test('near duplicates merge', () {
      final px = solid(
        [
          [100, 100, 100],
          [104, 100, 100],
          [250, 250, 250],
        ],
        [20, 20, 20],
      );
      final p = extractPalette(px, 60, 1);
      expect(p.length, 2);
      expect(p.fold<int>(0, (a, e) => a + e.percent), 100);
    });

    test('rich image: at most max, sorted, shares add to 100', () {
      final b = BytesBuilder();
      for (var i = 0; i < 4096; i++) {
        b.add([(i * 7) % 256, (i * 13) % 256, (i * 29) % 256, 255]);
      }
      final p = extractPalette(b.toBytes(), 64, 64);
      expect(p.length, inInclusiveRange(2, 8));
      expect(p.fold<int>(0, (a, e) => a + e.percent), 100);
      for (var i = 1; i < p.length; i++) {
        expect(p[i - 1].count, greaterThanOrEqualTo(p[i].count));
      }
      // Deterministic.
      final q = extractPalette(b.toBytes(), 64, 64);
      expect(q.map((e) => e.hex), p.map((e) => e.hex));
    });

    test('empty input', () {
      expect(extractPalette(Uint8List(0), 0, 0), isEmpty);
    });

    test('downsample keeps the crop and caps at 64', () {
      // 200x100: left half red, right half blue.
      final w = 200, h = 100;
      final px = Uint8List(w * h * 4);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final i = (y * w + x) * 4;
          px[i] = x < 100 ? 255 : 0;
          px[i + 2] = x < 100 ? 0 : 255;
          px[i + 3] = 255;
        }
      }
      final all = downsampleCrop(px, w, h, Crop.full);
      expect(all.width, 64);
      expect(all.height, 32);
      final right = downsampleCrop(px, w, h, const Crop(x: 0.5, w: 0.5));
      final p = extractPalette(right.bytes, right.width, right.height);
      expect(p.single.hex, '#0000FF');
      final both = paletteOfImage(px, w, h, Crop.full);
      expect(both.length, 2);
    });
  });
}
