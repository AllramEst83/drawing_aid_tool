import 'dart:async';
import 'dart:ui' as ui;

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/foundation.dart';

import 'pixel_source.dart';

typedef PixelDecoder = Future<PixelSource?> Function(ui.Image image);
typedef PaletteRunner = Future<List<PaletteEntry>> Function(
  PixelSource source,
  Crop crop,
);

/// Phone-local state of the colour picker and the palette. Nothing here is
/// sent to the TV; it resets when the image changes.
class PickerController extends ChangeNotifier {
  PickerController({required this.crop});

  /// The crop of the scene now.
  final Crop Function() crop;

  /// Replaced in tests.
  PixelDecoder decoder = PixelSource.decode;
  PaletteRunner paletteRunner = (s, c) => s.palette(c);

  PixelSource? _pixels;
  bool _mode = false;
  PickReading? _reading;
  ui.Offset? _lastPoint;
  bool _decodeFailed = false;
  bool _paletteFailed = false;

  /// The current preview image, for "Try again" (set by the preview).
  ui.Image? Function()? imageSource;
  List<PaletteEntry>? _palette;
  Crop? _paletteCrop;
  int _epoch = 0;
  int _paletteToken = 0;
  bool _disposed = false;

  /// The preview pixels; null until the preview has loaded and decoded.
  PixelSource? get pixels => _pixels;

  /// True while a finger moves the picker (pan and pinch are off).
  bool get mode => _mode;

  /// The last reading (stays after the finger lifts).
  PickReading? get reading => _reading;

  /// Dominant colours of the cropped frame, biggest first; null until ready
  /// (the old list stays while a new one is computed).
  List<PaletteEntry>? get palette => _palette;

  bool get ready => _pixels != null;

  /// Reading the preview's pixels failed.
  bool get decodeFailed => _decodeFailed;

  /// Finding the dominant colours failed.
  bool get paletteFailed => _paletteFailed;

  /// Retries whatever failed.
  void retry() {
    if (_decodeFailed) {
      final image = imageSource?.call();
      if (image == null) return;
      _decodeFailed = false;
      final epoch = ++_epoch;
      _notify();
      unawaited(_decode(image, epoch));
    } else if (_paletteFailed) {
      _computePalette();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// The preview image changed (null: none). Drops everything and decodes the
  /// new one once.
  void imageChanged(ui.Image? image) {
    final epoch = ++_epoch;
    _paletteToken++;
    _pixels = null;
    _mode = false;
    _reading = null;
    _lastPoint = null;
    _decodeFailed = false;
    _paletteFailed = false;
    _palette = null;
    _paletteCrop = null;
    _notify();
    if (image == null) return;
    unawaited(_decode(image, epoch));
  }

  Future<void> _decode(ui.Image image, int epoch) async {
    PixelSource? source;
    try {
      source = await decoder(image);
    } catch (e) {
      debugPrint('Picker: could not decode the preview: $e');
      source = null;
    }
    if (_disposed || epoch != _epoch) return;
    if (source == null) {
      debugPrint('Picker: the preview has no readable pixels');
      _decodeFailed = true;
      _notify();
      return;
    }
    _pixels = source;
    _notify();
    _computePalette();
  }

  /// Recomputes the palette when the crop changed since the last one.
  void syncCrop() {
    if (_pixels == null) return;
    final c = crop();
    if (_paletteCrop == c) return;
    // A reading taken in the old frame would mark the wrong spot.
    _reading = null;
    _lastPoint = null;
    _computePalette();
    _notify();
  }

  void _computePalette() {
    final source = _pixels;
    if (source == null) return;
    final c = crop();
    _paletteCrop = c;
    _paletteFailed = false;
    final token = ++_paletteToken;
    final epoch = _epoch;
    unawaited(() async {
      List<PaletteEntry> result;
      try {
        result = await paletteRunner(source, c);
      } catch (e) {
        debugPrint('Picker: could not find the colours: $e');
        if (_disposed || token != _paletteToken || epoch != _epoch) return;
        _paletteFailed = true; // The old list stays.
        _notify();
        return;
      }
      if (_disposed || token != _paletteToken || epoch != _epoch) return;
      _palette = result;
      _notify();
    }());
  }

  /// Enters picker mode; false while the preview is not ready.
  bool enter() {
    if (_pixels == null) return false;
    if (_mode) return true;
    _mode = true;
    _notify();
    return true;
  }

  void exit() {
    if (!_mode) return;
    _mode = false;
    _notify();
  }

  /// Reads the pixel at [point] (normalized, cropped frame). Outside the
  /// frame nothing changes and false is returned.
  bool pick(ui.Offset point) {
    final r = _pixels?.colourAt(point, crop());
    if (r == null) return false;
    _reading = r;
    _lastPoint = point;
    _notify();
    return true;
  }

  /// Shows a palette swatch like a pick.
  void showSwatch(PaletteEntry e) {
    // Keeps the last real pick point, so Mark on TV still works.
    _reading = PickReading(e.r, e.g, e.b, point: _lastPoint);
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
