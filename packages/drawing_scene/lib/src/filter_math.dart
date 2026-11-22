import 'dart:math' as math;
import 'dart:ui';

import 'scene.dart';

/// Shared maths for the value and colour filters. The shaders and the colour
/// matrix follow these definitions; the tests check them against it.

/// Rec. 709 luminance weights.
const double kLumR = 0.2126;
const double kLumG = 0.7152;
const double kLumB = 0.0722;

/// Luminance of a colour with channels in 0..1.
double luminance(double r, double g, double b) =>
    kLumR * r + kLumG * g + kLumB * b;

/// The effective saturation: greyscale is saturation 0.
double effectiveSaturation(Filters f) => f.greyscale ? 0.0 : f.saturation;

/// True when brightness, contrast, saturation, greyscale and invert change
/// nothing, so no colour filter is needed.
/// Values within [Filters.neutralTolerance] of neutral count as neutral.
bool isIdentityColor(Filters f) =>
    !f.greyscale &&
    !f.invert &&
    f.brightness.abs() <= Filters.tol &&
    (f.contrast - 1).abs() <= Filters.tol &&
    (f.saturation - 1).abs() <= Filters.tol;

/// The colour matrix as a 3 x 4 affine map in 0..1 units (row-major: r, g, b
/// rows of `[m0 m1 m2 offset]`).
///
/// Order: brightness and contrast about 0.5 grey
/// (`c' = (c - 0.5) * contrast + 0.5 + brightness`), then saturation by
/// luminance blend, then invert (`1 - c`).
List<double> filterAffine(Filters f) {
  final s = effectiveSaturation(f);
  // Saturation matrix S (rows r, g, b).
  final sat = <double>[
    kLumR * (1 - s) + s, kLumG * (1 - s), kLumB * (1 - s), //
    kLumR * (1 - s), kLumG * (1 - s) + s, kLumB * (1 - s),
    kLumR * (1 - s), kLumG * (1 - s), kLumB * (1 - s) + s,
  ];
  final k = f.contrast;
  final b = 0.5 - 0.5 * k + f.brightness; // c' = k * c + b
  // After saturation: out = S * (k * c + b) = (k * S) c + S * (b, b, b).
  final out = List<double>.filled(12, 0);
  for (var row = 0; row < 3; row++) {
    var rowSum = 0.0;
    for (var col = 0; col < 3; col++) {
      final m = sat[row * 3 + col];
      out[row * 4 + col] = m * k;
      rowSum += m;
    }
    out[row * 4 + 3] = rowSum * b;
  }
  if (f.invert) {
    for (var row = 0; row < 3; row++) {
      for (var col = 0; col < 3; col++) {
        out[row * 4 + col] = -out[row * 4 + col];
      }
      out[row * 4 + 3] = 1 - out[row * 4 + 3];
    }
  }
  return out;
}

/// The matrix for `ColorFilter.matrix` (4 x 5, offsets in 0..255).
List<double> filterColorMatrix(Filters f) {
  final a = filterAffine(f);
  return <double>[
    for (var row = 0; row < 3; row++) ...[
      a[row * 4],
      a[row * 4 + 1],
      a[row * 4 + 2],
      0,
      a[row * 4 + 3] * 255,
    ],
    0, 0, 0, 1, 0, //
  ];
}

/// Applies the colour part of [f] to one colour (channels 0..1) and clamps
/// the result, as the colour filter does. Reference for tests.
(double, double, double) applyFilterColor(
  Filters f,
  double r,
  double g,
  double b,
) {
  final a = filterAffine(f);
  double ch(int row) =>
      (a[row * 4] * r +
              a[row * 4 + 1] * g +
              a[row * 4 + 2] * b +
              a[row * 4 + 3])
          .clamp(0.0, 1.0);
  return (ch(0), ch(1), ch(2));
}

/// The band (0 .. thresholds.length) of luminance [lum]: the number of
/// [thresholds] that [lum] reaches. Reference for the posterize shader.
int posterizeBand(double lum, List<double> thresholds) {
  var band = 0;
  for (final t in thresholds) {
    if (lum >= t) band++;
  }
  return band;
}

/// The grey a band is drawn with: `band / (bands - 1)`, evenly spaced from
/// black to white.
double posterizeValue(double lum, List<double> thresholds) => thresholds.isEmpty
    ? lum
    : posterizeBand(lum, thresholds) / thresholds.length;

/// Blur sigma in screen px for [blur] "px at 1080p" on a screen
/// [screenHeight] px tall.
double scaledBlur(double blur, double screenHeight) =>
    blur * screenHeight / 1080;

/// The Gaussian sigma, in image pixels, that measures [scaledBlur] screen px
/// at the fit view (the Filters blur is a sigma in px at 1080p). [frame] is
/// the shown (cropped) image in image pixels. It then scales with the image
/// when zoomed.
double blurSigmaInImage(double blur, Size screen, Size frame) {
  if (blur <= 0 || screen.isEmpty || frame.isEmpty) return blur;
  final fit = math.min(
    screen.width / frame.width,
    screen.height / frame.height,
  );
  return fit <= 0 ? blur : scaledBlur(blur, screen.height) / fit;
}
