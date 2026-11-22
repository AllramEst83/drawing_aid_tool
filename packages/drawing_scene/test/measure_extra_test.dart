import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> pt(double x, double y) => {'x': x, 'y': y};

Future<void> pump(
  WidgetTester t,
  Scene scene,
  ValueListenable<ViewState> view,
) => t.pumpWidget(
  Directionality(
    textDirection: TextDirection.ltr,
    child: SceneCanvas(
      scene: scene,
      view: view,
      imageSize: const Size(400, 300),
      registry: defaultOverlayRegistry(),
    ),
  ),
);

RenderBox overlayBox(WidgetTester t) => t.renderObject<RenderBox>(
  find
      .descendant(
        of: find.byType(SceneCanvas),
        matching: find.byType(CustomPaint),
      )
      .last,
);

/// A matcher for exactly [n] paragraphs.
void expectParagraphs(WidgetTester t, int n) {
  dynamic chain(int k) {
    dynamic m = paints;
    for (var i = 0; i < k; i++) {
      m = m..paragraph();
    }
    return m;
  }

  if (n > 0) expect(overlayBox(t), chain(n));
  expect(overlayBox(t), isNot(chain(n + 1)));
}

void main() {
  group('pins alias', () {
    test('points is normalized to pins; pins wins when both', () {
      final v = OverlayGeometry.validate('pins', {
        'points': [pt(0.1, 0.1)],
      });
      expect(v.containsKey('points'), isFalse);
      expect((v['pins'] as List).length, 1);
      final both = OverlayGeometry.validate('pins', {
        'points': [pt(0.1, 0.1)],
        'pins': [pt(0.2, 0.2), pt(0.3, 0.3)],
      });
      expect((both['pins'] as List).length, 2);
      expect(OverlayGeometry.normalize('angle', {'points': []}), {
        'points': [],
      });
    });

    test('merging an alias update over stored pins replaces them', () {
      final stored = {
        'pins': [pt(0.5, 0.5)],
      };
      final merged = OverlayGeometry.validate('pins', {
        ...stored,
        ...OverlayGeometry.normalize('pins', {
          'points': [pt(0.1, 0.1), pt(0.2, 0.2)],
        }),
      });
      expect((merged['pins'] as List).length, 2);
    });
  });

  group('ruler delete shifts the unit', () {
    Map<String, dynamic> three(int unit) => {
      'segments': [
        for (var i = 0; i < 3; i++)
          {'x1': 0.0, 'y1': 0.0, 'x2': 0.1 * (i + 1), 'y2': 0.0},
      ],
      'unit': unit,
    };
    test('before the unit', () {
      expect(OverlayGeometry.deleteHandle('ruler', three(2), 0)!['unit'], 1);
      expect(OverlayGeometry.deleteHandle('ruler', three(1), 1)!['unit'], 0);
    });
    test('after the unit keeps it; the unit itself falls back to 0', () {
      expect(OverlayGeometry.deleteHandle('ruler', three(0), 4)!['unit'], 0);
      expect(OverlayGeometry.deleteHandle('ruler', three(1), 3)!['unit'], 0);
      expect(OverlayGeometry.deleteHandle('ruler', three(1), 5)!['unit'], 1);
    });
  });

  test(
    'the angle reading is the same whatever the view, in a cropped frame',
    () {
      final p = {
        'points': [pt(1, 0), pt(0, 0), pt(1, 1)],
      };
      final frame = croppedSize(
        const Size(400, 400),
        const Crop(x: 0.25, y: 0.25, w: 0.5, h: 0.25),
      );
      expect(frame, const Size(200, 100));
      // (200, 0) against (200, 100): atan(0.5).
      expect(OverlayGeometry.angleLabel(p, frame), '26.6°');
      expect(OverlayGeometry.angleLabel(p, frame), '26.6°');
    },
  );

  group('paragraph counts', () {
    final cases = <String, (Map<String, dynamic>, int)>{
      'angle': (
        {
          'points': [pt(0.4, 0.3), pt(0.4, 0.7), pt(0.7, 0.7)],
        },
        1,
      ),
      'plumb': ({'orientation': 'vertical', 'pos': 0.25}, 1),
      'ruler': (
        {
          'segments': [
            {'x1': 0.1, 'y1': 0.1, 'x2': 0.3, 'y2': 0.1},
            {'x1': 0.1, 'y1': 0.2, 'x2': 0.6, 'y2': 0.2},
          ],
          'unit': 0,
        },
        4,
      ),
      'pins': (
        {
          'pins': [pt(0.2, 0.2), pt(0.6, 0.5), pt(0.7, 0.7)],
        },
        3,
      ),
    };
    for (final e in cases.entries) {
      for (final space in OverlaySpace.values) {
        testWidgets('${e.key} in ${space.name} space', (t) async {
          final view = ValueNotifier(const ViewState(scale: 1.3, rot: 90));
          addTearDown(view.dispose);
          await pump(
            t,
            Scene(
              overlays: [
                OverlaySpec(
                  id: 'm',
                  kind: e.key,
                  space: space,
                  params: e.value.$1,
                ),
              ],
            ),
            view,
          );
          expect(t.takeException(), isNull);
          expectParagraphs(t, e.value.$2);
        });
      }
    }

    testWidgets('a degenerate angle draws the "-" readout only', (t) async {
      final view = ValueNotifier(ViewState.fit);
      addTearDown(view.dispose);
      await pump(
        t,
        Scene(
          overlays: [
            OverlaySpec(
              id: 'm',
              kind: 'angle',
              params: {
                'points': [pt(0.5, 0.5), pt(0.5, 0.5), pt(0.8, 0.5)],
              },
            ),
          ],
        ),
        view,
      );
      expectParagraphs(t, 1);
      expect(OverlayGeometry.plumbLabel({'orientation': 'vertical'}), 'Plumb');
      expect(
        OverlayGeometry.plumbLabel({'orientation': 'horizontal'}),
        'Level',
      );
    });
  });
}
