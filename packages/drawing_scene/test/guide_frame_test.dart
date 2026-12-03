import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Layer fit(String id, String image, int w, int h) => Layer.fit(id, image, w, h);

OverlaySpec guide(String id, {String? layerId, GuidePlacement? placement}) =>
    OverlaySpec(
      id: id,
      kind: 'thirds',
      layerId: layerId,
      placement: placement ?? GuidePlacement.identity,
    );

void main() {
  gestureTests();
  group('OverlaySpec owner and placement', () {
    test('plain guides serialize as they always did', () {
      final o = guide('g1');
      expect(o.toJson().keys.toSet(), {'id', 'kind', 'space', 'params'});
      expect(OverlaySpec.fromJson(o.toJson()), o);
    });

    test('owner, placement, lock and hide round-trip', () {
      const o = OverlaySpec(
        id: 'g1',
        kind: 'grid',
        layerId: 'L2',
        placement: GuidePlacement(tx: 0.1, ty: -0.2, ts: 1.5, tr: 30),
        locked: true,
        visible: false,
      );
      final json = o.toJson();
      expect(json['layerId'], 'L2');
      expect(json['xf'], {'tx': 0.1, 'ty': -0.2, 's': 1.5, 'r': 30.0});
      expect(json['locked'], true);
      expect(json['visible'], false);
      expect(OverlaySpec.fromJson(json), o);
    });

    test('a bad placement is ignored, a wild one is held to limits', () {
      final bad = OverlaySpec.fromJson({
        'id': 'g',
        'kind': 'grid',
        'xf': {'tx': 'x'},
      });
      expect(bad.placement, GuidePlacement.identity);
      final wild = GuidePlacement.tryParse({'tx': 99, 's': 0.0001, 'r': 5});
      expect(wild!.tx, 10);
      expect(wild.ts, GuidePlacement.minScale);
      expect(wild.tr, 5);
      expect(GuidePlacement.tryParse({'s': double.nan}), isNull);
    });

    test('placement, owner, lock and visibility take part in equality', () {
      final a = guide('g');
      expect(a == a.copyWith(layerId: 'L2'), isFalse);
      expect(a == a.copyWith(locked: true), isFalse);
      expect(a == a.copyWith(visible: false), isFalse);
      expect(
        a == a.copyWith(placement: const GuidePlacement(tx: 0.5)),
        isFalse,
      );
    });
  });

  group('owner lookup', () {
    final layers = [fit('L1', 'a', 400, 300), fit('L2', 'b', 200, 200)];

    test('a named layer, else the first', () {
      expect(overlayOwner(layers, guide('g', layerId: 'L2'))!.id, 'L2');
      expect(overlayOwner(layers, guide('g'))!.id, 'L1');
      expect(overlayOwner(layers, guide('g', layerId: 'gone'))!.id, 'L1');
      expect(overlayOwner(const [], guide('g')), isNull);
    });

    test(
      'guidesOf lists one image\'s guides, the unowned going to the first',
      () {
        final all = [
          guide('a'),
          guide('b', layerId: 'L2'),
          guide('c', layerId: 'L1'),
        ];
        expect(guidesOf(layers, all, 'L1').map((o) => o.id), ['a', 'c']);
        expect(guidesOf(layers, all, 'L2').map((o) => o.id), ['b']);
      },
    );
  });

  group('guideFrame on a single image', () {
    final scene = Scene(layers: [fit('L1', 'a', 400, 300)]);
    const full = Size(400, 300);

    test('an unmoved guide is drawn the plain way', () {
      expect(
        guideFrame(scene: scene, o: guide('g'), fullImage: full, cropped: full),
        isNull,
      );
    });

    test('a shift moves it by a fraction of the picture', () {
      final f = guideFrame(
        scene: scene,
        o: guide('g', placement: const GuidePlacement(tx: 0.25, ty: -0.1)),
        fullImage: full,
        cropped: full,
      )!;
      expect(f.size, full);
      final p = f.map(const Offset(200, 150)); // the guide's own middle
      expect(p.dx, closeTo(300, 1e-9));
      expect(p.dy, closeTo(120, 1e-9));
    });

    test('scale and turn are about the middle of the picture', () {
      final f = guideFrame(
        scene: scene,
        o: guide('g', placement: const GuidePlacement(ts: 2)),
        fullImage: full,
        cropped: full,
      )!;
      final mid = f.map(const Offset(200, 150));
      expect(mid.dx, closeTo(200, 1e-9));
      expect(mid.dy, closeTo(150, 1e-9));
      final corner = f.map(const Offset(0, 0));
      expect(corner.dx, closeTo(-200, 1e-9));
      expect(corner.dy, closeTo(-150, 1e-9));
      final turned = guideFrame(
        scene: scene,
        o: guide('g', placement: const GuidePlacement(tr: 90)),
        fullImage: full,
        cropped: full,
      )!;
      final right = turned.map(const Offset(300, 150)); // 100 right of middle
      expect(right.dx, closeTo(200, 1e-9));
      expect(right.dy, closeTo(250, 1e-9)); // turned clockwise: now below
    });

    test('other guides in space screen are never moved', () {
      expect(
        guideFrame(
          scene: scene,
          o: const OverlaySpec(
            id: 'g',
            kind: 'thirds',
            space: OverlaySpace.screen,
            placement: GuidePlacement(tx: 0.3),
          ),
          fullImage: full,
          cropped: full,
        ),
        isNull,
      );
    });
  });

  group('guideFrame on a canvas', () {
    // Canvas 640 x 360 drawn at 2 px per unit: the composite is 1280 x 720.
    const board = Rect.fromLTWH(0, 0, 640, 360);
    const full = Size(1280, 720);
    final scene = Scene(
      layers: [
        fit('L1', 'a', 400, 300),
        fit('L2', 'b', 200, 200).copyWith(x: 100, y: 100, scale: 0.5),
      ],
      canvas: board,
    );

    test('a guide takes its owner image as its frame', () {
      final f = guideFrame(
        scene: scene,
        o: guide('g', layerId: 'L2'),
        fullImage: full,
        cropped: full,
      )!;
      expect(f.size, const Size(200, 200));
      // The image's top-left corner is canvas (50, 50), so composite (100, 100).
      expect(f.map(Offset.zero).dx, closeTo(100, 1e-9));
      expect(f.map(Offset.zero).dy, closeTo(100, 1e-9));
      // Its middle is canvas (100, 100): composite (200, 200).
      expect(f.map(const Offset(100, 100)).dx, closeTo(200, 1e-9));
      // The far corner: 200 px at 0.5 is 100 canvas units, 200 composite px.
      expect(f.map(const Offset(200, 200)).dx, closeTo(300, 1e-9));
    });

    test('a guide without an owner sits on the first image', () {
      final f = guideFrame(
        scene: scene,
        o: guide('g'),
        fullImage: full,
        cropped: full,
      )!;
      expect(f.size, const Size(400, 300));
      // First image fills canvas (0..400, 0..300): composite px doubles it.
      expect(f.map(const Offset(400, 300)).dx, closeTo(800, 1e-9));
      expect(f.map(const Offset(400, 300)).dy, closeTo(600, 1e-9));
    });

    test('the guide follows its image when the image moves', () {
      final moved = Scene(
        layers: [
          fit('L1', 'a', 400, 300),
          fit('L2', 'b', 200, 200).copyWith(x: 300, y: 200, scale: 0.5),
        ],
        canvas: board,
      );
      final f = guideFrame(
        scene: moved,
        o: guide('g', layerId: 'L2'),
        fullImage: full,
        cropped: full,
      )!;
      // Middle of the image is now canvas (300, 200): composite (600, 400).
      expect(f.map(const Offset(100, 100)).dx, closeTo(600, 1e-9));
      expect(f.map(const Offset(100, 100)).dy, closeTo(400, 1e-9));
    });

    test('and turns with it', () {
      final turned = Scene(
        layers: [
          fit('L1', 'a', 400, 300),
          fit(
            'L2',
            'b',
            200,
            200,
          ).copyWith(x: 100, y: 100, scale: 0.5, rot: 90),
        ],
        canvas: board,
      );
      final f = guideFrame(
        scene: turned,
        o: guide('g', layerId: 'L2'),
        fullImage: full,
        cropped: full,
      )!;
      // The local top-left corner, 50 units left and up of the middle, turns a
      // quarter clockwise to 50 right and up: canvas (150, 50) = (300, 100).
      final p = f.map(Offset.zero);
      expect(p.dx, closeTo(300, 1e-9));
      expect(p.dy, closeTo(100, 1e-9));
    });

    test('its own placement is applied on top of the image\'s place', () {
      final f = guideFrame(
        scene: scene,
        o: guide(
          'g',
          layerId: 'L2',
          placement: const GuidePlacement(tx: 0.5), // half the image's width
        ),
        fullImage: full,
        cropped: full,
      )!;
      // Middle of the image is composite (200, 200); half its width (100 units
      // at 0.5 scale = 50 canvas = 100 px) to the right.
      expect(f.map(const Offset(100, 100)).dx, closeTo(200 + 100, 1e-9));
    });

    test('the scene crop shifts the composite pixels it refers to', () {
      final cropped = scene.copyWith(
        crop: const Crop(x: 0.25, y: 0, w: 0.75, h: 1),
      );
      final f = guideFrame(
        scene: cropped,
        o: guide('g', layerId: 'L2'),
        fullImage: full,
        cropped: const Size(960, 720),
      )!;
      // Composite x 100 minus the cropped-away 320 px.
      expect(f.map(Offset.zero).dx, closeTo(100 - 320, 1e-9));
    });
  });

  group('SceneCanvas paints guides in their frame', () {
    testWidgets('a renderer is handed the owner image as its frame', (t) async {
      final seen = <(String, Size, Offset)>[];
      final registry = OverlayRendererRegistry({
        'thirds': _Spy((id, ctx) {
          final s = ctx.imageToScreen.storage;
          // Where the guide's own middle lands on the screen.
          final mid = Offset(ctx.imageSize.width / 2, ctx.imageSize.height / 2);
          seen.add((
            id,
            ctx.imageSize,
            Offset(
              s[0] * mid.dx + s[4] * mid.dy + s[12],
              s[1] * mid.dx + s[5] * mid.dy + s[13],
            ),
          ));
        }),
      });
      final scene = Scene(
        layers: [
          fit('L1', 'a', 400, 300),
          fit('L2', 'b', 200, 200).copyWith(x: 100, y: 100, scale: 0.5),
        ],
        canvas: const Rect.fromLTWH(0, 0, 640, 360),
        overlays: [
          guide('plain'),
          guide('on2', layerId: 'L2'),
          guide('hidden', layerId: 'L2').copyWith(visible: false),
        ],
      );
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              width: 320,
              height: 180,
              child: SceneCanvas(
                scene: scene,
                view: ValueNotifier(ViewState.fit),
                imageSize: const Size(1280, 720),
                registry: registry,
              ),
            ),
          ),
        ),
      );
      expect(seen.map((e) => e.$1), [
        'plain',
        'on2',
      ], reason: 'hidden is skipped');
      final plain = seen[0];
      expect(plain.$2, const Size(400, 300));
      final on2 = seen[1];
      expect(on2.$2, const Size(200, 200));
      // The screen is 320 x 180 for a 640 x 360 canvas: 0.5 px per unit. Image
      // 2's middle is canvas (100, 100), so the screen (50, 50).
      expect(on2.$3.dx, closeTo(50, 1e-6));
      expect(on2.$3.dy, closeTo(50, 1e-6));
    });
  });
}

