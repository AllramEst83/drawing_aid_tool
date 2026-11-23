import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../settings/tv_settings.dart';
import '../tv_theme.dart';

/// Which inset the D-pad edits.
enum CalibrationEdge { all, left, top, right, bottom }

/// Opens the calibration screen. Returns the new insets after OK, or null
/// when the user left with Back (nothing is saved).
Future<OverscanInsets?> showOverscanCalibration(
  BuildContext context,
  OverscanInsets initial,
) => Navigator.of(context).push<OverscanInsets>(
  PageRouteBuilder<OverscanInsets>(
    opaque: true,
    pageBuilder: (_, _, _) => OverscanCalibration(initial: initial),
  ),
);

/// Full-screen calibration: four corner markers show where the picture will
/// be laid out. Up and Down change the selected inset, Left and Right pick
/// the edge (or all four), OK saves, Back cancels.
class OverscanCalibration extends StatefulWidget {
  const OverscanCalibration({super.key, required this.initial});

  final OverscanInsets initial;

  @override
  State<OverscanCalibration> createState() => _OverscanCalibrationState();
}

class _OverscanCalibrationState extends State<OverscanCalibration> {
  late OverscanInsets _insets = widget.initial;
  CalibrationEdge _edge = CalibrationEdge.all;
  bool _done = false;

  double _clamp(double v) => v.clamp(0.0, OverscanInsets.max);

  void _adjust(double delta) {
    final i = _insets;
    setState(() {
      _insets = switch (_edge) {
        CalibrationEdge.all => OverscanInsets(
          left: _clamp(i.left + delta),
          top: _clamp(i.top + delta),
          right: _clamp(i.right + delta),
          bottom: _clamp(i.bottom + delta),
        ),
        CalibrationEdge.left => i.copyWith(left: _clamp(i.left + delta)),
        CalibrationEdge.top => i.copyWith(top: _clamp(i.top + delta)),
        CalibrationEdge.right => i.copyWith(right: _clamp(i.right + delta)),
        CalibrationEdge.bottom => i.copyWith(bottom: _clamp(i.bottom + delta)),
      };
    });
  }

  void _pick(int dir) {
    const all = CalibrationEdge.values;
    setState(() => _edge = all[(_edge.index + dir) % all.length]);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp) {
      _adjust(OverscanInsets.step);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      _adjust(-OverscanInsets.step);
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      _pick(-1);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      _pick(1);
    } else if (event is KeyDownEvent &&
        (key == LogicalKeyboardKey.select ||
            key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter ||
            key == LogicalKeyboardKey.gameButtonA)) {
      if (!_done) {
        _done = true;
        Navigator.of(context).pop(_insets);
      }
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  static String _pct(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final i = _insets;
    final selected = _edge;
    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: LayoutBuilder(
          builder: (context, c) {
            final rect = Rect.fromLTRB(
              c.maxWidth * i.left / 100,
              c.maxHeight * i.top / 100,
              c.maxWidth * (1 - i.right / 100),
              c.maxHeight * (1 - i.bottom / 100),
            );
            Widget marker(
              String key,
              double x,
              double y,
              bool right,
              bool low,
            ) => Positioned(
              left: right ? x - 48 : x,
              top: low ? y - 48 : y,
              child: SizedBox(
                key: ValueKey(key),
                width: 48,
                height: 48,
                child: CustomPaint(painter: _MarkerPainter(right, low)),
              ),
            );
            Widget label(String text, bool on) => Text(
              text,
              style: TextStyle(
                fontSize: 24,
                fontWeight: on ? FontWeight.w800 : FontWeight.w400,
                color: on ? TvColors.warn : Colors.white,
              ),
            );
            return Stack(
              children: [
                Positioned.fromRect(
                  rect: rect,
                  child: Container(
                    key: const ValueKey('calibration-area'),
                    decoration: BoxDecoration(
                      border: Border.all(color: TvColors.focusRing, width: 2),
                    ),
                  ),
                ),
                marker('marker-tl', rect.left, rect.top, false, false),
                marker('marker-tr', rect.right, rect.top, true, false),
                marker('marker-bl', rect.left, rect.bottom, false, true),
                marker('marker-br', rect.right, rect.bottom, true, true),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Screen edges',
                        style: TextStyle(
                          fontSize: 34,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Move the edges in until all four corner markers are '
                        'visible on the TV.',
                        style: TextStyle(fontSize: 22, color: TvColors.textMid),
                      ),
                      const SizedBox(height: 16),
                      label('All edges', selected == CalibrationEdge.all),
                      label(
                        'Left ${_pct(i.left)} %',
                        selected == CalibrationEdge.left,
                      ),
                      label(
                        'Top ${_pct(i.top)} %',
                        selected == CalibrationEdge.top,
                      ),
                      label(
                        'Right ${_pct(i.right)} %',
                        selected == CalibrationEdge.right,
                      ),
                      label(
                        'Bottom ${_pct(i.bottom)} %',
                        selected == CalibrationEdge.bottom,
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'Left / Right: pick edge    Up / Down: change    '
                        'OK: save    Back: cancel',
                        style: TextStyle(fontSize: 20, color: TvColors.textMid),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _MarkerPainter extends CustomPainter {
  const _MarkerPainter(this.right, this.low);

  final bool right;
  final bool low;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = TvColors.warn
      ..strokeWidth = 6
      ..style = PaintingStyle.stroke;
    final x = right ? size.width : 0.0;
    final y = low ? size.height : 0.0;
    canvas.drawLine(Offset(x, y), Offset(right ? 0 : size.width, y), p);
    canvas.drawLine(Offset(x, y), Offset(x, low ? 0 : size.height), p);
  }

  @override
  bool shouldRepaint(_MarkerPainter old) =>
      old.right != right || old.low != low;
}
