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

/// The canvas is a 16:9 board, the shape of the TV screen.
const double kCanvasAspect = 16 / 9;

/// The smallest 16:9 canvas that holds [frame], with the same centre.
Rect canvasAround(Rect frame) {
  var w = frame.width;
  var h = w / kCanvasAspect;
  if (h < frame.height) {
    h = frame.height;
    w = h * kCanvasAspect;
  }
  return Rect.fromCenter(center: frame.center, width: w, height: h);
}

/// The frame the view, crop and guides refer to: the fixed [canvas] once a
/// composite has one, else the bounds of the shown layers.
Rect? sceneFrame(List<Layer> layers, Rect? canvas) =>
    canvas ?? compositeFrame(layers);

/// [l] with its centre pulled back onto [canvas]: at most half of it can hang
/// off an edge, and in a corner at least a quarter stays in view.
Layer clampLayer(Layer l, Rect canvas) {
  if (!l.sized) return l;
  final x = l.x.clamp(canvas.left, canvas.right).toDouble();
  final y = l.y.clamp(canvas.top, canvas.bottom).toDouble();
  return x == l.x && y == l.y ? l : l.copyWith(x: x, y: y);
}

/// [layers] each held to [canvas] (see [clampLayer]).
List<Layer> clampLayers(List<Layer> layers, Rect canvas) => [
  for (final l in layers) clampLayer(l, canvas),
];

/// Whether [l]'s centre is on [canvas].
bool centreOnCanvas(Layer l, Rect canvas) =>
    !l.sized ||
    (l.x >= canvas.left &&
        l.x <= canvas.right &&
        l.y >= canvas.top &&
        l.y <= canvas.bottom);

/// [l] moved, and shrunk when it is bigger than the canvas, until all of it is
/// on [canvas].
Layer bringInside(Layer l, Rect canvas) {
  if (!l.sized) return l;
  var layer = l;
  var b = layerBounds(layer);
  if (!(b.width > 0 && b.height > 0)) return l;
  final fit = math.min(canvas.width / b.width, canvas.height / b.height);
  if (fit < 1) {
    layer = layer.copyWith(scale: layer.scale * fit);
    b = layerBounds(layer);
  }
  var dx = 0.0;
  var dy = 0.0;
  if (b.left < canvas.left) {
    dx = canvas.left - b.left;
  } else if (b.right > canvas.right) {
    dx = canvas.right - b.right;
  }
  if (b.top < canvas.top) {
    dy = canvas.top - b.top;
  } else if (b.bottom > canvas.bottom) {
    dy = canvas.bottom - b.bottom;
  }
  return layer.copyWith(x: layer.x + dx, y: layer.y + dy);
}

/// Scale and centre of a new layer of [iw] x [ih] pixels placed on a composite
/// whose frame is [frame]: it fits in half the frame, offset by [index] steps
/// so it does not hide the layer below. Returns `(x, y, scale)`.
(double, double, double) placeNewLayer(Rect frame, int iw, int ih, int index) {
  final fit = math.min(frame.width / 2 / iw, frame.height / 2 / ih);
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
  for (var i = 1; ; i++) {
    final id = 'L$i';
    if (!used.contains(id)) return id;
  }
}

/// Pixel size of a composite of [frame] drawn at [pixelsPerUnit].
Size compositePixels(Rect frame, double pixelsPerUnit) => Size(
  math.max(1, (frame.width * pixelsPerUnit).roundToDouble()),
  math.max(1, (frame.height * pixelsPerUnit).roundToDouble()),
);
