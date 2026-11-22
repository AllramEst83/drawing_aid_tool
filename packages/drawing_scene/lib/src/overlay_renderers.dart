import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import 'overlay_geometry.dart';
import 'scene.dart';
import 'scene_canvas.dart';

const _defaultColor = '#FFFFFF';
const _defaultOpacity = 0.6;
const _defaultWidth = 2.0;

Color _parseHex(Object? v) {
  if (v is String && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(v)) {
    return Color(0xFF000000 | int.parse(v.substring(1), radix: 16));
  }
  return Color(0xFF000000 | int.parse(_defaultColor.substring(1), radix: 16));
}

/// Draws one guide kind. All kinds share colour, opacity, width and halo;
/// the geometry comes from [OverlayGeometry] and is mapped to the screen here,
/// so strokes keep their screen width however the image is zoomed.
class GuideRenderer extends OverlayRenderer {
  GuideRenderer(this.kind);

  final String kind;

  final Map<String, TextPainter> _labels = {};

  @override
  void paint(OverlayRenderContext context, OverlaySpec spec) {
    final p = spec.params;
    final image = spec.space == OverlaySpace.image;
    final frame = image ? context.imageSize : context.screenSize;
    if (frame.isEmpty) return;
    final m = context.imageToScreen;
    ui.Offset map(ui.Offset o) {
      if (!image) return o;
      final s = m.storage;
      return ui.Offset(
        s[0] * o.dx + s[4] * o.dy + s[12],
        s[1] * o.dx + s[5] * o.dy + s[13],
      );
    }

    final scale = context.screenSize.height / 1080;
    final width = ((p['width'] as num?)?.toDouble() ?? _defaultWidth) * scale;
    final opacity = ((p['opacity'] as num?)?.toDouble() ?? _defaultOpacity)
        .clamp(0.0, 1.0);
    final color = _parseHex(p['color']);
    final halo = p['halo'] != false;
    final canvas = context.canvas;

    // Paper mode: dim the rest of the image.
    final window = kind == 'grid'
        ? OverlayGeometry.paperWindow(p, frame)
        : null;
    if (window != null && context.dimPaper) {
      final path = ui.Path()..fillType = ui.PathFillType.evenOdd;
      void quad(ui.Rect r) {
        path
          ..moveTo(map(r.topLeft).dx, map(r.topLeft).dy)
          ..lineTo(map(r.topRight).dx, map(r.topRight).dy)
          ..lineTo(map(r.bottomRight).dx, map(r.bottomRight).dy)
          ..lineTo(map(r.bottomLeft).dx, map(r.bottomLeft).dy)
          ..close();
      }

      quad(ui.Offset.zero & frame);
      quad(window);
      canvas.drawPath(
        path,
        ui.Paint()..color = const Color(0xFF000000).withValues(alpha: 0.3),
      );
    }

    final path = ui.Path();
    for (final l in OverlayGeometry.lines(kind, p, frame)) {
      final a = map(l.a);
      final b = map(l.b);
      path
        ..moveTo(a.dx, a.dy)
        ..lineTo(b.dx, b.dy);
    }
    if (kind == 'golden_spiral') {
      final sp = OverlayGeometry.spiral(p, frame);
      for (final l in sp.divisions) {
        final a = map(l.a);
        final b = map(l.b);
        path
          ..moveTo(a.dx, a.dy)
          ..lineTo(b.dx, b.dy);
      }
      final r = sp.rect;
      for (final l in [
        GuideLine(r.topLeft, r.topRight),
        GuideLine(r.topRight, r.bottomRight),
        GuideLine(r.bottomRight, r.bottomLeft),
        GuideLine(r.bottomLeft, r.topLeft),
      ]) {
        final a = map(l.a);
        final b = map(l.b);
        path
          ..moveTo(a.dx, a.dy)
          ..lineTo(b.dx, b.dy);
      }
      if (sp.polyline.isNotEmpty) {
        final first = map(sp.polyline.first);
        path.moveTo(first.dx, first.dy);
        for (final pt in sp.polyline.skip(1)) {
          final q = map(pt);
          path.lineTo(q.dx, q.dy);
        }
      }
    }

    void stroke(ui.Path path, {double extra = 0}) {
      if (halo) {
        canvas.drawPath(
          path,
          ui.Paint()
            ..style = ui.PaintingStyle.stroke
            ..strokeWidth = width + extra + 2 * 1.5 * scale
            ..strokeCap = ui.StrokeCap.round
            ..color = const Color(0xFF000000).withValues(alpha: 0.4 * opacity),
        );
      }
      canvas.drawPath(
        path,
        ui.Paint()
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = width + extra
          ..strokeCap = ui.StrokeCap.round
          ..color = color.withValues(alpha: opacity),
      );
    }

    stroke(path);

    if (kMeasureKinds.contains(kind)) {
      try {
        _paintMeasure(
          context,
          p,
          frame,
          map,
          scale: scale,
          color: color.withValues(alpha: opacity),
          halo: halo,
          stroke: stroke,
        );
      } catch (_) {
        // Malformed params draw nothing more; one guide never breaks the rest.
      }
    }

    if (kind == 'grid') {
      final fontSize = 16 * scale;
      for (final label in OverlayGeometry.cellLabels(p, frame)) {
        final tp = _label(
          label.text,
          fontSize,
          color.withValues(alpha: opacity),
        );
        final at = map(label.centre);
        tp.paint(canvas, at - ui.Offset(tp.width / 2, tp.height / 2));
      }
    }
  }

