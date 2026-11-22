import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

/// The golden ratio.
const double kPhi = 1.6180339887498949;

/// Most guides a scene may hold.
const int kMaxGuides = 12;

/// Most lines in one `custom_lines` guide.
const int kMaxCustomLines = 20;

/// Most segments in one `ruler` guide.
const int kMaxRulerSegments = 6;

/// Most markers in one `pins` guide.
const int kMaxPins = 20;

/// Overlay kinds this story defines.
const List<String> kGuideKinds = [
  'grid',
  'thirds',
  'golden_grid',
  'centre',
  'diagonals',
  'golden_spiral',
  'custom_lines',
  'angle',
  'plumb',
  'ruler',
  'pins',
];

/// The measuring kinds (story 12).
const List<String> kMeasureKinds = ['angle', 'plumb', 'ruler', 'pins'];

/// Paper sizes in millimetres (portrait width, height).
const Map<String, (double, double)> kPaperMm = {
  'A5': (148, 210),
  'A4': (210, 297),
  'A3': (297, 420),
  'A2': (420, 594),
  'Letter': (215.9, 279.4),
};

final RegExp _hex = RegExp(r'^#[0-9a-fA-F]{6}$');

/// One line segment, in the pixels of the frame it was computed for.
class GuideLine {
  const GuideLine(this.a, this.b);
  final Offset a;
  final Offset b;

  @override
  bool operator ==(Object other) =>
      other is GuideLine && other.a == a && other.b == b;

  @override
  int get hashCode => Object.hash(a, b);

  @override
  String toString() => 'GuideLine($a -> $b)';
}

/// A cell label ("A1") and the centre of its cell.
class CellLabel {
  const CellLabel(this.text, this.centre);
  final String text;
  final Offset centre;

  @override
  String toString() => 'CellLabel($text @ $centre)';
}

/// The golden spiral: the polyline, the lines that cut the squares, and the
/// golden rectangle it was drawn in.
class SpiralGeometry {
  const SpiralGeometry({
    required this.rect,
    required this.polyline,
    required this.divisions,
  });
  final Rect rect;
  final List<Offset> polyline;
  final List<GuideLine> divisions;
}

/// Cell size of a paper grid in millimetres.
class PaperCells {
  const PaperCells(this.widthMm, this.heightMm);
  final double widthMm;
  final double heightMm;
}

/// Pure geometry of the guide overlays. Everything is computed in the pixels
/// of a `frame` (the cropped image for image-space guides, the screen for
/// screen-space guides); callers map the points to the screen.
class OverlayGeometry {
  const OverlayGeometry._();

  // -------------------------------------------------------- validation --

