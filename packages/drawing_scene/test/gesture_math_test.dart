import 'dart:math' as math;

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const image = Size(400, 300);
const screen = Size(1600, 900);

void expectOffset(Offset a, Offset b, [double tol = 1e-6]) {
  expect((a.dx - b.dx).abs(), lessThan(tol), reason: '$a vs $b');
  expect((a.dy - b.dy).abs(), lessThan(tol), reason: '$a vs $b');
}

double normalizedDegrees(double d) {
  var r = d % 360;
  if (r <= -180) r += 360;
  if (r > 180) r -= 360;
  return r;
}

void main() {
  group('golden values', () {
    test('one finger pans: fit, drag right 100 px moves the centre left', () {
      final v = viewFromGesture(
        ViewState.fit,
        image,
        screen,
        const [Offset(800, 450)],
        const [Offset(900, 450)],
      );
      // fit scale = 3 px per image px; 100 px = 33.33 image px.
      expect(v.cx, closeTo(0.5 - 100 / 3 / 400, 1e-9));
      expect(v.cy, closeTo(0.5, 1e-9));
      expect(v.scale, 1);
      expect(v.rot, 0);
    });

    test('pinch out to double distance doubles the scale about the focal', () {
      final v = viewFromGesture(
        ViewState.fit,
        image,
        screen,
        const [Offset(700, 450), Offset(900, 450)],
        const [Offset(600, 450), Offset(1000, 450)],
      );
      expect(v.scale, closeTo(2, 1e-9));
      expect(v.cx, closeTo(0.5, 1e-9));
      expect(v.rot, closeTo(0, 1e-9));
    });

    test('quarter twist clockwise on screen adds 90 degrees', () {
      final v = viewFromGesture(
        ViewState.fit,
        image,
        screen,
        const [Offset(700, 450), Offset(900, 450)],
        const [Offset(800, 350), Offset(800, 550)],
      );
      expect(v.rot, closeTo(90, 1e-9));
      expect(v.scale, closeTo(1, 1e-9));
    });

    test('a single mirror reverses the twist direction', () {
      final v = viewFromGesture(
        const ViewState(flipH: true),
        image,
        screen,
        const [Offset(700, 450), Offset(900, 450)],
        const [Offset(800, 350), Offset(800, 550)],
      );
      expect(v.rot, closeTo(-90, 1e-9));
    });

    test('a twist across the 180 degree seam stays normalized', () {
      // Start at 170 degrees, turn another 30 clockwise: 200 -> -160.
      final v = viewFromGesture(
        const ViewState(rot: 170),
        image,
        screen,
        const [Offset(700, 450), Offset(900, 450)],
        [
          const Offset(800, 450) -
              Offset.fromDirection(30 * math.pi / 180, 100),
          const Offset(800, 450) +
              Offset.fromDirection(30 * math.pi / 180, 100),
        ],
      );
      expect(v.rot, closeTo(-160, 1e-9));
      expect(v.rot, greaterThan(-180));
      expect(v.rot, lessThanOrEqualTo(180));
    });

    test('a pure pan never clamps the scale', () {
      final v = viewFromGesture(
        const ViewState(scale: 100),
        image,
        screen,
        const [Offset(10, 10)],
        const [Offset(20, 20)],
      );
      expect(v.scale, 100);
    });

    test('scale is clamped', () {
      final v = viewFromGesture(
        ViewState.fit,
        image,
        screen,
        const [Offset(790, 450), Offset(810, 450)],
        const [Offset(0, 450), Offset(1600, 450)],
      );
      expect(v.scale, kMaxViewScale);
    });

    test('empty or degenerate input keeps the view', () {
      const start = ViewState(scale: 2, cx: 0.3);
      expect(viewFromGesture(start, image, screen, const [], const []), start);
      final same = viewFromGesture(
        start,
        image,
        screen,
        const [Offset(5, 5), Offset(5, 5)],
        const [Offset(9, 9), Offset(9, 9)],
      );
      expect(same.scale, 2);
    });
  });

  group('the point under the fingers stays under them', () {
    final starts = <ViewState>[
      ViewState.fit,
      const ViewState(scale: 2.5, cx: 0.3, cy: 0.7, rot: 33),
      const ViewState(scale: 0.7, rot: 200, flipH: true),
      const ViewState(scale: 3, cx: 0.9, cy: 0.1, rot: -45, flipV: true),
      const ViewState(scale: 1.2, rot: 10, flipH: true, flipV: true),
    ];
    for (final (i, start) in starts.indexed) {
      test('pan, view #$i', () {
        const a = Offset(500, 300), b = Offset(1100, 700);
        final v = viewFromGesture(start, image, screen, const [a], const [b]);
        final anchor = screenToImage(start, image, screen, a);
        expectOffset(imageToScreen(v, image, screen, anchor), b);
      });
      test('pinch and twist, view #$i', () {
        const s0 = Offset(600, 400), s1 = Offset(1000, 500);
        const n0 = Offset(650, 300), n1 = Offset(1200, 800);
        final v = viewFromGesture(
          start,
          image,
          screen,
          const [s0, s1],
          const [n0, n1],
        );
        final focalStart = (s0 + s1) / 2;
        final focalNow = (n0 + n1) / 2;
        final anchor = screenToImage(start, image, screen, focalStart);
        expectOffset(imageToScreen(v, image, screen, anchor), focalNow);
        expect(
          v.scale,
          closeTo(start.scale * (n1 - n0).distance / (s1 - s0).distance, 1e-9),
        );
        final turn =
            math.atan2((n1 - n0).dy, (n1 - n0).dx) -
            math.atan2((s1 - s0).dy, (s1 - s0).dx);
        final mirrored = start.flipH != start.flipV;
        expect(
          v.rot,
          closeTo(
            normalizedDegrees(
              start.rot + (mirrored ? -turn : turn) * 180 / math.pi,
            ),
            1e-9,
          ),
        );
        // The finger vector, mapped through the new view, is the turned and
        // scaled old one: check the first finger's image point too.
        final p0 = screenToImage(start, image, screen, s0);
        expectOffset(imageToScreen(v, image, screen, p0), n0, 1e-6);
      });
    }
  });
}
