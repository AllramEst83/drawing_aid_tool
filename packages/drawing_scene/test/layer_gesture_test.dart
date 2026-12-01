import 'dart:math' as math;
import 'dart:ui';

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const frame = Rect.fromLTWH(0, 0, 400, 300);
  const screen = Size(800, 600);

  test('screenToCanvas and canvasToScreen are inverse, with view and crop', () {
    for (final view in [
      ViewState.fit,
      const ViewState(scale: 2, cx: 0.3, cy: 0.6, rot: 30, flipH: true),
    ]) {
      for (final crop in [
        Crop.full,
        const Crop(x: 0.1, y: 0.2, w: 0.6, h: 0.5),
      ]) {
        const p = Offset(300, 250);
        final c = screenToCanvas(
          view: view,
          frame: frame,
          crop: crop,
          screen: screen,
          p: p,
        );
        final back = canvasToScreen(
          view: view,
          frame: frame,
          crop: crop,
          screen: screen,
          c: c,
        );
        expect((back - p).distance, lessThan(1e-6), reason: '$view $crop');
      }
    }
  });

  test('at fit the frame fills the screen: corners map to corners', () {
    final tl = screenToCanvas(
      view: ViewState.fit,
      frame: frame,
      crop: Crop.full,
      screen: screen,
      p: Offset.zero,
    );
    expect((tl - frame.topLeft).distance, lessThan(1e-9));
    final br = screenToCanvas(
      view: ViewState.fit,
      frame: frame,
      crop: Crop.full,
      screen: screen,
      p: const Offset(800, 600),
    );
    expect((br - frame.bottomRight).distance, lessThan(1e-9));
  });

  test('hitLayer returns the topmost shown layer under a point', () {
    final a = Layer.fit('L1', 'a', 400, 300);
    final b = Layer.fit('L2', 'b', 100, 100).copyWith(x: 100, y: 100);
    final hidden = Layer.fit(
      'L3',
      'c',
      100,
      100,
    ).copyWith(x: 100, y: 100, visible: false);
    expect(hitLayer([a, b, hidden], const Offset(100, 100))!.id, 'L2');
    expect(hitLayer([a, b], const Offset(300, 250))!.id, 'L1');
    expect(hitLayer([a, b], const Offset(-5, 10)), isNull);
    // Order matters: put the big one on top.
    expect(hitLayer([b, a], const Offset(100, 100))!.id, 'L1');
  });

  test('hitLayer respects rotation', () {
    final l = Layer.fit('L1', 'a', 200, 20).copyWith(x: 100, y: 100, rot: 90);
    // Rotated 90: now 20 wide and 200 tall around (100, 100).
    expect(hitLayer([l], const Offset(100, 190)), isNotNull);
    expect(hitLayer([l], const Offset(190, 100)), isNull);
  });

  test('layerCorners follow the rotation', () {
    final l = Layer.fit('L1', 'a', 200, 100).copyWith(x: 100, y: 50);
    final c = layerCorners(l);
    expect(c.first, const Offset(0, 0));
    expect(c[2], const Offset(200, 100));
    final r = layerCorners(l.copyWith(rot: 90));
    expect((r.first - const Offset(150, -50)).distance, lessThan(1e-9));
  });

  test('one finger drags the layer by the finger movement', () {
    final l = Layer.fit('L1', 'a', 100, 100).copyWith(x: 50, y: 50);
    final moved = layerFromGesture(
      l,
      const [Offset(10, 10)],
      const [Offset(40, 25)],
    );
    expect((moved.x, moved.y), (80, 65));
    expect(moved.scale, 1);
    expect(moved.rot, 0);
  });

  test('two fingers scale by distance and turn by angle', () {
    final l = Layer.fit('L1', 'a', 100, 100).copyWith(x: 50, y: 50);
    final scaled = layerFromGesture(
      l,
      const [Offset(40, 50), Offset(60, 50)],
      const [Offset(30, 50), Offset(70, 50)],
    );
    expect(scaled.scale, closeTo(2, 1e-9));
    expect(scaled.x, closeTo(50, 1e-9));
    final turned = layerFromGesture(
      l,
      const [Offset(40, 50), Offset(60, 50)],
      const [Offset(50, 40), Offset(50, 60)],
    );
    expect(turned.rot, closeTo(90, 1e-9));
    expect(turned.scale, closeTo(1, 1e-9));
    expect(
      (Offset(turned.x, turned.y) - const Offset(50, 50)).distance,
      lessThan(1e-9),
    );
  });

  test('a pinch about a point away from the centre keeps that point fixed', () {
    final l = Layer.fit('L1', 'a', 100, 100).copyWith(x: 50, y: 50);
    // Fingers 20 apart around (0, 0), spread to 40: scale 2 about (0, 0).
    final out = layerFromGesture(
      l,
      const [Offset(-10, 0), Offset(10, 0)],
      const [Offset(-20, 0), Offset(20, 0)],
    );
    expect(out.scale, closeTo(2, 1e-9));
    expect(out.x, closeTo(100, 1e-9)); // the centre moved away from (0, 0)
    expect(out.y, closeTo(100, 1e-9));
  });

  test('scale is clamped and rotation wraps into -180..180', () {
    final l = Layer.fit('L1', 'a', 100, 100).copyWith(x: 50, y: 50, rot: 170);
    final out = layerFromGesture(
      l,
      const [Offset(0, 0), Offset(1, 0)],
      const [Offset(0, 0), Offset(1000, 0)],
    );
    expect(out.scale, 100);
    final turned = layerFromGesture(
      l,
      const [Offset(0, 0), Offset(10, 0)],
      [const Offset(0, 0), Offset(10 * math.cos(0.5), 10 * math.sin(0.5))],
    );
    expect(turned.rot, inInclusiveRange(-180, 180));
    expect(turned.rot, closeTo(170 + 0.5 * 180 / math.pi - 360, 1e-6));
  });

  test('no points or a zero-length start changes nothing', () {
    final l = Layer.fit('L1', 'a', 100, 100);
    expect(layerFromGesture(l, const [], const []), l);
    expect(
      layerFromGesture(
        l,
        const [Offset(5, 5), Offset(5, 5)],
        const [Offset(0, 0), Offset(9, 9)],
      ),
      l,
    );
  });
}