  /// Checks [params] for [kind] and returns a cleaned copy holding only the
  /// keys the kind knows. Throws [FormatException] with a short message when
  /// anything is wrong (also for an unknown [kind]).
  static Map<String, dynamic> validate(
    String kind,
    Map<String, dynamic> params,
  ) {
    if (!kGuideKinds.contains(kind)) {
      throw FormatException('Unknown guide kind "$kind"');
    }
    params = normalize(kind, params);
    final out = <String, dynamic>{};
    if (params.containsKey('color')) {
      final c = params['color'];
      if (c is! String || !_hex.hasMatch(c)) {
        throw const FormatException('color must be #RRGGBB');
      }
      out['color'] = c.toUpperCase();
    }
    if (params.containsKey('opacity')) {
      out['opacity'] = _range(params['opacity'], 'opacity', 0.1, 1);
    }
    if (params.containsKey('width')) {
      out['width'] = _range(params['width'], 'width', 1, 8);
    }
    if (params.containsKey('halo')) {
      final h = params['halo'];
      if (h is! bool) throw const FormatException('halo must be true or false');
      out['halo'] = h;
    }
    switch (kind) {
      case 'grid':
        for (final k in const ['cols', 'rows']) {
          if (params.containsKey(k)) {
            final v = params[k];
            if (v is! num || v != v.roundToDouble() || v < 1 || v > 20) {
              throw FormatException('$k must be a whole number from 1 to 20');
            }
            out[k] = v.toInt();
          }
        }
        for (final k in const ['diagonals', 'labels']) {
          if (params.containsKey(k)) {
            final v = params[k];
            if (v is! bool) throw FormatException('$k must be true or false');
            out[k] = v;
          }
        }
        if (params['paper'] != null) {
          final p = params['paper'];
          if (p is! Map) throw const FormatException('paper must be an object');
          final size = p['size'];
          final orient = p['orientation'];
          if (size is! String || !kPaperMm.containsKey(size)) {
            throw const FormatException('Unknown paper size');
          }
          if (orient != 'portrait' && orient != 'landscape') {
            throw const FormatException('Unknown paper orientation');
          }
          out['paper'] = {'size': size, 'orientation': orient};
        }
      case 'centre':
        _oneOf(params, out, 'style', const ['cross', 'lines']);
      case 'diagonals':
        _oneOf(params, out, 'mode', const [
          'baroque',
          'sinister',
          'both',
          'reciprocal',
        ]);
      case 'golden_spiral':
        _oneOf(params, out, 'corner', const ['tl', 'tr', 'bl', 'br']);
        if (params.containsKey('rot')) {
          final v = params['rot'];
          if (v is! num || v != v.roundToDouble() || v < 0 || v > 3) {
            throw const FormatException('rot must be 0 to 3');
          }
          out['rot'] = v.toInt();
        }
      case 'custom_lines':
        if (params.containsKey('lines')) {
          final raw = params['lines'];
          if (raw is! List) throw const FormatException('lines must be a list');
          if (raw.length > kMaxCustomLines) {
            throw const FormatException('Too many lines');
          }
          out['lines'] = [
            for (final l in raw)
              if (l is Map)
                {
                  for (final k in const ['x1', 'y1', 'x2', 'y2'])
                    k: _range(l[k], 'line $k', -1, 2),
                }
              else
                throw const FormatException('A line must be an object'),
          ];
        }
      case 'angle':
        _oneOf(params, out, 'mode', const ['three', 'horizontal']);
        if (!params.containsKey('points')) {
          throw const FormatException('points is required');
        }
        final pts = _validPoints(params['points'], 'points', 3);
        final horizontal = params['mode'] == 'horizontal';
        if (pts.length != (horizontal ? 2 : 3)) {
          throw FormatException('An angle needs ${horizontal ? 2 : 3} points');
        }
        out['points'] = pts;
      case 'plumb':
        if (!params.containsKey('orientation') || !params.containsKey('pos')) {
          throw const FormatException('orientation and pos are required');
        }
        _oneOf(params, out, 'orientation', const ['vertical', 'horizontal']);
        out['pos'] = _range(params['pos'], 'pos', 0, 1);
      case 'ruler':
        if (!params.containsKey('segments')) {
          throw const FormatException('segments is required');
        }
        final raw = params['segments'];
        if (raw is! List) {
          throw const FormatException('segments must be a list');
        }
        if (raw.length > kMaxRulerSegments) {
          throw const FormatException('Too many segments');
        }
        out['segments'] = [
          for (final l in raw)
            if (l is Map)
              {
                for (final k in const ['x1', 'y1', 'x2', 'y2'])
                  k: _range(l[k], 'segment $k', -1, 2),
              }
            else
              throw const FormatException('A segment must be an object'),
        ];
        final unit = params['unit'] ?? 0;
        if (unit is! num ||
            unit != unit.roundToDouble() ||
            unit < 0 ||
            unit >= math.max(1, raw.length)) {
          throw const FormatException('unit must be a segment index');
        }
        out['unit'] = unit.toInt();
      case 'pins':
        if (!params.containsKey('pins')) {
          throw const FormatException('pins is required');
        }
        out['pins'] = _validPoints(params['pins'], 'pins', kMaxPins);
    }
    return out;
  }

  /// [params] with the `points` alias of a pins guide stored as `pins`
  /// (`pins` wins when both are given). Other kinds come back unchanged.
  static Map<String, dynamic> normalize(
    String kind,
    Map<String, dynamic> params,
  ) {
    if (kind != 'pins' || !params.containsKey('points')) return params;
    final out = Map<String, dynamic>.of(params);
    final alias = out.remove('points');
    out.putIfAbsent('pins', () => alias);
    return out;
  }

