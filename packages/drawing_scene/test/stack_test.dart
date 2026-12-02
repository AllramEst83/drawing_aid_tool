import 'dart:ui';

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Layer img(String id, {double x = 100, double y = 100}) =>
      Layer.fit(id, id.toLowerCase(), 200, 200).copyWith(x: x, y: y);
  final layers = [img('L1'), img('L2', x: 400)];
  const g1 = OverlaySpec(id: 'g1', kind: 'thirds', layerId: 'L1');
  const g2 = OverlaySpec(id: 'g2', kind: 'grid', layerId: 'L2');

  List<String> ids(List<StackEntry> s) => [for (final e in s) e.id];

  test('guides with no anchor sit on top of every image', () {
    expect(ids(stackOf(layers, [g1, g2])), ['L1', 'L2', 'g1', 'g2']);
  });

  test('a guide under an image is listed just beneath it', () {
    final under = g1.copyWith(under: 'L2');
    expect(ids(stackOf(layers, [under, g2])), ['L1', 'g1', 'L2', 'g2']);
  });

  test('an anchor that is gone puts the guide back on top', () {
    final lost = g1.copyWith(under: 'L9');
    expect(ids(stackOf(layers, [lost])), ['L1', 'L2', 'g1']);
  });

  test('restack puts a guide between two images, or an image past a guide', () {
    final a = restack(layers, [g1, g2], ['L1', 'g1', 'L2', 'g2'])!;
    expect(a.overlays.first.under, 'L2');
    expect(a.overlays.last.under, isNull);
    expect(ids(stackOf(a.layers, a.overlays)), ['L1', 'g1', 'L2', 'g2']);
    // An image moves below a guide that was under it.
    final b = restack(a.layers, a.overlays, ['L2', 'L1', 'g1', 'g2'])!;
    expect([for (final l in b.layers) l.id], ['L2', 'L1']);
    expect(ids(stackOf(b.layers, b.overlays)), ['L2', 'L1', 'g1', 'g2']);
  });

  test('restack refuses an order that is not every id once', () {
    expect(restack(layers, [g1, g2], ['L1', 'L2', 'g1']), isNull);
    expect(restack(layers, [g1, g2], ['L1', 'L1', 'g1', 'g2']), isNull);
    expect(restack(layers, [g1, g2], ['L1', 'L2', 'g1', 'x']), isNull);
  });

  test('the under field survives JSON and copyWith', () {
    final o = g1.copyWith(under: 'L2');
    expect(OverlaySpec.fromJson(o.toJson()).under, 'L2');
    expect(o.copyWith(clearUnder: true).under, isNull);
    expect(g1.toJson().containsKey('under'), isFalse);
  });

  test('only images above the guide cover it', () {
    final under = g1.copyWith(under: 'L2');
    expect([for (final l in layersOver(layers, under)) l.id], ['L2']);
    expect(layersOver(layers, g1), isEmpty);
    // L2 is centred at (400, 100): a point on it covers the guide, not L1's.
    expect(guideCoveredAt(layers, under, const Offset(400, 100)), isTrue);
    expect(guideCoveredAt(layers, under, const Offset(100, 100)), isFalse);
  });

  test('the box of a golden spiral is smaller than its frame', () {
    const spiral = OverlaySpec(id: 's', kind: 'golden_spiral');
    const size = Size(1600, 900);
    final box = guideBounds(spiral, size);
    expect(box.width, lessThan(size.width));
    expect(box.height, greaterThan(size.height * 0.9));
  });

  test('a thirds grid still boxes the whole frame', () {
    const size = Size(1600, 900);
    final box = guideBounds(g1, size);
    expect(box.width, greaterThanOrEqualTo(size.width));
  });
}
