import 'dart:math' as math;
import 'dart:typed_data';

import 'scene.dart';

/// Linear light of an 8-bit sRGB channel, 0..1.
double _linear(int c) {
  final v = c / 255.0;
  return v <= 0.04045
      ? v / 12.92
      : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
}

/// CIE L* (0 black .. 100 white) of an sRGB colour with 8-bit channels.
double srgbToLabL(int r, int g, int b) {
  final y = 0.2126 * _linear(r) + 0.7152 * _linear(g) + 0.0722 * _linear(b);
  final f = y > 0.008856 ? math.pow(y, 1 / 3).toDouble() : 7.787 * y + 16 / 116;
  return (116 * f - 16).clamp(0.0, 100.0).toDouble();
}

/// Value step 1 (darkest) to 10 (lightest) of a lightness [lStar]:
/// `clamp(ceil(L* / 10), 1, 10)`; pure black is 1.
int valueStep(double lStar) => (lStar / 10).ceil().clamp(1, 10);

/// Value step of an sRGB colour.
int valueStepOf(int r, int g, int b) => valueStep(srgbToLabL(r, g, b));

String _h2(int v) =>
    v.clamp(0, 255).toRadixString(16).toUpperCase().padLeft(2, '0');

/// `#RRGGBB`, upper case.
String hexOf(int r, int g, int b) => '#${_h2(r)}${_h2(g)}${_h2(b)}';

/// `R 120 G 85 B 60`.
String rgbLabel(int r, int g, int b) => 'R $r G $g B $b';

/// One dominant colour of an image.
class PaletteEntry {
  const PaletteEntry({
    required this.r,
    required this.g,
    required this.b,
    required this.count,
    required this.percent,
  });

  final int r;
  final int g;
  final int b;

  /// Pixels (of the downsampled copy) it stands for.
  final int count;

  /// Whole percent of the image; the entries of a palette add up to 100.
  final int percent;

  String get hex => hexOf(r, g, b);
  double get lStar => srgbToLabL(r, g, b);
  int get step => valueStep(lStar);
}

/// An RGBA copy of (part of) an image.
class RgbaImage {
  const RgbaImage(this.bytes, this.width, this.height);

  final Uint8List bytes;
  final int width;
  final int height;
}

/// The [crop] part of an RGBA image, scaled down so no side is longer than
/// [maxEdge] pixels (nearest sample at the centre of each target pixel).
RgbaImage downsampleCrop(
  Uint8List rgba,
  int width,
  int height,
  Crop crop, {
  int maxEdge = 64,
}) {
  final x0 = (crop.x * width).round().clamp(0, width - 1);
  final y0 = (crop.y * height).round().clamp(0, height - 1);
  final cw = (crop.w * width).round().clamp(1, width - x0);
  final ch = (crop.h * height).round().clamp(1, height - y0);
  final k = math.min(1.0, maxEdge / math.max(cw, ch));
  final dw = math.max(1, (cw * k).round());
  final dh = math.max(1, (ch * k).round());
  final out = Uint8List(dw * dh * 4);
  for (var y = 0; y < dh; y++) {
    final sy = (y0 + ((y + 0.5) * ch / dh).floor()).clamp(0, height - 1);
    for (var x = 0; x < dw; x++) {
      final sx = (x0 + ((x + 0.5) * cw / dw).floor()).clamp(0, width - 1);
      final s = (sy * width + sx) * 4;
      final d = (y * dw + x) * 4;
      out[d] = rgba[s];
      out[d + 1] = rgba[s + 1];
      out[d + 2] = rgba[s + 2];
      out[d + 3] = rgba[s + 3];
    }
  }
  return RgbaImage(out, dw, dh);
}

