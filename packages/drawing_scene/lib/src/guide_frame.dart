import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'layer_gesture.dart';
import 'layers.dart';
import 'overlay_geometry.dart';
import 'scene.dart';

/// The layer that owns [o]: the one it names, else the first layer (guides
/// saved before guides had owners belong to the base image). Null when there
/// are no layers.
Layer? overlayOwner(List<Layer> layers, OverlaySpec o) {
  if (layers.isEmpty) return null;
  final id = o.layerId;
  if (id != null) {
    for (final l in layers) {
      if (l.id == id) return l;
    }
  }
  return layers.first;
}

/// Guides on image layer [layerId]: those that name it, plus (for the first
/// layer) guides that name none.
List<OverlaySpec> guidesOf(
  List<Layer> layers,
  List<OverlaySpec> overlays,
  String layerId,
) => [
  for (final o in overlays)
    if (overlayOwner(layers, o)?.id == layerId) o,
];

/// Where one guide is drawn: [size] is its own frame in pixels (what the guide
/// geometry is computed for), and [toCropped] takes that frame's pixels to the
/// pixels of the cropped picture the view refers to.
@immutable
class GuideFrame {
  const GuideFrame(this.size, this.toCropped);

  final Size size;
  final Matrix4 toCropped;

  /// Matrix from the guide's pixels to the screen, given the view's
  /// `imageToScreen`.
  Matrix4 toScreen(Matrix4 imageToScreen) =>
      imageToScreen.multiplied(toCropped);

  /// The guide's pixel [p] in cropped-picture pixels.
  Offset map(Offset p) {
    final s = toCropped.storage;
    return Offset(
      s[0] * p.dx + s[4] * p.dy + s[12],
      s[1] * p.dx + s[5] * p.dy + s[13],
    );
  }
}

/// [placement] about the middle of a frame of [size]: shift by a fraction of
/// the frame, then scale and turn about its middle.
Matrix4 placementMatrix(GuidePlacement placement, Size size) {
  final cx = size.width / 2;
  final cy = size.height / 2;
  return Matrix4.identity()
    ..translateByDouble(
      cx + placement.tx * size.width,
      cy + placement.ty * size.height,
      0,
      1,
    )
    ..rotateZ(placement.tr * math.pi / 180)
    ..scaleByDouble(placement.ts, placement.ts, 1, 1)
    ..translateByDouble(-cx, -cy, 0, 1);
}

/// The frame guide [o] is drawn in, or null when it is drawn the plain way (a
/// single image, the guide not moved): the guide fills the cropped picture.
///
/// [fullImage] is the picture's pixel size before the scene crop and [cropped]
/// its size after it. With a canvas, a guide is laid on its owner image: its
/// frame is that image's cropped pixels, carried by the image's own place on
/// the canvas, then by the guide's placement.
GuideFrame? guideFrame({
  required Scene scene,
  required OverlaySpec o,
  required Size fullImage,
  required Size cropped,
}) {
  if (o.space != OverlaySpace.image) return null;
  final canvas = scene.canvas;
  final owner = overlayOwner(scene.layers, o);
  if (canvas == null || owner == null || !owner.sized) {
    if (o.placement.isIdentity) return null;
    return GuideFrame(cropped, placementMatrix(o.placement, cropped));
  }
  final frame = sceneFrame(scene.layers, canvas);
  if (frame == null || !(frame.width > 0) || fullImage.isEmpty) return null;
  final ppu = fullImage.width / frame.width;
  final lw = owner.iw * owner.crop.w;
  final lh = owner.ih * owner.crop.h;
  final local = Size(lw, lh);
  final c = scene.crop;
  final m = Matrix4.identity()
    ..translateByDouble(-c.x * fullImage.width, -c.y * fullImage.height, 0, 1)
    ..scaleByDouble(ppu, ppu, 1, 1)
    ..translateByDouble(-frame.left, -frame.top, 0, 1)
    ..translateByDouble(owner.x, owner.y, 0, 1)
    ..rotateZ(owner.rot * math.pi / 180)
    ..scaleByDouble(owner.flipH ? -1.0 : 1.0, owner.flipV ? -1.0 : 1.0, 1, 1)
    ..scaleByDouble(owner.scale, owner.scale, 1, 1)
    ..translateByDouble(-lw / 2, -lh / 2, 0, 1)
    ..multiply(placementMatrix(o.placement, local));
  return GuideFrame(local, m);
}

