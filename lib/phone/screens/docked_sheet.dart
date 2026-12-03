import 'package:flutter/material.dart';

import '../theme/phone_theme.dart';

/// The three heights of a docked sheet, as fractions of the screen height.
abstract final class SheetSnap {
  static const peek = 0.30;
  static const half = 0.50;
  static const full = 0.92;
  static const all = [peek, half, full];

  /// Released below this fraction, the sheet closes: a little under peek, so a
  /// drag that only grazes peek still snaps back.
  static const closeBelow = 0.27;

  /// A downward fling faster than this (px/s) closes the sheet from any snap.
  static const flingClose = 900.0;

  /// Whether a release at fraction [f] with vertical [velocity] (px/s, down is
  /// positive) closes the sheet.
  static bool closes(double f, double velocity) =>
      velocity >= flingClose || (f < closeBelow && velocity >= 0);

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
/// and full; dragging it below peek, or flinging it down, closes it. The grab
/// bar and any [SheetDragArea] inside (the panel header) drag it, and so does a
/// downward drag of content that is already scrolled to the top.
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
  double _screen = 1;

  void _start() => setState(() => _drag = widget.fraction);

  void _update(double dy) => setState(() {
    _drag = ((_drag ?? widget.fraction) - dy / _screen).clamp(
      0.1,
      SheetSnap.full,
    );
  });

  void _end(double velocity) {
    final f = _drag ?? widget.fraction;
    setState(() => _drag = null);
    if (SheetSnap.closes(f, velocity)) {
      widget.onClose();
    } else {
      widget.onFraction(SheetSnap.nearest(f, velocity: velocity));
    }
  }

  /// Content scrolled to its top and pulled down keeps going as a sheet drag.
  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    if (n is OverscrollNotification &&
        n.overscroll < 0 &&
        n.dragDetails != null) {
      if (_drag == null) _start();
      _update(-n.overscroll);
    } else if (n is ScrollEndNotification && _drag != null) {
      _end(n.dragDetails?.velocity.pixelsPerSecond.dy ?? 0);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context).height;
    _screen = screen;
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
            child: _SheetDrag(
              state: this,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SheetDragArea(
                    key: const ValueKey('sheet-handle'),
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
                  Expanded(
                    child: NotificationListener<ScrollNotification>(
                      onNotification: _onScroll,
                      child: widget.child,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SheetDrag extends InheritedWidget {
  const _SheetDrag({required this.state, required super.child});

  final _DockedSheetState state;

  @override
  bool updateShouldNotify(_SheetDrag old) => false;
}

/// Part of a [DockedSheet] that drags it: the grab bar and the panel header.
/// Taps inside still reach their buttons.
class SheetDragArea extends StatelessWidget {
  const SheetDragArea({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final state = context.getInheritedWidgetOfExactType<_SheetDrag>()?.state;
    if (state == null) return child;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (_) => state._start(),
      onVerticalDragUpdate: (d) => state._update(d.delta.dy),
      onVerticalDragEnd: (d) => state._end(d.velocity.pixelsPerSecond.dy),
      onVerticalDragCancel: () => state._end(0),
      child: child,
    );
  }
}
