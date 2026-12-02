import 'dart:async';
import 'dart:ui' as ui;

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../library/image_store.dart';
import '../settings/tv_settings.dart';
import '../tv_theme.dart';
import 'decode_plan.dart';
import 'scene_module.dart';
import 'timer_overlay.dart';

export '../settings/tv_settings.dart' show kProfileOverlay;

/// Turns a stored image id into a decoded image, or null when it cannot be
/// shown.
typedef TvImageDecoder = Future<ui.Image?> Function(String imageId);

/// Turns a stored image id into a decoded image whose long edge is at most
/// [longEdge] pixels (never enlarged), or null when it cannot be shown.
typedef TvSizedImageDecoder = Future<ui.Image?> Function(
  String imageId,
  int longEdge,
);

/// Longest edge the TV decodes an image to when it is not told a size.
const kTvDecodeLongEdge = 2560;

/// Decoder that reads the stored file at the size it is shown at (see
/// `decode_plan.dart`): as sharp as the screen needs, no more.
TvSizedImageDecoder storeSizedDecoder(ImageStore store) =>
    (imageId, longEdge) async {
      try {
        final info = await store.byId(imageId);
        if (info == null) return null;
        final bytes = await store.fileFor(imageId, 'full').readAsBytes();
        final landscape = info.w >= info.h;
        final long = landscape ? info.w : info.h;
        final edge = longEdge < long ? longEdge : long;
        final codec = await ui.instantiateImageCodec(
          bytes,
          targetWidth: landscape ? edge : null,
          targetHeight: landscape ? null : edge,
          allowUpscaling: false,
        );
        final frame = await codec.getNextFrame();
        codec.dispose();
        return frame.image;
      } catch (_) {
        return null;
      }
    };

/// Default decoder: reads the stored file and decodes it once at roughly
/// screen resolution (never upscaled).
TvImageDecoder storeDecoder(ImageStore store) => (imageId) async {
  try {
    final info = await store.byId(imageId);
    if (info == null) return null;
    final bytes = await store.fileFor(imageId, 'full').readAsBytes();
    final landscape = info.w >= info.h;
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: landscape ? _cap(info.w) : null,
      targetHeight: landscape ? null : _cap(info.h),
    );
    final frame = await codec.getNextFrame();
    codec.dispose();
    return frame.image;
  } catch (_) {
    return null;
  }
};

int _cap(int edge) => edge > kTvDecodeLongEdge ? kTvDecodeLongEdge : edge;

/// The TV's viewer: shows the scene's image, following the live view.
///
/// The image is decoded once, one decode at a time, always ending on the
/// newest selection. A live view change repaints only the image layer.
class TvViewer extends StatefulWidget {
  const TvViewer({
    super.key,
    required this.module,
    required this.decoder,
    this.profile,
    this.settings,
    this.phoneCount,
    this.address,
    this.registry,
    this.playAlert,
    this.sizedDecoder,
    this.redecodeDelay = const Duration(milliseconds: 300),
  });

  /// When set, each layer is decoded at the size it is shown at and decoded
  /// again, [redecodeDelay] after the view or layers stop changing, when the
  /// picture needs more or much less (`decode_plan.dart`). [decoder] is then
  /// not used.
  final TvSizedImageDecoder? sizedDecoder;

  /// How long the view must rest before a sharper decode starts.
  final Duration redecodeDelay;

  /// The end-of-pose sound (the system alert when null); tests pass a probe.
  final VoidCallback? playAlert;

  final SceneModule module;
  final TvImageDecoder decoder;

  /// Forces the profiling overlay on or off; null follows the setting.
  final bool? profile;

  /// Display settings (inset, status strip, tip, IP and port, profiling).
  /// Null shows the viewer with defaults and no picture tip.
  final TvSettingsController? settings;

  /// Connected phone count for the status strip.
  final ValueListenable<int>? phoneCount;

