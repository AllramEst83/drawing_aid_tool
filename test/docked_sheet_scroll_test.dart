import 'package:drawing_aid_tool/phone/screens/docked_sheet.dart';
import 'package:drawing_aid_tool/phone/theme/phone_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<double> fractions;
  late int closed;

  Future<void> pump(WidgetTester t, {double fraction = SheetSnap.half}) async {
    t.view.physicalSize = const Size(412, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    fractions = [];
    closed = 0;
    await t.pumpWidget(
      MaterialApp(
        theme: PhoneTheme.dark(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: DockedSheet(
              key: const ValueKey('sheet'),
              fraction: fraction,
              onFraction: fractions.add,
              onClose: () => closed++,
              child: ListView(
                key: const ValueKey('content'),
                children: [
                  for (var i = 0; i < 40; i++)
                    SizedBox(height: 56, child: Text('row $i')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('content at its top, pulled down, moves the sheet', (t) async {
    await pump(t);
    final before = t.getSize(find.byKey(const ValueKey('sheet'))).height;
    final g = await t.startGesture(t.getCenter(find.text('row 3')));
    await g.moveBy(const Offset(0, 60));
    await g.moveBy(const Offset(0, 60));
    await t.pump();
    final during = t.getSize(find.byKey(const ValueKey('sheet'))).height;
    expect(during, lessThan(before - 40));
    await g.up();
    await t.pumpAndSettle();
    // Released well above the close line: it snaps, it does not close.
    expect(closed, 0);
    expect(fractions, isNotEmpty);
  });

  testWidgets('content pulled far down and released closes the sheet', (
    t,
  ) async {
    await pump(t, fraction: SheetSnap.peek);
    final g = await t.startGesture(t.getCenter(find.text('row 2')));
    for (var i = 0; i < 6; i++) {
      await g.moveBy(const Offset(0, 40));
    }
    await g.up();
    await t.pumpAndSettle();
    expect(closed, 1);
  });

  testWidgets('scrolled content scrolls first and leaves the sheet alone', (
    t,
  ) async {
    await pump(t);
    final before = t.getSize(find.byKey(const ValueKey('sheet'))).height;
    // Scroll down into the list, then back up a little: the list absorbs it.
    await t.drag(find.text('row 3'), const Offset(0, -300));
    await t.pumpAndSettle();
    await t.drag(find.text('row 8'), const Offset(0, 100));
    await t.pumpAndSettle();
    expect(t.getSize(find.byKey(const ValueKey('sheet'))).height, before);
    expect(closed, 0);
  });
}