  static List<Map<String, double>> _validPoints(
    Object? raw,
    String name,
    int max,
  ) {
    if (raw is! List) throw FormatException('$name must be a list');
    if (raw.length > max) throw FormatException('Too many $name');
    return [
      for (final p in raw)
        if (p is Map)
          {'x': _range(p['x'], 'x', -1, 2), 'y': _range(p['y'], 'y', -1, 2)}
        else
          throw FormatException('A point in $name must be an object'),
    ];
  }

  /// The params a new guide of [kind] starts with, for what [given] leaves
  /// out; empty for the composition kinds.
  static Map<String, dynamic> defaults(
    String kind,
    Map<String, dynamic> given,
  ) {
    switch (kind) {
      case 'angle':
        return given['mode'] == 'horizontal'
            ? {
                'points': [
                  {'x': 0.3, 'y': 0.6},
                  {'x': 0.7, 'y': 0.4},
                ],
              }
            : {
                'points': [
                  {'x': 0.4, 'y': 0.3},
                  {'x': 0.4, 'y': 0.7},
                  {'x': 0.7, 'y': 0.7},
                ],
              };
      case 'plumb':
        return {'orientation': 'vertical', 'pos': 0.5};
      case 'ruler':
        return {
          'segments': [
            {'x1': 0.25, 'y1': 0.5, 'x2': 0.5, 'y2': 0.5},
          ],
          'unit': 0,
        };
      case 'pins':
        return given.containsKey('points')
            ? const {}
            : {'pins': <Map<String, double>>[]};
    }
    return const {};
  }

  static double _range(Object? v, String name, double lo, double hi) {
    if (v is! num || !v.isFinite || v < lo || v > hi) {
      throw FormatException('$name must be a number from $lo to $hi');
    }
    return v.toDouble();
  }

  static void _oneOf(
    Map<String, dynamic> params,
    Map<String, dynamic> out,
    String key,
    List<String> allowed,
  ) {
    if (!params.containsKey(key)) return;
    final v = params[key];
    if (v is! String || !allowed.contains(v)) {
      throw FormatException('$key must be one of ${allowed.join(', ')}');
    }
    out[key] = v;
  }

  // ----------------------------------------------------------- helpers --

  static int _int(Map<String, dynamic> p, String k, int def) {
    final v = p[k];
    return v is num ? v.toInt() : def;
  }

  /// Grid columns or rows, clamped to 1-20 whatever the stored value.
  static int _dim(Map<String, dynamic> p, String k) =>
      _int(p, k, 3).clamp(1, 20);

  static bool _finiteLine(Map l) {
    for (final k in const ['x1', 'y1', 'x2', 'y2']) {
      final v = l[k];
      if (v is! num || !v.isFinite) return false;
    }
    return true;
  }

  /// Paper size and orientation in millimetres (width, height), or null.
  static (double, double)? paperMm(Map<String, dynamic> params) {
    final p = params['paper'];
    if (p is! Map) return null;
    final base = kPaperMm[p['size']];
    if (base == null) return null;
    return p['orientation'] == 'landscape'
        ? (base.$2, base.$1)
        : (base.$1, base.$2);
  }

  /// The grid's cell size in millimetres for a paper-mode grid, else null.
  static PaperCells? paperCells(Map<String, dynamic> params) {
    final mm = paperMm(params);
    if (mm == null) return null;
    final cols = _dim(params, 'cols');
    final rows = _dim(params, 'rows');
    return PaperCells(mm.$1 / cols, mm.$2 / rows);
  }

  /// The paper-shaped window: the largest rectangle of the paper's aspect
  /// centred in [frame]; null when the grid is not in paper mode.
  static Rect? paperWindow(Map<String, dynamic> params, Size frame) {
    final mm = paperMm(params);
    if (mm == null) return null;
    final aspect = mm.$1 / mm.$2;
    var w = frame.width;
    var h = w / aspect;
    if (h > frame.height) {
      h = frame.height;
      w = h * aspect;
    }
    return Rect.fromLTWH((frame.width - w) / 2, (frame.height - h) / 2, w, h);
  }

  static List<GuideLine> _rectLines(Rect r) => [
    GuideLine(r.topLeft, r.topRight),
    GuideLine(r.topRight, r.bottomRight),
    GuideLine(r.bottomRight, r.bottomLeft),
    GuideLine(r.bottomLeft, r.topLeft),
  ];

