import 'dart:async';

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/images/share_intake.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/phone/scene/scene_preview.dart';
import 'package:drawing_aid_tool/phone/screens/connect_screen.dart';
import 'package:drawing_aid_tool/phone/screens/main_screen.dart';
import 'package:drawing_aid_tool/phone/settings/phone_settings.dart';
import 'package:drawing_aid_tool/phone/theme/phone_theme.dart';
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

HubClient _client(HubClientState state, {DateTime Function()? now}) {
  final c = HubClient(
    tokenStore: MemoryHubTokenStore(),
    clientName: 'UI',
    scanner: _NoScan(),
    now: now,
  );
  c.state.value = state;
  return c;
}

void main() {
  Future<HubClient> pumpMain(
    WidgetTester t,
    HubConnectionPhase phase, {
    DateTime Function()? now,
  }) async {
    t.view.physicalSize = const Size(412, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final client = _client(
      HubClientState(
        phase: phase,
        hubName: 'Living room TV',
        knownPairing: true,
      ),
      now: now,
    );
    final controller = PhoneAppController(client: client);
    addTearDown(() async {
      controller.dispose();
      await client.dispose();
    });
    await t.pumpWidget(
      MaterialApp(
        theme: PhoneTheme.dark(),
        home: MainScreen(
          controller: controller,
          settings: PhoneSettingsController(
            const PhoneSettings(guideSeen: true, coachSeen: true),
          ),
          shareIntake: _NoShare(),
        ),
      ),
    );
    await t.pump();
    return client;
  }

  group('connection states', () {
    testWidgets('connected: TV icon, no state panel', (t) async {
      await pumpMain(t, HubConnectionPhase.connected);
      expect(find.byKey(const ValueKey('connection-state')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('status-chip')),
          matching: find.byIcon(Icons.tv),
        ),
        findsOneWidget,
      );
      expect(find.text('Connected'), findsOneWidget);
    });

    testWidgets('reconnecting is quiet: a spinner, no banner, nothing moves', (
      t,
    ) async {
      await pumpMain(t, HubConnectionPhase.reconnecting);
      expect(find.byKey(const ValueKey('connection-state')), findsNothing);
      expect(find.text('Reconnecting to Living room TV...'), findsNothing);
      // The status icon spins, and the controls are off.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('status-chip')),
          matching: find.byType(RotationTransition),
        ),
        findsWidgets,
      );
      expect(
        t
            .widget<LabeledIconButton>(find.byKey(const ValueKey('mirror-h')))
            .onPressed,
        isNull,
      );
    });

    testWidgets('after the delay the banner overlays and nothing shifts', (
      t,
    ) async {
      await pumpMain(t, HubConnectionPhase.reconnecting);
      final preview = t.getRect(find.byType(ScenePreview));
      final bar = t.getRect(find.byKey(const ValueKey('status-chip')));
      await t.pump(const Duration(seconds: 7));
      expect(find.byKey(const ValueKey('connection-state')), findsNothing);
      await t.pump(const Duration(seconds: 2));
      expect(find.text('Reconnecting to Living room TV...'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
      expect(t.getRect(find.byType(ScenePreview)), preview);
      expect(t.getRect(find.byKey(const ValueKey('status-chip'))), bar);
    });

    testWidgets('connected again before the delay: no banner ever shows', (
      t,
    ) async {
      final client = await pumpMain(t, HubConnectionPhase.reconnecting);
      await t.pump(const Duration(seconds: 3));
      client.state.value = client.state.value.copyWith(
        phase: HubConnectionPhase.connected,
      );
      await t.pump(const Duration(seconds: 10));
      expect(find.byKey(const ValueKey('connection-state')), findsNothing);
    });

    testWidgets('after more than two minutes away, a short note says so', (
      t,
    ) async {
      var now = DateTime(2026, 12, 2, 9);
      final client = await pumpMain(
        t,
        HubConnectionPhase.connected,
        now: () => now,
      );
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      now = now.add(const Duration(minutes: 3));
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump();
      // The link did not survive: it reconnects, and the note follows.
      client.state.value = client.state.value.copyWith(
        phase: HubConnectionPhase.reconnecting,
      );
      await t.pump();
      client.state.value = client.state.value.copyWith(
        phase: HubConnectionPhase.connected,
      );
      await t.pump();
      expect(find.text('Reconnected'), findsOneWidget);
    });

    testWidgets('a short absence leaves no note', (t) async {
      var now = DateTime(2026, 12, 2, 9);
      final client = await pumpMain(
        t,
        HubConnectionPhase.connected,
        now: () => now,
      );
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      now = now.add(const Duration(seconds: 30));
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      client.state.value = client.state.value.copyWith(
        phase: HubConnectionPhase.reconnecting,
      );
      await t.pump();
      client.state.value = client.state.value.copyWith(
        phase: HubConnectionPhase.connected,
      );
      await t.pump();
      expect(find.text('Reconnected'), findsNothing);
    });

    testWidgets('offline: wifi-off icon, copy and both actions', (t) async {
      await pumpMain(t, HubConnectionPhase.offline);
      expect(find.text('TV not found'), findsOneWidget);
      expect(find.byIcon(Icons.wifi_off), findsWidgets);
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text('Scan QR code'), findsOneWidget);
      expect(find.byKey(const ValueKey('preview-unavailable')), findsNothing);
    });

    testWidgets('the card can be hidden; it returns when the state changes', (
      t,
    ) async {
      final client = await pumpMain(t, HubConnectionPhase.offline);
      expect(find.byKey(const ValueKey('connection-state')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('connection-dismiss')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('connection-state')), findsNothing);
      // The status pill still says so, and a repeat of the same state keeps
      // the card closed.
      expect(find.byKey(const ValueKey('status-state')), findsOneWidget);
      await t.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('connection-state')), findsNothing);
      // A different state brings it back.
      client.state.value = client.state.value.copyWith(
        phase: HubConnectionPhase.appNotOpen,
      );
      await t.pump();
      expect(find.byKey(const ValueKey('connection-state')), findsOneWidget);
      // Connecting clears the memory: offline later shows it again.
      client.state.value = client.state.value.copyWith(
        phase: HubConnectionPhase.connected,
      );
      await t.pump();
      client.state.value = client.state.value.copyWith(
        phase: HubConnectionPhase.offline,
      );
      await t.pump();
      expect(find.byKey(const ValueKey('connection-state')), findsOneWidget);
    });

    testWidgets('app closed: neutral grey, own copy, preview unavailable', (
      t,
    ) async {
      await pumpMain(t, HubConnectionPhase.appNotOpen);
      expect(find.textContaining("isn't open on the TV"), findsOneWidget);
      expect(find.byIcon(Icons.tv_off), findsWidgets);
      expect(find.text('Preview unavailable'), findsOneWidget);
      expect(find.text('Tap to retry'), findsOneWidget);
      final icon = t.widget<Icon>(
        find
            .descendant(
              of: find.byKey(const ValueKey('connection-state')),
              matching: find.byIcon(Icons.tv_off),
            )
            .first,
      );
      expect(icon.color, Neutral.i600);
    });

    testWidgets('each state has its own colour', (t) async {
      await pumpMain(t, HubConnectionPhase.connected);
      final ctx = t.element(find.byKey(const ValueKey('status-chip')));
      final colors = {
        for (final p in [
          HubConnectionPhase.connected,
          HubConnectionPhase.reconnecting,
          HubConnectionPhase.offline,
          HubConnectionPhase.appNotOpen,
        ])
          p: ConnectionIcon.colorOf(ctx, p),
      };
      expect(colors.values.toSet().length, 4);
    });
  });

  group('connect screen', () {
    Future<void> pumpConnect(WidgetTester t) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('drawing_aid_tool/multicast'),
            (_) async => null,
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('drawing_aid_tool/multicast'),
              null,
            ),
      );
      final client = _client(const HubClientState());
      addTearDown(client.dispose);
      await t.pumpWidget(
        MaterialApp(
          theme: PhoneTheme.dark(),
          home: ConnectScreen(client: client, scanner: _NoScan()),
        ),
      );
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('QR is the biggest control; empty list explains itself', (
      t,
    ) async {
      await pumpConnect(t);
      final qr = t.getSize(find.text('Scan QR code on the TV').first);
      expect(find.text('Scan QR code on the TV'), findsOneWidget);
      expect(qr.width, greaterThan(100));
      final button = find.ancestor(
        of: find.text('Scan QR code on the TV'),
        matching: find.byType(FilledButton),
      );
      expect(t.getSize(button).height, 72);
      expect(find.text('No TVs found'), findsOneWidget);
      expect(find.textContaining('same Wi-Fi'), findsOneWidget);
      expect(find.byKey(const ValueKey('search-again')), findsOneWidget);
    });

    testWidgets('Type the address opens from the foot with the fields', (
      t,
    ) async {
      await pumpConnect(t);
      await t.tap(find.byKey(const ValueKey('type-address')));
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.byKey(const ValueKey('manual-host')), findsOneWidget);
      expect(find.byKey(const ValueKey('manual-port')), findsOneWidget);
      expect(find.text('Connect with PIN'), findsOneWidget);
    });
  });

  group('PIN dialog', () {
    testWidgets('four cells, active one rimmed; Pair enables at four digits', (
      t,
    ) async {
      final client = _client(
        const HubClientState(phase: HubConnectionPhase.awaitingPin),
      );
      addTearDown(client.dispose);
      await t.pumpWidget(
        MaterialApp(
          theme: PhoneTheme.dark(),
          home: Scaffold(body: PinPromptDialog(client: client)),
        ),
      );
      await t.pump();
      for (var i = 0; i < 4; i++) {
        expect(find.byKey(ValueKey('pin-cell-$i')), findsOneWidget);
      }
      FilledButton pair() => t.widget<FilledButton>(find.byType(FilledButton));
      expect(pair().onPressed, isNull);
      await t.enterText(find.byKey(const ValueKey('pin-field')), '48');
      await t.pump();
      expect(find.text('4'), findsOneWidget);
      expect(find.text('8'), findsOneWidget);
      expect(find.text('-'), findsNWidgets(2));
      BoxDecoration deco(int i) =>
          t.widget<Container>(find.byKey(ValueKey('pin-cell-$i'))).decoration!
              as BoxDecoration;
      expect((deco(2).border! as Border).top.color, kFocus);
      expect((deco(0).border! as Border).top.color, isNot(kFocus));
      expect(pair().onPressed, isNull);
      await t.enterText(find.byKey(const ValueKey('pin-field')), '4827');
      await t.pump();
      expect(pair().onPressed, isNotNull);
    });
  });
}