/// The kinds whose points are measurements: moving or scaling one moves its
/// points, so what it reads stays true to the image it spans.
const Set<String> kBakedPlacementKinds = {'ruler', 'angle', 'pins'};

/// The size, in pixels, of the frame guide [o]'s normalized points refer to:
/// the owner image's cropped pixels on a canvas, else the cropped picture.
Size guideLocalSize(Scene scene, OverlaySpec o) {
  final owner = overlayOwner(scene.layers, o);
  if (owner == null || !owner.sized) return const Size(1, 1);
  if (scene.canvas != null) {
    return Size(owner.iw * owner.crop.w, owner.ih * owner.crop.h);
  }
  return Size(
    owner.iw * owner.crop.w * scene.crop.w,
    owner.ih * owner.crop.h * scene.crop.h,
  );
}

/// [o]'s params with its placement carried into its points (so the placement
/// can go back to identity), or null when this kind keeps its placement.
Map<String, dynamic>? bakedParams(OverlaySpec o, Size frame) {
  if (!kBakedPlacementKinds.contains(o.kind)) return null;
  if (!(frame.width > 0 && frame.height > 0)) return null;
  final m = placementMatrix(o.placement, frame);
  var params = Map<String, dynamic>.from(o.params);
  final handles = OverlayGeometry.handles(o.kind, params);
  for (var i = 0; i < handles.length; i++) {
    final h = handles[i];
    final s = m.storage;
    final px = h.dx * frame.width;
    final py = h.dy * frame.height;
    final to = Offset(
      (s[0] * px + s[4] * py + s[12]) / frame.width,
      (s[1] * px + s[5] * py + s[13]) / frame.height,
    );
    final moved = OverlayGeometry.moveHandle(o.kind, params, i, to);
    if (moved == null) return null;
    params = {...params, ...moved};
  }
  return params;
}

/// Where guide [o]'s geometry lands before its own placement: its owner image
/// on a canvas, else the cropped picture. Gestures on the guide are read in
/// this frame, so they stay put while the placement changes.
GuideFrame ownerGuideFrame({
  required Scene scene,
  required OverlaySpec o,
  required Size fullImage,
  required Size cropped,
}) =>
    guideFrame(
      scene: scene,
      o: o.copyWith(placement: GuidePlacement.identity),
      fullImage: fullImage,
      cropped: cropped,
    ) ??
    GuideFrame(cropped, Matrix4.identity());

double _distanceToSegment(Offset p, Offset a, Offset b) {
  final ab = b - a;
  final len2 = ab.dx * ab.dx + ab.dy * ab.dy;
  if (len2 == 0) return (p - a).distance;
  final t = (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / len2).clamp(0.0, 1.0);
  return (p - (a + ab * t)).distance;
}