  /// "ip:port" for the diagnostics line (null: no Wi-Fi address).
  final String? address;

  /// Overlay renderers; the default guide renderers when null.
  final OverlayRendererRegistry? registry;

  @override
  State<TvViewer> createState() => _TvViewerState();
}

class _TvViewerState extends State<TvViewer> {
  final OverlayRendererRegistry _registry = defaultOverlayRegistry();

  /// The picture on the canvas: the layer's own image for one unmoved image,
  /// else the composite. Owned by [_renderer], not disposed here.
  ui.Image? _image;

  /// The decoded images of the layers, owned here.
  final Map<String, ui.Image> _layerImages = {};

  /// Images that could not be decoded; a new scene change tries them again.
  final Set<String> _failedIds = {};
  final CompositeRenderer _renderer = CompositeRenderer();
  bool _decoding = false;
  bool _disposed = false;

  /// The long edge each decoded image was asked for.
  final Map<String, int> _requested = {};
  Timer? _settle;

  /// The output surface in physical pixels, as of the last layout.
  Size _screenPx = Size.zero;

  late final TvSettingsController _settings =
      widget.settings ??
      (_ownSettings = TvSettingsController(
        initial: const TvSettings(pictureTipShown: true),
      ));
  TvSettingsController? _ownSettings;
  late final ValueListenable<int> _phones =
      widget.phoneCount ?? (_ownPhones = ValueNotifier(0));
  ValueNotifier<int>? _ownPhones;

  static const _stripTime = Duration(seconds: 5);
  static const _tipTime = Duration(seconds: 10);
  Timer? _stripTimer;
  Timer? _tipTimer;
  bool _stripVisible = true;
  StatusStripMode? _lastMode;
  int _lastPhones = 0;

  @override
  void initState() {
    super.initState();
    _lastMode = _settings.value.statusStrip;
    _lastPhones = _phones.value;
    _settings.addListener(_onSettings);
    _phones.addListener(_onPhones);
    _showStripBriefly();
    _syncTip();
    widget.module.sceneState.addListener(_onScene);
    widget.module.layersLive.addListener(_rebuild);
    widget.module.view.addListener(_scheduleSettle);
    if (_wantedIds.isNotEmpty) unawaited(_pump());
  }

  /// A sharper (or smaller) decode waits until the view rests: never per live
  /// frame.
  void _scheduleSettle() {
    if (widget.sizedDecoder == null || _disposed) return;
    _settle?.cancel();
    _settle = Timer(widget.redecodeDelay, () {
      if (!_disposed) unawaited(_pump());
    });
  }

  /// The long edge to decode each wanted image at.
  Map<String, int>? _plan() {
    if (widget.sizedDecoder == null) return null;
    final scene = widget.module.sceneState.value;
    return planDecodeEdges(
      layers: scene.layers,
      crop: scene.crop,
      view: widget.module.view.value,
      screenPx: _screenPx,
      canvas: scene.canvas,
    );
  }

  /// The images the scene needs.
  Set<String> get _wantedIds => {
    for (final l in widget.module.sceneState.value.layers) l.imageId,
  };

  /// The auto-hiding strip shows now and hides after five seconds.
  void _showStripBriefly() {
    _stripTimer?.cancel();
    _stripVisible = true;
    _stripTimer = Timer(_stripTime, () {
      if (mounted) setState(() => _stripVisible = false);
    });
  }

  void _onSettings() {
    final mode = _settings.value.statusStrip;
    if (mode != _lastMode) {
      _lastMode = mode;
      if (mode == StatusStripMode.auto) {
        _showStripBriefly();
      }
    }
    _syncTip();
  }

  void _onPhones() {
    final n = _phones.value;
    if (n != _lastPhones) {
      _lastPhones = n;
      _showStripBriefly();
      if (mounted) setState(() {});
    }
  }

