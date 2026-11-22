import 'package:flutter/material.dart';

/// Smallest touch target (dp).
const double kTapTarget = 48;

/// Spacing scale.
class Gap {
  static const double xs = 4;
  static const double s = 8;
  static const double m = 12;
  static const double l = 16;
  static const double xl = 24;
}

/// Neutral surfaces, one accent colour, no pure black or white blocks,
/// readable at arm's length.
class PhoneTheme {
  static const Color accent = Color(0xFF3F5FB5);

  static ThemeData light() => _build(
    ColorScheme.fromSeed(
      seedColor: accent,
      brightness: Brightness.light,
    ).copyWith(
      surface: const Color(0xFFF3F3F1),
      surfaceContainerHighest: const Color(0xFFE4E4E0),
    ),
  );

  static ThemeData dark() => _build(
    ColorScheme.fromSeed(
      seedColor: accent,
      brightness: Brightness.dark,
    ).copyWith(
      surface: const Color(0xFF1E1F22),
      surfaceContainerHighest: const Color(0xFF34363A),
    ),
  );

  static ThemeData _build(ColorScheme scheme) => ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(kTapTarget, kTapTarget),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(kTapTarget, kTapTarget),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(kTapTarget, kTapTarget),
      ),
    ),
  );
}

/// An icon with a visible label, at least 48 dp square, with a semantic label.
class LabeledIconButton extends StatelessWidget {
  const LabeledIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.onLongPress,
    this.tooltip,
    this.selected = false,
    this.width = 56,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final String? tooltip;
  final bool selected;
  final double width;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onPressed != null || onLongPress != null;
    final color = !enabled
        ? scheme.onSurface.withValues(alpha: 0.38)
        : (selected ? scheme.primary : scheme.onSurface);
    Widget child = Semantics(
      button: true,
      enabled: enabled,
      label: tooltip == null ? label : '$label. $tooltip',
      excludeSemantics: true,
      child: InkWell(
        onTap: onPressed,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: width, minHeight: kTapTarget),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: color, size: 22),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: color, fontSize: 11),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (tooltip != null) child = Tooltip(message: tooltip!, child: child);
    return child;
  }
}