  static GuideLine _tlbr(Rect r) => GuideLine(r.topLeft, r.bottomRight);
  static GuideLine _trbl(Rect r) => GuideLine(r.topRight, r.bottomLeft);

  // ------------------------------------------------------------- lines --

  /// Every straight line of [kind] in [frame] pixels. The spiral is separate
  /// ([spiral]); its kind returns no lines here.
  static List<GuideLine> lines(
    String kind,
    Map<String, dynamic> params,
    Size frame,
  ) {
    final full = Offset.zero & frame;
    switch (kind) {
      case 'grid':
        final window = paperWindow(params, frame);
        final area = window ?? full;
        final cols = _dim(params, 'cols');
        final rows = _dim(params, 'rows');
        return [
          if (window != null) ..._rectLines(window),
          for (var i = 1; i < cols; i++)
            GuideLine(
              Offset(area.left + area.width * i / cols, area.top),
              Offset(area.left + area.width * i / cols, area.bottom),
            ),
          for (var j = 1; j < rows; j++)
            GuideLine(
              Offset(area.left, area.top + area.height * j / rows),
              Offset(area.right, area.top + area.height * j / rows),
            ),
          if (params['diagonals'] == true) ...[_tlbr(area), _trbl(area)],
        ];
      case 'thirds':
        return _fractions(full, const [1 / 3, 2 / 3]);
      case 'golden_grid':
        return _fractions(full, const [1 - 1 / kPhi, 1 / kPhi]);
      case 'centre':
        final cx = frame.width / 2;
        final cy = frame.height / 2;
        return [
          GuideLine(Offset(cx, 0), Offset(cx, frame.height)),
          GuideLine(Offset(0, cy), Offset(frame.width, cy)),
          if (params['style'] == 'lines') ...[_tlbr(full), _trbl(full)],
        ];
      case 'diagonals':
        final mode = params['mode'] ?? 'both';
        return switch (mode) {
          'baroque' => [_tlbr(full)],
          'sinister' => [_trbl(full)],
          'reciprocal' => [_tlbr(full), _trbl(full), ..._perpendiculars(full)],
          _ => [_tlbr(full), _trbl(full)],
        };
      case 'custom_lines':
        final raw = params['lines'];
        if (raw is! List) return const [];
        return [
          for (final l in raw)
            if (l is Map && _finiteLine(l))
              GuideLine(
                Offset(
                  (l['x1'] as num).toDouble() * frame.width,
                  (l['y1'] as num).toDouble() * frame.height,
                ),
                Offset(
                  (l['x2'] as num).toDouble() * frame.width,
                  (l['y2'] as num).toDouble() * frame.height,
                ),
              ),
        ];
      case 'angle':
        final g = angle(params, frame);
        if (g == null) return _angleArms(params, frame);
        return [
          if (g.vertex != g.tipA) GuideLine(g.vertex, g.tipA),
          if (g.vertex != g.tipC) GuideLine(g.vertex, g.tipC),
        ];
      case 'plumb':
        final l = plumbLine(params, frame);
        return l == null ? const [] : [l];
      case 'ruler':
        return rulerSegments(params, frame);
    }
    return const [];
  }

  static List<GuideLine> _fractions(Rect r, List<double> f) => [
    for (final t in f)
      GuideLine(
        Offset(r.left + r.width * t, r.top),
        Offset(r.left + r.width * t, r.bottom),
      ),
    for (final t in f)
      GuideLine(
        Offset(r.left, r.top + r.height * t),
        Offset(r.right, r.top + r.height * t),
      ),
  ];

  /// The armature: from each corner, the perpendicular onto the diagonal it
  /// is not on.
  static List<GuideLine> _perpendiculars(Rect r) {
    Offset foot(Offset p, Offset a, Offset b) {
      final d = b - a;
      final q = p - a;
      final t = (q.dx * d.dx + q.dy * d.dy) / (d.dx * d.dx + d.dy * d.dy);
      return a + d * t;
    }

    return [
      GuideLine(r.topRight, foot(r.topRight, r.topLeft, r.bottomRight)),
      GuideLine(r.bottomLeft, foot(r.bottomLeft, r.topLeft, r.bottomRight)),
      GuideLine(r.topLeft, foot(r.topLeft, r.topRight, r.bottomLeft)),
      GuideLine(r.bottomRight, foot(r.bottomRight, r.topRight, r.bottomLeft)),
    ];
  }

