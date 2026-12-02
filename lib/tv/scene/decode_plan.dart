import 'dart:math' as math;
import 'dart:ui' show Rect, Size;

import 'package:drawing_scene/drawing_scene.dart';

/// Decoded pixels (RGBA) all layers may hold together on the TV.
const int kDecodeBudgetBytes = 160 * 1000 * 1000;

/// Smallest long edge a layer image is decoded at.
const int kMinDecodeEdge = 256;

/// Largest long edge ever decoded (the largest stored size).
const int kMaxDecodeEdge = 4096;

/// What a layer without a known stored size is decoded at.
const int kUnsizedDecodeEdge = 2560;

/// A new plan only asks for a re-decode when it wants this much more than the
/// current decode...
const double kDecodeUpgradeRatio = 1.05;

/// ...or when the current decode holds this many times more than is needed
/// (it frees memory for the other layers).
const double kDecodeDowngradeRatio = 2.0;

/// Whether an image decoded for [have] pixels on its long edge should be
/// decoded again for [want].
bool needsRedecode(int have, int want) =>
    want > have * kDecodeUpgradeRatio || have > want * kDecodeDowngradeRatio;

/// The long edge, in pixels, each layer's image should be decoded at so that
/// it is as sharp as it is shown: its size on screen at the current zoom, never
/// more than its stored size, and together within [budgetBytes].
///
/// [screenPx] is the output surface in physical pixels. Hidden layers get the
/// smallest decode. The result has one entry per distinct image.
Map<String, int> planDecodeEdges({
  required List<Layer> layers,
  required Crop crop,
  required ViewState view,
  required Size screenPx,
  Rect? canvas,
  int budgetBytes = kDecodeBudgetBytes,
}) {
  final frame = sceneFrame(layers, canvas);
  var unit = 0.0; // screen pixels per canvas unit
  if (frame != null &&
      frame.width > 0 &&
      frame.height > 0 &&
      screenPx.width > 0 &&
      screenPx.height > 0) {
    unit = fitScale(croppedSize(frame.size, crop), screenPx) * view.scale;
  }

  final edges = <String, double>{};
  final aspect = <String, double>{}; // short / long
  for (final l in layers) {
    final double want;
    final double cap;
    if (!l.sized) {
      want = cap = kUnsizedDecodeEdge.toDouble();
      aspect[l.imageId] = 1;
    } else {
      final long = math.max(l.iw, l.ih).toDouble();
      aspect[l.imageId] = math.min(l.iw, l.ih) / long;
      cap = math.min(long, kMaxDecodeEdge.toDouble());
      want = !l.visible || unit <= 0
          ? kMinDecodeEdge.toDouble()
          : long * l.scale * unit;
    }
    final edge = want
        .clamp(math.min(kMinDecodeEdge.toDouble(), cap), cap)
        .toDouble();
    // The same image on two layers needs the sharper decode.
    edges[l.imageId] = math.max(edges[l.imageId] ?? 0, edge);
  }

  double bytes(double scale) {
    var total = 0.0;
    for (final e in edges.entries) {
      final long = e.value * scale;
      total += long * long * aspect[e.key]! * 4;
    }
    return total;
  }

  var factor = 1.0;
  final total = bytes(1);
  if (total > budgetBytes) factor = math.sqrt(budgetBytes / total);
  return {
    for (final e in edges.entries)
      e.key: math.max(
        math.min(kMinDecodeEdge, e.value.ceil()),
        (e.value * factor).floor(),
      ),
  };
}
