import 'package:flutter/material.dart';

/// Shared by the phone and TV themes.
const String kInter = 'Inter';
const String kSpaceGrotesk = 'Space Grotesk';

/// One text style: sets both the weight and the variable-font axis so weight
/// works on Android with the bundled variable fonts.
TextStyle darkroomStyle({
  required double size,
  required double height,
  required int weight,
  String family = kInter,
  Color color = const Color(0xFFF2F2F2),
  double letterSpacing = 0,
  bool tabular = false,
}) => TextStyle(
  fontFamily: family,
  fontSize: size,
  height: height / size,
  fontWeight: FontWeight.values[(weight ~/ 100) - 1],
  fontVariations: [FontVariation('wght', weight.toDouble())],
  fontFeatures: tabular ? const [FontFeature.tabularFigures()] : null,
  letterSpacing: letterSpacing,
  color: color,
);
