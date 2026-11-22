import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

import 'gesture_math.dart';
import 'scene.dart';

/// Smallest crop side, as a fraction of the image.
const double kMinCropSize = 0.05;

/// Rounding slack accepted (and clamped) by [clampCrop].
const double kCropTolerance = 1e-6;

/// Size in pixels of the cropped region of an image of [image] pixels.
Size croppedSize(Size image, Crop crop) =>
    Size(image.width * crop.w, image.height * crop.h);

/// [crop] with tiny rounding errors clamped into `[0,1]`, or null when it is
/// not finite, smaller than [kMinCropSize], or outside the image.
Crop? clampCrop(double x, double y, double w, double h) {
  if (!(x.isFinite && y.isFinite && w.isFinite && h.isFinite)) return null;
  const t = kCropTolerance;
  if (w < kMinCropSize - t || h < kMinCropSize - t) return null;
  if (x < -t || y < -t || x + w > 1 + t || y + h > 1 + t) return null;
  if (w > 1 + t || h > 1 + t) return null;
  final cw = w.clamp(kMinCropSize, 1.0).toDouble();
  final ch = h.clamp(kMinCropSize, 1.0).toDouble();
  return Crop(
    x: x.clamp(0.0, 1.0 - cw).toDouble(),
    y: y.clamp(0.0, 1.0 - ch).toDouble(),
    w: cw,
    h: ch,
  );
}

/// The largest centred crop of [image] whose pixel aspect (width / height) is
/// [ratio], or null when that shape does not fit the image (a side would be
/// under [kMinCropSize]).
Crop? presetRect(Size image, double ratio) {
  final imageRatio = image.width / image.height;
  double w;
  double h;
  if (ratio >= imageRatio) {
    w = 1.0;
    h = imageRatio / ratio;
  } else {
    h = 1.0;
    w = ratio / imageRatio;
  }
  if (!(w >= kMinCropSize && h >= kMinCropSize)) return null;
  return Crop(x: (1 - w) / 2, y: (1 - h) / 2, w: w, h: h);
}

/// `view.scale` (relative to fit) at which the cropped image, turned by
/// [rot] degrees, covers the whole [screen], centred. Equals
/// `max(sw/iw, sh/ih) / min(sw/iw, sh/ih)` when [rot] is 0.
double fillScale(Size cropped, Size screen, {double rot = 0}) {
  final a = rot * math.pi / 180;
  final c = math.cos(a).abs();
  final s = math.sin(a).abs();
  // Half extents of the screen in the image's own axes.
  final hx = (screen.width * c + screen.height * s) / 2;
  final hy = (screen.width * s + screen.height * c) / 2;
  final pixelScale = math.max(2 * hx / cropped.width, 2 * hy / cropped.height);
  final fit = math.min(
    screen.width / cropped.width,
    screen.height / cropped.height,
  );
  return (pixelScale / fit).clamp(kMinViewScale, kMaxViewScale).toDouble();
}

/// The parts of the crop rectangle a finger can grab.
enum CropHandle {
  topLeft,
  top,
  topRight,
  right,
  bottomRight,
  bottom,
  bottomLeft,
  left,
  move,
}

/// The crop after dragging [handle] by [delta] (normalized image units) from
/// [start]. With [ratio] (pixel width / height) the aspect is held.
/// The result always stays inside the image and at least [kMinCropSize];
/// when a locked ratio cannot satisfy that, [start] is returned.
Crop dragCrop(
  Crop start,
  CropHandle handle,
  Offset delta,
  Size image, {
  double? ratio,
}) {
  final out = _drag(start, handle, delta, image, ratio);
  return clampCrop(out.x, out.y, out.w, out.h) ?? start;
}