  // ------------------------------------------------------------ labels --

  /// "A1" style labels for a grid with `labels: true`, one per cell, left to
  /// right then top to bottom; letters are columns, numbers rows.
  static List<CellLabel> cellLabels(Map<String, dynamic> params, Size frame) {
    if (params['labels'] != true) return const [];
    final area = paperWindow(params, frame) ?? (Offset.zero & frame);
    final cols = _dim(params, 'cols');
    final rows = _dim(params, 'rows');
    return [
      for (var j = 0; j < rows; j++)
        for (var i = 0; i < cols; i++)
          CellLabel(
            '${String.fromCharCode(65 + i)}${j + 1}',
            Offset(
              area.left + area.width * (i + 0.5) / cols,
              area.top + area.height * (j + 0.5) / rows,
            ),
          ),
    ];
  }

  // ------------------------------------------------------------ spiral --

  /// The golden spiral in the largest golden-ratio rectangle of [frame]
  /// anchored at `corner`, turned by `rot` quarter turns, with [iterations]
  /// squares.
  ///
  /// `rot` turns the canonical spiral clockwise on screen, then the corner
  /// mirror is applied, so the visible direction depends on the corner: for
  /// `tl` and `br` (no mirror, or both axes mirrored) one step is a quarter
  /// turn clockwise; for `tr` and `bl` (one axis mirrored) it is counter-
  /// clockwise.
  ///
  /// The canonical spiral lives in a landscape rectangle `phi x 1`: squares
  /// are cut left, top, right, bottom in turn and a quarter arc is drawn in
  /// each. It is then rotated, mirrored for the corner (tr mirrors left-right,
  /// bl top-bottom, br both) and scaled to fit the frame.
  static SpiralGeometry spiral(
    Map<String, dynamic> params,
    Size frame, {
    int iterations = 8,
    int arcSteps = 16,
  }) {
    if (frame.isEmpty) {
      return const SpiralGeometry(rect: Rect.zero, polyline: [], divisions: []);
    }
    final rot = _int(params, 'rot', 0) % 4;
    final corner = params['corner'] is String
        ? params['corner'] as String
        : 'tl';
    final poly = <Offset>[];
    final divs = <GuideLine>[];
    var x0 = 0.0, y0 = 0.0, x1 = kPhi, y1 = 1.0;
    for (var k = 0; k < iterations; k++) {
      final w = x1 - x0;
      final h = y1 - y0;
      final Offset centre, start, end;
      switch (k % 4) {
        case 0:
          centre = Offset(x0 + h, y1);
          start = Offset(x0, y1);
          end = Offset(x0 + h, y0);
          divs.add(GuideLine(Offset(x0 + h, y0), Offset(x0 + h, y1)));
          x0 += h;
        case 1:
          centre = Offset(x0, y0 + w);
          start = Offset(x0, y0);
          end = Offset(x1, y0 + w);
          divs.add(GuideLine(Offset(x0, y0 + w), Offset(x1, y0 + w)));
          y0 += w;
        case 2:
          centre = Offset(x1 - h, y0);
          start = Offset(x1, y0);
          end = Offset(x1 - h, y1);
          divs.add(GuideLine(Offset(x1 - h, y0), Offset(x1 - h, y1)));
          x1 -= h;
        default:
          centre = Offset(x1, y1 - w);
          start = Offset(x1, y1);
          end = Offset(x0, y1 - w);
          divs.add(GuideLine(Offset(x0, y1 - w), Offset(x1, y1 - w)));
          y1 -= w;
      }
      final r = (start - centre).distance;
      final a0 = math.atan2(start.dy - centre.dy, start.dx - centre.dx);
      final a1 = math.atan2(end.dy - centre.dy, end.dx - centre.dx);
      var d = a1 - a0;
      while (d > math.pi) {
        d -= 2 * math.pi;
      }
      while (d < -math.pi) {
        d += 2 * math.pi;
      }
      for (var s = k == 0 ? 0 : 1; s <= arcSteps; s++) {
        final a = a0 + d * s / arcSteps;
        poly.add(
          Offset(centre.dx + r * math.cos(a), centre.dy + r * math.sin(a)),
        );
      }
    }
    // Quarter turns clockwise inside the rectangle.
    var rw = kPhi, rh = 1.0;
    for (var i = 0; i < rot; i++) {
      final height = rh;
      Offset turn(Offset p) => Offset(height - p.dy, p.dx);
      for (var n = 0; n < poly.length; n++) {
        poly[n] = turn(poly[n]);
      }
      for (var n = 0; n < divs.length; n++) {
        divs[n] = GuideLine(turn(divs[n].a), turn(divs[n].b));
      }
      final t = rw;
      rw = rh;
      rh = t;
    }
    final flipX = corner == 'tr' || corner == 'br';
    final flipY = corner == 'bl' || corner == 'br';
    final s = math.min(frame.width / rw, frame.height / rh);
    final w = rw * s;
    final h = rh * s;
    final ox = flipX ? frame.width - w : 0.0;
    final oy = flipY ? frame.height - h : 0.0;
    final fw = rw, fh = rh;
    Offset place(Offset p) => Offset(
      ox + (flipX ? fw - p.dx : p.dx) * s,
      oy + (flipY ? fh - p.dy : p.dy) * s,
    );

    return SpiralGeometry(
      rect: Rect.fromLTWH(ox, oy, w, h),
      polyline: [for (final p in poly) place(p)],
      divisions: [for (final d in divs) GuideLine(place(d.a), place(d.b))],
    );
  }

