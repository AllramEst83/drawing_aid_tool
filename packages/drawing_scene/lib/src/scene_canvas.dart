import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'crop_math.dart';
import 'filtered_image.dart';
import 'guide_frame.dart';
import 'layer_gesture.dart';
import 'layers.dart';
import 'scene.dart';
import 'view_math.dart';

/// Everything an overlay renderer needs to draw one overlay.
class OverlayRenderContext {
  const OverlayRenderContext({
    required this.canvas,
    required this.screenSize,
    required this.imageSize,
    required this.view,
    required this.imageToScreen,
    this.dimPaper = true,
  });

  /// Whether a paper-mode grid dims the rest of the image. Only the first
  /// paper grid does, so two of them do not stack their dimming.
  final bool dimPaper;

  OverlayRenderContext withDim(bool dim) => dim == dimPaper
      ? this
      : OverlayRenderContext(
          canvas: canvas,
          screenSize: screenSize,
          imageSize: imageSize,
          view: view,
          imageToScreen: imageToScreen,
          dimPaper: dim,
        );

  /// This context for a guide drawn in its own frame: [imageSize] is that
  /// frame's pixels and [imageToScreen] maps them to the screen.
  OverlayRenderContext inFrame(Size imageSize, Matrix4 imageToScreen) =>
      OverlayRenderContext(
        canvas: canvas,
        screenSize: screenSize,
        imageSize: imageSize,
        view: view,
        imageToScreen: imageToScreen,
        dimPaper: dimPaper,
      );

  final Canvas canvas;
  final Size screenSize;

  /// Size of the (cropped) image in pixels, the frame `view` refers to.
  final Size imageSize;
  final ViewState view;

  /// Maps image pixels to screen pixels. Renderers apply it only for
  /// image-space overlays; screen-space overlays draw in screen pixels.
  final Matrix4 imageToScreen;
}

/// Draws one overlay kind. [defaultOverlayRegistry] registers the guide
/// renderers (`overlay_renderers.dart`).
abstract class OverlayRenderer {
  const OverlayRenderer();

  void paint(OverlayRenderContext context, OverlaySpec spec);
}

/// Maps an overlay `kind` to its renderer. Unknown kinds are
/// skipped so a newer scene never breaks an older renderer.
class OverlayRendererRegistry {
  OverlayRendererRegistry([Map<String, OverlayRenderer>? renderers])
    : _renderers = {...?renderers};

  final Map<String, OverlayRenderer> _renderers;

  void register(String kind, OverlayRenderer renderer) =>
      _renderers[kind] = renderer;

  OverlayRenderer? operator [](String kind) => _renderers[kind];

  bool get isEmpty => _renderers.isEmpty;

  Iterable<String> get kinds => _renderers.keys;
}

/// Renders a [Scene]: background, image layer and overlay layer.
///
/// A live view change (the [view] notifier) rebuilds only the `Transform`
/// around the image and repaints the overlay painter; the rest of the tree
/// (and the image widget itself) is untouched.
class SceneCanvas extends StatelessWidget {
  const SceneCanvas({
    super.key,
    required this.scene,
    required this.view,
    required this.imageSize,
    this.image,
    this.registry,
    this.crop,
    this.liveOverlays,
  });

  final Scene scene;

  /// Drives the live view; usually seeded from `scene.view`.
  final ValueListenable<ViewState> view;

  /// Size in pixels of the **full** image. The view, overlays and fit refer
  /// to the cropped region of it (`croppedSize(imageSize, crop)`).
  final Size imageSize;

  /// The region shown; defaults to `scene.crop`.
  final Crop? crop;

  /// The image widget, laid out at [imageSize]. A placeholder when null.
  final Widget? image;

  final OverlayRendererRegistry? registry;

  /// The overlays being edited live (a dragged guide). When set it replaces
  /// `scene.overlays` and repaints only the overlay layer, never the tree.
  final ValueListenable<List<OverlaySpec>>? liveOverlays;

  static final _hex6 = RegExp(r'^#?[0-9a-fA-F]{6}$');
  static final _emptyRegistry = OverlayRendererRegistry();

  static Color parseColor(String hex) {
    if (!_hex6.hasMatch(hex)) return const Color(0xFF000000);
    return Color(0xFF000000 | int.parse(hex.replaceFirst('#', ''), radix: 16));
  }