/// How far, in screen pixels, [at] is from the lines (or points) guide [o] is
/// drawn with; null when it draws nothing to hit. [imageToScreen] is the view's
/// matrix for the cropped picture.
double? guideHitDistance({
  required Scene scene,
  required OverlaySpec o,
  required Matrix4 imageToScreen,
  required Size fullImage,
  required Size cropped,
  required Offset at,
}) {
  if (o.space != OverlaySpace.image) return null;
  final gf =
      guideFrame(scene: scene, o: o, fullImage: fullImage, cropped: cropped) ??
      GuideFrame(cropped, Matrix4.identity());
  final m = gf.toScreen(imageToScreen).storage;
  Offset toScreen(Offset p) => Offset(
    m[0] * p.dx + m[4] * p.dy + m[12],
    m[1] * p.dx + m[5] * p.dy + m[13],
  );
  double? best;
  void consider(double d) {
    if (best == null || d < best!) best = d;
  }

  for (final l in OverlayGeometry.lines(o.kind, o.params, gf.size)) {
    consider(_distanceToSegment(at, toScreen(l.a), toScreen(l.b)));
  }
  if (o.kind == 'golden_spiral') {
    final sp = OverlayGeometry.spiral(o.params, gf.size);
    for (final l in sp.divisions) {
      consider(_distanceToSegment(at, toScreen(l.a), toScreen(l.b)));
    }
    final pts = [for (final q in sp.polyline) toScreen(q)];
    for (var i = 0; i + 1 < pts.length; i++) {
      consider(_distanceToSegment(at, pts[i], pts[i + 1]));
    }
  }
  for (final h in OverlayGeometry.handles(o.kind, o.params)) {
    consider(
      (at - toScreen(Offset(h.dx * gf.size.width, h.dy * gf.size.height)))
          .distance,
    );
  }
  return best;
}

/// The placement that carries a guide with it as fingers move: [startPts] are
/// where the fingers went down and [nowPts] where they are, both in the guide
/// owner's pixels ([ownerGuideFrame]). One finger drags; two also scale and
/// turn about their midpoint.
GuidePlacement placementFromGesture(
  GuidePlacement start,
  Size size,
  List<Offset> startPts,
  List<Offset> nowPts,
) {
  final n = math.min(startPts.length, nowPts.length);
  if (n == 0 || !(size.width > 0 && size.height > 0)) return start;
  final Matrix4 t;
  if (n == 1) {
    final d = nowPts[0] - startPts[0];
    t = Matrix4.identity()..translateByDouble(d.dx, d.dy, 0, 1);
  } else {
    final v = startPts[1] - startPts[0];
    final w = nowPts[1] - nowPts[0];
    final scale = v.distance < 1e-6 ? 1.0 : w.distance / v.distance;
    final turn = v.distance < 1e-6 || w.distance < 1e-6
        ? 0.0
        : math.atan2(w.dy, w.dx) - math.atan2(v.dy, v.dx);
    final m0 = (startPts[0] + startPts[1]) / 2;
    final m1 = (nowPts[0] + nowPts[1]) / 2;
    t = Matrix4.identity()
      ..translateByDouble(m1.dx, m1.dy, 0, 1)
      ..rotateZ(turn)
      ..scaleByDouble(scale, scale, 1, 1)
      ..translateByDouble(-m0.dx, -m0.dy, 0, 1);
  }
  final next = t.multiplied(placementMatrix(start, size)).storage;
  final cx = size.width / 2;
  final cy = size.height / 2;
  final px = next[0] * cx + next[4] * cy + next[12];
  final py = next[1] * cx + next[5] * cy + next[13];
  final ts = math.sqrt(next[0] * next[0] + next[1] * next[1]);
  final tr = math.atan2(next[1], next[0]) * 180 / math.pi;
  return GuidePlacement(
    tx: (px - cx) / size.width,
    ty: (py - cy) / size.height,
    ts: ts,
    tr: tr,
  ).clamped;
}