  // --------------------------------------------------------- measuring --

  static Offset? _pt(Object? v, Size frame) {
    if (v is! Map) return null;
    final x = v['x'];
    final y = v['y'];
    if (x is! num || y is! num || !x.isFinite || !y.isFinite) return null;
    return Offset(x.toDouble() * frame.width, y.toDouble() * frame.height);
  }

  /// The valid points of a list param, in [frame] pixels (malformed entries
  /// are skipped).
  static List<Offset> _ptList(Object? raw, Size frame) => [
    if (raw is List)
      for (final p in raw) ?_pt(p, frame),
  ];

  /// The three (or two) points of an `angle` in pixels, or null when the
  /// params do not hold the right number of valid ones.
  static List<Offset>? _anglePoints(Map<String, dynamic> params, Size frame) {
    final raw = params['points'];
    final need = params['mode'] == 'horizontal' ? 2 : 3;
    if (raw is! List || raw.length != need) return null;
    final pts = _ptList(raw, frame);
    return pts.length == need ? pts : null;
  }

  /// What the angle tool draws and reads, in [frame] pixels; null for
  /// malformed params or a zero-length arm.
  static AngleGeometry? angle(Map<String, dynamic> params, Size frame) {
    final pts = _anglePoints(params, frame);
    if (pts == null) return null;
    if (params['mode'] == 'horizontal') {
      final v = pts[0];
      final d = pts[1] - v;
      if (d == Offset.zero) return null;
      final tipC = Offset(v.dx + (d.dx == 0 ? d.dy.abs() : d.dx), v.dy);
      final deg = math.atan2(d.dy.abs(), d.dx.abs()) * 180 / math.pi;
      return AngleGeometry(v, pts[1], tipC, _round1(deg));
    }
    final v = pts[1];
    final a = pts[0] - v;
    final c = pts[2] - v;
    final la = a.distance;
    final lc = c.distance;
    if (la == 0 || lc == 0) return null;
    final cos = ((a.dx * c.dx + a.dy * c.dy) / (la * lc)).clamp(-1.0, 1.0);
    final deg = math.acos(cos) * 180 / math.pi;
    return AngleGeometry(v, pts[0], pts[2], _round1(deg));
  }

  /// The arms that are not degenerate when the angle itself is unreadable.
  static List<GuideLine> _angleArms(Map<String, dynamic> params, Size frame) {
    final pts = _anglePoints(params, frame);
    if (pts == null) return const [];
    if (params['mode'] == 'horizontal') {
      return pts[0] == pts[1] ? const [] : [GuideLine(pts[0], pts[1])];
    }
    return [
      if (pts[0] != pts[1]) GuideLine(pts[1], pts[0]),
      if (pts[2] != pts[1]) GuideLine(pts[1], pts[2]),
    ];
  }

