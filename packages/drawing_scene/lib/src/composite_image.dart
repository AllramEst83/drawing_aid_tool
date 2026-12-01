import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'layers.dart';
import 'scene.dart';

/// Longest side, in pixels, of a composite image at rest.
const int kCompositeMaxEdge = 3840;

/// Longest side while a layer is being dragged: cheap to redraw per frame.
const int kCompositeLiveEdge = 1280;

/// Pixels per canvas unit for a composite of [frame]: as sharp as the best
/// layer's decoded image, never more than [maxEdge] on the long side.
double compositeDensity({
  required List<Layer> layers,
  required Map<String, ui.Image> images,
  required ui.Rect frame,
  required int maxEdge,
}) {
  var best = 0.0;
  for (final l in shownLayers(layers)) {
    final img = images[l.imageId];
    if (img == null || !l.sized || l.scale <= 0) continue;
    best = math.max(best, img.width / (l.iw * l.scale));
  }
  final cap = maxEdge / math.max(frame.width, frame.height);
  if (best <= 0) return cap;
  return math.min(best, cap);
}

/// Draws the shown layers of [layers] that have an image in [images] into one
/// image covering [frame] at [pixelsPerUnit]. The caller owns the result.
ui.Image renderComposite({
  required List<Layer> layers,
  required Map<String, ui.Image> images,
  required ui.Rect frame,
  required double pixelsPerUnit,
}) {
  final size = compositePixels(frame, pixelsPerUnit);
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec, ui.Offset.zero & size);
  canvas.scale(size.width / frame.width, size.height / frame.height);
  canvas.translate(-frame.left, -frame.top);
  final paint = ui.Paint()..filterQuality = ui.FilterQuality.medium;
  for (final l in shownLayers(layers)) {
    final img = images[l.imageId];
    if (!l.sized) continue;
    final w = l.size.width;
    final h = l.size.height;
    if (!(w > 0 && h > 0)) continue;
    canvas.save();
    canvas.translate(l.x, l.y);
    canvas.rotate(l.rot * math.pi / 180);
    canvas.scale(l.flipH ? -1.0 : 1.0, l.flipV ? -1.0 : 1.0);
    if (img == null) {
      // Not decoded yet, or the image is gone: a placeholder keeps its place.
      canvas.drawRect(
        ui.Rect.fromCenter(center: ui.Offset.zero, width: w, height: h),
        ui.Paint()..color = const ui.Color(0xFF303030),
      );
      canvas.restore();
      continue;
    }
    final src = ui.Rect.fromLTWH(
      l.crop.x * img.width,
      l.crop.y * img.height,
      l.crop.w * img.width,
      l.crop.h * img.height,
    );
    canvas.drawImageRect(
      img,
      src,
      ui.Rect.fromCenter(center: ui.Offset.zero, width: w, height: h),
      paint,
    );
    canvas.restore();
  }
  final pic = rec.endRecording();
  try {
    return pic.toImageSync(size.width.round(), size.height.round());
  } finally {
    pic.dispose();
  }
}

/// Turns a scene's layers and their decoded images into the one image the
/// canvas shows: the layer's own image when the canvas is one unmoved image,
/// otherwise a composite. Owns the composites it makes; never the decoded
/// images passed in.
class CompositeRenderer {
  ui.Image? _composite;
  ui.Image? _direct;
  ui.Rect? _frame;
  List<Layer>? _layers;
  Map<String, ui.Image> _images = const {};
  int _maxEdge = kCompositeMaxEdge;
  ui.Rect? _frameOverride;

  /// The image to show, or null when there is nothing to show yet.
  ui.Image? get image => _composite ?? _direct;

  /// The composite frame in canvas units; null for a direct image or nothing.
  ui.Rect? get frame => _composite == null ? null : _frame;

  /// Whether [image] is a composite (owned here).
  bool get isComposite => _composite != null;

  /// Brings the output up to date. Returns true when [image] changed.
  ///
  /// [frame] pins the composite frame (canvas units) instead of deriving it
  /// from [layers]: while a layer is dragged the picture must not re-fit
  /// under the finger.
  bool update({
    required List<Layer> layers,
    required Map<String, ui.Image> images,
    int maxEdge = kCompositeMaxEdge,
    ui.Rect? frame,
  }) {
    if (_layers != null &&
        listEquals(_layers, layers) &&
        _maxEdge == maxEdge &&
        _frameOverride == frame &&
        _sameImages(layers, images)) {
      return false;
    }
    _layers = List.of(layers);
    _images = Map.of(images);
    _maxEdge = maxEdge;
    _frameOverride = frame;
    final before = image;
    final shown = shownLayers(layers);
    final frameNow = frame ?? compositeFrame(layers);
    if (frame == null && isDirectScene(layers)) {
      _drop();
      _direct = images[shown.first.imageId];
    } else if (frameNow == null ||
        !(frameNow.width > 0 && frameNow.height > 0) ||
        !shown.any((l) => images.containsKey(l.imageId))) {
      _drop();
      _direct = null;
    } else {
      final ppu = compositeDensity(
        layers: layers,
        images: images,
        frame: frameNow,
        maxEdge: maxEdge,
      );
      final next = renderComposite(
        layers: layers,
        images: images,
        frame: frameNow,
        pixelsPerUnit: ppu,
      );
      _drop();
      _composite = next;
      _frame = frameNow;
      _direct = null;
    }
    return !identical(before, image);
  }

  bool _sameImages(List<Layer> layers, Map<String, ui.Image> images) {
    for (final l in layers) {
      if (!identical(_images[l.imageId], images[l.imageId])) return false;
    }
    return true;
  }

  void _drop() {
    final old = _composite;
    _composite = null;
    if (old != null) {
      // The previous frame may still be painting it.
      SchedulerBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  void dispose() {
    _drop();
    _direct = null;
    _layers = null;
  }
}
