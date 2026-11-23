import 'dart:async';

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/images/share_intake.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/phone/screens/connect_screen.dart';
import 'package:drawing_aid_tool/phone/screens/main_screen.dart';
import 'package:drawing_aid_tool/phone/screens/phone_settings_sheet.dart';
import 'package:drawing_aid_tool/phone/settings/phone_settings.dart';
import 'package:drawing_aid_tool/phone/theme/phone_theme.dart';
import 'package:drawing_aid_tool/phone/tools/register_tools.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  HubClient client(HubConnectionPhase phase) {
    final c = HubClient(
      tokenStore: MemoryHubTokenStore(),
      clientName: 'UI',
      scanner: _NoScan(),
    );
    c.state.value = HubClientState(
      phase: phase,
      hubName: 'Living room TV',
      knownPairing: true,
    );
    return c;
  }

  Widget app(Widget home, {double scale = 2.0, bool reduceMotion = false}) =>
      MaterialApp(
        theme: PhoneTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: reduceMotion,
          ),
          child: child!,
        ),
        home: home,
      );

  void phone(WidgetTester t) {
    t.view.physicalSize = const Size(412, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('drawing_aid_tool/multicast'),
          (_) async => null,
        );
  }

  PhoneAppController controller(HubClient c) {
    final p = PhoneAppController(
      client: c,
      sendRequest: (type, args) async => const {},
    );
    addTearDown(() async {
      p.dispose();
      await c.dispose();
    });
    return p;
  }

  for (final phase in [
    HubConnectionPhase.connected,
    HubConnectionPhase.offline,
    HubConnectionPhase.appNotOpen,
    HubConnectionPhase.reconnecting,
  ]) {
    testWidgets('main screen at 200% text does not overflow ($phase)', (
      t,
    ) async {
      phone(t);
      final c = controller(client(phase));
      await t.pumpWidget(
        app(
          MainScreen(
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
      for (final tab in ['image', 'frame', 'guides', 'values', 'timer']) {
        await t.tap(find.byKey(ValueKey('tab-$tab')));
        await t.pump(const Duration(milliseconds: 300));
        expect(t.takeException(), isNull, reason: '$tab at 200%');
      }
    });
  }

  testWidgets('settings at 200% text does not overflow', (t) async {
    phone(t);
    final c = controller(client(HubConnectionPhase.connected));
    await t.pumpWidget(
      app(
        Scaffold(
          body: PhoneSettingsSheet(
            controller: c,
            settings: PhoneSettingsController(),
            onClose: () {},
          ),
        ),
      ),
    );
    await t.pump();
    expect(t.takeException(), isNull);
  });

  testWidgets('connect screen and PIN dialog at 200% do not overflow', (
    t,
  ) async {
    phone(t);
    final h = client(HubConnectionPhase.awaitingPin);
    addTearDown(h.dispose);
    await t.pumpWidget(app(ConnectScreen(client: h, scanner: _NoScan())));
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(t.takeException(), isNull);
    await t.pumpWidget(app(Scaffold(body: PinPromptDialog(client: h))));
    await t.pump();
    expect(t.takeException(), isNull);
  });

  testWidgets('with reduce motion the sheet appears without animating', (
    t,
  ) async {
    phone(t);
    final c = controller(client(HubConnectionPhase.connected));
    await t.pumpWidget(
      app(
        MainScreen(
          controller: c,
          settings: PhoneSettingsController(
            const PhoneSettings(guideSeen: true, coachSeen: true),
          ),
          registry: buildToolRegistry(),
          shareIntake: _NoShare(),
        ),
        scale: 1,
        reduceMotion: true,
      ),
    );
    await t.pump();
    await t.tap(find.byKey(const ValueKey('tab-frame')));
    await t.pump();
    final h = t.getSize(find.byKey(const ValueKey('docked-sheet'))).height;
    expect(h, closeTo(900 * 0.5, 2));
  });

  testWidgets('every toolbar tab and top bar button has a label', (t) async {
    phone(t);
    final c = controller(client(HubConnectionPhase.connected));
    final handle = t.ensureSemantics();
    await t.pumpWidget(
      app(
        MainScreen(
          controller: c,
          settings: PhoneSettingsController(
            const PhoneSettings(guideSeen: true, coachSeen: true),
          ),
          registry: buildToolRegistry(),
          shareIntake: _NoShare(),
        ),
        scale: 1,
      ),
    );
    await t.pump();
    for (final label in [
      'Image',
      'Frame',
      'Guides',
      'Values',
      'Timer',
      'Undo',
      'Redo',
      'Lock',
      'Settings',
      'Living room TV',
    ]) {
      expect(
        find.bySemanticsLabel(RegExp('^$label')),
        findsWidgets,
        reason: label,
      );
    }
    handle.dispose();
  });
}
