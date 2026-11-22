import 'dart:ui' as ui;

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// A [w] x [h] image whose left half is [left] and right half is [right].
Future<ui.Image> twoTone(Color left, Color right, {int w = 40, int h = 20}) {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(Rect.fromLTWH(0, 0, w / 2, h.toDouble()), Paint()..color = left);
  c.drawRect(
    Rect.fromLTWH(w / 2, 0, w / 2, h.toDouble()),
    Paint()..color = right,
  );
  return rec.endRecording().toImage(w, h);
}

const _boundary = ValueKey('boundary');

Widget host(Widget child, {Size size = const Size(40, 20)}) => Directionality(
  textDirection: TextDirection.ltr,
  child: Center(
    child: RepaintBoundary(
      key: _boundary,
      child: SizedBox(width: size.width, height: size.height, child: child),
    ),
  ),
);

/// RGBA of the pixel at ([x], [y]) in the painted boundary.
Future<List<int>> pixel(WidgetTester t, int x, int y) async {
  // The filtered copy renders after the frame, then the next frame shows it.
  await t.pump();
  await t.pump();
  final boundary =
      t.renderObject(find.byKey(_boundary)) as RenderRepaintBoundary;
  final image = await boundary.toImage();
  final data = (await image.toByteData())!;
  final i = (y * image.width + x) * 4;
  return [for (var k = 0; k < 4; k++) data.getUint8(i + k)];
}

Future<FilterPrograms?> noPrograms() async => null;