/// The box a guide really draws in, in the pixels of its own frame ([size]):
/// the span of its lines, spiral and handles, a little loose so a single line
/// still has a box. The whole frame when it draws nothing to measure.
Rect guideBounds(OverlaySpec o, Size size) {
  final full = Offset.zero & size;
  Rect? box;
  void add(Offset p) {
    box = box == null
        ? Rect.fromLTRB(p.dx, p.dy, p.dx, p.dy)
        : box!.expandToInclude(Rect.fromLTRB(p.dx, p.dy, p.dx, p.dy));
  }

  for (final l in OverlayGeometry.lines(o.kind, o.params, size)) {
    add(l.a);
    add(l.b);
  }
  if (o.kind == 'golden_spiral') {
    final sp = OverlayGeometry.spiral(o.params, size);
    for (final l in sp.divisions) {
      add(l.a);
      add(l.b);
    }
    for (final p in sp.polyline) {
      add(p);
    }
    if (!sp.rect.isEmpty) {
      add(sp.rect.topLeft);
      add(sp.rect.bottomRight);
    }
  }
  for (final h in OverlayGeometry.handles(o.kind, o.params)) {
    add(Offset(h.dx * size.width, h.dy * size.height));
  }
  final b = box;
  if (b == null) return full;
  final padX = math.max(2.0, size.width * 0.01);
  final padY = math.max(2.0, size.height * 0.01);
  return Rect.fromLTRB(
    b.left - padX,
    b.top - padY,
    b.right + padX,
    b.bottom + padY,
  ).intersect(full.inflate(math.max(padX, padY)));
}

/// One row of the stack: an image layer or a guide.
@immutable
class StackEntry {
  const StackEntry.layer(Layer this.layer) : guide = null;
  const StackEntry.guide(OverlaySpec this.guide) : layer = null;

  final Layer? layer;
  final OverlaySpec? guide;

  String get id => layer?.id ?? guide!.id;
}

/// Images and guides in one stack, back to front. A guide sits just beneath
/// the image it names in `under`, or on top of everything when it names none
/// (or an image that is gone).
List<StackEntry> stackOf(List<Layer> layers, List<OverlaySpec> overlays) {
  final ids = {for (final l in layers) l.id};
  final below = <String, List<OverlaySpec>>{};
  final top = <OverlaySpec>[];
  for (final o in overlays) {
    final u = o.under;
    if (u != null && ids.contains(u)) {
      (below[u] ??= []).add(o);
    } else {
      top.add(o);
    }
  }
  return [
    for (final l in layers) ...[
      for (final o in below[l.id] ?? const <OverlaySpec>[]) StackEntry.guide(o),
      StackEntry.layer(l),
    ],
    for (final o in top) StackEntry.guide(o),
  ];
}

/// The layers and guides after the stack is put in [order] (ids, back to
/// front). Null unless [order] names every layer and guide exactly once.
({List<Layer> layers, List<OverlaySpec> overlays})? restack(
  List<Layer> layers,
  List<OverlaySpec> overlays,
  List<String> order,
) {
  final byLayer = {for (final l in layers) l.id: l};
  final byGuide = {for (final o in overlays) o.id: o};
  if (order.length != byLayer.length + byGuide.length ||
      order.toSet().length != order.length) {
    return null;
  }
  for (final id in order) {
    if (!byLayer.containsKey(id) && !byGuide.containsKey(id)) return null;
  }
  final nextLayers = <Layer>[];
  final nextGuides = <OverlaySpec>[];
  // Walk front to back, so each guide knows the image just above it.
  String? above;
  for (final id in order.reversed) {
    final l = byLayer[id];
    if (l != null) {
      nextLayers.insert(0, l);
      above = id;
    } else {
      final g = byGuide[id]!;
      nextGuides.insert(
        0,
        above == null ? g.copyWith(clearUnder: true) : g.copyWith(under: above),
      );
    }
  }
  return (layers: nextLayers, overlays: nextGuides);
}

/// The shown images that cover guide [o]: the one it sits beneath and all
/// above it. Empty for a guide on top.
List<Layer> layersOver(List<Layer> layers, OverlaySpec o) {
  final u = o.under;
  if (u == null) return const [];
  final at = layers.indexWhere((l) => l.id == u);
  if (at < 0) return const [];
  return [
    for (var i = at; i < layers.length; i++)
      if (layers[i].visible && layers[i].sized) layers[i],
  ];
}

/// Whether guide [o] is hidden by an image at the canvas point [p].
bool guideCoveredAt(List<Layer> layers, OverlaySpec o, Offset p) {
  final over = layersOver(layers, o);
  return over.isNotEmpty && hitLayer(over, p) != null;
}
