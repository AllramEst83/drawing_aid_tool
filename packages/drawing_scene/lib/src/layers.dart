import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

import 'scene.dart';

/// The layers that take part in the picture, back to front.
List<Layer> shownLayers(List<Layer> layers) => [
  for (final l in layers)
    if (l.visible) l,
];

/// True when the canvas is one unmoved whole image: it renders directly, with
/// no composite, exactly like a scene without layers.
bool isDirectScene(List<Layer> layers) {
  final shown = shownLayers(layers);
  return shown.length == 1 && shown.first.isIdentity;
}

/// Axis-aligned bounds of [l] on the canvas, in canvas units (the cropped
/// layer turned by `rot` around its centre).
Rect layerBounds(Layer l) {
  final s = l.size;
  final a = l.rot * math.pi / 180;
  final c = math.cos(a).abs();
  final si = math.sin(a).abs();
  final w = s.width * c + s.height * si;
  final h = s.width * si + s.height * c;
  return Rect.fromCenter(center: Offset(l.x, l.y), width: w, height: h);
}

/// The composite frame: the bounds of every shown, sized layer. This is the
/// "image" that the view, guides, crop and measuring refer to. Null when
/// nothing is shown.
Rect? compositeFrame(List<Layer> layers) {
  Rect? frame;
  for (final l in shownLayers(layers)) {
    if (!l.sized) continue;
    final b = layerBounds(l);
    frame = frame == null ? b : frame.expandToInclude(b);
  }
  return frame;
}

/// Scale and centre of a new layer of [iw] x [ih] pixels placed on a composite
/// whose frame is [frame]: it fits in half the frame, offset by [index] steps
/// so it does not hide the layer below. Returns `(x, y, scale)`.
(double, double, double) placeNewLayer(
  Rect frame,
  int iw,
  int ih,
  int index,
) {
  final fit = math.min(
    frame.width / 2 / iw,
    frame.height / 2 / ih,
  );
  final step = math.min(frame.width, frame.height) * 0.08;
  final w = iw * fit;
  final h = ih * fit;
  var x = frame.center.dx + step * index;
  var y = frame.center.dy + step * index;
  // Keep the new layer inside the frame.
  x = x.clamp(frame.left + w / 2, frame.right - w / 2).toDouble();
  y = y.clamp(frame.top + h / 2, frame.bottom - h / 2).toDouble();
  return (x, y, fit);
}

/// The first id `L<n>` not used by [layers].
String nextLayerId(List<Layer> layers) {
  final used = {for (final l in layers) l.id};
  for (var i = 1;; i++) {
    final id = 'L$i';
    if (!used.contains(id)) return id;
  }
}

/// Pixel size of a composite of [frame] drawn at [pixelsPerUnit].
Size compositePixels(Rect frame, double pixelsPerUnit) => Size(
  math.max(1, (frame.width * pixelsPerUnit).roundToDouble()),
  math.max(1, (frame.height * pixelsPerUnit).roundToDouble()),
);
