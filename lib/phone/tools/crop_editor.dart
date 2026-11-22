import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';

import '../phone_controller.dart';
import '../settings/phone_settings.dart';
import '../theme/phone_theme.dart';

/// Loads the picture the editor shows (the preview by default).
typedef CropImageLoader = Future<ui.Image?> Function(String imageId);

/// The aspect choices of the crop editor.
enum CropPreset {
  free('Free'),
  square('1:1'),
  fourThree('4:3'),
  threeTwo('3:2'),
  sixteenNine('16:9'),
  aSeries('A-series'),
  paper('Paper'),
  asScreen('As screen');

  const CropPreset(this.label);
  final String label;
}

/// The ratio (width / height) of [preset], or null for Free. Ratios other
/// than Paper and As screen follow the image's orientation.
double? presetRatio(
  CropPreset preset, {
  required Size image,
  PaperSize paper = PaperSize.a4,
  bool paperLandscape = false,
}) {
  final landscape = image.width >= image.height;
  double orient(double r) => landscape ? r : 1 / r;
  switch (preset) {
    case CropPreset.free:
      return null;
    case CropPreset.square:
      return 1.0;
    case CropPreset.fourThree:
      return orient(4 / 3);
    case CropPreset.threeTwo:
      return orient(3 / 2);
    case CropPreset.sixteenNine:
      return orient(16 / 9);
    case CropPreset.aSeries:
      return orient(math.sqrt2);
    case CropPreset.paper:
      final r = paper == PaperSize.letter ? 11 / 8.5 : math.sqrt2;
      return paperLandscape ? r : 1 / r;
    case CropPreset.asScreen:
      return PhoneAppController.tvAspect;
  }
}

/// Full-screen crop editor: the whole image (no rotation or mirroring) with a
/// crop rectangle, eight handles and aspect presets.
class CropEditor extends StatefulWidget {
  const CropEditor({
    super.key,
    required this.controller,
    this.settings,
    this.loader,
  });

  final PhoneAppController controller;
  final PhoneSettingsController? settings;
  final CropImageLoader? loader;

  /// Opens the editor over the current screen.
  static Future<void> open(
    BuildContext context, {
    required PhoneAppController controller,
    PhoneSettingsController? settings,
    CropImageLoader? loader,
  }) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => CropEditor(
        controller: controller,
        settings: settings,
        loader: loader,
      ),
    ),
  );

  @override
  State<CropEditor> createState() => _CropEditorState();
}

class _CropEditorState extends State<CropEditor> {
  ui.Image? _image;
  bool _failed = false;
  late Crop _crop = widget.controller.scene.crop;
  Crop _dragStart = Crop.full;
  Offset _dragDelta = Offset.zero;
  CropPreset _preset = CropPreset.free;
  double? _ratio;
  bool _busy = false;

  Size get _imageSize =>
      Size(_image!.width.toDouble(), _image!.height.toDouble());

  late String? _imageId;
  late ScaffoldMessengerState _messenger;

  @override
  void initState() {
    super.initState();
    _imageId = widget.controller.scene.imageId;
    widget.controller.addListener(_onController);
    unawaited(_load());
  }

  /// The TV switched images: this crop no longer applies.
  void _onController() {
    if (widget.controller.scene.imageId == _imageId || _closing) return;
    _closing = true;
    _messenger.showSnackBar(
      const SnackBar(content: Text('The image changed on the TV')),
    );
    Navigator.of(context).maybePop();
  }

  bool _closing = false;

