import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'filter_math.dart';
import 'scene.dart';

/// What [FilteredImage] needs to know about the canvas it sits in: the screen
/// it is shown on and the shown (cropped) region in image pixels. Provided by
/// `SceneCanvas`.
class SceneCanvasScope extends InheritedWidget {
  const SceneCanvasScope({
    super.key,
    required this.screenSize,
    required this.frame,
    required super.child,
  });

  final Size screenSize;

  /// The shown region of the image, in image pixels.
  final Rect frame;

  static SceneCanvasScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SceneCanvasScope>();

  @override
  bool updateShouldNotify(SceneCanvasScope old) =>
      old.screenSize != screenSize || old.frame != frame;
}

/// The compiled fragment programs of the posterize and edge filters.
class FilterPrograms {
  const FilterPrograms({required this.posterize, required this.edge});

  final ui.FragmentProgram posterize;
  final ui.FragmentProgram edge;

  static const _posterizeFile = 'shaders/posterize.frag';
  static const _edgeFile = 'shaders/edge.frag';

  static Future<FilterPrograms?>? _shared;
  static bool _logged = false;

  /// Replaces the asset load (tests).
  @visibleForTesting
  static Future<FilterPrograms?> Function()? loadOverride;

  /// Loads the programs. Null when shaders are unavailable (an unsupported
  /// backend, a missing asset): callers fall back to the colour matrix and
  /// blur. Never throws. A failure is logged once and is not remembered: the
  /// next call tries again.
  static Future<FilterPrograms?> load() {
    final shared = _shared;
    if (shared != null) return shared;
    final run = (loadOverride ?? _loadNow)();
    _shared = run;
    unawaited(
      run.then((p) {
        if (p == null && identical(_shared, run)) _shared = null;
      }),
    );
    return run;
  }

  static Future<FilterPrograms?> _loadNow() async {
    // From an app the key carries the package prefix; the package's own
    // tests see the plain path.
    Object? error;
    for (final prefix in const ['packages/drawing_scene/', '']) {
      try {
        final posterize = await ui.FragmentProgram.fromAsset(
          '$prefix$_posterizeFile',
        );
        final edge = await ui.FragmentProgram.fromAsset('$prefix$_edgeFile');
        return FilterPrograms(posterize: posterize, edge: edge);
      } catch (e) {
        error = e;
      }
    }
    if (!_logged) {
      _logged = true;
      debugPrint('drawing_scene: filter shaders unavailable: $error');
    }
    return null;
  }

  /// Forgets the cached result (tests).
  @visibleForTesting
  static void resetForTest() {
    _shared = null;
    loadOverride = null;
    _logged = false;
  }
}

/// Draws a decoded image through the value and colour filters on the GPU.
///
/// Pipeline (see `filter_math.dart`): blur ("squint first"), then one colour
/// matrix (brightness, contrast, saturation, greyscale, invert), then the
/// posterize and edge fragment shaders. The result is rendered once into a
/// GPU image whenever the filters, the image or the screen change; a live view
/// change only re-draws that image, so it costs the same as an unfiltered one.
/// When shaders are unavailable posterize and edge are left out; nothing
/// throws.
///
/// [peek] true shows the original (hold to compare). [Filters.split] draws the
/// original on the left half of the shown frame and the filtered image on the
/// right. Fills its parent; the image is stretched to the box.
class FilteredImage extends StatefulWidget {
  const FilteredImage({
    super.key,
    required this.image,
    required this.filters,
    this.peek,
    this.filterQuality = FilterQuality.medium,
    this.programs,
  });

  final ui.Image image;
  final Filters filters;

  /// While true the unfiltered image is shown. Listened to by the painter
  /// only: toggling it never rebuilds the widget tree.
  final ValueListenable<bool>? peek;

  final FilterQuality filterQuality;

  /// Replaces the default program loader (tests).
  final Future<FilterPrograms?> Function()? programs;

  @override
  State<FilteredImage> createState() => _FilteredImageState();
}

class _Key {
  const _Key(this.image, this.filters, this.sigma, this.step, this.shaders);
  final ui.Image image;
  final Filters filters;
  final double sigma;

  /// Image pixels per screen pixel (the edge outline's thickness).
  final double step;
  final bool shaders;

  @override
  bool operator ==(Object other) =>
      other is _Key &&
      identical(other.image, image) &&
      other.filters.copyWith(split: false) == filters.copyWith(split: false) &&
      (other.sigma - sigma).abs() < 0.01 &&
      (filters.edge <= 0 || (other.step - step).abs() < 0.01) &&
      other.shaders == shaders;

  @override
  int get hashCode => Object.hash(identityHashCode(image), shaders);
}

