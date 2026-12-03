import 'dart:async';
import 'dart:ui' as ui;

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../phone_controller.dart';
import '../theme/phone_theme.dart' show kFocus;

/// Downloads and decodes the preview of an image.
typedef PreviewLoader = Future<ui.Image?> Function(String imageId);

/// What the TV shows, at the TV's 16:9 aspect, driven by the finger.
///
/// Raw pointer events (no drag slop): one finger pans at once, two fingers
/// pinch and twist, and the image point under the fingers stays under them.
/// The view is applied here first, then sent: at most one `view.live` per
/// display frame (the latest state) and one `view.set` when the last finger
/// lifts, snapped to fit and to right angles.
class ScenePreview extends StatefulWidget {
  const ScenePreview({
    super.key,
    required this.controller,
    this.enabled = true,
    this.loader,
    this.haptics = true,
    this.maxEdge,
    this.onTouch,
  });

  final PhoneAppController controller;

  /// False while offline: the preview is greyed out and ignores fingers.
  final bool enabled;

  /// Replaces the HTTP preview download (tests).
  final PreviewLoader? loader;

  /// A haptic tick when the scale snaps to fit or the rotation to a right
  /// angle.
  final bool haptics;

  /// Decode the preview at most this many pixels on its long edge (data
  /// saver); null keeps the full preview.
  final int? maxEdge;

  /// A finger touched the preview (the coach mark goes away).
  final VoidCallback? onTouch;

  @override
  State<ScenePreview> createState() => _ScenePreviewState();
}

class _ScenePreviewState extends State<ScenePreview> {
  /// The picture on the canvas: the layer's own image for one unmoved image,
  /// else the composite. Owned by [_renderer], not disposed here.
  ui.Image? _image;

  /// The decoded previews of the images on the canvas, owned here.
  final Map<String, ui.Image> _layerImages = {};
  final Set<String> _loading = {};

  /// Images whose download failed: not retried until the user taps.
  final Set<String> _failed = {};
  final CompositeRenderer _renderer = CompositeRenderer();
  ViewState _gestureOrigin = ViewState.fit;

  // Gesture state.
  final Map<int, Offset> _pointers = {};
  List<Offset> _startPoints = const [];
  ViewState _startView = ViewState.fit;
  Size _canvas = Size.zero;
  bool _moved = false;
  bool _atFit = false;
  bool _atRight = false;
  bool _framePending = false;
  bool _latestDirty = false;

  PhoneAppController get _c => widget.controller;

  final OverlayRendererRegistry _registry = defaultOverlayRegistry();

  // Dragging a point of the guide being edited.
  int? _handlePointer;
  int _handleIndex = 0;
  Map<String, dynamic> _handleBase = const {};
  Map<String, dynamic>? _handleMoved;

  // Layer mode: gestures move the selected layer instead of the view.
  bool _layerMode = false;
  Layer? _startLayer;
  List<Offset> _startCanvasPoints = const [];

  /// A single finger that went down on a composite: a tap selects the layer
  /// under it.
  int? _selPointer;
  Offset _selDown = Offset.zero;

  // Picker mode: the one finger moving the picker, and where the loupe is.
  int? _pickPointer;
  final ValueNotifier<Offset?> _loupe = ValueNotifier(null);

  // A single finger that went down while placing points: a tap places one.
  int? _tapPointer;
  Offset _tapDown = Offset.zero;

  /// The guide whose editor is open, when it has points to drag.
  OverlaySpec? get _editedGuide {
    final id = _c.editingGuide.value;
    if (id == null) return null;
    for (final o in _c.liveOverlays.value) {
      if (o.id == id && OverlayGeometry.hasHandles(o.kind)) return o;
    }
    return null;
  }

  static Map<String, dynamic> _deepCopy(Map<String, dynamic> m) => {
    for (final e in m.entries) e.key: _deepCopyValue(e.value),
  };

  static Object? _deepCopyValue(Object? v) => v is Map
      ? {for (final e in v.entries) e.key: _deepCopyValue(e.value)}
      : v is List
      ? [for (final x in v) _deepCopyValue(x)]
      : v;

  Size get _framePx {
    final image = _image;
    return image == null
        ? const Size(1280, 720)
        : croppedSize(
            Size(image.width.toDouble(), image.height.toDouble()),
            _c.scene.crop,
          );
  }

  /// The picture's pixels before the scene crop.
  Size get _fullPx {
    final image = _image;
    return image == null
        ? const Size(1280, 720)
        : Size(image.width.toDouble(), image.height.toDouble());
  }

  /// The frame guide [o] is drawn in when that is not the whole picture: its
  /// own image on a canvas, or wherever it was moved to. Null: the picture.
  GuideFrame? _frameFor(OverlaySpec o) =>
      guideFrame(scene: _c.scene, o: o, fullImage: _fullPx, cropped: _framePx);

