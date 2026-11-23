import 'dart:io';

import 'package:drawing_aid_tool/tv/drawer/tv_widgets.dart';
import 'package:drawing_aid_tool/tv/tv_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Iterable<File> _tvSources() =>
    Directory('lib/tv')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart') && !f.path.endsWith('.g.dart'));

void main() {
  test('no TV text is under 20 px', () {
    final bad = <String>[];
    final re = RegExp(r'fontSize:\s*(\d+(?:\.\d+)?)');
    for (final f in _tvSources()) {
      final text = f.readAsStringSync();
      for (final m in re.allMatches(text)) {
        if (double.parse(m.group(1)!) < 20) {
          bad.add('${f.path}: fontSize ${m.group(1)}');
        }
      }
    }
    expect(bad, isEmpty);
  });

  test('no navy or lilac leftovers and no red accent in the TV code', () {
    const banned = [
      '0xE6181D33',
      '0xFF181D33',
      '0xFF232A47',
      '0xFF333D66',
      '0xFFC4B5FD',
      '0xFF7C6CF6',
      '0xFF4CC9F0',
      '0xFF0F1426',
      'redAccent',
    ];
    final bad = <String>[];
    for (final f in _tvSources()) {
      final text = f.readAsStringSync();
      for (final b in banned) {
        if (text.contains(b)) bad.add('${f.path}: $b');
      }
    }
    expect(bad, isEmpty);
  });

  testWidgets('a TV confirm starts on Cancel and fills red only on confirm', (
    t,
  ) async {
    var result = 'open';
    await t.pumpWidget(
      MaterialApp(
        theme: buildTvTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TvButton(
              label: 'go',
              onTap: () async {
                final ok = await showTvConfirm(
                  context,
                  message: 'Exit Drawing Aid?',
                  confirmLabel: 'Exit app',
                  cancelLabel: 'Stay',
                );
                result = ok ? 'yes' : 'no';
              },
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    final stay = find.ancestor(
      of: find.text('Stay'),
      matching: find.byType(TvFocusable),
    );
    final exit = find.ancestor(
      of: find.text('Exit app'),
      matching: find.byType(TvFocusable),
    );
    Finder filled(Finder of) => find.descendant(
      of: of,
      matching: find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration! as BoxDecoration).color == TvColors.dangerFill,
      ),
    );
    expect(filled(exit), findsOneWidget);
    expect(filled(stay), findsNothing);
    expect(t.getSize(exit).height, greaterThanOrEqualTo(64));
    await t.tap(find.text('Stay'));
    await t.pumpAndSettle();
    expect(result, 'no');
  });
}
