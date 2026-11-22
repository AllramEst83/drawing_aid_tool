import 'package:flutter/material.dart';

import '../theme/phone_theme.dart';

/// A one-time hint over the preview ("Pinch to zoom, the TV follows"). It
/// never blocks the picture: only its button takes touches.
class CoachMark extends StatelessWidget {
  const CoachMark({super.key, required this.onDismiss});

  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.all(Gap.s),
        child: Material(
          key: const ValueKey('coach-mark'),
          color: scheme.inverseSurface,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.only(left: Gap.l, right: Gap.xs),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.pinch, color: scheme.onInverseSurface),
                const SizedBox(width: Gap.s),
                Flexible(
                  child: Text(
                    'Pinch to zoom, the TV follows',
                    style: TextStyle(color: scheme.onInverseSurface),
                  ),
                ),
                TextButton(
                  key: const ValueKey('coach-dismiss'),
                  onPressed: onDismiss,
                  child: Text(
                    'Got it',
                    style: TextStyle(color: scheme.inversePrimary),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
