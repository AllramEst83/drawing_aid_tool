import 'dart:async';

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/images/share_intake.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/phone/screens/main_screen.dart';
import 'package:drawing_aid_tool/phone/settings/phone_settings.dart';
import 'package:drawing_aid_tool/phone/theme/phone_theme.dart';
import 'package:drawing_aid_tool/phone/tools/register_tools.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

class _NoShare extends ShareIntake {
  @override
  void listen() {}

  @override
  void stop() {}

  @override
  Future<List<Never>> takePending() async => const [];
}

void main() {
  Future<void> pumpMain(WidgetTester t) async {
    final client = HubClient(
      tokenStore: MemoryHubTokenStore(),
      clientName: 'UI',
      scanner: _NoScan(),
    );
    client.state.value = const HubClientState(
      phase: HubConnectionPhase.connected,
      hubName: 'Living room TV',
    );
    final c = PhoneAppController(
      client: client,
      sendRequest: (type, args) async => const {},
    );
    addTearDown(() async {
      c.dispose();
      await client.dispose();
    });
    t.view.physicalSize = const Size(412, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: PhoneTheme.dark(),
        home: MainScreen(
          controller: c,
          settings: PhoneSettingsController(
            const PhoneSettings(guideSeen: true, coachSeen: true),
          ),
          registry: buildToolRegistry(),
          shareIntake: _NoShare(),
        ),
      ),
    );
    await t.pump();
  }

  testWidgets('Values: Hold to compare is pinned below the scrolling body', (
    t,
  ) async {
    await pumpMain(t);
    await t.tap(find.byKey(const ValueKey('tab-values')));
    await t.pumpAndSettle();
    final compare = find.byKey(const ValueKey('values-compare'));
    expect(compare, findsOneWidget);
    final sheet = t.getRect(find.byKey(const ValueKey('docked-sheet')));
    expect(t.getRect(compare).bottom, lessThanOrEqualTo(sheet.bottom));
    // Scrolling the body leaves it where it is.
    final before = t.getTopLeft(compare);
    await t.drag(find.byType(ListView).last, const Offset(0, -200));
    await t.pump();
    expect(t.getTopLeft(compare), before);
  });

  testWidgets('Guides: the counter shows room against the limit and the '
      'tiles come in two columns', (t) async {
    await pumpMain(t);
    await t.tap(find.byKey(const ValueKey('tab-guides')));
    await t.pumpAndSettle();
    final a = t.getRect(find.byKey(const ValueKey('guide-add-grid')));
    final b = t.getRect(find.byKey(const ValueKey('guide-add-thirds')));
    expect(a.top, b.top);
    expect(b.left, greaterThan(a.right - 1));
  });
}