  Offset _toScreen(OverlaySpec o, double x, double y) {
    if (o.space == OverlaySpace.screen) {
      return Offset(x * _canvas.width, y * _canvas.height);
    }
    final gf = _frameFor(o);
    if (gf == null) {
      return imageToScreen(_c.view.value, _framePx, _canvas, Offset(x, y));
    }
    final cropped = gf.map(Offset(x * gf.size.width, y * gf.size.height));
    final m = viewMatrix(_c.view.value, _framePx, _canvas).storage;
    return Offset(
      m[0] * cropped.dx + m[4] * cropped.dy + m[12],
      m[1] * cropped.dx + m[5] * cropped.dy + m[13],
    );
  }

  Offset _fromScreen(OverlaySpec o, Offset p) {
    final Offset n;
    final gf = o.space == OverlaySpace.screen ? null : _frameFor(o);
    if (o.space == OverlaySpace.screen) {
      n = Offset(p.dx / _canvas.width, p.dy / _canvas.height);
    } else if (gf == null) {
      n = screenToImage(_c.view.value, _framePx, _canvas, p);
    } else {
      final toScreen = viewMatrix(_c.view.value, _framePx, _canvas);
      final back = Matrix4.tryInvert(gf.toScreen(toScreen));
      if (back == null) return const Offset(0.5, 0.5);
      final b = back.storage;
      final local = Offset(
        b[0] * p.dx + b[4] * p.dy + b[12],
        b[1] * p.dx + b[5] * p.dy + b[13],
      );
      n = Offset(local.dx / gf.size.width, local.dy / gf.size.height);
    }
    return Offset(n.dx.clamp(-1.0, 2.0), n.dy.clamp(-1.0, 2.0));
  }

  /// Starts a point drag when [at] is on a handle; true when it did.
  bool _grabHandle(int pointer, Offset at) {
    final o = _editedGuide;
    if (o == null || _canvas.isEmpty) return false;
    final handles = OverlayGeometry.handles(o.kind, o.params);
    double best = 36;
    int? index;
    for (var i = 0; i < handles.length; i++) {
      final d = (_toScreen(o, handles[i].dx, handles[i].dy) - at).distance;
      if (d < best) {
        best = d;
        index = i;
      }
    }
    if (index == null) return false;
    _handlePointer = pointer;
    _handleIndex = index;
    _handleBase = _deepCopy(o.params);
    _handleMoved = null;
    _c.selectedHandle.value = index;
    return true;
  }

  void _dragHandle(Offset at) {
    final o = _editedGuide;
    if (o == null) return;
    final moved = OverlayGeometry.moveHandle(
      o.kind,
      _handleBase,
      _handleIndex,
      _fromScreen(o, at),
    );
    if (moved == null) return;
    _handleMoved = moved;
    _c.liveGuide(o.id, _deepCopy(moved));
  }