/// The filtered copy of [src] (blur, colour matrix, then the shaders), or
/// null when there is nothing to apply. When a stage fails the result of the
/// last stage that worked is returned (blur and colour, say) and the error is
/// reported with [FlutterError.reportError]; nothing leaks.
///
/// [step] is image pixels per screen pixel. [beforeStage] is called with the
/// stage name ('colour', 'posterize', 'edge') before it runs (tests).
@visibleForTesting
ui.Image? renderFilteredImage(
  ui.Image src,
  Filters f,
  double sigma,
  FilterPrograms? programs, {
  double step = 1,
  void Function(String stage)? beforeStage,
}) {
  final needColor = !isIdentityColor(f);
  final needBlur = sigma > 0.01;
  final bands = f.posterize >= Filters.minBands && programs != null;
  final outline = f.edge > 0 && programs != null;
  if (!needColor && !needBlur && !bands && !outline) return null;
  final w = src.width;
  final h = src.height;
  final rect = ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
  // The result of the last stage that worked (owned here), else null.
  ui.Image? good;

  ui.Image shade(
    ui.FragmentProgram program,
    void Function(ui.FragmentShader) set,
  ) {
    final shader = program.fragmentShader();
    try {
      set(shader);
      final rec = ui.PictureRecorder();
      final canvas = ui.Canvas(rec, rect);
      canvas.drawRect(rect, ui.Paint()..shader = shader);
      final pic = rec.endRecording();
      try {
        return pic.toImageSync(w, h);
      } finally {
        pic.dispose();
      }
    } finally {
      shader.dispose();
    }
  }

  var stage = '';
  try {
    if (needColor || needBlur) {
      stage = 'colour';
      beforeStage?.call(stage);
      final rec = ui.PictureRecorder();
      final canvas = ui.Canvas(rec, rect);
      if (needColor) {
        canvas.saveLayer(
          rect,
          ui.Paint()..colorFilter = ui.ColorFilter.matrix(filterColorMatrix(f)),
        );
      }
      // The blur runs inside its own layer, the colour matrix when the outer
      // layer closes: blur first, then the value filters.
      if (needBlur) {
        canvas.saveLayer(
          rect,
          ui.Paint()
            ..imageFilter = ui.ImageFilter.blur(
              sigmaX: sigma,
              sigmaY: sigma,
              tileMode: ui.TileMode.clamp,
            ),
        );
      }
      canvas.drawImage(
        src,
        ui.Offset.zero,
        ui.Paint()..filterQuality = ui.FilterQuality.none,
      );
      if (needBlur) canvas.restore();
      if (needColor) canvas.restore();
      final pic = rec.endRecording();
      try {
        good = pic.toImageSync(w, h);
      } finally {
        pic.dispose();
      }
    }
    if (bands) {
      stage = 'posterize';
      beforeStage?.call(stage);
      final input = good ?? src;
      final t = f.effectiveThresholds;
      final out = shade(
        programs.posterize,
        (s) => s
          ..setFloat(0, w.toDouble())
          ..setFloat(1, h.toDouble())
          ..setFloat(2, f.posterize.toDouble())
          ..setFloat(3, t.isNotEmpty ? t[0] : 0)
          ..setFloat(4, t.length > 1 ? t[1] : 0)
          ..setFloat(5, t.length > 2 ? t[2] : 0)
          ..setFloat(6, t.length > 3 ? t[3] : 0)
          ..setImageSampler(0, input),
      );
      good?.dispose();
      good = out;
    }
    if (outline) {
      stage = 'edge';
      beforeStage?.call(stage);
      final input = good ?? src;
      final out = shade(
        programs.edge,
        (s) => s
          ..setFloat(0, w.toDouble())
          ..setFloat(1, h.toDouble())
          ..setFloat(2, f.edge)
          ..setFloat(3, step)
          ..setImageSampler(0, input),
      );
      good?.dispose();
      good = out;
    }
  } catch (e, st) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: e,
        stack: st,
        library: 'drawing_scene',
        context: ErrorDescription('applying the $stage filter'),
      ),
    );
  }
  return good;
}

class _Pending {
  const _Pending(this.image, this.filters, this.sigma, this.step);
  final ui.Image image;
  final Filters filters;
  final double sigma;
  final double step;
}

