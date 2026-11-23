import 'package:flutter/material.dart';

import '../darkroom_type.dart';

/// Colours for the TV UI: Darkroom, pure neutral greys with one accent for
/// focus. Overlays on the picture are neutral black, never tinted.
abstract final class TvColors {
  /// The picture surround and calibration.
  static const black = Color(0xFF000000);
  static const canvas = Color(0xFF0A0A0A);
  static const drawer = Color(0xFF141414);

  /// Panels.
  static const surface = Color(0xFF1A1A1A);

  /// Rows and dialogs.
  static const row = Color(0xFF232323);

  /// An open panel's row; it also gets a 6 px accent bar.
  static const rowActive = Color(0xFF232323);
  static const hairline = Color(0xFF2B2B2B);
  static const track = Color(0xFF363636);
  static const text = Color(0xFFF2F2F2);
  static const textMid = Color(0xFFC8C8C8);

  /// 20 px floor.
  static const textLow = Color(0xFF8F8F8F);
  static const disabled = Color(0xFF5C5C5C);
  static const accent = Color(0xFF8FB4CC);
  static const onAccent = Color(0xFF0C1A22);

  /// 14 % accent.
  static const focusFill = Color(0x248FB4CC);

  /// 4 px.
  static const focusRing = Color(0xFF8FB4CC);
  static const ok = Color(0xFF6FB58E);
  static const warn = Color(0xFFD6A94E);

  /// Text and line.
  static const danger = Color(0xFFE58C80);

  /// Final confirm only.
  static const dangerFill = Color(0xFFB64A3E);

  /// Eye rest and breaks only.
  static const rest = Color(0xFFA9A3D4);

  /// 80 % black over the picture.
  static const veil = Color(0xCC000000);

  /// 62 % black behind dialogs and the drawer.
  static const scrim = Color(0x9E000000);
}

/// Spacing and shape at 1080p logical pixels.
abstract final class TvGap {
  static const double xs = 8;
  static const double s = 16;
  static const double m = 24;
  static const double l = 32;
  static const double xl = 48;
  static const double rowRadius = 10;
  static const double ring = 4;
  static const focus = Duration(milliseconds: 120);
}

/// The TV type scale in px at 1080p. Nothing is below 20.
abstract final class TvText {
  static final pin = darkroomStyle(
    size: 96,
    height: 104,
    weight: 700,
    family: kSpaceGrotesk,
    tabular: true,
  );
  static final banner = darkroomStyle(
    size: 56,
    height: 64,
    weight: 700,
    family: kSpaceGrotesk,
  );
  static final timer = darkroomStyle(
    size: 56,
    height: 64,
    weight: 600,
    family: kSpaceGrotesk,
    tabular: true,
  );
  static final title = darkroomStyle(
    size: 32,
    height: 40,
    weight: 700,
    family: kSpaceGrotesk,
  );
  static final dialog = darkroomStyle(size: 28, height: 38, weight: 500);
  static final item = darkroomStyle(size: 26, height: 32, weight: 500);
  static final body = darkroomStyle(size: 22, height: 30, weight: 400);
  static final caption = darkroomStyle(size: 20, height: 26, weight: 500);

  /// Values in rows: Space Grotesk 22.
  static final value = darkroomStyle(
    size: 22,
    height: 30,
    weight: 500,
    family: kSpaceGrotesk,
    tabular: true,
  );
}

/// Dark TV theme with large text.
ThemeData buildTvTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.dark,
    primary: TvColors.accent,
    onPrimary: TvColors.onAccent,
    secondary: TvColors.textMid,
    onSecondary: TvColors.canvas,
    error: TvColors.danger,
    onError: Color(0xFF2B0A06),
    surface: TvColors.surface,
    onSurface: TvColors.text,
    onSurfaceVariant: TvColors.textLow,
    surfaceContainerHigh: TvColors.row,
    outline: TvColors.track,
    outlineVariant: TvColors.hairline,
    scrim: TvColors.black,
    shadow: TvColors.black,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: TvColors.canvas,
    fontFamily: kInter,
    textTheme: TextTheme(
      displayLarge: TvText.pin,
      displayMedium: TvText.banner,
      headlineMedium: TvText.title,
      titleLarge: TvText.title,
      titleMedium: TvText.item,
      bodyLarge: TvText.body,
      bodyMedium: TvText.body,
      bodySmall: TvText.caption,
      labelLarge: TvText.item,
      labelMedium: TvText.caption,
      labelSmall: TvText.caption,
    ),
  );
}

/// D-pad focusable wrapper: a 4 px accent ring plus a 14 % accent fill, no
/// scale, readable from 3 m.
class TvFocusable extends StatefulWidget {
  const TvFocusable({
    super.key,
    required this.child,
    required this.onTap,
    this.autofocus = false,
    this.radius = 14,
    this.focusedColor,
    this.focusNode,
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool autofocus;
  final double radius;
  final Color? focusedColor;
  final FocusNode? focusNode;

  @override
  State<TvFocusable> createState() => _TvFocusableState();
}

class _TvFocusableState extends State<TvFocusable> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(widget.radius);
    return AnimatedContainer(
      duration: TvGap.focus,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(widget.radius + TvGap.ring),
        border: Border.all(
          color: _focused ? TvColors.focusRing : Colors.transparent,
          width: TvGap.ring,
        ),
      ),
      child: Material(
        color: _focused
            ? (widget.focusedColor ?? TvColors.focusFill)
            : Colors.transparent,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          focusNode: widget.focusNode,
          autofocus: widget.autofocus,
          onTap: widget.onTap,
          onFocusChange: (v) => setState(() => _focused = v),
          borderRadius: radius,
          focusColor: Colors.transparent,
          child: widget.child,
        ),
      ),
    );
  }
}
