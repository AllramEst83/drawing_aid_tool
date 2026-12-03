import 'package:flutter/material.dart';

import '../../darkroom_type.dart';

export '../../darkroom_type.dart';

/// Smallest touch target (dp).
const double kTapTarget = 48;

/// Spacing scale (dp).
class Gap {
  static const double xs = 4;
  static const double s = 8;
  static const double m = 16;
  static const double l = 24;
  static const double xl = 32;
}

/// Corner radii.
class Radii {
  static const double s = 8;
  static const double m = 12;
  static const double l = 18;
  static const double xl = 28;
  static const double pill = 999;
}

/// Animation durations and the shared curve. With reduce motion on, sheets
/// and dialogs fade instead of sliding.
class Motion {
  static const tap = Duration(milliseconds: 100);
  static const control = Duration(milliseconds: 150);
  static const dialog = Duration(milliseconds: 180);
  static const sheet = Duration(milliseconds: 240);
  static const curve = Cubic(0.2, 0.0, 0.0, 1.0);
}

/// The neutral ramp (ink-000 … ink-900 in the design). Every grey has equal red, green and blue.
abstract final class Neutral {
  static const i000 = Color(0xFF000000);
  static const i050 = Color(0xFF0A0A0A);
  static const i100 = Color(0xFF121212);
  static const i150 = Color(0xFF1A1A1A);
  static const i200 = Color(0xFF232323);
  static const i250 = Color(0xFF2B2B2B);
  static const i300 = Color(0xFF363636);
  static const i400 = Color(0xFF4A4A4A);
  static const i500 = Color(0xFF5C5C5C);
  static const i600 = Color(0xFF8F8F8F);
  static const i700 = Color(0xFFC8C8C8);
  static const i900 = Color(0xFFF2F2F2);
}

/// The one accent: focus and selection.
const Color kFocus = Color(0xFF8FB4CC);
const Color kOnFocus = Color(0xFF0C1A22);

/// Progress fill: a lighter step of the accent so it reads on the dark track
/// (3:1 or better against [Neutral.i300]).
const Color kProgressFill = Color(0xFFA8CCE4);

/// Colours Material has no slot for.
@immutable
class DarkroomColors extends ThemeExtension<DarkroomColors> {
  const DarkroomColors({
    required this.ok,
    required this.warn,
    required this.rest,
    required this.dangerFill,
    required this.focusRing,
    required this.hairline,
    required this.picture,
  });

  /// Connected, success.
  final Color ok;

  /// Paused, reconnecting, nearly full.
  final Color warn;

  /// Eye rest and breaks only.
  final Color rest;

  /// Final confirm button only.
  final Color dangerFill;
  final Color focusRing;
  final Color hairline;

  /// The glow edge around the picture.
  final Color picture;

  static const dark = DarkroomColors(
    ok: Color(0xFF6FB58E),
    warn: Color(0xFFD6A94E),
    rest: Color(0xFFA9A3D4),
    dangerFill: Color(0xFFB64A3E),
    focusRing: Color(0x668FB4CC),
    hairline: Neutral.i250,
    picture: Color(0x0FFFFFFF),
  );

  @override
  DarkroomColors copyWith({
    Color? ok,
    Color? warn,
    Color? rest,
    Color? dangerFill,
    Color? focusRing,
    Color? hairline,
    Color? picture,
  }) => DarkroomColors(
    ok: ok ?? this.ok,
    warn: warn ?? this.warn,
    rest: rest ?? this.rest,
    dangerFill: dangerFill ?? this.dangerFill,
    focusRing: focusRing ?? this.focusRing,
    hairline: hairline ?? this.hairline,
    picture: picture ?? this.picture,
  );

