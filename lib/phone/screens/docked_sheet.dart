import 'package:flutter/material.dart';

import '../theme/phone_theme.dart';

/// The three heights of a docked sheet, as fractions of the screen height.
abstract final class SheetSnap {
  static const peek = 0.30;
  static const half = 0.50;
  static const full = 0.92;
  static const all = [peek, half, full];

  /// The snap nearest [f], leaning towards [velocity] (px/s, down is positive).
  static double nearest(double f, {double velocity = 0}) {
    final lean = f - velocity / 4000;
    var best = all.first;
    for (final s in all) {
      if ((s - lean).abs() < (best - lean).abs()) best = s;
    }
    return best;
  }
}

/// A non-modal sheet docked above the toolbar. There is no scrim, so the
/// preview behind and above it keeps taking touches. It snaps to peek, half
/// and full; dragging it below peek closes it.
class DockedSheet extends StatefulWidget {
  const DockedSheet({
    super.key,
    required this.fraction,
    required this.onFraction,
    required this.onClose,
    required this.child,
  });

  /// Current snap, one of [SheetSnap.all].
  final double fraction;
  final ValueChanged<double> onFraction;
  final VoidCallback onClose;
  final Widget child;

  @override
  State<DockedSheet> createState() => _DockedSheetState();
}

class _DockedSheetState extends State<DockedSheet> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context).height;
    final reduce = MediaQuery.disableAnimationsOf(context);
    return LayoutBuilder(
      builder: (context, box) {
        final f = _drag ?? widget.fraction;
        final height = (f * screen).clamp(0.0, box.maxHeight);
        return AnimatedContainer(
          duration: _drag != null || reduce ? Duration.zero : Motion.sheet,
          curve: Motion.curve,
          height: height,
          decoration: const BoxDecoration(
            borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
            boxShadow: [
              BoxShadow(
                color: Color(0x80000000),
                offset: Offset(0, -12),
                blurRadius: 40,
              ),
            ],
          ),
          // A Material so list tiles inside paint their ink on the sheet.
          child: Material(
            color: Neutral.i150,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GestureDetector(
                  key: const ValueKey('sheet-handle'),
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragStart: (_) =>
                      setState(() => _drag = widget.fraction),
                  onVerticalDragUpdate: (d) => setState(() {
                    _drag = ((_drag ?? widget.fraction) - d.delta.dy / screen)
                        .clamp(0.1, SheetSnap.full);
                  }),
                  onVerticalDragEnd: (d) {
                    final f = _drag ?? widget.fraction;
                    final v = d.velocity.pixelsPerSecond.dy;
                    setState(() => _drag = null);
                    if (f < 0.2 && v >= 0) {
                      widget.onClose();
                    } else {
                      widget.onFraction(SheetSnap.nearest(f, velocity: v));
                    }
                  },
                  child: Semantics(
                    label: 'Sheet handle. Drag to resize or close.',
                    child: SizedBox(
                      height: Gap.l,
                      child: Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: Neutral.i400,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(child: widget.child),
              ],
            ),
          ),
        );
      },
    );
  }
}