Crop _drag(
  Crop start,
  CropHandle handle,
  Offset delta,
  Size image,
  double? ratio,
) {
  if (handle == CropHandle.move) {
    return start.copyWith(
      x: (start.x + delta.dx).clamp(0.0, 1.0 - start.w).toDouble(),
      y: (start.y + delta.dy).clamp(0.0, 1.0 - start.h).toDouble(),
    );
  }
  final left =
      handle == CropHandle.topLeft ||
      handle == CropHandle.left ||
      handle == CropHandle.bottomLeft;
  final right =
      handle == CropHandle.topRight ||
      handle == CropHandle.right ||
      handle == CropHandle.bottomRight;
  final top =
      handle == CropHandle.topLeft ||
      handle == CropHandle.top ||
      handle == CropHandle.topRight;
  final bottom =
      handle == CropHandle.bottomLeft ||
      handle == CropHandle.bottom ||
      handle == CropHandle.bottomRight;

  if (ratio == null) {
    var l = start.x;
    var t = start.y;
    var r = start.x + start.w;
    var b = start.y + start.h;
    if (left) l = (l + delta.dx).clamp(0.0, r - kMinCropSize).toDouble();
    if (right) r = (r + delta.dx).clamp(l + kMinCropSize, 1.0).toDouble();
    if (top) t = (t + delta.dy).clamp(0.0, b - kMinCropSize).toDouble();
    if (bottom) b = (b + delta.dy).clamp(t + kMinCropSize, 1.0).toDouble();
    return Crop(x: l, y: t, w: r - l, h: b - t);
  }

  // Aspect lock, in pixels.
  final iw = image.width;
  final ih = image.height;
  final minW = math.max(kMinCropSize * iw, kMinCropSize * ih * ratio);
  final isCorner = (left || right) && (top || bottom);
  final sl = start.x * iw;
  final sr = (start.x + start.w) * iw;
  final st = start.y * ih;
  final sb = (start.y + start.h) * ih;

  if (isCorner) {
    final ax = left ? sr : sl; // fixed corner
    final ay = top ? sb : st;
    final px = (left ? sl : sr) + delta.dx * iw;
    final py = (top ? st : sb) + delta.dy * ih;
    final sx = left ? -1.0 : 1.0; // growth direction
    final sy = top ? -1.0 : 1.0;
    var w = math.max((px - ax) * sx, (py - ay) * sy * ratio);
    final maxW = math.min(
      sx > 0 ? iw - ax : ax,
      (sy > 0 ? ih - ay : ay) * ratio,
    );
    w = w.clamp(minW, math.max(minW, maxW)).toDouble();
    final h = w / ratio;
    final nx = sx > 0 ? ax : ax - w;
    final ny = sy > 0 ? ay : ay - h;
    return Crop(x: nx / iw, y: ny / ih, w: w / iw, h: h / ih);
  }
  if (left || right) {
    final ax = left ? sr : sl;
    final raw = ((left ? sl : sr) + delta.dx * iw - ax) * (left ? -1 : 1);
    final cy = (st + sb) / 2;
    final maxW = math.min(
      left ? ax : iw - ax,
      2 * math.min(cy, ih - cy) * ratio,
    );
    final w = raw.clamp(minW, math.max(minW, maxW)).toDouble();
    final h = w / ratio;
    final nx = left ? ax - w : ax;
    return Crop(x: nx / iw, y: (cy - h / 2) / ih, w: w / iw, h: h / ih);
  }
  final ay = top ? sb : st;
  final raw = ((top ? st : sb) + delta.dy * ih - ay) * (top ? -1 : 1);
  final cx = (sl + sr) / 2;
  final maxH = math.min(top ? ay : ih - ay, 2 * math.min(cx, iw - cx) / ratio);
  final minH = minW / ratio;
  final h = raw.clamp(minH, math.max(minH, maxH)).toDouble();
  final w = h * ratio;
  final ny = top ? ay - h : ay;
  return Crop(x: (cx - w / 2) / iw, y: ny / ih, w: w / iw, h: h / ih);
}