class _FilteredImageState extends State<FilteredImage> {
  FilterPrograms? _programs;
  bool _programsRequested = false;
  ui.Image? _processed;
  ui.Image? _processedFor;
  _Key? _key;
  _Pending? _pending;
  bool _scheduled = false;
  Rect _frame = Rect.zero;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _requestPrograms();
  }

  void _requestPrograms() {
    if (_programsRequested) return;
    final f = widget.filters;
    if (f.posterize < Filters.minBands && f.edge <= 0) return;
    _programsRequested = true;
    void settle(FilterPrograms? p) {
      if (_disposed || !mounted) return;
      setState(() {
        _programs = p;
        _key = null;
      });
    }

    unawaited(
      (widget.programs ?? FilterPrograms.load)().then(
        settle,
        onError: (Object _) => settle(null),
      ),
    );
  }

  @override
  void didUpdateWidget(FilteredImage old) {
    super.didUpdateWidget(old);
    _requestPrograms();
  }

  @override
  void dispose() {
    _disposed = true;
    _pending = null;
    _retire(_processed);
    _processed = null;
    super.dispose();
  }

  void _retire(ui.Image? image) {
    if (image == null) return;
    // The painter may still be drawing it this frame.
    SchedulerBinding.instance
      ..addPostFrameCallback((_) => image.dispose())
      ..ensureVisualUpdate();
  }

  /// Asks for a render when the inputs changed. The render itself runs after
  /// the frame, the latest request wins, and only one is ever queued, so a
  /// slider drag cannot stack renders.
  void _sync(Size screen, Rect frame) {
    final f = widget.filters;
    final fit = screen.isEmpty || frame.isEmpty
        ? 1.0
        : math.min(screen.width / frame.width, screen.height / frame.height);
    final step = fit > 0 ? 1 / fit : 1.0;
    final sigma = blurSigmaInImage(f.blur, screen, frame.size);
    final key = _Key(widget.image, f, sigma, step, _programs != null);
    _frame = frame;
    if (_processedFor != null && !identical(_processedFor, widget.image)) {
      // Another image: the old result must not show on it.
      _retire(_processed);
      _processed = null;
      _processedFor = null;
      _key = null;
    }
    if (key == _key) return;
    _key = key;
    _pending = _Pending(widget.image, f, sigma, step);
    if (_scheduled) return;
    _scheduled = true;
    SchedulerBinding.instance
      ..addPostFrameCallback((_) => _runPending())
      ..ensureVisualUpdate();
  }

  void _runPending() {
    _scheduled = false;
    final job = _pending;
    _pending = null;
    if (_disposed || !mounted || job == null) return;
    final next = renderFilteredImage(
      job.image,
      job.filters,
      job.sigma,
      _programs,
      step: job.step,
    );
    setState(() {
      if (!identical(next, _processed)) _retire(_processed);
      _processed = next;
      _processedFor = next == null ? null : job.image;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scope = SceneCanvasScope.maybeOf(context);
    final image = widget.image;
    final full = Size(image.width.toDouble(), image.height.toDouble());
    final screen = scope?.screenSize ?? full;
    final frame = scope?.frame ?? (Offset.zero & full);
    _sync(screen, frame);
    return CustomPaint(
      size: Size.infinite,
      painter: _FilteredPainter(
        original: image,
        processed: identical(_processedFor, image) ? _processed : null,
        filters: widget.filters,
        peek: widget.peek,
        frame: _frame,
        quality: widget.filterQuality,
      ),
    );
  }
}

class _FilteredPainter extends CustomPainter {
  _FilteredPainter({
    required this.original,
    required this.processed,
    required this.filters,
    required this.peek,
    required this.frame,
    required this.quality,
  }) : super(repaint: peek);

  final ui.Image original;

  /// Null when the filters changed nothing the renderer could show.
  final ui.Image? processed;
  final Filters filters;
  final ValueListenable<bool>? peek;

  /// The shown region of the image in image pixels (where the split sits).
  final Rect frame;
  final FilterQuality quality;

  void _draw(Canvas canvas, ui.Image image, Size size) {
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      Offset.zero & size,
      Paint()..filterQuality = quality,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final unfiltered = peek?.value ?? false;
    final shown = processed ?? original;
    if (unfiltered || (processed == null && !filters.split)) {
      _draw(canvas, original, size);
      return;
    }
    if (!filters.split) {
      _draw(canvas, shown, size);
      return;
    }
    // Split: the middle of the shown frame, in this box's coordinates.
    final mid = (frame.left + frame.width / 2) * size.width / original.width;
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, 0, mid, size.height));
    _draw(canvas, original, size);
    canvas.restore();
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(mid, 0, size.width, size.height));
    _draw(canvas, shown, size);
    canvas.restore();
    final line = (size.width / 800).clamp(1.5, 6.0);
    canvas.drawRect(
      Rect.fromLTWH(mid - line / 2, 0, line, size.height),
      Paint()..color = const Color(0xFFFFFFFF),
    );
  }

  @override
  bool shouldRepaint(_FilteredPainter old) =>
      !identical(old.original, original) ||
      !identical(old.processed, processed) ||
      old.filters != filters ||
      old.frame != frame ||
      old.quality != quality ||
      old.peek != peek;
}
