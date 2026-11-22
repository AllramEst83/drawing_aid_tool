import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:drawing_scene/drawing_scene.dart';

/// What one spot of the picture is: colour, lightness and value step.
class PickReading {
  PickReading(this.r, this.g, this.b, {this.point})
    : lStar = srgbToLabL(r, g, b);

  final int r;
  final int g;
  final int b;

  /// Normalized point in the cropped frame the reading was taken at; null for
  /// a palette swatch (it has no single spot to mark).
  final ui.Offset? point;

  final double lStar;

  int get step => valueStep(lStar);
  String get hex => hexOf(r, g, b);
  String get rgb => rgbLabel(r, g, b);
}

/// The preview decoded once to RGBA bytes, so reading a pixel never decodes.
class PixelSource {
  PixelSource(this.rgba, this.width, this.height);

  final Uint8List rgba;
  final int width;
  final int height;

  /// Decodes [image] to straight RGBA; null when it cannot be read (disposed,
  /// or a platform that cannot give the bytes). The caller keeps [image].
  static Future<PixelSource?> decode(ui.Image image) async {
    ui.Image? copy;
    try {
      copy = image.clone();
      final data = await copy.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (data == null) return null;
      return PixelSource(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        copy.width,
        copy.height,
      );
    } catch (_) {
      return null;
    } finally {
      copy?.dispose();
    }
  }

  /// The colour at [point] (normalized, in the cropped frame), or null when
  /// the point is outside the frame.
  PickReading? colourAt(ui.Offset point, Crop crop) {
    if (!(point.dx >= 0 && point.dx <= 1 && point.dy >= 0 && point.dy <= 1)) {
      return null;
    }
    final fx = crop.x + point.dx * crop.w;
    final fy = crop.y + point.dy * crop.h;
    final x = (fx * width).floor().clamp(0, width - 1);
    final y = (fy * height).floor().clamp(0, height - 1);
    final i = (y * width + x) * 4;
    if (i + 2 >= rgba.length) return null;
    return PickReading(rgba[i], rgba[i + 1], rgba[i + 2], point: point);
  }

  /// Dominant colours of the [crop] part, computed in an isolate.
  Future<List<PaletteEntry>> palette(Crop crop) {
    final bytes = rgba;
    final w = width;
    final h = height;
    return Isolate.run(() => paletteOfImage(bytes, w, h, crop));
  }
}