  void _releaseHandle({required bool commit}) {
    final id = _c.editingGuide.value;
    final moved = _handleMoved;
    final base = _handleBase;
    _handlePointer = null;
    _handleMoved = null;
    if (id == null || moved == null) return;
    unawaited(
      _c.updateGuide(
        id,
        commit
            ? _deepCopy(moved)
            : {for (final k in moved.keys) k: _deepCopyValue(base[k])},
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _c.addListener(_syncImage);
    _c.liveLayers.addListener(_rebuild);
    _c.picker.addListener(_onPicker);
    _c.picker.imageSource = () => _image;
    _syncImage();
  }

  bool _wasPicking = false;

  void _onPicker() {
    final picking = _c.picker.mode;
    if (picking && !_wasPicking) {
      // A pan or pinch already under way must not commit in picker mode.
      _pointers.clear();
      _tapPointer = null;
      _moved = false;
      _latestDirty = false;
      if (_handlePointer != null) _releaseHandle(commit: false);
      _c.gestureActive = false;
    }
    _wasPicking = picking;
    if (!_c.picker.mode && (_pickPointer != null || _loupe.value != null)) {
      _pickPointer = null;
      _loupe.value = null;
    }
  }

  @override
  void didUpdateWidget(ScenePreview old) {
    super.didUpdateWidget(old);
    if (old.maxEdge != widget.maxEdge) {
      // Reload at the new quality; the current picture stays until then.
      _failed.clear();
      for (final id in {for (final l in _c.scene.layers) l.imageId}) {
        if (_loading.add(id)) unawaited(_load(id));
      }
    }
    if (old.controller != widget.controller) {
      old.controller.removeListener(_syncImage);
      old.controller.liveLayers.removeListener(_rebuild);
      old.controller.picker.removeListener(_onPicker);
      widget.controller.addListener(_syncImage);
      widget.controller.liveLayers.addListener(_rebuild);
      widget.controller.picker.addListener(_onPicker);
      _syncImage();
    }
  }

  @override
  void dispose() {
    _c.removeListener(_syncImage);
    _c.liveLayers.removeListener(_rebuild);
    _c.picker.removeListener(_onPicker);
    _c.picker.imageSource = null;
    _loupe.dispose();
    if (_pointers.isNotEmpty) _c.gestureActive = false;
    _renderer.dispose();
    for (final image in _layerImages.values) {
      image.dispose();
    }
    _layerImages.clear();
    super.dispose();
  }

  int _epoch = 0;

  void _syncImage() {
    _c.picker.syncCrop();
    if (_c.gestureEpoch != _epoch) {
      // A remote change took the gesture away: its release must send nothing.
      _epoch = _c.gestureEpoch;
      _pointers.clear();
      _moved = false;
      _latestDirty = false;
    }
    final wanted = {for (final l in _c.scene.layers) l.imageId};
    // Images no longer on the canvas go.
    for (final id in _layerImages.keys.toList()) {
      if (!wanted.contains(id)) _retire(_layerImages.remove(id));
    }
    _failed.removeWhere((id) => !wanted.contains(id));
    for (final id in wanted) {
      if (_layerImages.containsKey(id) ||
          _loading.contains(id) ||
          _failed.contains(id)) {
        continue;
      }
      _loading.add(id);
      unawaited(_load(id));
    }
    _rebuild();
  }

  /// The old frame may still be painting this frame.
  void _retire(ui.Image? old) {
    if (old == null) return;
    SchedulerBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  void _retry() {
    setState(_failed.clear);
    _syncImage();
  }

  /// Brings the canvas picture up to date with the layers as drawn: a dragged
  /// layer redraws a small composite, the rest a full one.
  void _rebuild() {
    if (!mounted) return;
    final layers = _c.liveLayers.value;
    final dragging = !listEquals(layers, _c.scene.layers);
    _renderer.update(
      layers: layers,
      images: _layerImages,
      maxEdge: dragging ? kCompositeLiveEdge : kCompositeMaxEdge,
      // A composite draws its fixed canvas, so nothing refits as images move;
      // without one, only a drag pins the old frame.
      frame:
          _c.scene.canvas ??
          (dragging ? compositeFrame(_c.scene.layers) : null),
    );
    final next = _renderer.image;
    if (identical(next, _image)) return;
    final had = _image != null;
    setState(() {
      _image = next;
      _c.imageSize = next == null
          ? null
          : Size(next.width.toDouble(), next.height.toDouble());
    });
    if (next != null || had) _c.picker.imageChanged(next);
  }

  Future<void> _load(String id) async {
    final edge = widget.maxEdge;
    ui.Image? loaded;
    try {
      loaded = widget.loader != null
          ? await widget.loader!(id)
          : await _c.loadPreview(id, maxEdge: edge);
    } catch (_) {
      loaded = null; // A loader that throws is a failed load.
    }
    if (!mounted) {
      loaded?.dispose();
      return;
    }
    _loading.remove(id);
    if (!_c.scene.layers.any((l) => l.imageId == id)) {
      // Superseded while downloading: the newest selection loads itself.
      loaded?.dispose();
      _syncImage();
      return;
    }
    if (loaded == null) {
      setState(() => _failed.add(id));
      return;
    }
    _failed.remove(id);
    final old = _layerImages[id];
    _layerImages[id] = loaded;
    _rebuild();
    if (old != null) _retire(old);
    if (_c.scene.layers.length == 1) {
      // Keep the single-image behaviours: the gesture maths and the picker
      // follow the decoded preview.
      _c.picker.imageChanged(_image);
    }
  }

  // ---- Gestures ----

  bool get _active => widget.enabled && _image != null;

  void _rebase() {
    _startView = _c.view.value;
    _startPoints = _pointers.values.toList();
    if (_layerMode) {
      final id = _startLayer?.id;
      _startLayer = _liveLayer(id) ?? _startLayer;
      _startCanvasPoints = [for (final p in _pointers.values) ?_toCanvas(p)];
    }
    if (_guideMode) {
      final g = _liveOverlay(_startGuide?.id) ?? _startGuide;
      _startGuide = g;
      _startGuidePts = g == null
          ? const []
          : [for (final p in _pointers.values) ?_toOwnerLocal(g, p)];
    }
  }

  /// The composite frame of the layers the TV has committed.
  Rect? get _frameNow => sceneFrame(_c.scene.layers, _c.scene.canvas);

  /// The canvas-unit point under the screen point [p].
  Offset? _toCanvas(Offset p) {
    final frame = _frameNow;
    if (frame == null || _canvas.isEmpty) return null;
    return screenToCanvas(
      view: _c.view.value,
      frame: frame,
      crop: _c.scene.crop,
      screen: _canvas,
      p: p,
    );
  }

  Layer? _liveLayer(String? id) {
    if (id == null) return null;
    for (final l in _c.liveLayers.value) {
      if (l.id == id) return l;
    }
    return null;
  }

  /// A tap on the composite: select the layer under the finger, or none.
  void _selectAt(Offset at) {
    // A guide under the finger wins unless an image above it covers the spot. Tapping the
    // same place again moves on to the next guide there.
    final guides = _guidesAt(at);
    if (guides.isNotEmpty) {
      final now = _c.selectedGuide.value;
      var pick = guides.first;
      final at0 = guides.indexWhere((g) => g.id == now);
      if (at0 >= 0 && guides.length > 1) {
        pick = guides[(at0 + 1) % guides.length];
      }
      if (pick.id != now) {
        _c.selectedGuide.value = pick.id;
        if (widget.haptics) unawaited(HapticFeedback.selectionClick());
      }
      return;
    }
    final c = _toCanvas(at);
    final hit = c == null || _c.scene.layers.length < 2
        ? null
        : hitLayer(_c.scene.layers, c);
    if (_c.selectedGuide.value != null) _c.selectedGuide.value = null;
    if (hit?.id != _c.selectedLayer.value) {
      _c.selectedLayer.value = hit?.id;
      if (hit != null && widget.haptics) {
        unawaited(HapticFeedback.selectionClick());
      }
    }
  }

  void _down(PointerDownEvent e) {
    widget.onTouch?.call();
    if (!_active) return;
    if (_c.picker.mode) {
      // Picker mode: one finger moves the picker; pan and pinch are off.
      if (_pickPointer == null) {
        _pickPointer = e.pointer;
        _pickAt(e.localPosition);
      }
      return;
    }
    if (!_c.placing.value &&
        _handlePointer == null &&
        _grabHandle(e.pointer, e.localPosition)) {
      return;
    }
    if (_handlePointer != null && _handlePointer != e.pointer) return;
    if (_c.placing.value) {
      if (_pointers.isEmpty) {
        _tapPointer = e.pointer;
        _tapDown = e.localPosition;
      } else {
        _tapPointer = null;
      }
    }
    if (_pointers.isEmpty) {
      _c.gestureActive = true;
      _moved = false;
      _gestureOrigin = _c.view.value;
      _atFit = _isFit(_gestureOrigin);
      _atRight = _isRight(_gestureOrigin);
      _startLayer = _liveLayer(_c.selectedLayer.value);
      _layerMode = _startLayer != null && !_c.placing.value;
      final picked = _liveOverlay(_c.selectedGuide.value);
      _startGuide = picked != null && !picked.locked ? picked : null;
      _guideMode = _startGuide != null && !_c.placing.value && !_layerMode;
      _liveGuide = null;
      final canSelect =
          (_c.scene.layers.length > 1 || _c.liveOverlays.value.isNotEmpty) &&
          !_c.placing.value;
      _selPointer = canSelect ? e.pointer : null;
      _selDown = e.localPosition;
    } else {
      _selPointer = null;
    }
    _pointers[e.pointer] = e.localPosition;
    _rebase();
  }

  /// Reads the pixel under [at]; outside the image the loupe hides and the
  /// previous reading stays. Nothing is sent to the TV.
  void _pickAt(Offset at) {
    if (_canvas.isEmpty) return;
    final n = screenToImage(_c.view.value, _framePx, _canvas, at);
    _loupe.value = _c.picker.pick(n) ? at : null;
  }

  void _move(PointerMoveEvent e) {
    if (e.pointer == _pickPointer) {
      _pickAt(e.localPosition);
      return;
    }
    if (e.pointer == _handlePointer) {
      _dragHandle(e.localPosition);
      return;
    }
    if (!_pointers.containsKey(e.pointer)) return;
    if (e.pointer == _tapPointer &&
        (e.localPosition - _tapDown).distance > 12) {
      _tapPointer = null;
    }
    if (e.pointer == _selPointer &&
        (e.localPosition - _selDown).distance > 12) {
      _selPointer = null;
    }
    _pointers[e.pointer] = e.localPosition;
    _moved = true;
    _latestDirty = true;
    if (_framePending) return; // Coalesce: the next frame uses the latest.
    _framePending = true;
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _framePending = false;
      if (!mounted) return;
      _applyLatest(live: true);
    });
  }

  /// Computes the view from the pointers, shows it, and optionally sends it.
  ViewState _applyLatest({required bool live}) {
    if (!_latestDirty || _pointers.isEmpty) return _c.view.value;
    _latestDirty = false;
    final image = _image;
    if (image == null || _canvas.isEmpty) return _c.view.value;
    if (_guideMode) {
      final g = _startGuide;
      if (g != null) {
        final of = ownerGuideFrame(
          scene: _c.scene,
          o: g,
          fullImage: _fullPx,
          cropped: _framePx,
        );
        final now = [for (final p in _pointers.values) ?_toOwnerLocal(g, p)];
        final placement = placementFromGesture(
          g.placement,
          of.size,
          _startGuidePts,
          now,
        );
        _liveGuide = placement;
        if (live) {
          _c.liveGuidePlacement(g.id, placement);
        } else {
          _c.liveOverlays.value = [
            for (final o in _c.liveOverlays.value)
              if (o.id == g.id) o.copyWith(placement: placement) else o,
          ];
        }
      }
      return _c.view.value;
    }
    if (_layerMode) {
      final start = _startLayer;
      if (start != null) {
        final now = [for (final p in _pointers.values) ?_toCanvas(p)];
        var moved = layerFromGesture(start, _startCanvasPoints, now);
        final board = _c.scene.canvas;
        if (board != null) {
          // The centre stays on the canvas: the layer slides along an edge
          // instead of leaving. One tick as it reaches the limit.
          final held = clampLayer(moved, board);
          final atEdge = held != moved;
          if (atEdge && !_atEdge && widget.haptics) {
            unawaited(HapticFeedback.selectionClick());
          }
          _atEdge = atEdge;
          moved = held;
        }
        if (live) {
          _c.sendLayerLive(moved);
        } else {
          _c.liveLayers.value = [
            for (final l in _c.liveLayers.value) l.id == moved.id ? moved : l,
          ];
        }
      }
      return _c.view.value;
    }
    final next = viewFromGesture(
      _startView,
      croppedSize(
        Size(image.width.toDouble(), image.height.toDouble()),
        _c.scene.crop,
      ),
      _canvas,
      _startPoints,
      _pointers.values.toList(),
    );
    _c.view.value = next;
    _tick(next);
    if (live) _c.sendLive(next);
    return next;
  }

  bool _atEdge = false;

  // Guide gesture: the selected guide follows the fingers.
  bool _guideMode = false;
  OverlaySpec? _startGuide;
  List<Offset> _startGuidePts = const [];
  GuidePlacement? _liveGuide;

  /// A finger this close (dp) to a guide's lines picks it: thin lines are hard
  /// to hit, so the target is a fingertip.
  static const double kGuideHitSlop = 24;

  OverlaySpec? _liveOverlay(String? id) {
    if (id == null) return null;
    for (final o in _c.liveOverlays.value) {
      if (o.id == id) return o;
    }
    return null;
  }

  /// [p] (screen) in the pixels of guide [o]'s owner image, before the guide's
  /// own placement; null when the view cannot be inverted.
  Offset? _toOwnerLocal(OverlaySpec o, Offset p) {
    final of = ownerGuideFrame(
      scene: _c.scene,
      o: o,
      fullImage: _fullPx,
      cropped: _framePx,
    );
    final m = of.toScreen(viewMatrix(_c.view.value, _framePx, _canvas));
    final inv = Matrix4.tryInvert(m);
    if (inv == null) return null;
    final b = inv.storage;
    return Offset(
      b[0] * p.dx + b[4] * p.dy + b[12],
      b[1] * p.dx + b[5] * p.dy + b[13],
    );
  }

  /// The guides under a finger at [at], nearest first (topmost wins a tie):
  /// shown, unlocked, drawn in the picture, within a fingertip.
  List<OverlaySpec> _guidesAt(Offset at) {
    if (_c.scene.guidesHidden || _canvas.isEmpty) return const [];
    final m = viewMatrix(_c.view.value, _framePx, _canvas);
    final hits = <(double, int, OverlaySpec)>[];
    final list = _c.liveOverlays.value;
    final onCanvas = _toCanvas(at);
    for (var i = list.length - 1; i >= 0; i--) {
      final o = list[i];
      if (!o.visible || o.locked) continue;
      // An image above the guide hides it there: the tap is the image's.
      if (onCanvas != null && guideCoveredAt(_c.scene.layers, o, onCanvas)) {
        continue;
      }
      final d = guideHitDistance(
        scene: _c.scene,
        o: o,
        imageToScreen: m,
        fullImage: _fullPx,
        cropped: _framePx,
        at: at,
      );
      if (d != null && d <= kGuideHitSlop) hits.add((d, -i, o));
    }
    hits.sort((a, b) {
      final c = a.$1.compareTo(b.$1);
      return c != 0 ? c : a.$2.compareTo(b.$2);
    });
    return [for (final h in hits) h.$3];
  }

  static bool _isFit(ViewState v) => (v.scale - 1).abs() <= 0.03;

  static bool _isRight(ViewState v) =>
      (v.rot - (v.rot / 90).roundToDouble() * 90).abs() <= 3;

  /// A tick when the view arrives at a snap (fit, right angle), not while it
  /// stays there.
  void _tick(ViewState v) {
    final fit = _isFit(v);
    final right = _isRight(v);
    if (widget.haptics && ((fit && !_atFit) || (right && !_atRight))) {
      unawaited(HapticFeedback.selectionClick());
    }
    _atFit = fit;
    _atRight = right;
  }

  void _up(int pointer) {
    if (pointer == _pickPointer) {
      _pickPointer = null;
      _loupe.value = null;
      return;
    }
    if (pointer == _handlePointer) {
      _releaseHandle(commit: true);
      return;
    }
    if (!_pointers.containsKey(pointer)) return;
    if (pointer == _tapPointer) {
      _tapPointer = null;
      _placeTap(_pointers[pointer]!);
    }
    if (pointer == _selPointer) {
      _selPointer = null;
      if (!_moved) _selectAt(_pointers[pointer]!);
    }
    _applyLatest(live: false);
    _pointers.remove(pointer);
    if (_pointers.isNotEmpty) {
      _rebase(); // A finger stays: carry on without a jump.
      return;
    }
    _c.gestureActive = false;
    _latestDirty = false;
    final layerMode = _layerMode;
    _layerMode = false;
    final guideMode = _guideMode;
    _guideMode = false;
    if (!_moved) return;
    _moved = false;
    if (guideMode) {
      final g = _startGuide;
      final placement = _liveGuide;
      if (g != null && placement != null) {
        unawaited(_c.placeGuide(g.id, placement: placement));
      }
      return;
    }
    if (layerMode) {
      _commitLayer();
      return;
    }
    unawaited(_c.setView(snapView(_c.view.value)));
  }

  /// The finger lifted after moving a layer: one undoable step on the TV.
  void _commitLayer() {
    final live = _liveLayer(_startLayer?.id);
    if (live == null) return;
    final rot = snapRotation(live.rot);
    unawaited(
      _c.setLayer(live.id, {
        'x': live.x,
        'y': live.y,
        'scale': live.scale,
        'rot': rot,
      }),
    );
  }

  /// A tap while placing: the point under the finger, when it is on the image.
  void _placeTap(Offset at) {
    if (_canvas.isEmpty || _image == null) return;
    // The point goes in the frame of the guide being placed.
    final id = _c.editingGuide.value;
    final o = id == null ? null : _c.guideById(id);
    final n = o == null
        ? screenToImage(_c.view.value, _framePx, _canvas, at)
        : _fromScreen(o, at);
    unawaited(_c.placePoint(n));
  }

  /// The system took the touch away: back to where the gesture began, and
  /// nothing is committed.
  void _cancel() {
    if (_pickPointer != null) {
      _pickPointer = null;
      _loupe.value = null;
    }
    _tapPointer = null;
    if (_handlePointer != null) _releaseHandle(commit: false);
    if (_pointers.isEmpty) return;
    _pointers.clear();
    _latestDirty = false;
    _c.gestureActive = false;
    _selPointer = null;
    final layerMode = _layerMode;
    _layerMode = false;
    final guideMode = _guideMode;
    _guideMode = false;
    if (_moved && guideMode) {
      // Back to where the guide was, here and on the TV.
      _moved = false;
      final g = _startGuide;
      if (g != null) _c.liveGuidePlacement(g.id, g.placement);
    } else if (_moved && layerMode) {
      // Back to where the layer was, here and on the TV.
      _moved = false;
      final start = _startLayer;
      if (start != null) _c.sendLayerLive(start);
    } else if (_moved) {
      _moved = false;
      _c.view.value = _gestureOrigin;
      _c.sendLive(_gestureOrigin);
    }
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    final imageSize = image == null
        ? const Size(1280, 720)
        : Size(image.width.toDouble(), image.height.toDouble());
    return Stack(
      children: [
        _canvasBox(image, imageSize),
        Positioned(
          left: 8,
          top: 8,
          child: ListenableBuilder(
            listenable: Listenable.merge([_c.selectedLayer, _c.selectedGuide]),
            builder: (context, _) =>
                _c.selectedLayer.value == null && _c.selectedGuide.value == null
                ? const SizedBox.shrink()
                : FilledButton.tonalIcon(
                    key: const ValueKey('layer-done'),
                    onPressed: () {
                      _c.selectedLayer.value = null;
                      _c.selectedGuide.value = null;
                    },
                    icon: const Icon(Icons.check),
                    label: const Text('Done'),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _canvasBox(ui.Image? image, Size imageSize) {
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Opacity(
        opacity: widget.enabled ? 1 : 0.4,
        child: ClipRect(
          child: Listener(
            key: const ValueKey('scene-preview'),
            behavior: HitTestBehavior.opaque,
            onPointerDown: _down,
            onPointerMove: _move,
            onPointerUp: (e) => _up(e.pointer),
            onPointerCancel: (e) => _cancel(),
            child: LayoutBuilder(
              builder: (context, constraints) {
                _canvas = constraints.biggest;
                final canvas = SceneCanvas(
                  scene: _c.scene,
                  view: _c.view,
                  imageSize: imageSize,
                  registry: _registry,
                  liveOverlays: _c.liveOverlays,
                  image: image == null
                      ? const SizedBox.shrink()
                      : FilteredImage(
                          image: image,
                          filters: _c.scene.filters,
                          peek: _c.peek,
                        ),
                );
                final withHandles = Stack(
                  fit: StackFit.expand,
                  children: [
                    canvas,
                    ValueListenableBuilder<Offset?>(
                      valueListenable: _loupe,
                      builder: (context, at, _) => at == null
                          ? const SizedBox.shrink()
                          : IgnorePointer(
                              child: CustomPaint(
                                key: const ValueKey('picker-loupe'),
                                painter: _LoupePainter(this),
                              ),
                            ),
                    ),
                    IgnorePointer(
                      child: CustomPaint(
                        key: const ValueKey('layer-outline'),
                        painter: _LayerOutlinePainter(this),
                      ),
                    ),
                    IgnorePointer(
                      child: CustomPaint(
                        key: const ValueKey('guide-outline'),
                        painter: _GuideOutlinePainter(this),
                      ),
                    ),
                    Semantics(
                      label: 'Guide handles, drag to move a point',
                      child: IgnorePointer(
                        child: CustomPaint(
                          key: const ValueKey('guide-handles'),
                          painter: _HandlePainter(this),
                        ),
                      ),
                    ),
                  ],
                );
                if (_failed.isEmpty) return withHandles;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    withHandles,
                    Center(
                      child: TextButton(
                        key: const ValueKey('preview-retry'),
                        onPressed: _retry,
                        child: const Text('Preview unavailable, tap to retry'),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// The outline of the selected layer (phone only: the TV never shows it).
class _LayerOutlinePainter extends CustomPainter {
  _LayerOutlinePainter(this.state)
    : super(
        repaint: Listenable.merge([
          state._c.selectedLayer,
          state._c.liveLayers,
          state._c.view,
        ]),
      );

  final _ScenePreviewState state;

  @override
  void paint(Canvas canvas, Size size) {
    final c = state._c;
    final layer = state._liveLayer(c.selectedLayer.value);
    final frame = state._frameNow;
    if (layer == null || frame == null || size.isEmpty || !layer.visible) {
      return;
    }
    final pts = [
      for (final p in layerCorners(layer))
        canvasToScreen(
          view: c.view.value,
          frame: frame,
          crop: c.scene.crop,
          screen: size,
          c: p,
        ),
    ];
    final path = Path()..addPolygon(pts, true);
    canvas
      ..drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..color = const Color(0xFF000000),
      )
      ..drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = const Color(0xFFFFD54F),
      );
    for (final p in pts) {
      canvas.drawCircle(p, 5, Paint()..color = const Color(0xFFFFD54F));
    }
  }

  @override
  bool shouldRepaint(_LayerOutlinePainter old) => false;
}

/// The frame of the picked guide: its image's outline carried by the guide's
/// own placement, so a turn or a scale shows.
class _GuideOutlinePainter extends CustomPainter {
  _GuideOutlinePainter(this.state)
    : super(
        repaint: Listenable.merge([
          state._c.selectedGuide,
          state._c.liveOverlays,
          state._c.liveLayers,
          state._c.view,
        ]),
      );

  final _ScenePreviewState state;

  @override
  void paint(Canvas canvas, Size size) {
    final c = state._c;
    final o = state._liveOverlay(c.selectedGuide.value);
    if (o == null || !o.visible || size.isEmpty || state._image == null) {
      return;
    }
    final gf =
        guideFrame(
          scene: c.scene,
          o: o,
          fullImage: state._fullPx,
          cropped: state._framePx,
        ) ??
        GuideFrame(state._framePx, Matrix4.identity());
    final m = gf
        .toScreen(viewMatrix(c.view.value, state._framePx, size))
        .storage;
    Offset at(double x, double y) =>
        Offset(m[0] * x + m[4] * y + m[12], m[1] * x + m[5] * y + m[13]);
    // The box the guide really draws in, not the whole picture it sits on.
    final box = guideBounds(o, gf.size);
    final pts = [
      at(box.left, box.top),
      at(box.right, box.top),
      at(box.right, box.bottom),
      at(box.left, box.bottom),
    ];
    final path = Path()..addPolygon(pts, true);
    canvas
      ..drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..color = const Color(0xFF000000),
      )
      ..drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = kFocus,
      );
    for (final p in pts) {
      canvas.drawCircle(p, 5, Paint()..color = kFocus);
    }
  }

  @override
  bool shouldRepaint(_GuideOutlinePainter old) => false;
}

/// Round handles on the points of the guide being edited, and the points
/// tapped so far while placing.
class _HandlePainter extends CustomPainter {
  _HandlePainter(this.state)
    : super(
        repaint: Listenable.merge([
          state._c.liveOverlays,
          state._c.view,
          state._c.editingGuide,
          state._c.selectedHandle,
          state._c.pendingPoints,
          state._c.placing,
        ]),
      );

  final _ScenePreviewState state;

  @override
  void paint(Canvas canvas, Size size) {
    final o = state._editedGuide;
    if (o == null || state._canvas.isEmpty) return;
    final fill = Paint()..color = const Color(0xFFFFFFFF);
    final chosen = Paint()..color = const Color(0xFFFFC107);
    final pending = Paint()..color = const Color(0xFF00E5FF);
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = const Color(0xFF000000);
    final handles = OverlayGeometry.handles(o.kind, o.params);
    final selected = state._c.selectedHandle.value;
    for (var i = 0; i < handles.length; i++) {
      final at = state._toScreen(o, handles[i].dx, handles[i].dy);
      canvas.drawCircle(at, 10, i == selected ? chosen : fill);
      canvas.drawCircle(at, 10, edge);
    }
    for (final p in state._c.pendingPoints.value) {
      final at = state._toScreen(o, p.dx, p.dy);
      canvas.drawCircle(at, 8, pending);
      canvas.drawCircle(at, 8, edge);
    }
  }

  @override
  bool shouldRepaint(_HandlePainter old) => true;
}

/// The loupe of the picker: the unfiltered picture magnified 8 times about
/// 80 dp above the finger, with a crosshair and the swatch.
class _LoupePainter extends CustomPainter {
  _LoupePainter(this.state)
    : super(repaint: Listenable.merge([state._loupe, state._c.picker]));

  final _ScenePreviewState state;

  static const double radius = 48;
  static const double zoom = 8;
  static const double lift = 80;

  @override
  void paint(Canvas canvas, Size size) {
    final at = state._loupe.value;
    final image = state._image;
    if (at == null || image == null || state._canvas.isEmpty) return;
    var centre = at - const Offset(0, lift);
    if (centre.dy - radius < 0) centre = at + const Offset(0, lift);
    centre = Offset(
      centre.dx.clamp(radius, size.width - radius).toDouble(),
      centre.dy.clamp(radius, size.height - radius).toDouble(),
    );
    final circle = Path()
      ..addOval(Rect.fromCircle(center: centre, radius: radius));
    canvas
      ..save()
      ..clipPath(circle)
      ..drawRect(Offset.zero & size, Paint()..color = const Color(0xFF000000));
    final frame = state._framePx;
    final m = Matrix4.identity()
      ..translateByDouble(centre.dx, centre.dy, 0, 1)
      ..scaleByDouble(zoom, zoom, 1, 1)
      ..translateByDouble(-at.dx, -at.dy, 0, 1)
      ..multiply(viewMatrix(state._c.view.value, frame, state._canvas));
    final crop = state._c.scene.crop;
    final iw = image.width.toDouble();
    final ih = image.height.toDouble();
    canvas
      ..transform(m.storage)
      ..drawImageRect(
        image,
        Rect.fromLTWH(crop.x * iw, crop.y * ih, crop.w * iw, crop.h * ih),
        Offset.zero & frame,
        Paint()..filterQuality = FilterQuality.none,
      )
      ..restore();
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = const Color(0xFFFFFFFF);
    final dark = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = const Color(0xFF000000);
    for (final p in [dark, line]) {
      final o = p == dark ? 1.0 : 0.0;
      canvas
        ..drawLine(
          centre + Offset(-radius * 0.5 + o, o),
          centre + Offset(radius * 0.5 + o, o),
          p,
        )
        ..drawLine(
          centre + Offset(o, -radius * 0.5 + o),
          centre + Offset(o, radius * 0.5 + o),
          p,
        );
    }
    canvas
      ..drawCircle(
        centre,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = const Color(0xFFFFFFFF),
      )
      ..drawCircle(centre, radius + 1.5, dark..strokeWidth = 1.5);
    final r = state._c.picker.reading;
    if (r != null) {
      final sw = centre + const Offset(radius * 0.7, -radius * 0.7);
      canvas
        ..drawCircle(
          sw,
          11,
          Paint()..color = Color.fromARGB(255, r.r, r.g, r.b),
        )
        ..drawCircle(
          sw,
          11,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = const Color(0xFFFFFFFF),
        );
    }
  }

  @override
  bool shouldRepaint(_LoupePainter old) => true;
}
