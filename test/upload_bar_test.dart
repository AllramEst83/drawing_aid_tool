import 'dart:math' as math;

import 'package:drawing_aid_tool/phone/images/uploader.dart';
import 'package:drawing_aid_tool/phone/theme/phone_theme.dart';
import 'package:drawing_aid_tool/phone/tools/image_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

Widget _host(Widget child) => MaterialApp(
  theme: PhoneTheme.dark(),
  home: Scaffold(
    body: Center(child: SizedBox(width: 200, child: child)),
  ),
);

void main() {
  testWidgets('the bar is 6dp tall with rounded ends', (tester) async {
    await tester.pumpWidget(
      _host(const UploadBar(status: UploadStatus.uploading, value: 0.4)),
    );
    final bar = tester.widget<LinearProgressIndicator>(
      find.byKey(const ValueKey('upload-bar')),
    );
    expect(bar.minHeight, 6);
    expect(bar.borderRadius, isNotNull);
    expect(bar.backgroundColor, Neutral.i300);
    expect(tester.getSize(find.byType(UploadBar)).height, 6);
  });

  testWidgets('fill colour follows the status', (tester) async {
    await tester.pumpWidget(
      _host(const UploadBar(status: UploadStatus.uploading, value: 0.4)),
    );
    final context = tester.element(find.byType(UploadBar));
    expect(UploadBar.fillFor(context, UploadStatus.uploading), kProgressFill);
    expect(UploadBar.fillFor(context, UploadStatus.waiting), kProgressFill);
    expect(
      UploadBar.fillFor(context, UploadStatus.done),
      DarkroomColors.dark.ok,
    );
    expect(
      UploadBar.fillFor(context, UploadStatus.failed),
      Theme.of(context).colorScheme.error,
    );
  });

  test('every fill reads on the track at 3:1 or better', () {
    for (final fill in [
      kProgressFill,
      DarkroomColors.dark.ok,
      PhoneTheme.dark().colorScheme.error,
    ]) {
      expect(_contrast(fill, Neutral.i300), greaterThanOrEqualTo(3));
    }
  });
}
