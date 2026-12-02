import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';

import '../theme/phone_theme.dart';

/// A small picture of one guide: its own lines in its own colour on a dark
/// swatch, so a list of guides can be read at a glance (a grid looks like a
/// grid, a spiral like a spiral). Guides that draw no lines show their icon.
class GuideThumb extends StatelessWidget {
  const GuideThumb({
    super.key,
    required this.guide,
    this.icon,
    this.size = const Size(56, 40),
    this.dimmed = false,
  });

  final OverlaySpec guide;

  /// Shown when the guide has no lines to draw (a plumb marker, say).
  final IconData? icon;
  final Size size;

  /// A hidden guide is drawn faint.
  final bool dimmed;

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: dimmed ? 0.4 : 1,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(Radii.s),
      child: SizedBox(
        width: size.width,
        height: size.height,
        child: CustomPaint(
          painter: _ThumbPainter(guide),
          child: icon == null || _drawsLines(guide)
              ? null
              : Center(child: Icon(icon, size: 20, color: Neutral.i700)),
        ),
      ),
    ),
  );

  static bool _drawsLines(OverlaySpec g) =>
      OverlayGeometry.lines(g.kind, g.params, const Size(56, 40)).isNotEmpty ||
      g.kind == 'golden_spiral';
}

class _ThumbPainter extends CustomPainter {
  _ThumbPainter(this.guide);

  final OverlaySpec guide;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Neutral.i250);
    final color = SceneCanvas.parseColor(
      (guide.params['color'] as String?) ?? '#FFFFFF',
    );
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    // A frame for the picture the guide sits on.
    final inner = Offset(3, 3) & Size(size.width - 6, size.height - 6);
    canvas.drawRect(
      inner,
      Paint()
        ..color = Neutral.i400
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8,
    );
    canvas
      ..save()
      ..clipRect(inner);
    final frame = inner.size;
    Offset at(Offset p) => inner.topLeft + p;
    final path = Path();
    for (final l in OverlayGeometry.lines(guide.kind, guide.params, frame)) {
      path
        ..moveTo(at(l.a).dx, at(l.a).dy)
        ..lineTo(at(l.b).dx, at(l.b).dy);
    }
    if (guide.kind == 'golden_spiral') {
      final sp = OverlayGeometry.spiral(guide.params, frame);
      for (final l in sp.divisions) {
        path
          ..moveTo(at(l.a).dx, at(l.a).dy)
          ..lineTo(at(l.b).dx, at(l.b).dy);
      }
      if (sp.polyline.isNotEmpty) {
        path.moveTo(at(sp.polyline.first).dx, at(sp.polyline.first).dy);
        for (final q in sp.polyline.skip(1)) {
          path.lineTo(at(q).dx, at(q).dy);
        }
      }
    }
    canvas.drawPath(path, line);
    for (final h in OverlayGeometry.handles(guide.kind, guide.params)) {
      canvas.drawCircle(
        at(Offset(h.dx * frame.width, h.dy * frame.height)),
        2.2,
        Paint()..color = color,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ThumbPainter old) => old.guide != guide;
}
