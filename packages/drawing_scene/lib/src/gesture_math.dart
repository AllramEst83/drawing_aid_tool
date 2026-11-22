import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'scene.dart';
import 'view_math.dart';

/// Smallest and largest `scale` a gesture can reach.
const double kMinViewScale = 0.1;
const double kMaxViewScale = 40.0;

/// [degrees] folded into (-180, 180].
double _normalize(double degrees) {
  var r = degrees % 360;
  if (r <= -180) r += 360;
  if (r > 180) r -= 360;
  return r;
}

/// The view a gesture produces, given where the pointers started
/// ([startPoints], screen pixels, with the view [startView] then) and where
/// they are now ([nowPoints], same order).
///
/// One pointer pans. Two or more use the first two: the distance ratio scales,
/// the angle change rotates, the midpoint moves. In every case the image point
/// that was under the focal point at the start stays under the focal point now.
/// Flips and `rot` are handled so a twist always follows the fingers on
/// screen. Missing input returns [startView].
ViewState viewFromGesture(
  ViewState startView,
  Size imageSize,
  Size screenSize,
  List<Offset> startPoints,
  List<Offset> nowPoints,
) {
  if (startPoints.isEmpty || nowPoints.isEmpty) return startView;
  final two = startPoints.length >= 2 && nowPoints.length >= 2;

  final Offset startFocal;
  final Offset nowFocal;
  var scale = startView.scale;
  var rot = startView.rot;
  if (two) {
    final s0 = startPoints[0], s1 = startPoints[1];
    final n0 = nowPoints[0], n1 = nowPoints[1];
    startFocal = (s0 + s1) / 2;
    nowFocal = (n0 + n1) / 2;
    final startVec = s1 - s0;
    final nowVec = n1 - n0;
    final startDist = startVec.distance;
    final nowDist = nowVec.distance;
    if (startDist > 1e-6 && nowDist > 1e-6) {
      scale = startView.scale * nowDist / startDist;
      final delta =
          math.atan2(nowVec.dy, nowVec.dx) -
          math.atan2(startVec.dy, startVec.dx);
      // A single mirror reverses which way the image turns for a screen twist.
      final mirrored = startView.flipH != startView.flipV;
      rot = _normalize(
        startView.rot + (mirrored ? -delta : delta) * 180 / math.pi,
      );
    }
    scale = scale.clamp(kMinViewScale, kMaxViewScale).toDouble();
  } else {
    startFocal = startPoints[0];
    nowFocal = nowPoints[0];
  }

  final anchor = screenToImage(startView, imageSize, screenSize, startFocal);
  final probe = startView.copyWith(scale: scale, rot: rot, cx: 0, cy: 0);
  final under = screenToImage(probe, imageSize, screenSize, nowFocal);
  final cx = anchor.dx - under.dx;
  final cy = anchor.dy - under.dy;
  if (!cx.isFinite || !cy.isFinite || !rot.isFinite) return startView;
  return startView.copyWith(scale: scale, rot: rot, cx: cx, cy: cy);
}
