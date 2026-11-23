import 'package:drawing_aid_tool/phone/settings/phone_settings.dart';
import 'package:drawing_aid_tool/phone/theme/phone_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('dimming is stored, clamped to 0..60 and survives JSON', () {
    const s = PhoneSettings(interfaceDimming: 30);
    expect(s.copyWith(interfaceDimming: 99).interfaceDimming, 60);
    expect(s.copyWith(interfaceDimming: -5).interfaceDimming, 0);
    final back = PhoneSettings.fromJson(s.toJson(), units: LengthUnits.cm);
    expect(back.interfaceDimming, 30);
    expect(
      PhoneSettings.fromJson({
        'interfaceDimming': 500,
      }, units: LengthUnits.cm).interfaceDimming,
      60,
    );
    expect(
      PhoneSettings.fromJson({
        'interfaceDimming': 'x',
      }, units: LengthUnits.cm).interfaceDimming,
      0,
    );
  });

  testWidgets('DimLayer darkens the chrome and leaves 0% untouched', (t) async {
    Future<void> pump(int pct) => t.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            DimLayer(
              percent: pct,
              child: const SizedBox(key: ValueKey('chrome'), height: 10),
            ),
            const SizedBox(key: ValueKey('picture'), height: 10),
          ],
        ),
      ),
    );
    await pump(0);
    expect(find.byType(ColorFiltered), findsNothing);
    await pump(60);
    final f = t.widget<ColorFiltered>(find.byType(ColorFiltered));
    expect(f.colorFilter.toString(), contains('alpha: 0.6000'));
    expect(
      find.descendant(
        of: find.byType(ColorFiltered),
        matching: find.byKey(const ValueKey('picture')),
      ),
      findsNothing,
    );
  });
}