void main() {
  group('fallback without shaders', () {
    testWidgets('colour matrix applies, posterize and edge draw unchanged', (
      t,
    ) async {
      await t.runAsync(() async {
        final image = await twoTone(
          const Color(0xFFFF0000),
          const Color(0xFF808080),
        );
        await t.pumpWidget(
          host(
            FilteredImage(
              image: image,
              filters: const Filters(greyscale: true, posterize: 3, edge: 0.8),
              programs: noPrograms,
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await t.pump();
        final red = await pixel(t, 5, 10);
        // Greyscale of pure red: 0.2126 * 255 = 54.
        expect(red[0], closeTo(54, 2));
        expect(red[1], closeTo(red[0], 1));
        expect(red[2], closeTo(red[0], 1));
        // The grey half stays about 128: no bands were applied.
        final grey = await pixel(t, 30, 10);
        expect(grey[0], closeTo(128, 2));
        expect(t.takeException(), isNull);
      });
    });

    testWidgets('no filters draws the image as it is', (t) async {
      await t.runAsync(() async {
        final image = await twoTone(
          const Color(0xFFFF0000),
          const Color(0xFF0000FF),
        );
        await t.pumpWidget(
          host(
            FilteredImage(
              image: image,
              filters: Filters.off,
              programs: noPrograms,
            ),
          ),
        );
        expect(await pixel(t, 5, 10), [255, 0, 0, 255]);
        expect(await pixel(t, 30, 10), [0, 0, 255, 255]);
      });
    });

    testWidgets('invert and blur run through the colour matrix path', (
      t,
    ) async {
      await t.runAsync(() async {
        final image = await twoTone(
          const Color(0xFFFFFFFF),
          const Color(0xFF000000),
        );
        await t.pumpWidget(
          host(
            FilteredImage(
              image: image,
              filters: const Filters(invert: true),
              programs: noPrograms,
            ),
          ),
        );
        expect((await pixel(t, 5, 10))[0], closeTo(0, 2));
        expect((await pixel(t, 35, 10))[0], closeTo(255, 2));
      });
    });
  });

  testWidgets('blur softens a hard edge, before the colour filters', (t) async {
    await t.runAsync(() async {
      final image = await twoTone(
        const Color(0xFFFFFFFF),
        const Color(0xFF000000),
        w: 100,
        h: 20,
      );
      await t.pumpWidget(
        host(
          SceneCanvasScope(
            // A 1080 px tall screen: the blur is 8 image px.
            screenSize: const Size(100, 1080),
            frame: const Rect.fromLTWH(0, 0, 100, 20),
            child: FilteredImage(
              image: image,
              filters: const Filters(blur: 8, invert: true),
              programs: noPrograms,
            ),
          ),
          size: const Size(100, 20),
        ),
      );
      final near = await pixel(t, 48, 10);
      expect(near[0], inInclusiveRange(40, 215), reason: 'softened');
      expect((await pixel(t, 5, 10))[0], closeTo(0, 6), reason: 'inverted');
      expect((await pixel(t, 95, 10))[0], closeTo(255, 6));
    });
  });

  group('peek and split', () {
    testWidgets('peek shows the original without rebuilding', (t) async {
      await t.runAsync(() async {
        final image = await twoTone(
          const Color(0xFFFFFFFF),
          const Color(0xFF000000),
        );
        final peek = ValueNotifier(false);
        addTearDown(peek.dispose);
        var builds = 0;
        await t.pumpWidget(
          host(
            Builder(
              builder: (context) {
                builds++;
                return FilteredImage(
                  image: image,
                  filters: const Filters(invert: true),
                  peek: peek,
                  programs: noPrograms,
                );
              },
            ),
          ),
        );
        expect((await pixel(t, 5, 10))[0], closeTo(0, 2));
        final before = builds;
        peek.value = true;
        await t.pump();
        expect((await pixel(t, 5, 10))[0], closeTo(255, 2));
        peek.value = false;
        await t.pump();
        expect((await pixel(t, 5, 10))[0], closeTo(0, 2));
        expect(builds, before, reason: 'the tree is not rebuilt');
      });
    });

    testWidgets('split: original left, filtered right, divider between', (
      t,
    ) async {
      await t.runAsync(() async {
        final image = await twoTone(
          const Color(0xFFFFFFFF),
          const Color(0xFFFFFFFF),
          w: 100,
          h: 20,
        );
        await t.pumpWidget(
          host(
            FilteredImage(
              image: image,
              filters: const Filters(invert: true, split: true),
              programs: noPrograms,
            ),
            size: const Size(100, 20),
          ),
        );
        expect((await pixel(t, 10, 10))[0], 255, reason: 'left is original');
        expect((await pixel(t, 90, 10))[0], closeTo(0, 2), reason: 'right');
        // Peek hides the split too: everything original (none here, no peek).
      });
    });

    testWidgets('split follows the shown frame of a crop', (t) async {
      await t.runAsync(() async {
        final image = await twoTone(
          const Color(0xFFFFFFFF),
          const Color(0xFFFFFFFF),
          w: 100,
          h: 20,
        );
        // The shown frame is the right half of the image: 50..100, so the
        // split sits at x = 75 of the image.
        await t.pumpWidget(
          host(
            SceneCanvasScope(
              screenSize: const Size(100, 20),
              frame: const Rect.fromLTWH(50, 0, 50, 20),
              child: FilteredImage(
                image: image,
                filters: const Filters(invert: true, split: true),
                programs: noPrograms,
              ),
            ),
            size: const Size(100, 20),
          ),
        );
        expect((await pixel(t, 60, 10))[0], 255, reason: 'left of 75');
        expect((await pixel(t, 90, 10))[0], closeTo(0, 2), reason: 'right');
        expect((await pixel(t, 30, 10))[0], 255, reason: 'outside the frame');
      });
    });
  });

  group('with shaders', () {
    Future<FilterPrograms> real() async {
      FilterPrograms.resetForTest();
      final p = await FilterPrograms.load();
      expect(p, isNotNull, reason: 'the shaders compile and load');
      return p!;
    }

    Future<void> show(
      WidgetTester t,
      ui.Image image,
      Filters f,
      FilterPrograms programs,
    ) async {
      await t.pumpWidget(
        host(
          FilteredImage(
            image: image,
            filters: f,
            programs: () async => programs,
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await t.pump();
    }

    testWidgets('posterize 2 bands splits dark and light', (t) async {
      await t.runAsync(() async {
        final programs = await real();
        final image = await twoTone(
          const Color(0xFF404040),
          const Color(0xFFC0C0C0),
        );
        await show(t, image, const Filters(posterize: 2), programs);
        expect((await pixel(t, 5, 10))[0], closeTo(0, 2));
        expect((await pixel(t, 35, 10))[0], closeTo(255, 2));
      });
    });

    testWidgets('three bands use evenly spaced greys and the thresholds', (
      t,
    ) async {
      await t.runAsync(() async {
        final programs = await real();
        final image = await twoTone(
          const Color(0xFF808080), // luminance 0.5: middle band by default
          const Color(0xFF808080),
        );
        await show(t, image, const Filters(posterize: 3), programs);
        expect((await pixel(t, 5, 10))[0], closeTo(128, 2));
        // Thresholds 0.2 and 0.7: 0.5 is still band 1 (mid grey)...
        await show(
          t,
          image,
          const Filters(posterize: 3, thresholds: [0.2, 0.7]),
          programs,
        );
        expect((await pixel(t, 5, 10))[0], closeTo(128, 2));
        // ...and with 0.2 and 0.4 it reaches the top band.
        await show(
          t,
          image,
          const Filters(posterize: 3, thresholds: [0.2, 0.4]),
          programs,
        );
        expect((await pixel(t, 5, 10))[0], closeTo(255, 2));
      });
    });

    testWidgets('edge draws a dark line on a step, none on flat areas', (
      t,
    ) async {
      await t.runAsync(() async {
        final programs = await real();
        final image = await twoTone(
          const Color(0xFFFFFFFF),
          const Color(0xFF000000),
        );
        await show(t, image, const Filters(edge: 1), programs);
        final flat = await pixel(t, 5, 10);
        expect(flat[0], closeTo(255, 2));
        final onEdge = await pixel(t, 20, 10);
        expect(onEdge[0], lessThan(60));
      });
    });

    testWidgets('greyscale then notan 2 bands the luminance', (t) async {
      await t.runAsync(() async {
        final programs = await real();
        final image = await twoTone(
          const Color(0xFFFF0000), // luminance 0.21: below 0.5
          const Color(0xFF00FF00), // luminance 0.72: above 0.5
        );
        await show(
          t,
          image,
          const Filters(greyscale: true, posterize: 2),
          programs,
        );
        expect((await pixel(t, 5, 10))[0], closeTo(0, 2));
        expect((await pixel(t, 35, 10))[0], closeTo(255, 2));
      });
    });
  });

  group('failures', () {
    testWidgets('a failing stage returns the last good result and reports', (
      t,
    ) async {
      await t.runAsync(() async {
        FilterPrograms.resetForTest();
        final programs = await FilterPrograms.load();
        expect(programs, isNotNull);
        final image = await twoTone(
          const Color(0xFFFFFFFF),
          const Color(0xFFFFFFFF),
        );
        final reported = <FlutterErrorDetails>[];
        final old = FlutterError.onError;
        FlutterError.onError = reported.add;
        addTearDown(() => FlutterError.onError = old);
        final out = renderFilteredImage(
          image,
          const Filters(invert: true, posterize: 3),
          0,
          programs,
          beforeStage: (stage) {
            if (stage == 'posterize') throw StateError('boom');
          },
        );
        expect(out, isNotNull, reason: 'the inverted copy is kept');
        final bytes = (await out!.toByteData())!;
        expect(bytes.getUint8(0), closeTo(0, 2), reason: 'inverted white');
        expect(reported, hasLength(1));
        expect(reported.single.exception, isA<StateError>());
      });
    });

    testWidgets('a programs future that throws settles on the fallback', (
      t,
    ) async {
      await t.runAsync(() async {
        final image = await twoTone(
          const Color(0xFFFF0000),
          const Color(0xFF808080),
        );
        await t.pumpWidget(
          host(
            FilteredImage(
              image: image,
              filters: const Filters(invert: true, posterize: 3),
              programs: () async => throw StateError('no gpu'),
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect((await pixel(t, 5, 10))[0], closeTo(0, 2));
        expect(t.takeException(), isNull);
      });
    });

    testWidgets('split plus peek shows the original with no divider', (
      t,
    ) async {
      await t.runAsync(() async {
        final image = await twoTone(
          const Color(0xFF000000),
          const Color(0xFF000000),
          w: 100,
        );
        final peek = ValueNotifier(false);
        addTearDown(peek.dispose);
        await t.pumpWidget(
          host(
            FilteredImage(
              image: image,
              filters: const Filters(greyscale: true, split: true),
              peek: peek,
              programs: noPrograms,
            ),
            size: const Size(100, 20),
          ),
        );
        expect(
          (await pixel(t, 50, 10))[0],
          greaterThan(100),
          reason: 'the divider',
        );
        peek.value = true;
        await t.pump();
        expect((await pixel(t, 50, 10))[0], 0, reason: 'no divider');
      });
    });
  });
}
