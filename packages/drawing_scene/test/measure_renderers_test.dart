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

Scene sceneOf(String kind, Map<String, dynamic> params) => Scene(
  overlays: [OverlaySpec(id: 'm', kind: kind, params: params)],
);

void main() {
  final cases = <String, Map<String, dynamic>>{
    'angle': {
      'points': [pt(0.4, 0.3), pt(0.4, 0.7), pt(0.7, 0.7)],
    },
    'plumb': {'orientation': 'vertical', 'pos': 0.25},
    'ruler': {
      'segments': [
        {'x1': 0.1, 'y1': 0.1, 'x2': 0.3, 'y2': 0.1},
        {'x1': 0.1, 'y1': 0.2, 'x2': 0.6, 'y2': 0.2},
      ],
      'unit': 0,
    },
    'pins': {
      'pins': [pt(0.2, 0.2), pt(0.6, 0.5)],
    },
  };

  for (final e in cases.entries) {
    testWidgets('${e.key} draws a readout under every transform', (t) async {
      for (final v in const [
        ViewState.fit,
        ViewState(scale: 1.6, rot: 33, flipH: true),
        ViewState(rot: 90, flipV: true),
      ]) {
        final view = ValueNotifier(v);
        addTearDown(view.dispose);
        await pump(t, sceneOf(e.key, e.value), view);
        expect(t.takeException(), isNull);
        expect(overlayBox(t), paints..paragraph());
      }
    });
  }

  testWidgets('degenerate and malformed params do not throw', (t) async {
    final view = ValueNotifier(ViewState.fit);
    addTearDown(view.dispose);
    final bad = <Scene>[
      sceneOf('angle', {
        'points': [pt(0.5, 0.5), pt(0.5, 0.5), pt(0.5, 0.5)],
      }),
      sceneOf('angle', {'points': 'x'}),
      sceneOf('angle', {}),
      sceneOf('plumb', {'orientation': 3, 'pos': 'a'}),
      sceneOf('ruler', {
        'segments': [
          {'x1': 0.1, 'y1': 0.1, 'x2': 0.1, 'y2': 0.1},
          {'x1': 'q'},
          7,
        ],
        'unit': 99,
      }),
      sceneOf('ruler', {'segments': null}),
      sceneOf('pins', {
        'pins': [pt(double.nan, 0), 'x', null],
      }),
      sceneOf('pins', {}),
    ];
    for (final s in bad) {
      await pump(t, s, view);
      expect(t.takeException(), isNull);
    }
  });

  testWidgets('the angle readout is drawn on the phone-sized preview too', (
    t,
  ) async {
    final view = ValueNotifier(ViewState.fit);
    addTearDown(view.dispose);
    await t.binding.setSurfaceSize(const Size(200, 120));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await pump(t, sceneOf('angle', cases['angle']!), view);
    expect(t.takeException(), isNull);
    expect(overlayBox(t), paints..paragraph());
  });
}
