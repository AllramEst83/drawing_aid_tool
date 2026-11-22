import 'package:flutter/material.dart';

/// Colors for the TV UI.
abstract final class TvColors {
  static const surface = Color(0xFF181D33);
  static const surfaceHi = Color(0xFF232A47);
  static const border = Color(0xFF333D66);
  static const mist = Color(0xFFA7B1D6);
  static const focusRing = Color(0xFFC4B5FD);
  static const focusFill = Color(0x33C4B5FD);
  static const primary = Color(0xFF7C6CF6);
  static const amber = Color(0xFFFFD166);
  static const sky = Color(0xFF4CC9F0);
}

/// Dark TV theme with large text.
ThemeData buildTvTheme() =>
    ThemeData(brightness: Brightness.dark, colorSchemeSeed: Colors.indigo);

/// D-pad focusable wrapper with a visible lilac focus ring.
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
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(widget.radius + 6),
        border: Border.all(
          color: _focused ? TvColors.focusRing : Colors.transparent,
          width: 3,
        ),
      ),
      child: Material(
        color: _focused
            ? (widget.focusedColor ?? Colors.transparent)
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
