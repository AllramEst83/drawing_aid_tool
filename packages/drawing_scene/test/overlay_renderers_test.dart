import 'package:flutter/foundation.dart';

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

int parentBuilds = 0;

class _SpyRenderer extends OverlayRenderer {
  _SpyRenderer(this.inner);
  final OverlayRenderer inner;
  int paints = 0;
  OverlayRenderContext? last;

  @override
  void paint(OverlayRenderContext context, OverlaySpec spec) {
    paints++;
    last = context;
    inner.paint(context, spec);
  }
}

Future<void> pump(
  WidgetTester t, {
  required Scene scene,
  required ValueNotifier<ViewState> view,
  OverlayRendererRegistry? registry,
  ValueListenable<List<OverlaySpec>>? live,
}) => t.pumpWidget(
  Directionality(
    textDirection: TextDirection.ltr,
    child: Builder(
      builder: (context) {
        parentBuilds++;
        return SceneCanvas(
          scene: scene,
          view: view,
          imageSize: const Size(400, 300),
          registry: registry ?? defaultOverlayRegistry(),
          liveOverlays: live,
        );
      },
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

double f32(double v) => (Float32List(1)..[0] = v)[0];

void main() {
  setUp(() => parentBuilds = 0);

  test('the default registry has one renderer per guide kind', () {
    final r = defaultOverlayRegistry();
    expect(r.kinds.toSet(), kGuideKinds.toSet());
  });

  testWidgets('every kind paints without error, in both spaces', (t) async {
    final view = ValueNotifier(const ViewState(scale: 1.4, rot: 20));
    addTearDown(view.dispose);
    for (final space in OverlaySpace.values) {
      final scene = Scene(
        overlays: [
          for (final k in kGuideKinds)
            OverlaySpec(
              id: 'o_$k',
              kind: k,
              space: space,
              params: switch (k) {
                'grid' => {
                  'cols': 4,
                  'rows': 4,
                  'labels': true,
                  'diagonals': true,
                  'paper': {'size': 'A3', 'orientation': 'landscape'},
                },
                'custom_lines' => {
                  'lines': [
                    {'x1': 0.1, 'y1': 0.2, 'x2': 0.9, 'y2': 0.8},
                  ],
                },
                'diagonals' => {'mode': 'reciprocal'},
                _ => const {},
              },
            ),
        ],
      );
      await pump(t, scene: scene, view: view);
      expect(t.takeException(), isNull);
    }
  });

  testWidgets('halo draws a dark outline under the line', (t) async {
    final view = ValueNotifier(ViewState.fit);
    addTearDown(view.dispose);
    Scene scene(bool halo) => Scene(
      overlays: [
        OverlaySpec(
          id: 'a',
          kind: 'thirds',
          params: {
            'color': '#FF0000',
            'opacity': 1.0,
            'width': 4.0,
            'halo': halo,
          },
        ),
      ],
    );
    await pump(t, scene: scene(true), view: view);
    // The test surface is 800 x 600: strokes scale by 600 / 1080.
    final stroke = f32(4 * 600 / 1080);
    final haloStroke = f32(4 * 600 / 1080 + 3 * 600 / 1080);
    expect(
      overlayBox(t),
      paints
        ..path(strokeWidth: haloStroke)
        ..path(color: const Color(0xFFFF0000), strokeWidth: stroke),
    );
    await pump(t, scene: scene(false), view: view);
    expect(
      overlayBox(t),
      paints..path(color: const Color(0xFFFF0000), strokeWidth: stroke),
    );
    expect(overlayBox(t), isNot(paints..path(strokeWidth: haloStroke)));
  });

  testWidgets('hidden guides are not drawn; the overlays are kept', (t) async {
    final view = ValueNotifier(ViewState.fit);
    addTearDown(view.dispose);
    final spy = _SpyRenderer(GuideRenderer('thirds'));
    final reg = OverlayRendererRegistry({'thirds': spy});
    const o = OverlaySpec(id: 'a', kind: 'thirds');
    await pump(
      t,
      scene: const Scene(overlays: [o]),
      view: view,
      registry: reg,
    );
    expect(spy.paints, greaterThan(0));
    final before = spy.paints;
    await pump(
      t,
      scene: const Scene(overlays: [o], guidesHidden: true),
      view: view,
      registry: reg,
    );
    expect(spy.paints, before);
  });

  testWidgets('image-space follows the view, screen-space stays', (t) async {
    final view = ValueNotifier(ViewState.fit);
    addTearDown(view.dispose);
    final spy = _SpyRenderer(GuideRenderer('thirds'));
    final reg = OverlayRendererRegistry({'thirds': spy});
    for (final space in OverlaySpace.values) {
      await pump(
        t,
        scene: Scene(
          overlays: [OverlaySpec(id: 'a', kind: 'thirds', space: space)],
        ),
        view: view,
        registry: reg,
      );
      final fitCtx = spy.last!;
      view.value = const ViewState(scale: 2, cx: 0.2);
      await t.pump();
      expect(spy.last!.view.scale, 2);
      view.value = ViewState.fit;
      await t.pump();
      expect(fitCtx.imageToScreen, isNot(equals(Matrix4.identity())));
    }
  });

  testWidgets('a live overlay change repaints only the overlay layer', (
    t,
  ) async {
    final view = ValueNotifier(ViewState.fit);
    final live = ValueNotifier<List<OverlaySpec>>([
      const OverlaySpec(id: 'a', kind: 'grid', params: {'cols': 3, 'rows': 3}),
    ]);
    addTearDown(view.dispose);
    addTearDown(live.dispose);
    final spy = _SpyRenderer(GuideRenderer('grid'));
    final reg = OverlayRendererRegistry({'grid': spy});
    await pump(
      t,
      scene: Scene(overlays: live.value),
      view: view,
      registry: reg,
      live: live,
    );
    final builds = parentBuilds;
    final before = spy.paints;
    live.value = [
      const OverlaySpec(id: 'a', kind: 'grid', params: {'cols': 5, 'rows': 3}),
    ];
    await t.pump();
    expect(spy.paints, greaterThan(before));
    expect(parentBuilds, builds, reason: 'the tree is not rebuilt');
  });

  testWidgets('only the first paper grid dims the image', (t) async {
    final view = ValueNotifier(ViewState.fit);
    addTearDown(view.dispose);
    final dims = <bool>[];
    final reg = OverlayRendererRegistry({'grid': _DimSpy(dims)});
    const paper = {
      'cols': 2,
      'rows': 2,
      'paper': {'size': 'A4', 'orientation': 'portrait'},
    };
    await pump(
      t,
      scene: const Scene(
        overlays: [
          OverlaySpec(id: 'a', kind: 'grid', params: paper),
          OverlaySpec(id: 'b', kind: 'grid', params: paper),
        ],
      ),
      view: view,
      registry: reg,
    );
    expect(dims.take(2), [true, false]);
  });

  testWidgets('a guide that throws does not hide the others', (t) async {
    final view = ValueNotifier(ViewState.fit);
    addTearDown(view.dispose);
    final good = _SpyRenderer(GuideRenderer('thirds'));
    final reg = OverlayRendererRegistry({'grid': _Throwing(), 'thirds': good});
    await pump(
      t,
      scene: const Scene(
        overlays: [
          OverlaySpec(id: 'bad', kind: 'grid'),
          OverlaySpec(id: 'ok', kind: 'thirds'),
        ],
      ),
      view: view,
      registry: reg,
    );
    expect(t.takeException(), isNotNull, reason: 'reported once');
    expect(good.paints, greaterThan(0));
    view.value = const ViewState(scale: 2);
    await t.pump();
    expect(t.takeException(), isNull, reason: 'not reported again');
  });

  testWidgets('malformed params do not stop other guides', (t) async {
    final view = ValueNotifier(ViewState.fit);
    addTearDown(view.dispose);
    final good = _SpyRenderer(GuideRenderer('thirds'));
    final reg = defaultOverlayRegistry()..register('thirds', good);
    await pump(
      t,
      scene: const Scene(
        overlays: [
          OverlaySpec(id: 'a', kind: 'grid', params: {'cols': 0, 'rows': 99}),
          OverlaySpec(
            id: 'b',
            kind: 'custom_lines',
            params: {
              'lines': [
                {'x1': 'a', 'y1': 0, 'x2': 1, 'y2': 1},
                {'x1': double.nan, 'y1': 0, 'x2': 1, 'y2': 1},
                {'x1': 0, 'y1': 0, 'x2': 1, 'y2': 1},
              ],
            },
          ),
          OverlaySpec(id: 'c', kind: 'thirds'),
        ],
      ),
      view: view,
      registry: reg,
    );
    expect(t.takeException(), isNull);
    expect(good.paints, greaterThan(0));
    expect(
      OverlayGeometry.lines('custom_lines', {
        'lines': [
          {'x1': 'a', 'y1': 0, 'x2': 1, 'y2': 1},
          {'x1': 0, 'y1': 0, 'x2': 1, 'y2': 1},
        ],
      }, const Size(10, 10)).length,
      1,
    );
    expect(OverlayGeometry.spiral({}, Size.zero).polyline, isEmpty);
  });
}

class _DimSpy extends OverlayRenderer {
  _DimSpy(this.dims);
  final List<bool> dims;
  @override
  void paint(OverlayRenderContext context, OverlaySpec spec) =>
      dims.add(context.dimPaper);
}

class _Throwing extends OverlayRenderer {
  @override
  void paint(OverlayRenderContext context, OverlaySpec spec) =>
      throw StateError('boom');
}
