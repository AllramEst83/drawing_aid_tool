import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

int imageBuilds = 0;
int parentBuilds = 0;
int paints = 0;

class _Probe extends StatelessWidget {
  const _Probe();
  @override
  Widget build(BuildContext context) {
    imageBuilds++;
    return const SizedBox.expand();
  }
}

class _CountingRenderer extends OverlayRenderer {
  const _CountingRenderer();
  @override
  void paint(OverlayRenderContext context, OverlaySpec spec) => paints++;
}

void main() {
  setUp(() {
    imageBuilds = 0;
    parentBuilds = 0;
    paints = 0;
  });

  testWidgets('a view change rebuilds only the transform layer', (
    tester,
  ) async {
    final view = ValueNotifier(ViewState.fit);
    addTearDown(view.dispose);
    final registry = OverlayRendererRegistry({
      'grid': const _CountingRenderer(),
    });
    const scene = Scene(
      overlays: [OverlaySpec(id: 'a', kind: 'grid')],
    );

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Builder(
          builder: (context) {
            parentBuilds++;
            return SceneCanvas(
              scene: scene,
              view: view,
              imageSize: const Size(400, 300),
              image: const _Probe(),
              registry: registry,
            );
          },
        ),
      ),
    );
    expect(parentBuilds, 1);
    expect(imageBuilds, 1);
    final paintsAfterFirst = paints;
    expect(paintsAfterFirst, greaterThan(0));

    Transform transform() => tester.widget<Transform>(
      find.descendant(
        of: find.byType(SceneCanvas),
        matching: find.byType(Transform),
      ),
    );
    final before = transform().transform.clone();

    view.value = const ViewState(scale: 2, cx: 0.3, cy: 0.3, rot: 90);
    await tester.pump();

    expect(parentBuilds, 1, reason: 'parent and SceneCanvas not rebuilt');
    expect(imageBuilds, 1, reason: 'image widget not rebuilt');
    expect(transform().transform, isNot(before), reason: 'transform updated');
    expect(paints, greaterThan(paintsAfterFirst), reason: 'overlays repaint');
  });

  testWidgets('empty registry renders without overlays', (tester) async {
    final view = ValueNotifier(ViewState.fit);
    addTearDown(view.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SceneCanvas(
          scene: const Scene(
            overlays: [OverlaySpec(id: 'a', kind: 'unknown')],
          ),
          view: view,
          imageSize: const Size(400, 300),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('background colour parsing and fallback', (tester) async {
    final view = ValueNotifier(ViewState.fit);
    addTearDown(view.dispose);
    for (final (hex, expected) in [
      ('#112233', const Color(0xFF112233)),
      ('#FFF', const Color(0xFF000000)),
      ('zzz', const Color(0xFF000000)),
      ('#11223344', const Color(0xFF000000)),
    ]) {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: SceneCanvas(
            scene: Scene(background: Background(color: hex)),
            view: view,
            imageSize: const Size(400, 300),
          ),
        ),
      );
      final box = tester.widget<ColoredBox>(
        find
            .descendant(
              of: find.byType(SceneCanvas),
              matching: find.byType(ColoredBox),
            )
            .first,
      );
      expect(box.color, expected, reason: hex);
    }
  });

  testWidgets('transform and overlay context use viewMatrix', (tester) async {
    const imageSize = Size(400, 300);
    const v = ViewState(scale: 2, cx: 0.3, cy: 0.6, rot: 90, flipH: true);
    final view = ValueNotifier(v);
    addTearDown(view.dispose);
    OverlayRenderContext? captured;
    final registry = OverlayRendererRegistry({
      'grid': _CapturingRenderer((c) => captured = c),
    });
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SceneCanvas(
          scene: const Scene(
            overlays: [OverlaySpec(id: 'a', kind: 'grid')],
          ),
          view: view,
          imageSize: imageSize,
          registry: registry,
        ),
      ),
    );
    final screen = tester.getSize(find.byType(SceneCanvas));
    final expected = viewMatrix(v, imageSize, screen);
    final t = tester.widget<Transform>(
      find.descendant(
        of: find.byType(SceneCanvas),
        matching: find.byType(Transform),
      ),
    );
    expect(t.transform, expected);
    expect(captured, isNotNull);
    expect(captured!.imageToScreen, expected);
    expect(captured!.view, view.value);
  });
  testWidgets('crop lays out only the cropped region', (tester) async {
    final view = ValueNotifier(ViewState.fit);
    addTearDown(view.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: 400,
            height: 300,
            child: SceneCanvas(
              scene: const Scene(crop: Crop(x: 0.25, y: 0.25, w: 0.5, h: 0.5)),
              view: view,
              imageSize: const Size(800, 600),
              image: const SizedBox(key: ValueKey('img')),
            ),
          ),
        ),
      ),
    );
    // Cropped image is 400x300 = the screen, so fit scale is 1: the image
    // box (800x600) sits at -200,-150 relative to the canvas.
    final canvas = tester.getTopLeft(find.byType(SceneCanvas));
    final img = tester.getTopLeft(find.byKey(const ValueKey('img')));
    expect(img - canvas, const Offset(-200, -150));
    final box = tester.getSize(find.byKey(const ValueKey('img')));
    expect(box, const Size(800, 600));
  });
}

class _CapturingRenderer extends OverlayRenderer {
  const _CapturingRenderer(this.onPaint);
  final void Function(OverlayRenderContext) onPaint;
  @override
  void paint(OverlayRenderContext context, OverlaySpec spec) =>
      onPaint(context);
}
