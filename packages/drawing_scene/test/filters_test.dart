import 'dart:math' as math;

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Filters model', () {
    test('defaults are off and toJson round-trips', () {
      expect(Filters.off.isOff, isTrue);
      expect(const Filters().toJson().containsKey('thresholds'), isFalse);
      const f = Filters(
        greyscale: true,
        posterize: 3,
        thresholds: [0.2, 0.7],
        blur: 4,
        brightness: 0.3,
        contrast: 1.4,
        saturation: 0.5,
        invert: true,
        edge: 0.8,
        split: true,
      );
      expect(Filters.fromJson(f.toJson()), f);
      expect(f.isOff, isFalse);
    });

    test('fromJson never throws and keeps defaults for bad keys', () {
      expect(Filters.fromJson(null), Filters.off);
      expect(Filters.fromJson('nonsense'), Filters.off);
      expect(Filters.fromJson([1, 2]), Filters.off);
      final f = Filters.fromJson({
        'greyscale': 'yes',
        'posterize': 9,
        'blur': 50,
        'contrast': 1.5,
        'invert': true,
        'unknown': 1,
        'thresholds': [0.5],
        'edge': double.nan,
      });
      expect(f.greyscale, isFalse);
      expect(f.posterize, 0);
      expect(f.blur, 0);
      expect(f.contrast, 1.5);
      expect(f.invert, isTrue);
      expect(f.thresholds, isNull);
      expect(f.edge, 0);
    });

    test('old five-key filters still load', () {
      final f = Filters.fromJson({
        'greyscale': true,
        'posterize': 3,
        'blur': 2.5,
        'contrast': 1.5,
        'invert': false,
      });
      expect(f.greyscale, isTrue);
      expect(f.posterize, 3);
      expect(f.blur, 2.5);
      expect(f.brightness, 0);
      expect(f.saturation, 1);
    });

    test('merged applies a partial and keeps the rest', () {
      final a = Filters.off.merged({'blur': 6});
      final b = a.merged({'greyscale': true});
      expect(b.blur, 6);
      expect(b.greyscale, isTrue);
      expect(b.merged({}), b);
    });

    test('merged of all defaults equals off', () {
      const on = Filters(greyscale: true, posterize: 4, blur: 3);
      final back = on.merged({
        'greyscale': false,
        'posterize': 0,
        'blur': 0,
        'brightness': 0,
        'contrast': 1,
        'saturation': 1,
        'invert': false,
        'edge': 0,
        'split': false,
      });
      expect(back, Filters.off);
      expect(back.isOff, isTrue);
    });

    test('invalid values throw naming the key', () {
      for (final bad in <Map<String, dynamic>>[
        {'posterize': 1},
        {'posterize': 6},
        {'posterize': 2.5},
        {'blur': 50},
        {'blur': -1},
        {'brightness': 1.5},
        {'contrast': 0.4},
        {'contrast': 2.1},
        {'saturation': 3},
        {'edge': 2},
        {'greyscale': 1},
        {'invert': 'x'},
        {'split': null},
        {'thresholds': 'x'},
        {'blur': double.infinity},
      ]) {
        expect(
          () => Filters.off.merged(bad),
          throwsA(isA<FormatException>()),
          reason: '$bad',
        );
      }
    });

    test('thresholds: length, order and range', () {
      final ok = Filters.off.merged({
        'posterize': 3,
        'thresholds': [0.2, 0.7],
      });
      expect(ok.thresholds, [0.2, 0.7]);
      expect(ok.effectiveThresholds, [0.2, 0.7]);
      expect(
        () => Filters.off.merged({
          'posterize': 3,
          'thresholds': [0.2],
        }),
        throwsFormatException,
      );
      expect(
        () => Filters.off.merged({
          'posterize': 3,
          'thresholds': [0.7, 0.2],
        }),
        throwsFormatException,
      );
      expect(
        () => Filters.off.merged({
          'posterize': 3,
          'thresholds': [0.2, 1.2],
        }),
        throwsFormatException,
      );
      expect(
        () => Filters.off.merged({
          'thresholds': [0.5],
        }),
        throwsFormatException,
        reason: 'no bands to put them on',
      );
    });

    test('default thresholds are evenly spaced and stored as null', () {
      expect(Filters.defaultThresholds(3), [1 / 3, 2 / 3]);
      expect(Filters.defaultThresholds(2), [0.5]);
      final f = Filters.off.merged({'posterize': 4});
      expect(f.thresholds, isNull);
      expect(f.effectiveThresholds, [0.25, 0.5, 0.75]);
      final same = f.merged({
        'thresholds': [0.25, 0.5, 0.75],
      });
      expect(same, f);
    });

    test('changing the bands resets the thresholds', () {
      final a = Filters.off.merged({
        'posterize': 3,
        'thresholds': [0.2, 0.7],
      });
      final b = a.merged({'posterize': 4});
      expect(b.thresholds, isNull);
      final c = a.merged({'posterize': 0});
      expect(c.thresholds, isNull);
      expect(c.posterize, 0);
    });

    test('equality and hash include the thresholds', () {
      final a = Filters.off.merged({
        'posterize': 3,
        'thresholds': [0.2, 0.7],
      });
      final b = Filters.off.merged({
        'posterize': 3,
        'thresholds': [0.2, 0.7],
      });
      final c = Filters.off.merged({
        'posterize': 3,
        'thresholds': [0.3, 0.7],
      });
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(c));
    });

    test('validate drops unknown keys', () {
      expect(Filters.validate({'zzz': 1, 'blur': 2}), {'blur': 2.0});
    });

    test('a scene with corrupt filters loads with defaults', () {
      final s = Scene.fromJson({
        'filters': {'blur': 'lots', 'greyscale': true},
      });
      expect(s.filters.greyscale, isTrue);
      expect(s.filters.blur, 0);
      expect(Scene.fromJson({'filters': 5}).filters, Filters.off);
    });
  });

  group('filter math', () {
    test('identity matrix when nothing is on', () {
      expect(isIdentityColor(Filters.off), isTrue);
      final m = filterColorMatrix(Filters.off);
      expect(m, [1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0]);
    });

    test('greyscale equals saturation 0 and gives the luminance', () {
      final (r, g, b) = applyFilterColor(
        const Filters(greyscale: true),
        1,
        0.5,
        0.25,
      );
      final l = luminance(1, 0.5, 0.25);
      expect(r, closeTo(l, 1e-9));
      expect(g, closeTo(l, 1e-9));
      expect(b, closeTo(l, 1e-9));
      expect(
        filterColorMatrix(const Filters(greyscale: true)),
        filterColorMatrix(const Filters(saturation: 0)),
      );
    });

    test('invert last', () {
      final (r, g, b) = applyFilterColor(
        const Filters(invert: true),
        0.2,
        0.5,
        1,
      );
      expect(r, closeTo(0.8, 1e-9));
      expect(g, closeTo(0.5, 1e-9));
      expect(b, closeTo(0, 1e-9));
    });

    test('brightness and contrast about 0.5 grey', () {
      // Contrast leaves mid grey alone.
      final (r, _, _) = applyFilterColor(
        const Filters(contrast: 2),
        0.5,
        0.5,
        0.5,
      );
      expect(r, closeTo(0.5, 1e-9));
      final (r2, _, _) = applyFilterColor(
        const Filters(contrast: 2),
        0.6,
        0.6,
        0.6,
      );
      expect(r2, closeTo(0.7, 1e-9));
      final (r3, _, _) = applyFilterColor(
        const Filters(brightness: 0.3, contrast: 1.4),
        0.5,
        0.5,
        0.5,
      );
      expect(r3, closeTo(0.8, 1e-9));
    });

    test('combined matrix matches doing the steps one by one', () {
      const f = Filters(
        brightness: 0.1,
        contrast: 1.3,
        saturation: 0.4,
        invert: true,
      );
      final rnd = math.Random(3);
      for (var i = 0; i < 50; i++) {
        final c = [rnd.nextDouble(), rnd.nextDouble(), rnd.nextDouble()];
        // Steps, unclamped in between (the matrix is one linear map).
        final bc = [for (final v in c) (v - 0.5) * 1.3 + 0.5 + 0.1];
        final l = luminance(bc[0], bc[1], bc[2]);
        final sat = [for (final v in bc) l + 0.4 * (v - l)];
        final inv = [for (final v in sat) (1 - v).clamp(0.0, 1.0)];
        final (r, g, b) = applyFilterColor(f, c[0], c[1], c[2]);
        expect(r, closeTo(inv[0], 1e-9));
        expect(g, closeTo(inv[1], 1e-9));
        expect(b, closeTo(inv[2], 1e-9));
      }
    });

    test('matrix offsets are in 0..255 units', () {
      final m = filterColorMatrix(const Filters(brightness: 0.5));
      expect(m[4], closeTo(127.5, 1e-9));
      expect(m[18], 1);
    });

    test('posterize bands and values', () {
      final t = Filters.defaultThresholds(3);
      expect(posterizeBand(0.0, t), 0);
      expect(posterizeBand(0.33, t), 0);
      expect(posterizeBand(0.34, t), 1);
      expect(posterizeBand(0.67, t), 2);
      expect(posterizeBand(1, t), 2);
      expect(posterizeValue(0.1, t), 0);
      expect(posterizeValue(0.5, t), 0.5);
      expect(posterizeValue(0.9, t), 1);
      expect(posterizeBand(0.2, [0.2, 0.7]), 1);
      expect(posterizeBand(0.69, [0.2, 0.7]), 1);
      expect(posterizeBand(0.7, [0.2, 0.7]), 2);
    });

    test('blur scales with the screen height', () {
      expect(scaledBlur(12, 1080), 12);
      expect(scaledBlur(12, 540), 6);
      expect(scaledBlur(12, 2160), 24);
      // At fit, the image sigma times the fit scale is the screen blur.
      const frame = Size(2000, 1000);
      const screen = Size(1920, 1080);
      final sigma = blurSigmaInImage(10, screen, frame);
      expect(sigma * (1920 / 2000), closeTo(10, 1e-9));
      expect(blurSigmaInImage(0, screen, frame), 0);
    });
  });

  group('neutral and copyWith', () {
    test('values within 0.02 of neutral count as off', () {
      const near = Filters(brightness: 0.015, contrast: 1.02, saturation: 0.98);
      expect(near.isOff, isTrue);
      expect(isIdentityColor(near), isTrue);
      expect(const Filters(contrast: 1.05).isOff, isFalse);
      expect(const Filters(brightness: -0.03).isOff, isFalse);
      expect(const Filters(split: true).isOff, isFalse);
    });

    test('merged snaps near-neutral sliders to exact neutral', () {
      final f = Filters.off.merged({'contrast': 1.01, 'brightness': -0.02});
      expect(f, Filters.off);
      expect(Filters.off.merged({'contrast': 1.03}).contrast, 1.03);
    });

    test('copyWith drops thresholds of the wrong count', () {
      const f = Filters(posterize: 3, thresholds: [0.2, 0.7]);
      expect(f.copyWith(posterize: 4).thresholds, isNull);
      expect(f.copyWith(posterize: 0).thresholds, isNull);
      expect(f.copyWith(posterize: 3).thresholds, [0.2, 0.7]);
      expect(f.copyWith(blur: 3).thresholds, [0.2, 0.7]);
      expect(
        const Filters(posterize: 3, thresholds: [0.5]).copyWith().thresholds,
        isNull,
      );
    });
  });
}
