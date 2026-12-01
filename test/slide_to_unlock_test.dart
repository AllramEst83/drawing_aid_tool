import 'package:flutter/semantics.dart';
import 'package:drawing_aid_tool/phone/screens/slide_to_unlock.dart';
import 'package:drawing_aid_tool/phone/theme/phone_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a tap, a long press and a short drag stay locked', (t) async {
    var unlocks = 0;
    await t.pumpWidget(
      MaterialApp(
        theme: PhoneTheme.dark(),
        home: Scaffold(body: SlideToUnlock(onUnlock: () => unlocks++)),
      ),
    );
    final thumb = find.byKey(const ValueKey('lock-unlock'));
    await t.tap(thumb);
    await t.longPress(thumb);
    await t.drag(thumb, const Offset(120, 0));
    await t.pumpAndSettle();
    expect(unlocks, 0);
  });

  testWidgets('a full slide unlocks once', (t) async {
    var unlocks = 0;
    await t.pumpWidget(
      MaterialApp(
        theme: PhoneTheme.dark(),
        home: Scaffold(body: SlideToUnlock(onUnlock: () => unlocks++)),
      ),
    );
    await t.drag(
      find.byKey(const ValueKey('lock-unlock')),
      const Offset(900, 0),
    );
    await t.pumpAndSettle();
    expect(unlocks, 1);
  });

  testWidgets('screen readers get an increase action to unlock', (t) async {
    final handle = t.ensureSemantics();
    await t.pumpWidget(
      MaterialApp(
        theme: PhoneTheme.dark(),
        home: Scaffold(body: SlideToUnlock(onUnlock: () {})),
      ),
    );
    final data = t.getSemantics(find.byType(SlideToUnlock)).getSemanticsData();
    expect(data.hasAction(SemanticsAction.increase), isTrue);
    expect(data.label, contains('Slide to unlock'));
    handle.dispose();
  });
}