  Future<void> _load() async {
    final id = widget.controller.scene.imageId;
    ui.Image? img;
    if (id != null) {
      try {
        img = widget.loader != null
            ? await widget.loader!(id)
            : await widget.controller.loadPreview(id);
      } catch (_) {
        img = null;
      }
    }
    if (!mounted) {
      img?.dispose();
      return;
    }
    setState(() {
      _image = img;
      _failed = img == null;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.of(context);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onController);
    _image?.dispose();
    super.dispose();
  }

  void _choose(CropPreset p) {
    if (_image == null) return;
    final s = widget.settings?.value;
    final ratio = presetRatio(
      p,
      image: _imageSize,
      paper: s?.paperSize ?? PaperSize.a4,
      paperLandscape: s?.paperLandscape ?? false,
    );
    final rect = ratio == null ? null : presetRect(_imageSize, ratio);
    if (ratio != null && rect == null) {
      _snack('That shape does not fit this image.');
      return;
    }
    setState(() {
      _preset = p;
      _ratio = ratio;
      if (rect != null) _crop = rect;
    });
  }

  void _dragBegin() {
    _dragStart = _crop;
    _dragDelta = Offset.zero;
  }

  void _dragBy(CropHandle h, Offset pixels, Size shown) {
    _dragDelta += pixels;
    setState(() {
      _crop = dragCrop(
        _dragStart,
        h,
        Offset(_dragDelta.dx / shown.width, _dragDelta.dy / shown.height),
        _imageSize,
        ratio: _ratio,
      );
    });
  }

  Future<void> _apply() async {
    if (_busy) return;
    setState(() => _busy = true);
    final ok = await widget.controller.setCrop(_crop);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() => _busy = false);
      _snack("Couldn't crop. Try again.");
    }
  }

  Future<void> _resetCrop() async {
    if (_busy) return;
    setState(() => _busy = true);
    final ok = await widget.controller.resetCrop();
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() => _busy = false);
      _snack("Couldn't reset the crop. Try again.");
    }
  }

  void _snack(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    final img = _image;
    return Scaffold(
      backgroundColor: const Color(0xFF101010),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(Gap.s),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final p in CropPreset.values)
                      Padding(
                        padding: const EdgeInsets.only(right: Gap.s),
                        child: ChoiceChip(
                          key: ValueKey('crop-preset-${p.name}'),
                          label: Text(p.label),
                          selected: _preset == p,
                          onSelected: img == null ? null : (_) => _choose(p),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: img == null
                  ? Center(
                      child: Text(
                        _failed ? 'Image unavailable' : 'Loading...',
                        style: const TextStyle(color: Colors.white70),
                      ),
                    )
                  : LayoutBuilder(builder: _buildArea),
            ),
            Padding(
              padding: const EdgeInsets.all(Gap.s),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: Gap.s,
                runSpacing: Gap.s,
                children: [
                  TextButton(
                    key: const ValueKey('crop-reset'),
                    onPressed: _busy ? null : _resetCrop,
                    child: const Text('Reset crop'),
                  ),
                  TextButton(
                    key: const ValueKey('crop-cancel'),
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    key: const ValueKey('crop-apply'),
                    onPressed: _busy || img == null ? null : _apply,
                    child: const Text('Apply'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildArea(BuildContext context, BoxConstraints box) {
    final img = _image!;
    final iw = img.width.toDouble();
    final ih = img.height.toDouble();
    final pad = kTapTarget;
    final avail = Size(
      math.max(1, box.maxWidth - 2 * pad),
      math.max(1, box.maxHeight - 2 * pad),
    );
    final k = math.min(avail.width / iw, avail.height / ih);
    final shown = Size(iw * k, ih * k);
    final origin = Offset(
      (box.maxWidth - shown.width) / 2,
      (box.maxHeight - shown.height) / 2,
    );
    final r = Rect.fromLTWH(
      origin.dx + _crop.x * shown.width,
      origin.dy + _crop.y * shown.height,
      _crop.w * shown.width,
      _crop.h * shown.height,
    );

    // A small crop has no room for handles on its edges: put them outside.
    const out = kTapTarget / 2;
    final narrow = r.width < 2 * kTapTarget;
    final short = r.height < 2 * kTapTarget;
    Widget handle(CropHandle h, Offset corner) {
      final n = h.name;
      final dx = !narrow
          ? 0.0
          : (n.endsWith('Left') || n == 'left')
          ? -out
          : (n.endsWith('Right') || n == 'right')
          ? out
          : 0.0;
      final dy = !short
          ? 0.0
          : n.startsWith('top')
          ? -out
          : n.startsWith('bottom')
          ? out
          : 0.0;
      final at = corner + Offset(dx, dy);
      return Positioned(
        left: at.dx - kTapTarget / 2,
        top: at.dy - kTapTarget / 2,
        width: kTapTarget,
        height: kTapTarget,
        child: Semantics(
          label: 'Crop handle ${_handleLabel(h)}',
          child: GestureDetector(
            key: ValueKey('crop-handle-${h.name}'),
            behavior: HitTestBehavior.opaque,
            onPanStart: (_) => _dragBegin(),
            onPanUpdate: (d) => _dragBy(h, d.delta, shown),
            child: Center(
              child: Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: Colors.black54),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Stack(
      children: [
        Positioned.fromRect(
          rect: origin & shown,
          child: RawImage(image: img, fit: BoxFit.fill),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(painter: _ShadePainter(origin & shown, r)),
          ),
        ),
        Positioned.fromRect(
          rect: r,
          child: Semantics(
            label: 'Move crop area',
            child: GestureDetector(
              key: const ValueKey('crop-move'),
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) => _dragBegin(),
              onPanUpdate: (d) => _dragBy(CropHandle.move, d.delta, shown),
            ),
          ),
        ),
        handle(CropHandle.topLeft, r.topLeft),
        handle(CropHandle.top, r.topCenter),
        handle(CropHandle.topRight, r.topRight),
        handle(CropHandle.right, r.centerRight),
        handle(CropHandle.bottomRight, r.bottomRight),
        handle(CropHandle.bottom, r.bottomCenter),
        handle(CropHandle.bottomLeft, r.bottomLeft),
        handle(CropHandle.left, r.centerLeft),
      ],
    );
  }
}

String _handleLabel(CropHandle h) => switch (h) {
  CropHandle.topLeft => 'top left',
  CropHandle.top => 'top',
  CropHandle.topRight => 'top right',
  CropHandle.right => 'right',
  CropHandle.bottomRight => 'bottom right',
  CropHandle.bottom => 'bottom',
  CropHandle.bottomLeft => 'bottom left',
  CropHandle.left => 'left',
  CropHandle.move => 'move',
};

class _ShadePainter extends CustomPainter {
  _ShadePainter(this.image, this.crop);

  final Rect image;
  final Rect crop;

  @override
  void paint(Canvas canvas, Size size) {
    final shade = Path()
      ..addRect(image)
      ..addRect(crop)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(shade, Paint()..color = const Color(0xAA000000));
    canvas.drawRect(
      crop,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(_ShadePainter old) =>
      old.image != image || old.crop != crop;
}
