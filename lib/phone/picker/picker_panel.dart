import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../phone_controller.dart';
import '../theme/phone_theme.dart';
import 'pixel_source.dart';

Color _colour(int r, int g, int b) => Color.fromARGB(255, r, g, b);

/// A strip of the 10 value steps (1 darkest) with [step] marked.
class ValueStrip extends StatelessWidget {
  const ValueStrip({super.key, required this.step});

  final int? step;

  @override
  Widget build(BuildContext context) => Semantics(
    label: step == null ? 'Value scale' : 'Value scale, step $step of 10',
    excludeSemantics: true,
    child: Row(
      children: [
        for (var i = 1; i <= 10; i++)
          Expanded(
            child: Container(
              key: ValueKey('picker-strip-$i'),
              height: 22,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                // The middle of the step: L* 5, 15 ... 95.
                color: _grey((i - 1) * 10 + 5),
                border: i == step
                    ? Border.all(color: const Color(0xFFFFC107), width: 3)
                    : null,
              ),
              child: Text(
                '$i',
                style: TextStyle(
                  fontSize: 11,
                  color: i <= 5 ? Colors.white : Colors.black,
                  fontWeight: i == step ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ),
          ),
      ],
    ),
  );

  /// The grey of lightness [l] (L*), as sRGB.
  static Color _grey(double l) {
    final fy = (l + 16) / 116;
    final y = fy > 0.206893 ? fy * fy * fy : (fy - 16 / 116) / 7.787;
    final v = y <= 0.0031308 ? 12.92 * y : 1.055 * math.pow(y, 1 / 2.4) - 0.055;
    final c = (v * 255).round().clamp(0, 255);
    return _colour(c, c, c);
  }
}

/// The reading card: swatch, hex, RGB, L*, value step, the value strip, and
/// Copy hex and Mark on TV. [onDone] adds a Done button (picker mode).
class PickerReadout extends StatelessWidget {
  const PickerReadout({
    super.key,
    required this.controller,
    required this.online,
    this.onDone,
  });

  final PhoneAppController controller;
  final bool online;
  final VoidCallback? onDone;

  Future<void> _copy(BuildContext context, PickReading r) async {
    String message;
    try {
      await Clipboard.setData(ClipboardData(text: r.hex));
      message = 'Copied ${r.hex}';
    } on PlatformException {
      message = 'Could not copy';
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
      );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([controller, controller.picker]),
      builder: (context, _) {
        final r = controller.picker.reading;
        final filtered = !controller.scene.filters.isOff;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  key: const ValueKey('picker-swatch'),
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: r == null
                        ? theme.colorScheme.surfaceContainerHighest
                        : _colour(r.r, r.g, r.b),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: theme.colorScheme.outline),
                  ),
                ),
                const SizedBox(width: Gap.m),
                Expanded(
                  child: r == null
                      ? Text(
                          onDone != null
                              ? 'Touch and hold the picture, then drag'
                              : 'Nothing picked yet',
                          key: const ValueKey('picker-empty'),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              r.hex,
                              key: const ValueKey('picker-hex'),
                              style: theme.textTheme.titleMedium,
                            ),
                            Text(r.rgb, key: const ValueKey('picker-rgb')),
                            Text(
                              'L* ${r.lStar.round()}   Value ${r.step} of 10',
                              key: const ValueKey('picker-value'),
                            ),
                          ],
                        ),
                ),
              ],
            ),
            const SizedBox(height: Gap.xs),
            ValueStrip(step: r?.step),
            if (filtered)
              Padding(
                padding: const EdgeInsets.only(top: Gap.xs),
                child: Text(
                  'Reads the unfiltered image',
                  key: const ValueKey('picker-original-note'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            const SizedBox(height: Gap.xs),
            Wrap(
              spacing: Gap.s,
              runSpacing: Gap.xs,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('picker-copy'),
                  onPressed: r == null
                      ? null
                      : () => unawaited(_copy(context, r)),
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy hex'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('picker-mark'),
                  onPressed: r?.point == null || !online
                      ? null
                      : () => unawaited(controller.markPickOnTv()),
                  icon: const Icon(Icons.push_pin_outlined),
                  label: const Text('Mark on TV'),
                ),
                if (onDone != null)
                  FilledButton(
                    key: const ValueKey('picker-done'),
                    onPressed: onDone,
                    child: const Text('Done'),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// The dominant colours of the cropped frame; tap one to read it.
class PaletteList extends StatelessWidget {
  const PaletteList({super.key, required this.controller});

  final PhoneAppController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: controller.picker,
      builder: (context, _) {
        final palette = controller.picker.palette;
        if (palette == null && controller.picker.paletteFailed) {
          return _Failed('Could not find the colours', controller.picker.retry);
        }
        if (palette == null && controller.picker.decodeFailed) {
          return _Failed('Could not read this image', controller.picker.retry);
        }
        if (palette == null) {
          return Text(
            controller.picker.ready
                ? 'Finding the main colours...'
                : 'Waiting for the image',
            key: const ValueKey('palette-wait'),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < palette.length; i++)
              ListTile(
                key: ValueKey('palette-$i'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: _colour(palette[i].r, palette[i].g, palette[i].b),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: theme.colorScheme.outline),
                  ),
                ),
                title: Text(palette[i].hex),
                subtitle: Text('Value ${palette[i].step} of 10'),
                trailing: Text(
                  palette[i].percent == 0 ? '<1 %' : '${palette[i].percent} %',
                  key: ValueKey('palette-$i-share'),
                ),
                onTap: () => controller.picker.showSwatch(palette[i]),
              ),
          ],
        );
      },
    );
  }
}

class _Failed extends StatelessWidget {
  const _Failed(this.message, this.onRetry);

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(message, key: const ValueKey('palette-failed'))),
      TextButton(
        key: const ValueKey('picker-retry'),
        onPressed: onRetry,
        child: const Text('Try again'),
      ),
    ],
  );
}
