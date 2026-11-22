import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

import 'crop_math.dart';
import 'scene.dart';
import 'view_math.dart';

/// The canvas-unit point under the screen point [p], for a composite of
/// [frame] (canvas units) shown with [view] and [crop] on a [screen].
Offset screenToCanvas({
  required ViewState view,
  required Rect frame,
  required Crop crop,
  required Size screen,
  required Offset p,
}) {
  final shown = croppedSize(frame.size, crop);
  final n = screenToImage(view, shown, screen, p);
  return Offset(
    frame.left + (crop.x + n.dx * crop.w) * frame.width,
    frame.top + (crop.y + n.dy * crop.h) * frame.height,
  );
}

/// Inverse of [screenToCanvas].
Offset canvasToScreen({
  required ViewState view,
  required Rect frame,
  required Crop crop,
  required Size screen,
  required Offset c,
}) {
  final shown = croppedSize(frame.size, crop);
  final fx = (c.dx - frame.left) / frame.width;
  final fy = (c.dy - frame.top) / frame.height;
  final n = Offset((fx - crop.x) / crop.w, (fy - crop.y) / crop.h);
  return imageToScreen(view, shown, screen, n);
}

/// The corners of [l] on the canvas (top-left, top-right, bottom-right,
/// bottom-left of the cropped layer, before flips), in canvas units.
List<Offset> layerCorners(Layer l) {
  final s = l.size;
  final a = l.rot * math.pi / 180;
  final c = math.cos(a);
  final si = math.sin(a);
  Offset at(double dx, double dy) =>
      Offset(l.x + dx * c - dy * si, l.y + dx * si + dy * c);
  final hw = s.width / 2;
  final hh = s.height / 2;
  return [at(-hw, -hh), at(hw, -hh), at(hw, hh), at(-hw, hh)];
}

/// The topmost shown layer under the canvas point [p], or null.
Layer? hitLayer(List<Layer> layers, Offset p) {
  for (final l in layers.reversed) {
    if (!l.visible || !l.sized) continue;
    final s = l.size;
    final a = -l.rot * math.pi / 180;
    final dx = p.dx - l.x;
    final dy = p.dy - l.y;
    final lx = dx * math.cos(a) - dy * math.sin(a);
    final ly = dx * math.sin(a) + dy * math.cos(a);
    if (lx.abs() <= s.width / 2 && ly.abs() <= s.height / 2) return l;
  }
  return null;
}

/// [start] moved by a gesture. [from] and [to] are the touch points on the
/// canvas at the start and now (same order). One point drags the layer; two
/// points also scale it by their distance and turn it by their angle, about
/// the point between them. Scale stays within 0.01 to 100.
Layer layerFromGesture(Layer start, List<Offset> from, List<Offset> to) {
  final n = math.min(from.length, to.length);
  if (n == 0) return start;
  if (n == 1) {
    final d = to[0] - from[0];
    return start.copyWith(x: start.x + d.dx, y: start.y + d.dy);
  }
  final fv = from[1] - from[0];
  final tv = to[1] - to[0];
  if (fv.distance < 1e-9) return start;
  final ratio = tv.distance / fv.distance;
  final scale = (start.scale * ratio).clamp(0.01, 100.0).toDouble();
  final k = scale / start.scale;
  final turn = math.atan2(tv.dy, tv.dx) - math.atan2(fv.dy, fv.dx);
  final fc = (from[0] + from[1]) / 2;
  final tc = (to[0] + to[1]) / 2;
  final rel = Offset(start.x, start.y) - fc;
  final c = math.cos(turn);
  final s = math.sin(turn);
  final rotated = Offset(rel.dx * c - rel.dy * s, rel.dx * s + rel.dy * c) * k;
  final centre = tc + rotated;
  var rot = start.rot + turn * 180 / math.pi;
  rot = ((rot + 180) % 360 + 360) % 360 - 180;
  return start.copyWith(x: centre.dx, y: centre.dy, scale: scale, rot: rot);
}