  @override
  DarkroomColors lerp(ThemeExtension<DarkroomColors>? other, double t) {
    if (other is! DarkroomColors) return this;
    return DarkroomColors(
      ok: Color.lerp(ok, other.ok, t)!,
      warn: Color.lerp(warn, other.warn, t)!,
      rest: Color.lerp(rest, other.rest, t)!,
      dangerFill: Color.lerp(dangerFill, other.dangerFill, t)!,
      focusRing: Color.lerp(focusRing, other.focusRing, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      picture: Color.lerp(picture, other.picture, t)!,
    );
  }
}

/// Shorthand for the Darkroom colours on a [BuildContext].
extension DarkroomContext on BuildContext {
  DarkroomColors get darkroom =>
      Theme.of(this).extension<DarkroomColors>() ?? DarkroomColors.dark;
}

/// The phone type scale. Sizes are sp and follow the system font size.
abstract final class DarkroomText {
  static final display = darkroomStyle(
    size: 32,
    height: 38,
    weight: 700,
    family: kSpaceGrotesk,
  );
  static final title = darkroomStyle(
    size: 22,
    height: 28,
    weight: 600,
    family: kSpaceGrotesk,
  );
  static final heading = darkroomStyle(size: 17, height: 24, weight: 600);
  static final body = darkroomStyle(size: 15, height: 22, weight: 400);
  static final button = darkroomStyle(size: 15, height: 20, weight: 600);
  static final label = darkroomStyle(size: 14, height: 20, weight: 500);
  static final caption = darkroomStyle(
    size: 12,
    height: 16,
    weight: 400,
    color: Neutral.i600,
  );
  static final overline = darkroomStyle(
    size: 11,
    height: 16,
    weight: 600,
    letterSpacing: 11 * 0.16,
    color: Neutral.i600,
  );
  static final numeric = darkroomStyle(
    size: 40,
    height: 44,
    weight: 600,
    family: kSpaceGrotesk,
    tabular: true,
  );
  static final timer = darkroomStyle(
    size: 64,
    height: 68,
    weight: 700,
    family: kSpaceGrotesk,
    tabular: true,
  );
  static final data = darkroomStyle(
    size: 14,
    height: 20,
    weight: 500,
    family: kSpaceGrotesk,
    tabular: true,
  );
}

/// The Darkroom scheme: pure neutral greys, one cool accent.
const ColorScheme darkroomScheme = ColorScheme(
  brightness: Brightness.dark,
  primary: kFocus,
  onPrimary: kOnFocus,
  primaryContainer: Color(0xFF262C30),
  onPrimaryContainer: Color(0xFFD6E4EE),
  secondary: Neutral.i700,
  onSecondary: Neutral.i100,
  error: Color(0xFFE58C80),
  onError: Color(0xFF2B0A06),
  surface: Neutral.i100,
  onSurface: Neutral.i900,
  onSurfaceVariant: Neutral.i600,
  surfaceContainerLow: Neutral.i150,
  surfaceContainer: Neutral.i150,
  surfaceContainerHigh: Neutral.i200,
  surfaceContainerHighest: Neutral.i250,
  outline: Neutral.i400,
  outlineVariant: Neutral.i250,
  scrim: Neutral.i000,
  shadow: Neutral.i000,
);

/// Darkroom is dark only; the interface never tints the picture.
class PhoneTheme {
  static ThemeData dark() {
    const scheme = darkroomScheme;
    final text = TextTheme(
      displayLarge: DarkroomText.display,
      displayMedium: DarkroomText.display,
      displaySmall: DarkroomText.display,
      headlineLarge: DarkroomText.title,
      headlineMedium: DarkroomText.title,
      headlineSmall: DarkroomText.title,
      titleLarge: DarkroomText.title,
      titleMedium: DarkroomText.heading,
      titleSmall: DarkroomText.label,
      bodyLarge: DarkroomText.body,
      bodyMedium: DarkroomText.body,
      bodySmall: DarkroomText.caption,
      labelLarge: DarkroomText.button,
      labelMedium: DarkroomText.label,
      labelSmall: DarkroomText.overline,
    );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(Radii.m),
    );
    const minSize = Size(kTapTarget, kTapTarget);
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: Neutral.i100,
      fontFamily: kInter,
      textTheme: text,
      extensions: const [DarkroomColors.dark],
      materialTapTargetSize: MaterialTapTargetSize.padded,
      dividerColor: Neutral.i250,
      dialogTheme: DialogThemeData(
        backgroundColor: Neutral.i200,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.xl),
        ),
        titleTextStyle: DarkroomText.title,
        contentTextStyle: DarkroomText.body.copyWith(color: Neutral.i700),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Neutral.i150,
        modalBackgroundColor: Neutral.i150,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: Neutral.i200,
        contentTextStyle: DarkroomText.body,
        behavior: SnackBarBehavior.floating,
        shape: shape,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: minSize,
          shape: shape,
          textStyle: DarkroomText.button,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: minSize,
          shape: shape,
          side: const BorderSide(color: Neutral.i400),
          textStyle: DarkroomText.button,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: minSize,
          shape: shape,
          textStyle: DarkroomText.button,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Neutral.i200,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Radii.m),
          borderSide: const BorderSide(color: Neutral.i300),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Radii.m),
          borderSide: const BorderSide(color: Neutral.i300),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Radii.m),
          borderSide: const BorderSide(color: kFocus, width: 2),
        ),
      ),
    );
  }
}

/// Dims the controls for drawing in a dark room. Wrap chrome in it, never
/// the picture: the preview must keep its true values.
class DimLayer extends StatelessWidget {
  const DimLayer({super.key, required this.percent, required this.child});

  final int percent;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (percent <= 0) return child;
    return ColorFiltered(
      colorFilter: ColorFilter.mode(
        Colors.black.withValues(alpha: percent / 100),
        BlendMode.srcOver,
      ),
      child: child,
    );
  }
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
        ? Neutral.i500
        : (selected ? scheme.primary : scheme.onSurface);
    Widget child = Semantics(
      button: true,
      enabled: enabled,
      selected: selected,
      label: tooltip == null ? label : '$label. $tooltip',
      excludeSemantics: true,
      child: InkWell(
        onTap: onPressed,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(Radii.m),
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: width, minHeight: kTapTarget),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // The icon sits in a pill when this one is on (the open tab, a
                // switched-on tool): a shape as well as a colour.
                Container(
                  key: selected ? const ValueKey('selected-pill') : null,
                  width: 48,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: selected
                      ? BoxDecoration(
                          color: scheme.primaryContainer,
                          borderRadius: BorderRadius.circular(Radii.pill),
                        )
                      : null,
                  child: Icon(icon, color: color, size: 22),
                ),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: darkroomStyle(
                    size: 11,
                    height: 16,
                    weight: 500,
                    color: color,
                  ),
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
