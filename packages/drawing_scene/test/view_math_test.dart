import 'dart:math' as math;

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const image = Size(400, 300); // 4:3
const screen = Size(1600, 900); // 16:9

void expectOffset(Offset a, Offset b, [double tol = 1e-9]) {
  expect((a.dx - b.dx).abs(), lessThan(tol), reason: '$a vs $b');
  expect((a.dy - b.dy).abs(), lessThan(tol), reason: '$a vs $b');
}

void main() {
  group('golden values', () {
    test('fit: centred and letterboxed', () {
      const v = ViewState.fit;
      expectOffset(
        imageToScreen(v, image, screen, Offset.zero),
        const Offset(200, 0),
      );
      expectOffset(
        imageToScreen(v, image, screen, const Offset(1, 1)),
        const Offset(1400, 900),
      );
      expectOffset(
        imageToScreen(v, image, screen, const Offset(.5, .5)),
        const Offset(800, 450),
      );
    });

    test('zoom 2x about (0.25, 0.75)', () {
      const v = ViewState(scale: 2, cx: 0.25, cy: 0.75);
      expectOffset(
        imageToScreen(v, image, screen, const Offset(.25, .75)),
        const Offset(800, 450),
      );
      expectOffset(
        imageToScreen(v, image, screen, const Offset(.5, .5)),
        const Offset(1400, 0),
      );
    });

    test('rot 90 with flipH', () {
      const v = ViewState(rot: 90, flipH: true);
      expectOffset(
        imageToScreen(v, image, screen, const Offset(1, .5)),
        const Offset(800, 1050),
      );
      expectOffset(
        imageToScreen(v, image, screen, const Offset(.5, 1)),
        const Offset(1250, 450),
      );
    });
  });

  group('viewMatrix', () {
    test('agrees with imageToScreen', () {
      const views = [
        ViewState.fit,
        ViewState(scale: 2, cx: 0.25, cy: 0.75),
        ViewState(rot: 90, flipH: true),
        ViewState(scale: 1.7, cx: .2, cy: .9, rot: 33, flipV: true),
      ];
      for (final v in views) {
        final m = viewMatrix(v, image, screen);
        for (final p in const [Offset(0, 0), Offset(.3, .8), Offset(1, 1)]) {
          final viaMatrix = MatrixUtils.transformPoint(
            m,
            Offset(p.dx * image.width, p.dy * image.height),
          );
          expectOffset(viaMatrix, imageToScreen(v, image, screen, p));
        }
      }
    });
  });

  group('inverses', () {
    test('imageToScreen and screenToImage agree within 1e-9', () {
      final rnd = math.Random(7);
      for (var i = 0; i < 200; i++) {
        final v = ViewState(
          scale: 0.2 + rnd.nextDouble() * 8,
          cx: rnd.nextDouble(),
          cy: rnd.nextDouble(),
          rot: i < 40 ? (i % 4) * 90.0 : rnd.nextDouble() * 720 - 360,
          flipH: rnd.nextBool(),
          flipV: rnd.nextBool(),
        );
        final p = Offset(rnd.nextDouble(), rnd.nextDouble());
        final s = imageToScreen(v, image, screen, p);
        expectOffset(screenToImage(v, image, screen, s), p);
      }
    });

    test('rot 90 + flipH exact inverse', () {
      const v = ViewState(rot: 90, flipH: true, scale: 1.3, cx: .4, cy: .6);
      const p = Offset(.12, .87);
      expectOffset(
        screenToImage(v, image, screen, imageToScreen(v, image, screen, p)),
        p,
      );
    });
  });

  group('snapping', () {
    test('scale snaps to 1.0 near fit only', () {
      expect(snapScale(1.02), 1.0);
      expect(snapScale(0.98), 1.0);
      expect(snapScale(1.1), 1.1);
    });

    test('rotation snaps to 90 degrees within 3', () {
      expect(snapRotation(2.9), 0);
      expect(snapRotation(87.5), 90);
      expect(snapRotation(93), 90);
      expect(snapRotation(-88), -90);
      expect(snapRotation(182), 180);
      expect(snapRotation(94), 94);
      expect(snapRotation(45), 45);
    });

    test('snapView applies both', () {
      final v = snapView(const ViewState(scale: 1.01, rot: 89));
      expect(v.scale, 1.0);
      expect(v.rot, 90);
    });
  });
}
