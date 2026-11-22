import 'dart:async';
import 'dart:ui' as ui;

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../library/image_store.dart';
import '../settings/tv_settings.dart';
import '../tv_theme.dart';
import 'scene_module.dart';
import 'timer_overlay.dart';

export '../settings/tv_settings.dart' show kProfileOverlay;

/// Turns a stored image id into a decoded image, or null when it cannot be
/// shown.
typedef TvImageDecoder = Future<ui.Image?> Function(String imageId);

/// Longest edge the TV decodes an image to.
const kTvDecodeLongEdge = 2560;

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
  });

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
  ui.Image? _image;
  String? _shownId;
  String? _wantedId;
  bool _decoding = false;
  bool _failed = false;
  bool _disposed = false;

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
    _wantedId = widget.module.sceneState.value.imageId;
    if (_wantedId != null) unawaited(_pump());
  }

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
    _image?.dispose();
    super.dispose();
  }

  void _onScene() {
    final id = widget.module.sceneState.value.imageId;
    if (id == _wantedId) {
      // Picking the same image again retries a failed decode.
      if (_failed && id != null) {
        setState(() => _failed = false);
        unawaited(_pump());
      } else if (mounted) {
        setState(() {}); // Crop or background changed.
      }
      return;
    }
    _wantedId = id;
    _failed = false;
    if (mounted) setState(() {});
    if (id == null) {
      if (!_decoding) _show(null, null);
      return;
    }
    unawaited(_pump());
  }

  /// Single flight: while a decode runs, only the newest wish is remembered.
  Future<void> _pump() async {
    if (_decoding) return;
    _decoding = true;
    try {
      while (!_disposed && _wantedId != _shownId) {
        final id = _wantedId;
        if (id == null) {
          _show(null, null);
          break;
        }
        final decoded = await widget.decoder(id);
        if (_disposed) {
          decoded?.dispose();
          break;
        }
        if (_wantedId != id) {
          // Superseded while decoding: drop it and decode the newest.
          decoded?.dispose();
          continue;
        }
        _show(decoded, id);
        if (decoded == null) {
          // Unreadable: say so; picking it again tries again.
          setState(() => _failed = true);
          break;
        }
      }
    } finally {
      _decoding = false;
    }
  }

  void _show(ui.Image? image, String? id) {
    final old = _image;
    setState(() {
      _image = image;
      _shownId = id;
    });
    if (old != null) {
      // The old frame may still be painting this frame.
      SchedulerBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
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
          builder: (context, c) => Stack(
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
                    if (image == null && _wantedId == null)
                      const _WelcomeCard(),
                    if (_failed) const _FailedCard(),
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
          ),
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
    top: 16,
    left: 0,
    right: 0,
    child: IgnorePointer(
      child: Center(
        child: Container(
          key: const ValueKey('status-strip'),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xCC000000),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            '$name  -  $phones ${phones == 1 ? 'phone' : 'phones'}',
            style: const TextStyle(fontSize: 22, color: Colors.white),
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
        padding: const EdgeInsets.all(10),
        color: const Color(0xCC000000),
        child: Text(
          address ?? 'Not connected to Wi-Fi',
          style: const TextStyle(
            fontSize: 22,
            fontFamily: 'monospace',
            color: Colors.white,
          ),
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
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          decoration: BoxDecoration(
            color: const Color(0xE6181D33),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: TvColors.border, width: 2),
          ),
          child: const Text(
            'Use Graphics, PC or Game picture mode for true values',
            style: TextStyle(fontSize: 24, color: Colors.white),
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
        border: Border.all(color: TvColors.amber, width: 2),
      ),
      child: const Text(
        "Can't show this image",
        style: TextStyle(fontSize: 36, fontWeight: FontWeight.w700),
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
          border: Border.all(color: TvColors.border, width: 2),
        ),
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.qr_code_2, size: 96, color: TvColors.focusRing),
            SizedBox(height: 24),
            Text(
              'Drawing Aid',
              style: TextStyle(fontSize: 48, fontWeight: FontWeight.w800),
            ),
            SizedBox(height: 16),
            Text(
              'Press Back or Menu on the remote and choose "Pair a phone". '
              'Then connect from the Drawing Aid app and send a picture to '
              'show it here.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 28, color: TvColors.mist),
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
        padding: const EdgeInsets.all(12),
        color: const Color(0xCC000000),
        child: ListenableBuilder(
          listenable: Listenable.merge([_frameMs, widget.module.liveGapMs]),
          builder: (context, _) => Text(
            'frame ${_frameMs.value.toStringAsFixed(1)} ms\n'
            'live gap ${widget.module.liveGapMs.value.toStringAsFixed(1)} ms',
            style: const TextStyle(
              fontSize: 22,
              fontFamily: 'monospace',
              color: Colors.white,
            ),
          ),
        ),
      ),
    ),
  );
}
