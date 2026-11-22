import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'scene.dart';

/// Size of the image-space coordinate frame at "fit" (scale 1.0): the factor
/// that makes the whole image fit inside the screen.
double fitScale(Size imageSize, Size screenSize) => math.min(
  screenSize.width / imageSize.width,
  screenSize.height / imageSize.height,
);

/// Matrix mapping **image pixels** (0..imageSize) to **screen pixels**.
///
/// The image point `(cx, cy)` (normalized) lands on the screen centre, scaled
/// by `fitScale * view.scale`, rotated by `view.rot` degrees (clockwise on
/// screen) around the screen centre, then flipped about the screen centre.
/// `imageSize` is the size of the (cropped) image the view refers to.
Matrix4 viewMatrix(ViewState view, Size imageSize, Size screenSize) {
  final s = fitScale(imageSize, screenSize) * view.scale;
  final centre = Offset(screenSize.width / 2, screenSize.height / 2);
  return Matrix4.identity()
    ..translateByDouble(centre.dx, centre.dy, 0, 1)
    ..scaleByDouble(view.flipH ? -1.0 : 1.0, view.flipV ? -1.0 : 1.0, 1, 1)
    ..rotateZ(view.rot * math.pi / 180)
    ..scaleByDouble(s, s, 1, 1)
    ..translateByDouble(
      -view.cx * imageSize.width,
      -view.cy * imageSize.height,
      0,
      1,
    );
}

/// Maps a normalized image point (0..1) to screen pixels.
Offset imageToScreen(
  ViewState view,
  Size imageSize,
  Size screenSize,
  Offset imagePoint,
) {
  final s = fitScale(imageSize, screenSize) * view.scale;
  final a = view.rot * math.pi / 180;
  final cosA = math.cos(a);
  final sinA = math.sin(a);
  final x = (imagePoint.dx - view.cx) * imageSize.width * s;
  final y = (imagePoint.dy - view.cy) * imageSize.height * s;
  final rx = x * cosA - y * sinA;
  final ry = x * sinA + y * cosA;
  return Offset(
    screenSize.width / 2 + (view.flipH ? -rx : rx),
    screenSize.height / 2 + (view.flipV ? -ry : ry),
  );
}

/// Exact inverse of [imageToScreen]: screen pixels to a normalized image point.
Offset screenToImage(
  ViewState view,
  Size imageSize,
  Size screenSize,
  Offset screenPoint,
) {
  final s = fitScale(imageSize, screenSize) * view.scale;
  final a = view.rot * math.pi / 180;
  final cosA = math.cos(a);
  final sinA = math.sin(a);
  var dx = screenPoint.dx - screenSize.width / 2;
  var dy = screenPoint.dy - screenSize.height / 2;
  if (view.flipH) dx = -dx;
  if (view.flipV) dy = -dy;
  // Inverse rotation.
  final x = dx * cosA + dy * sinA;
  final y = -dx * sinA + dy * cosA;
  return Offset(
    view.cx + x / (imageSize.width * s),
    view.cy + y / (imageSize.height * s),
  );
}

/// Snaps `scale` to 1.0 (fit) when within [tolerance] of it.
double snapScale(double scale, {double tolerance = 0.03}) =>
    (scale - 1.0).abs() <= tolerance ? 1.0 : scale;

/// Snaps `rot` (degrees) to the nearest multiple of 90 when within
/// [toleranceDeg] of it.
double snapRotation(double rot, {double toleranceDeg = 3.0}) {
  final nearest = (rot / 90).roundToDouble() * 90;
  return (rot - nearest).abs() <= toleranceDeg ? nearest : rot;
}

/// Applies both snaps to a view.
ViewState snapView(ViewState view) =>
    view.copyWith(scale: snapScale(view.scale), rot: snapRotation(view.rot));