  static double _round1(double v) => (v * 10).round() / 10;

  /// The angle in degrees, 0 to 180 (0 to 90 against the horizontal),
  /// rounded to 0.1; null when it cannot be read.
  static double? angleDegrees(Map<String, dynamic> params, Size frame) =>
      angle(params, frame)?.degrees;

  /// "47.3°", or "-" when the angle cannot be read.
  static String angleLabel(Map<String, dynamic> params, Size frame) {
    final d = angleDegrees(params, frame);
    return d == null ? '-' : '${d.toStringAsFixed(1)}°';
  }

  /// The full-length plumb (vertical) or level (horizontal) line in [frame]
  /// pixels; null when the params are malformed.
  static GuideLine? plumbLine(Map<String, dynamic> params, Size frame) {
    final pos = params['pos'];
    final o = params['orientation'];
    if (pos is! num || !pos.isFinite) return null;
    final t = pos.toDouble().clamp(0.0, 1.0);
    if (o == 'vertical') {
      return GuideLine(
        Offset(t * frame.width, 0),
        Offset(t * frame.width, frame.height),
      );
    }
    if (o == 'horizontal') {
      return GuideLine(
        Offset(0, t * frame.height),
        Offset(frame.width, t * frame.height),
      );
    }
    return null;
  }

  /// "Plumb" or "Level".
  static String plumbLabel(Map<String, dynamic> params) =>
      params['orientation'] == 'horizontal' ? 'Level' : 'Plumb';

  /// The ruler's valid segments in [frame] pixels.
  static List<GuideLine> rulerSegments(
    Map<String, dynamic> params,
    Size frame,
  ) {
    final raw = params['segments'];
    if (raw is! List) return const [];
    return [
      for (final l in raw)
        if (l is Map && _finiteLine(l))
          GuideLine(
            Offset(
              (l['x1'] as num).toDouble() * frame.width,
              (l['y1'] as num).toDouble() * frame.height,
            ),
            Offset(
              (l['x2'] as num).toDouble() * frame.width,
              (l['y2'] as num).toDouble() * frame.height,
            ),
          ),
    ];
  }

  /// The index of the unit segment: `unit`, or 0 when it is not a segment.
  static int rulerUnit(Map<String, dynamic> params, int count) {
    final u = params['unit'];
    return u is num && u == u.roundToDouble() && u >= 0 && u < count
        ? u.toInt()
        : 0;
  }

  /// Length of every segment relative to the unit segment (the unit is 1.0);
  /// all null when the unit has no length.
  static List<double?> rulerRatios(Map<String, dynamic> params, Size frame) {
    final segs = rulerSegments(params, frame);
    if (segs.isEmpty) return const [];
    final u = segs[rulerUnit(params, segs.length)];
    final unit = (u.b - u.a).distance;
    return [
      for (final s in segs)
        unit > 0 && unit.isFinite ? (s.b - s.a).distance / unit : null,
    ];
  }

  /// "1.00" for the unit, "2.40×" for the others, "-" without a unit length.
  static List<String> rulerLabels(Map<String, dynamic> params, Size frame) {
    final ratios = rulerRatios(params, frame);
    final unit = rulerUnit(params, ratios.length);
    return [
      for (var i = 0; i < ratios.length; i++)
        ratios[i] == null
            ? '-'
            : i == unit
            ? '1.00'
            : '${ratios[i]!.toStringAsFixed(2)}×',
    ];
  }

  /// The pins in [frame] pixels, in order (numbered 1 to n).
  static List<Offset> pins(Map<String, dynamic> params, Size frame) =>
      _ptList(params['pins'] ?? params['points'], frame);

  // ----------------------------------------------------------- handles --

  static List<Offset> _ends(Object? raw) => [
    if (raw is List)
      for (final l in raw)
        if (l is Map && _finiteLine(l)) ...[
          Offset((l['x1'] as num).toDouble(), (l['y1'] as num).toDouble()),
          Offset((l['x2'] as num).toDouble(), (l['y2'] as num).toDouble()),
        ],
  ];

