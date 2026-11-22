import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> pt(double x, double y) => {'x': x, 'y': y};

void main() {
  const square = Size(400, 400);
  const wide = Size(400, 300);

  group('angle', () {
    test('right angle is 90.0 on any frame', () {
      final corner = {
        'points': [pt(0.4, 0.3), pt(0.4, 0.7), pt(0.7, 0.7)],
      };
      for (final f in [square, wide, const Size(100, 900)]) {
        expect(OverlayGeometry.angleDegrees(corner, f), 90.0);
        expect(OverlayGeometry.angleLabel(corner, f), '90.0°');
      }
    });

    test('is computed in pixel space, not normalized space', () {
      // Vertex (0,0); arms to (1,0) and (1,1): 45 degrees only on a square.
      final p = {
        'points': [pt(1, 0), pt(0, 0), pt(1, 1)],
      };
      expect(OverlayGeometry.angleDegrees(p, square), 45.0);
      // On 400 x 300 the second arm is (400, 300): atan(0.75) = 36.9.
      expect(OverlayGeometry.angleDegrees(p, wide), 36.9);
    });

    test('horizontal mode reads 0 to 90', () {
      final p = {
        'mode': 'horizontal',
        'points': [pt(0.25, 0.75), pt(0.5, 0.5)],
      };
      expect(OverlayGeometry.angleDegrees(p, square), 45.0);
      final flipped = {
        'mode': 'horizontal',
        'points': [pt(0.5, 0.5), pt(0.25, 0.75)],
      };
      expect(OverlayGeometry.angleDegrees(flipped, square), 45.0);
      final vertical = {
        'mode': 'horizontal',
        'points': [pt(0.5, 0.2), pt(0.5, 0.8)],
      };
      expect(OverlayGeometry.angleDegrees(vertical, square), 90.0);
    });

    test('an obtuse angle is up to 180', () {
      final p = {
        'points': [pt(0, 0.5), pt(0.5, 0.5), pt(1, 0.5)],
      };
      expect(OverlayGeometry.angleDegrees(p, wide), 180.0);
    });

    test('degenerate arm reads "-" and draws nothing for that arm', () {
      final p = {
        'points': [pt(0.5, 0.5), pt(0.5, 0.5), pt(0.8, 0.5)],
      };
      expect(OverlayGeometry.angleDegrees(p, square), isNull);
      expect(OverlayGeometry.angleLabel(p, square), '-');
      expect(OverlayGeometry.lines('angle', p, square).length, 1);
    });

    test('lines are the two arms', () {
      final p = {
        'points': [pt(0.4, 0.3), pt(0.4, 0.7), pt(0.7, 0.7)],
      };
      final l = OverlayGeometry.lines('angle', p, square);
      expect(l.length, 2);
      expect(l[0].a, const Offset(160, 280));
      expect(l[0].b, const Offset(160, 120));
      expect(l[1].b, const Offset(280, 280));
    });

    test('malformed params do not throw', () {
      expect(OverlayGeometry.angleLabel({}, square), '-');
      expect(OverlayGeometry.angleLabel({'points': 'x'}, square), '-');
      expect(
        OverlayGeometry.angleLabel({
          'points': [pt(0, 0), 3, null],
        }, square),
        '-',
      );
      expect(OverlayGeometry.lines('angle', {}, square), isEmpty);
    });
  });

  group('plumb', () {
    test('vertical at 0.25 is a full-height line', () {
      final l = OverlayGeometry.plumbLine({
        'orientation': 'vertical',
        'pos': 0.25,
      }, wide)!;
      expect(l.a, const Offset(100, 0));
      expect(l.b, const Offset(100, 300));
      expect(OverlayGeometry.plumbLabel({'orientation': 'vertical'}), 'Plumb');
    });

    test('horizontal is a full-width level line', () {
      final l = OverlayGeometry.plumbLine({
        'orientation': 'horizontal',
        'pos': 0.5,
      }, wide)!;
      expect(l.a, const Offset(0, 150));
      expect(l.b, const Offset(400, 150));
      expect(
        OverlayGeometry.plumbLabel({'orientation': 'horizontal'}),
        'Level',
      );
    });

    test('malformed gives no line', () {
      expect(OverlayGeometry.plumbLine({}, wide), isNull);
      expect(
        OverlayGeometry.plumbLine({'orientation': 'x', 'pos': 0.5}, wide),
        isNull,
      );
    });
  });

  group('ruler', () {
    Map<String, dynamic> seg(double x1, double y1, double x2, double y2) => {
      'x1': x1,
      'y1': y1,
      'x2': x2,
      'y2': y2,
    };

    test('lengths 100, 240 and 50 px read 1.00, 2.40x and 0.50x', () {
      const f = Size(1000, 1000);
      final p = {
        'segments': [
          seg(0, 0, 0.1, 0),
          seg(0, 0.1, 0, 0.34),
          seg(0.5, 0.5, 0.55, 0.5),
        ],
        'unit': 0,
      };
      final r = OverlayGeometry.rulerRatios(p, f);
      expect(r[0], closeTo(1, 1e-9));
      expect(r[1], closeTo(2.4, 1e-9));
      expect(r[2], closeTo(0.5, 1e-9));
      expect(OverlayGeometry.rulerLabels(p, f), ['1.00', '2.40×', '0.50×']);
    });

    test('ratios are measured in pixels on a non-square frame', () {
      final p = {
        'segments': [seg(0, 0, 0.5, 0), seg(0, 0, 0, 0.5)],
        'unit': 0,
      };
      // 200 px against 150 px.
      expect(OverlayGeometry.rulerRatios(p, wide)[1], closeTo(0.75, 1e-9));
    });

    test('unit out of range falls back to 0', () {
      final p = {
        'segments': [seg(0, 0, 0.1, 0), seg(0, 0, 0.2, 0)],
        'unit': 9,
      };
      expect(OverlayGeometry.rulerUnit(p, 2), 0);
      expect(OverlayGeometry.rulerLabels(p, square), ['1.00', '2.00×']);
    });

    test('another unit segment', () {
      final p = {
        'segments': [seg(0, 0, 0.1, 0), seg(0, 0, 0.2, 0)],
        'unit': 1,
      };
      expect(OverlayGeometry.rulerLabels(p, square), ['0.50×', '1.00']);
    });

    test('a zero-length unit shows "-" for all', () {
      final p = {
        'segments': [seg(0.2, 0.2, 0.2, 0.2), seg(0, 0, 0.2, 0)],
        'unit': 0,
      };
      expect(OverlayGeometry.rulerLabels(p, square), ['-', '-']);
      expect(OverlayGeometry.rulerRatios(p, square), [null, null]);
    });

    test('malformed segments are skipped without throwing', () {
      expect(OverlayGeometry.rulerLabels({}, square), isEmpty);
      final p = {
        'segments': [
          {'x1': 'a'},
          seg(0, 0, 0.1, 0),
        ],
      };
      expect(OverlayGeometry.rulerLabels(p, square), ['1.00']);
    });
  });

  group('pins', () {
    test('points in pixels, in order', () {
      final p = {
        'pins': [pt(0.1, 0.2), pt(0.5, 0.5)],
      };
      expect(OverlayGeometry.pins(p, wide), [
        const Offset(40, 60),
        const Offset(200, 150),
      ]);
      expect(OverlayGeometry.pins({}, wide), isEmpty);
    });

    test('deleting the second renumbers 1 to 4', () {
      final p = {
        'pins': [for (var i = 0; i < 5; i++) pt(i / 10, 0.5)],
      };
      final after = OverlayGeometry.deleteHandle('pins', p, 1)!;
      expect((after['pins'] as List).length, 4);
      expect(OverlayGeometry.pins(after, square).length, 4);
      expect((after['pins'] as List)[1], pt(0.2, 0.5));
    });
  });

  group('validate', () {
    void bad(String kind, Map<String, dynamic> p) => expect(
      () => OverlayGeometry.validate(kind, p),
      throwsFormatException,
      reason: '$kind $p',
    );

    test('angle', () {
      final ok = OverlayGeometry.validate('angle', {
        'points': [pt(0, 0), pt(1, 0), pt(1, 1)],
        'color': '#ff0000',
      });
      expect(ok['color'], '#FF0000');
      expect((ok['points'] as List).length, 3);
      bad('angle', {});
      bad('angle', {
        'points': [pt(0, 0), pt(1, 0)],
      });
      bad('angle', {
        'mode': 'horizontal',
        'points': [pt(0, 0), pt(1, 0), pt(1, 1)],
      });
      bad('angle', {
        'points': [pt(0, 0), pt(1, 0), pt(double.nan, 1)],
      });
      bad('angle', {
        'points': [pt(0, 0), pt(1, 0), pt(3, 1)],
      });
      bad('angle', {
        'points': [
          pt(0, 0),
          pt(1, 0),
          {'x': 1},
        ],
      });
      OverlayGeometry.validate('angle', {
        'mode': 'horizontal',
        'points': [pt(0, 0), pt(1, 1)],
      });
    });

    test('plumb', () {
      final ok = OverlayGeometry.validate('plumb', {
        'orientation': 'vertical',
        'pos': 0.25,
      });
      expect(ok['pos'], 0.25);
      bad('plumb', {'orientation': 'vertical'});
      bad('plumb', {'orientation': 'diagonal', 'pos': 0.5});
      bad('plumb', {'orientation': 'vertical', 'pos': 1.5});
      bad('plumb', {'orientation': 'vertical', 'pos': -0.1});
      bad('plumb', {'orientation': 'vertical', 'pos': double.nan});
    });

    test('ruler: 6 segments fit, 7 do not, unit must be in range', () {
      List<Map<String, double>> segs(int n) => [
        for (var i = 0; i < n; i++) {'x1': 0, 'y1': 0, 'x2': 1, 'y2': 1},
      ];
      OverlayGeometry.validate('ruler', {'segments': segs(6), 'unit': 5});
      OverlayGeometry.validate('ruler', {'segments': <Object>[]});
      bad('ruler', {'segments': segs(7), 'unit': 0});
      bad('ruler', {'segments': segs(2), 'unit': 2});
      bad('ruler', {'segments': segs(2), 'unit': -1});
      bad('ruler', {'segments': segs(2), 'unit': 0.5});
      bad('ruler', {'unit': 0});
      bad('ruler', {
        'segments': [
          {'x1': 0, 'y1': 0, 'x2': 1},
        ],
      });
    });

    test('pins: 20 fit, 21 do not', () {
      List<Map<String, double>> pins(int n) => [
        for (var i = 0; i < n; i++) pt(0.5, 0.5).cast<String, double>(),
      ];
      OverlayGeometry.validate('pins', {'pins': pins(20)});
      bad('pins', {'pins': pins(21)});
      bad('pins', {});
      bad('pins', {'pins': 'x'});
    });

    test('defaults validate and are usable at once', () {
      for (final k in kMeasureKinds) {
        final d = OverlayGeometry.defaults(k, const {});
        OverlayGeometry.validate(k, d);
      }
      final angle = OverlayGeometry.defaults('angle', const {});
      expect(OverlayGeometry.angleDegrees(angle, wide), 90.0);
      OverlayGeometry.validate(
        'angle',
        OverlayGeometry.defaults('angle', {'mode': 'horizontal'})
          ..['mode'] = 'horizontal',
      );
    });
  });

  group('handles', () {
    test('move and delete', () {
      final p = {
        'segments': [
          {'x1': 0.1, 'y1': 0.1, 'x2': 0.2, 'y2': 0.2},
          {'x1': 0.3, 'y1': 0.3, 'x2': 0.4, 'y2': 0.4},
        ],
        'unit': 1,
      };
      expect(OverlayGeometry.handles('ruler', p).length, 4);
      final moved = OverlayGeometry.moveHandle(
        'ruler',
        p,
        3,
        const Offset(0.9, 0.8),
      )!;
      expect((moved['segments'] as List)[1]['x2'], 0.9);
      expect((p['segments'] as List)[1]['x2'], 0.4, reason: 'input intact');
      final del = OverlayGeometry.deleteHandle('ruler', p, 0)!;
      expect((del['segments'] as List).length, 1);
      expect(del['unit'], 0);
      expect(OverlayGeometry.deleteHandle('angle', p, 0), isNull);
    });

    test('plumb handle moves its position', () {
      final p = {'orientation': 'horizontal', 'pos': 0.5};
      expect(OverlayGeometry.handles('plumb', p), [const Offset(0.5, 0.5)]);
      final m = OverlayGeometry.moveHandle(
        'plumb',
        p,
        0,
        const Offset(0.1, 2),
      )!;
      expect(m['pos'], 1.0);
    });
  });
}
