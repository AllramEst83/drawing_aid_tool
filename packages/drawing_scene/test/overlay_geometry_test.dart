import 'dart:math' as math;

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

const frame = Size(400, 300);

Matcher near(Offset o) =>
    predicate<Offset>((p) => (p - o).distance < 1e-6, 'is near $o');

void main() {
  group('lines golden values (400 x 300)', () {
    test('thirds', () {
      final l = OverlayGeometry.lines('thirds', {}, frame);
      expect(l.length, 4);
      expect(l[0].a.dx, closeTo(400 / 3, 1e-9));
      expect(l[0].b.dy, 300);
      expect(l[1].a.dx, closeTo(800 / 3, 1e-9));
      expect(l[2].a.dy, closeTo(100, 1e-9));
      expect(l[3].a.dy, closeTo(200, 1e-9));
    });

    test('golden grid at 0.382 and 0.618', () {
      final l = OverlayGeometry.lines('golden_grid', {}, frame);
      expect(l[0].a.dx, closeTo(152.786, 1e-3));
      expect(l[1].a.dx, closeTo(247.214, 1e-3));
      expect(l[2].a.dy, closeTo(114.590, 1e-3));
      expect(l[3].a.dy, closeTo(185.410, 1e-3));
    });

    test('centre cross and lines', () {
      expect(OverlayGeometry.lines('centre', {'style': 'cross'}, frame), [
        const GuideLine(Offset(200, 0), Offset(200, 300)),
        const GuideLine(Offset(0, 150), Offset(400, 150)),
      ]);
      expect(
        OverlayGeometry.lines('centre', {'style': 'lines'}, frame).length,
        4,
      );
    });

    test('diagonals modes', () {
      int n(String mode) =>
          OverlayGeometry.lines('diagonals', {'mode': mode}, frame).length;
      expect(n('baroque'), 1);
      expect(n('sinister'), 1);
      expect(n('both'), 2);
      expect(n('reciprocal'), 6);
      expect(
        OverlayGeometry.lines('diagonals', {'mode': 'baroque'}, frame).single,
        const GuideLine(Offset(0, 0), Offset(400, 300)),
      );
    });

    test('reciprocal perpendiculars are perpendicular and start at corners', () {
      final l = OverlayGeometry.lines('diagonals', {
        'mode': 'reciprocal',
      }, frame);
      final diagA = const Offset(400, 300);
      final diagB = const Offset(-400, 300);
      final perps = l.skip(2).toList();
      final corners = {
        const Offset(400, 0),
        const Offset(0, 300),
        const Offset(0, 0),
        const Offset(400, 300),
      };
      for (var i = 0; i < 4; i++) {
        final d = perps[i].b - perps[i].a;
        final diag = i < 2 ? diagA : diagB;
        expect(d.dx * diag.dx + d.dy * diag.dy, closeTo(0, 1e-6));
        expect(corners.contains(perps[i].a), isTrue);
      }
      // Foot of the perpendicular from the top right corner onto the diagonal.
      expect(perps[0].b.dx, closeTo(256, 1e-9));
      expect(perps[0].b.dy, closeTo(192, 1e-9));
    });

    test('grid 4 x 4 has three lines each way, optional diagonals', () {
      final l = OverlayGeometry.lines('grid', {'cols': 4, 'rows': 4}, frame);
      expect(l.length, 6);
      expect(l.first.a, const Offset(100, 0));
      expect(
        OverlayGeometry.lines('grid', {
          'cols': 4,
          'rows': 4,
          'diagonals': true,
        }, frame).length,
        8,
      );
    });

    test('custom lines scale to the frame', () {
      final l = OverlayGeometry.lines('custom_lines', {
        'lines': [
          {'x1': 0.0, 'y1': 0.5, 'x2': 1.0, 'y2': 1.5},
        ],
      }, frame);
      expect(l.single, const GuideLine(Offset(0, 150), Offset(400, 450)));
    });
  });

  group('paper grid', () {
    test('A3 landscape 4 x 4: window and cell size', () {
      final p = {
        'cols': 4,
        'rows': 4,
        'paper': {'size': 'A3', 'orientation': 'landscape'},
      };
      final w = OverlayGeometry.paperWindow(p, frame)!;
      expect(w.width, 400);
      expect(w.height, closeTo(400 * 297 / 420, 1e-9));
      expect(w.center, near(const Offset(200, 150)));
      final c = OverlayGeometry.paperCells(p)!;
      expect(c.widthMm, 105);
      expect(c.heightMm, closeTo(74.25, 1e-9));
      // Window outline plus three lines each way.
      expect(OverlayGeometry.lines('grid', p, frame).length, 4 + 6);
    });

    test('portrait paper in a landscape frame is limited by the height', () {
      final p = {
        'cols': 2,
        'rows': 2,
        'paper': {'size': 'A4', 'orientation': 'portrait'},
      };
      final w = OverlayGeometry.paperWindow(p, frame)!;
      expect(w.height, 300);
      expect(w.width, closeTo(300 * 210 / 297, 1e-9));
      expect(w.left, closeTo((400 - w.width) / 2, 1e-9));
    });

    test('no paper, no window', () {
      expect(OverlayGeometry.paperWindow({'cols': 3}, frame), isNull);
      expect(OverlayGeometry.paperCells({'cols': 3}), isNull);
    });
  });

  test('cell labels: letters for columns, numbers for rows', () {
    final l = OverlayGeometry.cellLabels({
      'cols': 4,
      'rows': 4,
      'labels': true,
    }, frame);
    expect(l.length, 16);
    expect(l.first.text, 'A1');
    expect(l.first.centre, const Offset(50, 37.5));
    expect(l[3].text, 'D1');
    expect(l.last.text, 'D4');
    expect(OverlayGeometry.cellLabels({'cols': 4, 'rows': 4}, frame), isEmpty);
  });

  group('golden spiral', () {
    test('rectangle is golden and anchored at the corner', () {
      for (final corner in ['tl', 'tr', 'bl', 'br']) {
        final s = OverlayGeometry.spiral({'corner': corner, 'rot': 0}, frame);
        expect(
          s.rect.width / s.rect.height,
          closeTo(kPhi, 1e-9),
          reason: corner,
        );
        expect(s.rect.width, closeTo(400, 1e-9));
        expect(s.rect.left, 0);
        final top = corner.startsWith('t');
        expect(
          top ? s.rect.top : s.rect.bottom,
          top ? 0 : closeTo(300, 1e-9),
          reason: corner,
        );
      }
    });

    test('rot 1 turns the rectangle to portrait, still anchored', () {
      final s = OverlayGeometry.spiral({'corner': 'br', 'rot': 1}, frame);
      expect(s.rect.height / s.rect.width, closeTo(kPhi, 1e-9));
      expect(s.rect.height, closeTo(300, 1e-9));
      expect(s.rect.right, closeTo(400, 1e-9));
      expect(s.rect.bottom, closeTo(300, 1e-9));
    });

    test('canonical spiral passes through the square corners', () {
      final s = OverlayGeometry.spiral(
        {},
        const Size(1618.0339887498949, 1000),
      );
      expect(s.polyline.first, near(const Offset(0, 1000)));
      // End of the first arc: top right of the first square.
      expect(s.polyline[16], near(const Offset(1000, 0)));
      // End of the second arc: (phi, 0.618).
      expect(s.polyline[32].dx, closeTo(1618.034, 1e-3));
      expect(s.polyline[32].dy, closeTo(618.034, 1e-3));
      expect(s.divisions.length, 8);
      expect(
        s.divisions.first,
        near2(const Offset(1000, 0), const Offset(1000, 1000)),
      );
    });

    test('the polyline is continuous and stays inside its rectangle', () {
      for (var rot = 0; rot < 4; rot++) {
        final s = OverlayGeometry.spiral({'corner': 'tr', 'rot': rot}, frame);
        for (var i = 1; i < s.polyline.length; i++) {
          expect((s.polyline[i] - s.polyline[i - 1]).distance, lessThan(120));
        }
        for (final p in s.polyline) {
          expect(s.rect.inflate(1e-6).contains(p), isTrue);
        }
      }
    });
  });

  group('image-space lines follow the view', () {
    const views = [
      ViewState(),
      ViewState(scale: 2, cx: 0.3, cy: 0.6),
      ViewState(scale: 1.5, rot: 90, flipH: true),
      ViewState(scale: 0.7, cx: 0.4, cy: 0.5, rot: 33, flipV: true),
    ];
    const screen = Size(1920, 1080);

    test('matrix and imageToScreen agree on every line end', () {
      final lines = OverlayGeometry.lines('thirds', {}, frame);
      for (final v in views) {
        final m = viewMatrix(v, frame, screen);
        for (final l in lines) {
          for (final p in [l.a, l.b]) {
            final viaMatrix = MatrixUtils.transformPoint(m, p);
            final viaFn = imageToScreen(
              v,
              frame,
              screen,
              Offset(p.dx / frame.width, p.dy / frame.height),
            );
            expect((viaMatrix - viaFn).distance, lessThan(1e-6));
          }
        }
      }
    });

    test('golden: thirds at scale 2 centred on the image', () {
      // fit = min(1920/400, 1080/300) = 3.6; scale 2 gives 7.2 px per pixel.
      final m = viewMatrix(const ViewState(scale: 2), frame, screen);
      final l = OverlayGeometry.lines('thirds', {}, frame).first;
      final a = MatrixUtils.transformPoint(m, l.a);
      expect(a.dx, closeTo(960 + (400 / 3 - 200) * 7.2, 1e-6));
      expect(a.dy, closeTo(540 - 150 * 7.2, 1e-6));
    });

    test('a quarter turn moves the vertical thirds to horizontals', () {
      final m = viewMatrix(const ViewState(rot: 90), frame, screen);
      final l = OverlayGeometry.lines('thirds', {}, frame).first;
      final a = MatrixUtils.transformPoint(m, l.a);
      final b = MatrixUtils.transformPoint(m, l.b);
      expect((a.dy - b.dy).abs(), lessThan(1e-6));
      expect((a.dx - b.dx).abs(), greaterThan(100));
      expect(math.max(a.dx, b.dx), lessThanOrEqualTo(1920));
    });
  });

  group('validate', () {
    Map<String, dynamic> ok(String kind, Map<String, dynamic> p) =>
        OverlayGeometry.validate(kind, p);
    void bad(String kind, Map<String, dynamic> p) =>
        expect(() => OverlayGeometry.validate(kind, p), throwsFormatException);

    test('accepts good params and cleans them', () {
      final r = ok('grid', {
        'cols': 4,
        'rows': 4.0,
        'color': '#ff0000',
        'opacity': 0.5,
        'width': 3,
        'halo': false,
        'junk': 1,
        'paper': {'size': 'A3', 'orientation': 'landscape', 'x': 1},
      });
      expect(r, {
        'cols': 4,
        'rows': 4,
        'color': '#FF0000',
        'opacity': 0.5,
        'width': 3.0,
        'halo': false,
        'paper': {'size': 'A3', 'orientation': 'landscape'},
      });
    });

    test('rejects bad values', () {
      bad('grid', {'cols': 0});
      bad('grid', {'rows': 21});
      bad('grid', {'cols': 2.5});
      bad('grid', {'opacity': 5});
      bad('grid', {'opacity': 0.05});
      bad('grid', {'width': 9});
      bad('grid', {'color': 'red'});
      bad('grid', {'color': '#12345'});
      bad('grid', {'halo': 'yes'});
      bad('grid', {
        'paper': {'size': 'A0', 'orientation': 'portrait'},
      });
      bad('grid', {
        'paper': {'size': 'A4', 'orientation': 'diagonal'},
      });
      bad('thirds2', {});
      bad('centre', {'style': 'x'});
      bad('diagonals', {'mode': 'x'});
      bad('golden_spiral', {'corner': 'cc'});
      bad('golden_spiral', {'rot': 4});
      bad('custom_lines', {'lines': 'x'});
      bad('custom_lines', {
        'lines': [
          {'x1': 0, 'y1': 0, 'x2': 3, 'y2': 0},
        ],
      });
      bad('custom_lines', {
        'lines': [
          {'x1': 0, 'y1': 0, 'x2': double.nan, 'y2': 0},
        ],
      });
      bad('custom_lines', {
        'lines': [
          for (var i = 0; i < 21; i++) {'x1': 0, 'y1': 0, 'x2': 1, 'y2': 1},
        ],
      });
    });

    test('20 custom lines are fine', () {
      ok('custom_lines', {
        'lines': [
          for (var i = 0; i < 20; i++) {'x1': 0, 'y1': 0, 'x2': 1, 'y2': 1},
        ],
      });
    });
  });
}

Matcher near2(Offset a, Offset b) => predicate<GuideLine>(
  (l) => (l.a - a).distance < 1e-6 && (l.b - b).distance < 1e-6,
  'is the line $a -> $b',
);
