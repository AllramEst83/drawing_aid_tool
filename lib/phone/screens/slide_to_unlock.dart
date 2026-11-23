import 'package:flutter/material.dart';

import '../theme/phone_theme.dart';

/// A bar that unlocks only when the thumb is dragged to the end. A tap, a
/// long press or a short drag springs back, so a sleeve or palm cannot leave
/// lock mode. Screen readers get an increase action.
class SlideToUnlock extends StatefulWidget {
  const SlideToUnlock({super.key, required this.onUnlock});

  final VoidCallback onUnlock;

  @override
  State<SlideToUnlock> createState() => _SlideToUnlockState();
}

class _SlideToUnlockState extends State<SlideToUnlock> {
  static const _thumb = 64.0;
  static const _pad = 4.0;
  static const _done = 0.9;
  double _x = 0;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      slider: true,
      label: 'Slide to unlock',
      onIncrease: widget.onUnlock,
      child: LayoutBuilder(
        builder: (context, box) {
          final range = box.maxWidth - _thumb - _pad * 2;
          return Container(
            height: 72,
            decoration: BoxDecoration(
              color: Neutral.i150,
              borderRadius: BorderRadius.circular(Radii.pill),
              border: Border.all(color: Neutral.i300),
            ),
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Center(
                  child: Text(
                    'Slide to unlock',
                    style: DarkroomText.button.copyWith(color: Neutral.i700),
                  ),
                ),
                AnimatedPositioned(
                  duration: _dragging ? Duration.zero : Motion.control,
                  left: _pad + _x,
                  child: GestureDetector(
                    key: const ValueKey('lock-unlock'),
                    onHorizontalDragStart: (_) =>
                        setState(() => _dragging = true),
                    onHorizontalDragUpdate: (d) => setState(
                      () => _x = (_x + d.delta.dx).clamp(0.0, range),
                    ),
                    onHorizontalDragEnd: (_) {
                      final done = range > 0 && _x / range >= _done;
                      setState(() {
                        _dragging = false;
                        _x = 0;
                      });
                      if (done) widget.onUnlock();
                    },
                    onHorizontalDragCancel: () => setState(() {
                      _dragging = false;
                      _x = 0;
                    }),
                    child: Container(
                      width: _thumb,
                      height: _thumb,
                      decoration: BoxDecoration(
                        color: scheme.primary,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(Icons.lock_open, color: scheme.onPrimary),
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