class _Spy extends OverlayRenderer {
  const _Spy(this.onPaint);

  final void Function(String id, OverlayRenderContext ctx) onPaint;

  @override
  void paint(OverlayRenderContext context, OverlaySpec spec) =>
      onPaint(spec.id, context);
}

void gestureTests() {
  const size = Size(400, 300);

  group('guideHitDistance', () {
    final scene = Scene(layers: [fit('L1', 'a', 400, 300)]);
    final identity = Matrix4.identity();
    const full = Size(400, 300);

    double? dist(OverlaySpec o, Offset at, {Scene? s, Matrix4? m}) =>
        guideHitDistance(
          scene: s ?? scene,
          o: o,
          imageToScreen: m ?? identity,
          fullImage: full,
          cropped: full,
          at: at,
        );

    test('on a line is 0; between lines it is the distance to the nearest', () {
      final o = guide('g'); // thirds: x = 133.3, 266.7 and y = 100, 200
      expect(dist(o, const Offset(400 / 3, 50)), closeTo(0, 1e-6));
      expect(dist(o, const Offset(200, 150)), closeTo(50, 1e-6));
      expect(
        dist(o, const Offset(140, 50)),
        closeTo((140 - 400 / 3).abs(), 1e-6),
      );
    });

    test('a moved guide is hit where it is drawn now', () {
      final o = guide('g', placement: const GuidePlacement(tx: 0.25));
      // The first vertical line moved from 133.3 to 233.3.
      expect(dist(o, const Offset(400 / 3 + 100, 20)), closeTo(0, 1e-6));
    });

    test('screen scale is applied: the distance is in screen pixels', () {
      final m = Matrix4.identity()..scaleByDouble(2, 2, 1, 1);
      final o = guide('g');
      expect(
        dist(o, const Offset(400 / 3 * 2 + 5, 40), m: m),
        closeTo(5, 1e-6),
      );
    });

    test('a guide on the small image of a canvas is hit on that image', () {
      final s = Scene(
        layers: [
          fit('L1', 'a', 400, 300),
          fit('L2', 'b', 200, 200).copyWith(x: 100, y: 100, scale: 0.5),
        ],
        canvas: const Rect.fromLTWH(0, 0, 640, 360),
      );
      final o = guide('g', layerId: 'L2');
      // Composite px = canvas units here (full = canvas size).
      final hit = guideHitDistance(
        scene: s,
        o: o,
        imageToScreen: identity,
        fullImage: const Size(640, 360),
        cropped: const Size(640, 360),
        // Image 2 spans canvas 50..150; its first vertical third is at 50 + 100/3.
        at: const Offset(50 + 100 / 3, 60),
      );
      expect(hit, closeTo(0, 1e-6));
    });

    test('guides that draw nothing hit nothing', () {
      expect(
        dist(
          const OverlaySpec(id: 'g', kind: 'unknown_kind'),
          const Offset(1, 1),
        ),
        isNull,
      );
      expect(
        dist(
          const OverlaySpec(
            id: 'g',
            kind: 'thirds',
            space: OverlaySpace.screen,
          ),
          const Offset(1, 1),
        ),
        isNull,
      );
    });
  });

  group('placementFromGesture', () {
    test('one finger drags by the fraction it moved', () {
      final p = placementFromGesture(
        GuidePlacement.identity,
        size,
        [const Offset(100, 100)],
        [const Offset(140, 120)],
      );
      expect(p.tx, closeTo(40 / 400, 1e-9));
      expect(p.ty, closeTo(20 / 300, 1e-9));
      expect(p.ts, closeTo(1, 1e-9));
      expect(p.tr, closeTo(0, 1e-9));
    });

    test('two fingers pinching scale about their midpoint', () {
      final p = placementFromGesture(
        GuidePlacement.identity,
        size,
        [const Offset(100, 150), const Offset(300, 150)],
        [const Offset(50, 150), const Offset(350, 150)],
      );
      expect(p.ts, closeTo(1.5, 1e-9));
      expect(p.tx, closeTo(0, 1e-9));
      expect(p.ty, closeTo(0, 1e-9));
    });

    test('two fingers turning turn it', () {
      final p = placementFromGesture(
        GuidePlacement.identity,
        size,
        [const Offset(100, 150), const Offset(300, 150)],
        [const Offset(200, 50), const Offset(200, 250)],
      );
      expect(p.tr, closeTo(90, 1e-9));
      expect(p.ts, closeTo(1, 1e-9));
    });

    test('a gesture on an already placed guide carries on from there', () {
      const start = GuidePlacement(tx: 0.1, ts: 2, tr: 10);
      // No movement: nothing changes.
      final same = placementFromGesture(
        start,
        size,
        [const Offset(90, 90), const Offset(210, 120)],
        [const Offset(90, 90), const Offset(210, 120)],
      );
      expect(same.tx, closeTo(start.tx, 1e-9));
      expect(same.ts, closeTo(start.ts, 1e-9));
      expect(same.tr, closeTo(start.tr, 1e-9));
      // A drag adds to it.
      final moved = placementFromGesture(
        start,
        size,
        [const Offset(90, 90)],
        [const Offset(130, 90)],
      );
      expect(moved.tx, closeTo(0.1 + 40 / 400, 1e-9));
      expect(moved.ts, closeTo(2, 1e-9));
      expect(moved.tr, closeTo(10, 1e-9));
    });

    test('no fingers, no change; a huge pinch is held to the limits', () {
      expect(
        placementFromGesture(const GuidePlacement(tx: 0.2), size, [], []),
        const GuidePlacement(tx: 0.2),
      );
      final big = placementFromGesture(
        GuidePlacement.identity,
        size,
        [const Offset(199, 150), const Offset(201, 150)],
        [const Offset(0, 150), const Offset(400, 150)],
      );
      expect(big.ts, GuidePlacement.maxScale);
    });

    test(
      'the guide stays under the fingers: start points land on now points',
      () {
        const start = GuidePlacement(tx: 0.05, ty: -0.1, ts: 1.2, tr: 25);
        final a0 = const Offset(120, 80);
        final b0 = const Offset(260, 210);
        final a1 = const Offset(150, 60);
        final b1 = const Offset(300, 240);
        final next = placementFromGesture(start, size, [a0, b0], [a1, b1]);
        // A point of the guide that was under finger A (in the guide's own
        // pixels: undo the start placement) must end under it now.
        final inv = Matrix4.tryInvert(placementMatrix(start, size))!;
        Offset apply(Matrix4 m, Offset p) => Offset(
          m.storage[0] * p.dx + m.storage[4] * p.dy + m.storage[12],
          m.storage[1] * p.dx + m.storage[5] * p.dy + m.storage[13],
        );
        final g = apply(inv, a0);
        final landed = apply(placementMatrix(next, size), g);
        expect(landed.dx, closeTo(a1.dx, 1e-6));
        expect(landed.dy, closeTo(a1.dy, 1e-6));
        final gb = apply(inv, b0);
        final landedB = apply(placementMatrix(next, size), gb);
        expect(landedB.dx, closeTo(b1.dx, 1e-6));
        expect(landedB.dy, closeTo(b1.dy, 1e-6));
      },
    );
  });
}
