import 'dart:io';
import 'dart:math' as math;

import 'package:drawing_aid_tool/phone/settings/phone_settings.dart';
import 'package:drawing_aid_tool/phone/theme/phone_theme.dart';
import 'package:drawing_aid_tool/tv/tv_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

double _lum(Color c) {
  double ch(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double _contrast(Color a, Color b) {
  final x = _lum(a), y = _lum(b);
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

void main() {
  test('every ink grey has equal red, green and blue', () {
    for (final c in [
      Neutral.i000,
      Neutral.i050,
      Neutral.i100,
      Neutral.i150,
      Neutral.i200,
      Neutral.i250,
      Neutral.i300,
      Neutral.i400,
      Neutral.i500,
      Neutral.i600,
      Neutral.i700,
      Neutral.i900,
      TvColors.canvas,
      TvColors.drawer,
      TvColors.surface,
      TvColors.row,
      TvColors.hairline,
      TvColors.track,
      TvColors.text,
      TvColors.textMid,
      TvColors.textLow,
      TvColors.disabled,
    ]) {
      expect(c.r, c.g);
      expect(c.g, c.b);
    }
  });

  test('Gap and radii follow the Darkroom scale', () {
    expect([Gap.xs, Gap.s, Gap.m, Gap.l, Gap.xl], [4, 8, 16, 24, 32]);
    expect(kTapTarget, 48);
    expect(Radii.xl, 28);
  });

  test('text meets 4.5:1 on the phone shell and the TV panel', () {
    for (final t in [Neutral.i900, Neutral.i700, Neutral.i600, kFocus]) {
      expect(_contrast(t, Neutral.i100), greaterThanOrEqualTo(4.5));
    }
    for (final t in [TvColors.text, TvColors.textMid, TvColors.textLow]) {
      expect(_contrast(t, TvColors.surface), greaterThanOrEqualTo(4.5));
    }
    expect(
      _contrast(Colors.white, DarkroomColors.dark.dangerFill),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('phone theme is Darkroom dark with Inter', () {
    final t = PhoneTheme.dark();
    expect(t.brightness, Brightness.dark);
    expect(t.colorScheme.primary, kFocus);
    expect(t.scaffoldBackgroundColor, Neutral.i100);
    expect(t.textTheme.bodyMedium!.fontFamily, kInter);
    expect(t.extension<DarkroomColors>(), isNotNull);
  });

  test('TV type scale never goes under 20 px', () {
    for (final s in [
      TvText.pin,
      TvText.banner,
      TvText.timer,
      TvText.title,
      TvText.dialog,
      TvText.item,
      TvText.body,
      TvText.caption,
      TvText.value,
    ]) {
      expect(s.fontSize, greaterThanOrEqualTo(20));
    }
  });

  test('fonts are declared and bundled', () {
    final pub = File('pubspec.yaml').readAsStringSync();
    expect(pub, contains('family: Inter'));
    expect(pub, contains('family: Space Grotesk'));
    expect(File('assets/fonts/Inter.ttf').existsSync(), isTrue);
    expect(File('assets/fonts/SpaceGrotesk.ttf').existsSync(), isTrue);
  });

  test('old stored theme key is ignored', () {
    final s = PhoneSettings.fromJson({
      'theme': 'light',
      'haptics': false,
    }, units: LengthUnits.cm);
    expect(s.haptics, isFalse);
    expect(s.toJson().containsKey('theme'), isFalse);
  });

  testWidgets('TvFocusable shows a 4 px accent ring and 14% fill', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: TvFocusable(
          autofocus: true,
          onTap: () {},
          child: const SizedBox(width: 100, height: 50),
        ),
      ),
    );
    await t.pumpAndSettle();
    final box = t.widget<AnimatedContainer>(find.byType(AnimatedContainer));
    final border = (box.decoration! as BoxDecoration).border! as Border;
    expect(border.top.width, 4);
    expect(border.top.color, TvColors.focusRing);
    final mat = t.widget<Material>(
      find.descendant(
        of: find.byType(TvFocusable),
        matching: find.byType(Material),
      ),
    );
    expect(mat.color, TvColors.focusFill);
  });
}