/// Dominant colours by median cut, biggest share first. At most [max] (the
/// result has fewer for flat images: boxes closer than [mergeDistance] in RGB
/// are merged). Deterministic: ties break on the hex value.
List<PaletteEntry> extractPalette(
  Uint8List rgba,
  int width,
  int height, {
  int max = 8,
  double mergeDistance = 12,
}) {
  final n = math.min(width * height, rgba.length ~/ 4);
  if (n <= 0 || max < 1) return const [];
  final px = Int32List(n);
  for (var i = 0; i < n; i++) {
    px[i] = (rgba[i * 4] << 16) | (rgba[i * 4 + 1] << 8) | rgba[i * 4 + 2];
  }
  int chan(int p, int c) => (p >> (16 - 8 * c)) & 0xFF;

  // A box is a range [start, end) of px.
  final boxes = <List<int>>[
    [0, n],
  ];
  List<int> rangeOf(List<int> box) {
    final lo = [255, 255, 255];
    final hi = [0, 0, 0];
    for (var i = box[0]; i < box[1]; i++) {
      for (var c = 0; c < 3; c++) {
        final v = chan(px[i], c);
        if (v < lo[c]) lo[c] = v;
        if (v > hi[c]) hi[c] = v;
      }
    }
    return [hi[0] - lo[0], hi[1] - lo[1], hi[2] - lo[2]];
  }

  while (boxes.length < max) {
    var best = -1;
    var bestRange = 0;
    var bestChannel = 0;
    for (var b = 0; b < boxes.length; b++) {
      if (boxes[b][1] - boxes[b][0] < 2) continue;
      final r = rangeOf(boxes[b]);
      for (var c = 0; c < 3; c++) {
        if (r[c] > bestRange) {
          bestRange = r[c];
          best = b;
          bestChannel = c;
        }
      }
    }
    if (best < 0) break; // Every box is one colour.
    final box = boxes[best];
    final part = px.sublist(box[0], box[1]).toList()
      ..sort((a, b) {
        final d = chan(a, bestChannel) - chan(b, bestChannel);
        return d != 0 ? d : a - b;
      });
    px.setRange(box[0], box[1], part);
    var mid = box[0] + (box[1] - box[0]) ~/ 2;
    // Never cut inside a run of equal values of the channel, so flat colours
    // stay together: cut at the end of the run nearer to the median.
    final pivot = chan(px[mid], bestChannel);
    var lowEnd = mid;
    while (lowEnd > box[0] && chan(px[lowEnd - 1], bestChannel) == pivot) {
      lowEnd--;
    }
    var highEnd = mid;
    while (highEnd < box[1] && chan(px[highEnd], bestChannel) == pivot) {
      highEnd++;
    }
    if (lowEnd > box[0] &&
        (mid - lowEnd <= highEnd - mid || highEnd >= box[1])) {
      mid = lowEnd;
    } else {
      mid = highEnd;
    }
    boxes
      ..[best] = [box[0], mid]
      ..add([mid, box[1]]);
  }

  // Average each box.
  final colours = <_Acc>[];
  for (final box in boxes) {
    final cnt = box[1] - box[0];
    if (cnt <= 0) continue;
    var r = 0, g = 0, b = 0;
    for (var i = box[0]; i < box[1]; i++) {
      r += chan(px[i], 0);
      g += chan(px[i], 1);
      b += chan(px[i], 2);
    }
    colours.add(_Acc(r / cnt, g / cnt, b / cnt, cnt));
  }
  colours.sort(_Acc.bigFirst);

  // Merge near duplicates into the bigger one (count-weighted).
  final merged = <_Acc>[];
  for (final c in colours) {
    _Acc? into;
    for (final m in merged) {
      if (m.distance(c) < mergeDistance) {
        into = m;
        break;
      }
    }
    if (into == null) {
      merged.add(c);
    } else {
      into.absorb(c);
    }
  }
  merged.sort(_Acc.bigFirst);

  final percents = _percents([for (final m in merged) m.count], n);
  return [
    for (var i = 0; i < merged.length; i++)
      PaletteEntry(
        r: merged[i].r.round().clamp(0, 255),
        g: merged[i].g.round().clamp(0, 255),
        b: merged[i].b.round().clamp(0, 255),
        count: merged[i].count,
        percent: percents[i],
      ),
  ];
}

/// Whole percents that add up to 100 (largest remainder).
List<int> _percents(List<int> counts, int total) {
  final raw = [for (final c in counts) c * 100 / total];
  final out = [for (final r in raw) r.floor()];
  var left = 100 - out.fold<int>(0, (a, b) => a + b);
  final order = List<int>.generate(counts.length, (i) => i)
    ..sort((a, b) {
      final d = (raw[b] - out[b]).compareTo(raw[a] - out[a]);
      return d != 0 ? d : a - b;
    });
  for (var k = 0; left > 0 && order.isNotEmpty; k++, left--) {
    out[order[k % order.length]]++;
  }
  return out;
}

class _Acc {
  _Acc(this.r, this.g, this.b, this.count);

  double r;
  double g;
  double b;
  int count;

  static int bigFirst(_Acc a, _Acc b) {
    final d = b.count - a.count;
    if (d != 0) return d;
    return hexOf(
      a.r.round(),
      a.g.round(),
      a.b.round(),
    ).compareTo(hexOf(b.r.round(), b.g.round(), b.b.round()));
  }

  double distance(_Acc o) => math.sqrt(
    (r - o.r) * (r - o.r) + (g - o.g) * (g - o.g) + (b - o.b) * (b - o.b),
  );

  void absorb(_Acc o) {
    final t = count + o.count;
    r = (r * count + o.r * o.count) / t;
    g = (g * count + o.g * o.count) / t;
    b = (b * count + o.b * o.count) / t;
    count = t;
  }
}

/// Palette of the [crop] part of an RGBA image, from a copy of at most 64 by
/// 64 pixels. Pure, so it can run in an isolate.
List<PaletteEntry> paletteOfImage(
  Uint8List rgba,
  int width,
  int height,
  Crop crop, {
  int max = 8,
}) {
  final small = downsampleCrop(rgba, width, height, crop);
  return extractPalette(small.bytes, small.width, small.height, max: max);
}