  /// The draggable points of a guide in normalized image coordinates, in a
  /// fixed order: angle points, ruler endpoints (two per segment), pins,
  /// custom line endpoints (two per line) and the plumb handle.
  static List<Offset> handles(String kind, Map<String, dynamic> params) {
    const unit = Size(1, 1);
    switch (kind) {
      case 'angle':
        return _ptList(params['points'], unit);
      case 'pins':
        return _ptList(params['pins'] ?? params['points'], unit);
      case 'ruler':
        return _ends(params['segments']);
      case 'custom_lines':
        return _ends(params['lines']);
      case 'plumb':
        final pos = params['pos'];
        if (pos is! num || !pos.isFinite) return const [];
        final t = pos.toDouble().clamp(0.0, 1.0);
        return [
          params['orientation'] == 'horizontal'
              ? Offset(0.5, t)
              : Offset(t, 0.5),
        ];
    }
    return const [];
  }

  /// Whether [kind] has [handles] to drag.
  static bool hasHandles(String kind) =>
      kind == 'custom_lines' || kMeasureKinds.contains(kind);

  /// The params that change when handle [index] of [kind] moves to [to]
  /// (normalized, clamped to -1..2); null when there is no such handle.
  static Map<String, dynamic>? moveHandle(
    String kind,
    Map<String, dynamic> params,
    int index,
    Offset to,
  ) {
    final x = to.dx.clamp(-1.0, 2.0);
    final y = to.dy.clamp(-1.0, 2.0);
    Map<String, dynamic>? moveEnd(String key) {
      final raw = params[key];
      if (raw is! List) return null;
      final list = [
        for (final l in raw)
          if (l is Map && _finiteLine(l)) Map<String, dynamic>.from(l),
      ];
      final li = index ~/ 2;
      if (index < 0 || li >= list.length) return null;
      final e = index % 2 + 1;
      list[li]['x$e'] = x;
      list[li]['y$e'] = y;
      return {key: list};
    }

    Map<String, dynamic>? movePoint(String key, Object? raw) {
      if (raw is! List) return null;
      final list = [
        for (final p in raw)
          if (_pt(p, const Size(1, 1)) != null)
            Map<String, dynamic>.from(p as Map),
      ];
      if (index < 0 || index >= list.length) return null;
      list[index] = {'x': x, 'y': y};
      return {key: list};
    }

    switch (kind) {
      case 'custom_lines':
        return moveEnd('lines');
      case 'ruler':
        return moveEnd('segments');
      case 'angle':
        return movePoint('points', params['points']);
      case 'pins':
        return movePoint('pins', params['pins'] ?? params['points']);
      case 'plumb':
        if (index != 0) return null;
        final v = params['orientation'] == 'horizontal' ? y : x;
        return {'pos': v.clamp(0.0, 1.0)};
    }
    return null;
  }

  /// The params after deleting the point at handle [index] (a pin, or the
  /// ruler segment it belongs to); null when that is not possible.
  static Map<String, dynamic>? deleteHandle(
    String kind,
    Map<String, dynamic> params,
    int index,
  ) {
    if (kind == 'pins') {
      final raw = params['pins'] ?? params['points'];
      if (raw is! List || index < 0 || index >= raw.length) return null;
      return {
        'pins': [
          for (var i = 0; i < raw.length; i++)
            if (i != index) raw[i],
        ],
      };
    }
    if (kind == 'ruler') {
      final raw = params['segments'];
      final si = index ~/ 2;
      if (raw is! List || index < 0 || si >= raw.length) return null;
      final unit = rulerUnit(params, raw.length);
      return {
        'segments': [
          for (var i = 0; i < raw.length; i++)
            if (i != si) raw[i],
        ],
        'unit': si < unit ? unit - 1 : (si == unit ? 0 : unit),
      };
    }
    return null;
  }
}

/// The angle tool's arms and reading in the pixels of a frame.
class AngleGeometry {
  const AngleGeometry(this.vertex, this.tipA, this.tipC, this.degrees);

  /// The corner the angle is measured at.
  final Offset vertex;

  /// The ends of the two arms.
  final Offset tipA;
  final Offset tipC;

  /// 0 to 180, rounded to 0.1.
  final double degrees;
}
