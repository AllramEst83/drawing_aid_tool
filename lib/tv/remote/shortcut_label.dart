import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../tv_theme.dart';
import 'remote_shortcuts.dart';

/// The short confirmation near the bottom of the viewer. It never takes
/// focus or pointer events and a new label replaces the old one.
class ShortcutLabelOverlay extends StatelessWidget {
  const ShortcutLabelOverlay({super.key, required this.label});

  final ValueListenable<ShortcutLabel?> label;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeFocus(
      child: ValueListenableBuilder<ShortcutLabel?>(
        valueListenable: label,
        builder: (context, l, _) => Align(
          alignment: const Alignment(0, 0.8),
          child: l == null
              ? const SizedBox.shrink()
              : Container(
                  key: const ValueKey('shortcut-label'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xCC000000),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: TvColors.hairline),
                  ),
                  child: Text(
                    l.text,
                    style: const TextStyle(
                      fontSize: 28,
                      color: Colors.white,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
        ),
      ),
    ),
  );
}