  /// Readouts of the measuring tools: never smaller than 12 logical pixels,
  /// however small the screen they are drawn on.
  static double _readoutSize(double scale) => math.max(22 * scale, 12.0);

  void _paintMeasure(
    OverlayRenderContext context,
    Map<String, dynamic> p,
    ui.Size frame,
    ui.Offset Function(ui.Offset) map, {
    required double scale,
    required Color color,
    required bool halo,
    required void Function(ui.Path, {double extra}) stroke,
  }) {
    final canvas = context.canvas;
    final screen = context.screenSize;
    final fs = _readoutSize(scale);

    // Draws [text] centred on [at], kept inside the screen.
    void readout(String text, ui.Offset at) {
      final tp = _label(text, fs, color, halo: halo);
      final w = tp.width;
      final h = tp.height;
      final x = (at.dx - w / 2)
          .clamp(2.0, math.max(2.0, screen.width - w - 2))
          .toDouble();
      final y = (at.dy - h / 2)
          .clamp(2.0, math.max(2.0, screen.height - h - 2))
          .toDouble();
      tp.paint(canvas, ui.Offset(x, y));
    }

    switch (kind) {
      case 'angle':
        final g = OverlayGeometry.angle(p, frame);
        if (g == null) {
          final hs = OverlayGeometry.handles('angle', p);
          final vi = p['mode'] == 'horizontal' ? 0 : 1;
          if (hs.length > vi) {
            readout(
              '-',
              map(
                    ui.Offset(
                      hs[vi].dx * frame.width,
                      hs[vi].dy * frame.height,
                    ),
                  ) +
                  ui.Offset(fs, -fs),
            );
          }
          return;
        }
        final v = map(g.vertex);
        final da = map(g.tipA) - v;
        final dc = map(g.tipC) - v;
        final la = da.distance;
        final lc = dc.distance;
        if (la == 0 || lc == 0) return;
        final r = math.min(math.min(la, lc) * 0.5, math.max(36 * scale, 18.0));
        final a0 = math.atan2(da.dy, da.dx);
        var d = math.atan2(dc.dy, dc.dx) - a0;
        while (d > math.pi) {
          d -= 2 * math.pi;
        }
        while (d <= -math.pi) {
          d += 2 * math.pi;
        }
        final arc = ui.Path()
          ..addArc(ui.Rect.fromCircle(center: v, radius: r), a0, d);
        stroke(arc);
        final am = a0 + d / 2;
        final out = r + fs * 1.3;
        readout(
          '${g.degrees.toStringAsFixed(1)}°',
          v + ui.Offset(math.cos(am) * out, math.sin(am) * out),
        );
      case 'plumb':
        final l = OverlayGeometry.plumbLine(p, frame);
        if (l == null) return;
        final a = map(l.a);
        final b = map(l.b);
        final mid = ui.Offset.lerp(a, b, 0.12)!;
        readout(OverlayGeometry.plumbLabel(p), mid + ui.Offset(fs * 1.8, 0));
      case 'ruler':
        final segs = OverlayGeometry.rulerSegments(p, frame);
        final labels = OverlayGeometry.rulerLabels(p, frame);
        final unit = OverlayGeometry.rulerUnit(p, segs.length);
        final tick = math.max(7 * scale, 5.0);
        final ticks = ui.Path();
        for (var i = 0; i < segs.length; i++) {
          final a = map(segs[i].a);
          final b = map(segs[i].b);
          final d = b - a;
          final len = d.distance;
          var n = len == 0
              ? const ui.Offset(0, -1)
              : ui.Offset(-d.dy / len, d.dx / len);
          if (n.dy > 0 || (n.dy == 0 && n.dx > 0)) n = -n;
          for (final e in [a, b]) {
            ticks
              ..moveTo(e.dx - n.dx * tick, e.dy - n.dy * tick)
              ..lineTo(e.dx + n.dx * tick, e.dy + n.dy * tick);
          }
          if (i == unit) {
            final u = ui.Path()
              ..moveTo(a.dx, a.dy)
              ..lineTo(b.dx, b.dy);
            stroke(u, extra: 2 * scale);
          }
          final mid = ui.Offset.lerp(a, b, 0.5)!;
          readout(labels[i], mid + n * (fs * 0.9));
          if (len > 0) {
            readout('${i + 1}', a - d / len * (fs * 0.8) - n * (fs * 0.2));
          }
        }
        stroke(ticks);
      case 'pins':
        final pins = OverlayGeometry.pins(p, frame);
        final rad = math.max(11 * scale, 9.0);
        for (var i = 0; i < pins.length; i++) {
          final at = map(pins[i]);
          canvas.drawCircle(
            at,
            rad,
            ui.Paint()..color = const Color(0xFF000000).withValues(alpha: 0.45),
          );
          final ring = ui.Path()
            ..addOval(ui.Rect.fromCircle(center: at, radius: rad));
          stroke(ring);
          final tp = _label(
            '${i + 1}',
            math.max(rad * 1.1, 11),
            color,
            halo: false,
          );
          tp.paint(canvas, at - ui.Offset(tp.width / 2, tp.height / 2));
        }
    }
  }

  TextPainter _label(
    String text,
    double size,
    Color color, {
    bool halo = true,
  }) {
    final key = '$text|${size.toStringAsFixed(1)}|${color.toARGB32()}|$halo';
    if (_labels.length > 600) {
      for (final t in _labels.values) {
        t.dispose();
      }
      _labels.clear();
    }
    return _labels.putIfAbsent(
      key,
      () => TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            color: color,
            fontSize: size,
            fontWeight: FontWeight.w600,
            shadows: halo
                ? const [
                    Shadow(blurRadius: 3, color: Color(0xFF000000)),
                    Shadow(blurRadius: 3, color: Color(0xFF000000)),
                  ]
                : null,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(),
    );
  }
}

/// One [GuideRenderer] per guide kind, for the TV viewer and the phone
/// preview alike.
OverlayRendererRegistry defaultOverlayRegistry() => OverlayRendererRegistry({
  for (final kind in kGuideKinds) kind: GuideRenderer(kind),
});