  /// The picture-mode tip shows until it was on screen for a while, then it
  /// is remembered as shown.
  void _syncTip() {
    if (_settings.value.pictureTipShown) {
      _tipTimer?.cancel();
      _tipTimer = null;
    } else {
      _tipTimer ??= Timer(_tipTime, () {
        _tipTimer = null;
        unawaited(_settings.change((s) => s.copyWith(pictureTipShown: true)));
      });
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _stripTimer?.cancel();
    _tipTimer?.cancel();
    _settings.removeListener(_onSettings);
    _phones.removeListener(_onPhones);
    _ownSettings?.dispose();
    _ownPhones?.dispose();
    widget.module.sceneState.removeListener(_onScene);
    widget.module.layersLive.removeListener(_rebuild);
    widget.module.view.removeListener(_scheduleSettle);
    _settle?.cancel();
    _renderer.dispose();
    for (final image in _layerImages.values) {
      image.dispose();
    }
    _layerImages.clear();
    super.dispose();
  }

  void _onScene() {
    final wanted = _wantedIds;
    // Images no longer on the canvas go.
    for (final id in _layerImages.keys.toList()) {
      if (!wanted.contains(id)) _retire(_layerImages.remove(id));
    }
    // A scene change tries a failed image again.
    final retry = _failedIds.isNotEmpty;
    _failedIds.removeWhere((id) => retry || !wanted.contains(id));
    _requested.removeWhere((id, _) => !wanted.contains(id));
    _rebuild();
    if (mounted) setState(() {}); // Crop, background or the welcome card.
    if (wanted.any((id) => !_layerImages.containsKey(id))) {
      unawaited(_pump());
    } else {
      _scheduleSettle(); // The scene may need other sizes now.
    }
  }

  /// The next image to decode and at what size: a missing one first, then one
  /// whose decode no longer fits what is shown.
  (String, int)? _nextTask() {
    final plan = _plan();
    final wanted = _wantedIds;
    for (final id in wanted) {
      if (!_layerImages.containsKey(id) && !_failedIds.contains(id)) {
        return (id, plan?[id] ?? kTvDecodeLongEdge);
      }
    }
    if (plan == null) return null;
    for (final id in wanted) {
      final have = _requested[id];
      final want = plan[id];
      if (have != null && want != null && needsRedecode(have, want)) {
        return (id, want);
      }
    }
    return null;
  }

  /// Single flight: while a decode runs, the next task waits. A decode
  /// finished for an image the scene dropped meanwhile is discarded. A sharper
  /// decode replaces the old one only when it is ready, so nothing flashes.
  Future<void> _pump() async {
    if (_decoding) return;
    _decoding = true;
    try {
      while (!_disposed) {
        final task = _nextTask();
        if (task == null) break;
        final (id, edge) = task;
        final sized = widget.sizedDecoder;
        final decoded = sized != null
            ? await sized(id, edge)
            : await widget.decoder(id);
        if (_disposed) {
          decoded?.dispose();
          break;
        }
        if (!_wantedIds.contains(id)) {
          // Superseded while decoding: drop it and decode what is needed now.
          decoded?.dispose();
          continue;
        }
        if (decoded == null) {
          if (_layerImages.containsKey(id)) {
            // A sharper decode failed: keep what is shown, ask no more for it.
            _requested[id] = edge;
          } else if (mounted) {
            // Unreadable: say so; the next scene change tries again.
            setState(() => _failedIds.add(id));
          }
          continue;
        }
        final old = _layerImages[id];
        _layerImages[id] = decoded;
        _requested[id] = edge;
        _rebuild();
        _retire(old);
      }
    } finally {
      _decoding = false;
    }
  }

  /// Brings the canvas picture up to date with the layers as drawn: a dragged
  /// layer redraws a small composite, the rest a full one.
  void _rebuild() {
    if (_disposed) return;
    final layers = widget.module.layersLive.value;
    final scene = widget.module.sceneState.value;
    final dragging = !listEquals(layers, scene.layers);
    _renderer.update(
      layers: layers,
      images: _layerImages,
      maxEdge: dragging ? kCompositeLiveEdge : kCompositeMaxEdge,
      // A composite draws its fixed canvas, so nothing refits as images move;
      // without one, only a drag pins the old frame.
      frame: scene.canvas ?? (dragging ? compositeFrame(scene.layers) : null),
    );
    final next = _renderer.image;
    if (identical(next, _image)) return;
    if (mounted) {
      setState(() => _image = next);
    } else {
      _image = next;
    }
  }

  /// The old frame may still be painting this frame.
  void _retire(ui.Image? old) {
    if (old == null) return;
    SchedulerBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    final size = image == null
        ? const Size(1920, 1080)
        : Size(image.width.toDouble(), image.height.toDouble());
    return ListenableBuilder(
      listenable: _settings,
      builder: (context, _) {
        final s = _settings.value;
        final o = s.overscan;
        final showStrip =
            s.statusStrip == StatusStripMode.always ||
            (s.statusStrip == StatusStripMode.auto && _stripVisible);
        return LayoutBuilder(
          builder: (context, c) {
            final dpr = MediaQuery.devicePixelRatioOf(context);
            final px = Size(c.maxWidth * dpr, c.maxHeight * dpr);
            if (px != _screenPx) {
              _screenPx = px;
              SchedulerBinding.instance.addPostFrameCallback(
                (_) => _scheduleSettle(),
              );
            }
            return Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(color: Colors.black),
                // Everything is laid out inside the overscan inset.
                Padding(
                  key: const ValueKey('viewer-area'),
                  padding: EdgeInsets.fromLTRB(
                    c.maxWidth * o.left / 100,
                    c.maxHeight * o.top / 100,
                    c.maxWidth * o.right / 100,
                    c.maxHeight * o.bottom / 100,
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      SceneCanvas(
                        scene: widget.module.current,
                        view: widget.module.view,
                        imageSize: size,
                        crop: widget.module.current.crop,
                        registry: widget.registry ?? _registry,
                        liveOverlays: widget.module.overlays,
                        image: image == null
                            ? const SizedBox.shrink()
                            : FilteredImage(
                                image: image,
                                filters: widget.module.current.filters,
                                peek: widget.module.peeking,
                              ),
                      ),
                      if (image == null && _wantedIds.isEmpty)
                        const _WelcomeCard(),
                      if (_failedIds.isNotEmpty) const _FailedCard(),
                      TvTimerOverlay(
                        module: widget.module,
                        settings: _settings,
                        playAlert: widget.playAlert,
                      ),
                      if (widget.profile ?? s.profilingOverlay)
                        _ProfileOverlay(module: widget.module),
                      if (showStrip)
                        _StatusStrip(name: s.tvName, phones: _phones.value),
                      if (s.showIpPort) _IpLine(address: widget.address),
                      if (!s.pictureTipShown) const _PictureTip(),
                    ],
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _StatusStrip extends StatelessWidget {
  const _StatusStrip({required this.name, required this.phones});

  final String name;
  final int phones;

  @override
  Widget build(BuildContext context) => Positioned(
    bottom: TvGap.l,
    left: 0,
    right: 0,
    child: IgnorePointer(
      child: Center(
        child: Container(
          key: const ValueKey('status-strip'),
          padding: const EdgeInsets.symmetric(
            horizontal: TvGap.m,
            vertical: TvGap.xs,
          ),
          decoration: BoxDecoration(
            color: TvColors.veil,
            borderRadius: BorderRadius.circular(TvGap.m),
          ),
          child: Text(
            '$name  -  $phones ${phones == 1 ? 'phone' : 'phones'}',
            style: TvText.body.copyWith(color: Colors.white),
          ),
        ),
      ),
    ),
  );
}

class _IpLine extends StatelessWidget {
  const _IpLine({required this.address});

  final String? address;

  @override
  Widget build(BuildContext context) => Positioned(
    right: 16,
    bottom: 16,
    child: IgnorePointer(
      child: Container(
        key: const ValueKey('ip-port'),
        padding: const EdgeInsets.all(TvGap.xs + 2),
        color: TvColors.veil,
        child: Text(
          address ?? 'Not connected to Wi-Fi',
          style: TvText.value.copyWith(color: Colors.white),
        ),
      ),
    ),
  );
}

class _PictureTip extends StatelessWidget {
  const _PictureTip();

  @override
  Widget build(BuildContext context) => Positioned(
    left: 0,
    right: 0,
    bottom: 48,
    child: IgnorePointer(
      child: Center(
        child: Container(
          key: const ValueKey('picture-tip'),
          padding: const EdgeInsets.symmetric(
            horizontal: TvGap.m,
            vertical: TvGap.s,
          ),
          decoration: BoxDecoration(
            color: TvColors.veil,
            borderRadius: BorderRadius.circular(TvGap.m),
          ),
          child: Text(
            'Use Graphics, PC or Game picture mode for true values',
            style: TvText.body.copyWith(color: Colors.white),
          ),
        ),
      ),
    ),
  );
}

class _FailedCard extends StatelessWidget {
  const _FailedCard();

  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      key: const ValueKey('failed-card'),
      padding: const EdgeInsets.all(32),
      decoration: BoxDecoration(
        color: TvColors.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: TvColors.warn, width: 2),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text("Can't show this image", style: TvText.title),
          const SizedBox(height: TvGap.xs),
          Text(
            'Pick another picture on the phone.',
            style: TvText.body.copyWith(color: TvColors.textMid),
          ),
        ],
      ),
    ),
  );
}

class _WelcomeCard extends StatelessWidget {
  const _WelcomeCard();

  @override
  Widget build(BuildContext context) => Center(
    // Shrinks on a small inset area instead of overflowing.
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Container(
        key: const ValueKey('welcome-card'),
        constraints: const BoxConstraints(maxWidth: 900),
        padding: const EdgeInsets.all(48),
        decoration: BoxDecoration(
          color: TvColors.surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: TvColors.hairline, width: 2),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.qr_code_2, size: 96, color: TvColors.accent),
            const SizedBox(height: TvGap.m),
            Text('Drawing Aid', style: TvText.banner),
            const SizedBox(height: TvGap.s),
            Text(
              'Press Back or Menu on the remote and choose "Pair a phone". '
              'Then connect from the Drawing Aid app and send a picture to '
              'show it here.',
              textAlign: TextAlign.center,
              style: TvText.body.copyWith(color: TvColors.textMid),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Frame time and the gap between live frames, for the on-device latency
/// check.
class _ProfileOverlay extends StatefulWidget {
  const _ProfileOverlay({required this.module});

  final SceneModule module;

  @override
  State<_ProfileOverlay> createState() => _ProfileOverlayState();
}

class _ProfileOverlayState extends State<_ProfileOverlay> {
  final ValueNotifier<double> _frameMs = ValueNotifier(0);

  void _onTimings(List<ui.FrameTiming> timings) {
    if (timings.isEmpty) return;
    _frameMs.value = timings.last.totalSpan.inMicroseconds / 1000;
  }

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  @override
  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    _frameMs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Positioned(
    left: 24,
    top: 24,
    child: IgnorePointer(
      child: Container(
        padding: const EdgeInsets.all(TvGap.s),
        color: TvColors.veil,
        child: ListenableBuilder(
          listenable: Listenable.merge([_frameMs, widget.module.liveGapMs]),
          builder: (context, _) => Text(
            'frame ${_frameMs.value.toStringAsFixed(1)} ms\n'
            'live gap ${widget.module.liveGapMs.value.toStringAsFixed(1)} ms',
            style: TvText.value.copyWith(color: Colors.white),
          ),
        ),
      ),
    ),
  );
}