  @override
  Widget build(BuildContext context) {
    final reg = registry ?? _emptyRegistry;
    final c = crop ?? scene.crop;
    final cropped = croppedSize(imageSize, c);
    // The full image, shifted by the crop origin and clipped to the crop, in a
    // box of the cropped size: the view maths sees only the cropped image.
    final imageChild = SizedBox(
      width: cropped.width,
      height: cropped.height,
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: 0,
          minHeight: 0,
          maxWidth: imageSize.width,
          maxHeight: imageSize.height,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: -c.x * imageSize.width,
                top: -c.y * imageSize.height,
                width: imageSize.width,
                height: imageSize.height,
                child: image ?? const ColoredBox(color: Color(0xFF808080)),
              ),
            ],
          ),
        ),
      ),
    );
    return ColoredBox(
      color: parseColor(scene.background.color),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final screen = constraints.biggest;
          return SceneCanvasScope(
            screenSize: screen,
            frame: Rect.fromLTWH(
              c.x * imageSize.width,
              c.y * imageSize.height,
              cropped.width,
              cropped.height,
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Image layer: only this Transform rebuilds on live frames.
                ClipRect(
                  child: ValueListenableBuilder<ViewState>(
                    valueListenable: view,
                    child: imageChild,
                    builder: (context, v, child) => OverflowBox(
                      alignment: Alignment.topLeft,
                      minWidth: 0,
                      minHeight: 0,
                      maxWidth: cropped.width,
                      maxHeight: cropped.height,
                      child: Transform(
                        transform: viewMatrix(v, cropped, screen),
                        child: child,
                      ),
                    ),
                  ),
                ),
                // Overlay layer: repainted by the view listenable, never rebuilt.
                RepaintBoundary(
                  child: CustomPaint(
                    size: Size.infinite,
                    painter: _OverlayPainter(
                      overlays: scene.overlays,
                      live: liveOverlays,
                      hidden: scene.guidesHidden,
                      registry: reg,
                      view: view,
                      imageSize: cropped,
                      scene: scene,
                      fullImage: imageSize,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _OverlayPainter extends CustomPainter {
  _OverlayPainter({
    required this.overlays,
    required this.registry,
    required this.view,
    required this.imageSize,
    required this.scene,
    required this.fullImage,
    this.live,
    this.hidden = false,
  }) : super(repaint: live == null ? view : Listenable.merge([view, live]));

  /// The scene, for the layers and canvas that guides sit on.
  final Scene scene;

  /// The picture's size in pixels before the crop.
  final Size fullImage;

  final List<OverlaySpec> overlays;
  final ValueListenable<List<OverlaySpec>>? live;
  final bool hidden;
  final Set<String> _reported = {};
  final OverlayRendererRegistry registry;
  final ValueListenable<ViewState> view;
  final Size imageSize;

  @override
  void paint(Canvas canvas, Size size) {
    if (hidden) return;
    final list = live?.value ?? overlays;
    if (list.isEmpty) return;
    final v = view.value;
    final m = viewMatrix(v, imageSize, size);
    final ctx = OverlayRenderContext(
      canvas: canvas,
      screenSize: size,
      imageSize: imageSize,
      view: v,
      imageToScreen: m,
    );
    var dimmed = false;
    for (final o in list) {
      if (!o.visible) continue;
      try {
        // A guide on a canvas, or one that was moved, is drawn in its own
        // frame; any other is drawn over the whole picture as always.
        final gf = guideFrame(
          scene: scene,
          o: o,
          fullImage: fullImage,
          cropped: imageSize,
        );
        final c = gf == null
            ? ctx.withDim(!dimmed)
            : ctx.inFrame(gf.size, gf.toScreen(m)).withDim(!dimmed);
        final cover = _coverPath(o, v, size);
        if (cover != null) {
          canvas
            ..save()
            ..clipPath(cover);
        }
        registry[o.kind]?.paint(c, o);
        if (cover != null) canvas.restore();
        if (o.kind == 'grid' && o.params['paper'] is Map) dimmed = true;
      } catch (e, st) {
        if (_reported.add(o.id)) {
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: e,
              stack: st,
              library: 'drawing_scene',
              context: ErrorDescription('painting guide ${o.id}'),
            ),
          );
        }
      }
    }
  }

  /// Everything on the screen except what the images above guide [o] cover,
  /// or null for a guide that is on top.
  Path? _coverPath(OverlaySpec o, ViewState v, Size size) {
    final over = layersOver(scene.layers, o);
    final frame = sceneFrame(scene.layers, scene.canvas);
    if (over.isEmpty || frame == null || !(frame.width > 0)) return null;
    Path? covered;
    for (final l in over) {
      final poly = Path()
        ..addPolygon([
          for (final p in layerCorners(l))
            canvasToScreen(
              view: v,
              frame: frame,
              crop: scene.crop,
              screen: size,
              c: p,
            ),
        ], true);
      covered = covered == null
          ? poly
          : Path.combine(PathOperation.union, covered, poly);
    }
    return Path.combine(
      PathOperation.difference,
      Path()..addRect(Offset.zero & size),
      covered!,
    );
  }

  @override
  bool shouldRepaint(_OverlayPainter old) =>
      !listEquals(old.overlays, overlays) ||
      old.live != live ||
      old.hidden != hidden ||
      old.registry != registry ||
      old.imageSize != imageSize ||
      old.fullImage != fullImage ||
      old.scene.canvas != scene.canvas ||
      old.scene.crop != scene.crop ||
      !listEquals(old.scene.layers, scene.layers) ||
      old.view != view;
}
