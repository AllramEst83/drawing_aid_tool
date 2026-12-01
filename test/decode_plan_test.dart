import 'dart:ui' show Size;

import 'package:drawing_aid_tool/tv/scene/decode_plan.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter_test/flutter_test.dart';

const _panel = Size(3840, 2160);

Layer _fit(String id, String image, int w, int h) => Layer.fit(id, image, w, h);

int _bytes(Map<String, int> edges, Map<String, (int, int)> sizes) {
  var total = 0;
  for (final e in edges.entries) {
    final (w, h) = sizes[e.key]!;
    final long = w > h ? w : h;
    final k = e.value / long;
    total += (w * k * h * k * 4).round();
  }
  return total;
}

void main() {
  test('one image at fit is decoded at its size on screen, not above it', () {
    // 4096x3072 on a 3840x2160 panel: fit scale 0.703, so 2880 px wide.
    final plan = planDecodeEdges(
      layers: [_fit('L1', 'a', 4096, 3072)],
      crop: Crop.full,
      view: ViewState.fit,
      screenPx: _panel,
    );
    expect(plan['a'], inInclusiveRange(2879, 2880));
  });

  test('zooming asks for more, up to the stored size', () {
    Map<String, int> at(double zoom) => planDecodeEdges(
      layers: [_fit('L1', 'a', 4096, 3072)],
      crop: Crop.full,
      view: ViewState(scale: zoom),
      screenPx: _panel,
    );
    expect(at(1.2)['a']!, greaterThan(at(1)['a']!));
    expect(at(3)['a'], 4096);
    expect(at(10)['a'], 4096); // never above the stored size
  });

  test('a small stored image is never planned above its own size', () {
    final plan = planDecodeEdges(
      layers: [_fit('L1', 'a', 800, 600)],
      crop: Crop.full,
      view: const ViewState(scale: 4),
      screenPx: _panel,
    );
    expect(plan['a'], 800);
  });

  test('a layer that is half the frame needs half the pixels', () {
    final base = _fit('L1', 'a', 4000, 3000);
    // 2000x2000 image scaled to 0.75: 1500 canvas units wide.
    final small = _fit(
      'L2',
      'b',
      2000,
      2000,
    ).copyWith(x: 1000, y: 1000, scale: 0.75);
    final plan = planDecodeEdges(
      layers: [base, small],
      crop: Crop.full,
      view: ViewState.fit,
      screenPx: _panel,
    );
    // Fit scale of the 4000x3000 frame on 3840x2160 is 0.72.
    expect(plan['a'], inInclusiveRange(2879, 2880));
    expect(plan['b'], inInclusiveRange(1079, 1080));
  });

  test('hidden layers get the smallest decode', () {
    final plan = planDecodeEdges(
      layers: [
        _fit('L1', 'a', 4000, 3000),
        _fit('L2', 'b', 4000, 3000).copyWith(visible: false),
      ],
      crop: Crop.full,
      view: ViewState.fit,
      screenPx: _panel,
    );
    expect(plan['b'], kMinDecodeEdge);
  });

  test('six full-screen layers stay within the budget', () {
    final sizes = <String, (int, int)>{};
    final layers = <Layer>[];
    for (var i = 1; i <= 6; i++) {
      sizes['i$i'] = (4096, 3072);
      layers.add(_fit('L$i', 'i$i', 4096, 3072));
    }
    final plan = planDecodeEdges(
      layers: layers,
      crop: Crop.full,
      view: const ViewState(scale: 2),
      screenPx: _panel,
    );
    expect(plan.length, 6);
    expect(_bytes(plan, sizes), lessThanOrEqualTo(kDecodeBudgetBytes));
    // The budget leaves each of them a useful size.
    expect(plan.values.every((e) => e >= 1500), isTrue);
  });

  test('a layer used twice gets the sharper decode once', () {
    final plan = planDecodeEdges(
      layers: [
        _fit('L1', 'a', 4000, 3000),
        _fit('L2', 'a', 4000, 3000).copyWith(x: 3000, scale: 0.25),
      ],
      crop: Crop.full,
      view: ViewState.fit,
      screenPx: _panel,
    );
    expect(plan.length, 1);
    expect(plan['a']!, greaterThan(2000));
  });

  test('unsized layers use the default and an empty canvas plans nothing', () {
    final plan = planDecodeEdges(
      layers: const [Layer.base('a')],
      crop: Crop.full,
      view: ViewState.fit,
      screenPx: _panel,
    );
    expect(plan['a'], kUnsizedDecodeEdge);
    expect(
      planDecodeEdges(
        layers: const [],
        crop: Crop.full,
        view: ViewState.fit,
        screenPx: _panel,
      ),
      isEmpty,
    );
  });

  test('a zero-size screen falls back to the smallest decodes', () {
    final plan = planDecodeEdges(
      layers: [_fit('L1', 'a', 4000, 3000)],
      crop: Crop.full,
      view: ViewState.fit,
      screenPx: Size.zero,
    );
    expect(plan['a'], kMinDecodeEdge);
  });

  test('redecode only for a clearly better or a much smaller target', () {
    expect(needsRedecode(2000, 2000), isFalse);
    expect(needsRedecode(2000, 2050), isFalse);
    expect(needsRedecode(2000, 2200), isTrue);
    expect(needsRedecode(2000, 1500), isFalse);
    expect(needsRedecode(4096, 1500), isTrue);
  });
}
