import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/main_phone.dart' as phone;
import 'package:drawing_aid_tool/phone/images/share_intake.dart';
import 'package:drawing_aid_tool/phone/images/uploader.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/phone/screens/main_screen.dart';
import 'package:drawing_aid_tool/phone/screens/phone_settings_sheet.dart';
import 'package:drawing_aid_tool/phone/settings/phone_settings.dart';
import 'package:drawing_aid_tool/phone/theme/phone_theme.dart';
import 'package:drawing_aid_tool/phone/tools/tool_panel_registry.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_phone_harness.dart';
import 'support/portrait.dart';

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
  Future<List<UploadSource>> takePending() async => [];
}

const _me = DeviceInfo(
  id: 'me',
  name: 'My phone',
  role: DeviceRole.owner,
  online: true,
);

Future<void> scrollTo(WidgetTester t, Finder f) async {
  await t.scrollUntilVisible(
    f,
    200,
    scrollable: find
        .descendant(
          of: find.byType(PhoneSettingsSheet),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await t.ensureVisible(f);
  await t.pump();
}

void tall(WidgetTester t) {
  t.view.physicalSize = const Size(800, 1600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

void main() {
  startInPortrait();
  setUpAll(() => HttpOverrides.global = null);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('PhoneSettings', () {
    test('defaults, round trip and persistence across a restart', () async {
      final c = await PhoneSettingsController.load(
        locale: const Locale('en', 'GB'),
      );
      expect(c.value.units, LengthUnits.cm);
      expect(c.value.paperSize, PaperSize.a4);
      expect(c.value.haptics, isTrue);
      expect(c.value.keepScreenOn, isFalse);
      c.update(
        (s) => s.copyWith(
          leftHanded: true,
          englishOnly: true,
          haptics: false,
          keepScreenOn: true,
          previewQuality: PreviewQuality.dataSaver,
          units: LengthUnits.inch,
          paperSize: PaperSize.letter,
          paperLandscape: true,
        ),
      );
      final again = await PhoneSettingsController.load();
      expect(again.value, c.value);
      expect(again.value.previewMaxEdge, 640);
    });

    test('units default from the locale', () async {
      expect(unitsForLocale(const Locale('en', 'US')), LengthUnits.inch);
      expect(unitsForLocale(const Locale('sv', 'SE')), LengthUnits.cm);
      final c = await PhoneSettingsController.load(
        locale: const Locale('en', 'US'),
      );
      expect(c.value.units, LengthUnits.inch);
    });

    test('tolerant JSON: garbage falls back to defaults', () {
      final s = PhoneSettings.fromJson({
        'theme': 'neon',
        'leftHanded': 'yes',
        'paperSize': 7,
        'unknown': 1,
        'haptics': false,
      }, units: LengthUnits.cm);
      expect(s.leftHanded, isFalse);
      expect(s.paperSize, PaperSize.a4);
      expect(s.haptics, isFalse);
      expect(
        PhoneSettings.fromJson('nope', units: LengthUnits.inch).units,
        LengthUnits.inch,
      );
    });

    test('a broken stored string gives defaults', () async {
      SharedPreferences.setMockInitialValues({
        PhoneSettingsController.prefsKey: '{not json',
      });
      final c = await PhoneSettingsController.load();
      expect(
        c.value,
        PhoneSettings.fromJson(
          null,
          units: unitsForLocale(PlatformDispatcher.instance.locale),
        ),
      );
    });
  });

  group('MainScreen', () {
    late List<Map<String, Object?>> requests;
    var failing = false;

    PhoneAppController controllerFor(
      WidgetTester t, {
      HubClientState? state,
      MemoryHubTokenStore? store,
      DateTime Function()? now,
    }) {
      requests = [];
      final client = HubClient(
        tokenStore: store ?? MemoryHubTokenStore(),
        clientName: 'UI',
        scanner: _NoScan(),
      );
      client.state.value =
          state ??
          const HubClientState(
            phase: HubConnectionPhase.connected,
            hubId: 'h1',
            hubName: 'Living room TV',
            knownPairing: true,
            device: _me,
          );
      final c = PhoneAppController(
        client: client,
        now: now,
        sendRequest: (type, args) async {
          requests.add({'t': type, ...args});
          if (failing) throw const HubError(HubErrorCode.invalid, 'nope');
          return {};
        },
      );
      c.devices = const [
        _me,
        DeviceInfo(
          id: 'anna',
          name: 'Anna',
          role: DeviceRole.controller,
          online: true,
        ),
      ];
      c.scene = const Scene(imageId: 'img_1', rev: 3);
      addTearDown(() async {
        c.dispose();
        await client.dispose();
      });
      return c;
    }

    Future<void> pump(
      WidgetTester t,
      PhoneAppController c, {
      PhoneSettingsController? settings,
      ToolPanelRegistry? registry,
    }) async {
      await t.pumpWidget(
        MaterialApp(
          theme: PhoneTheme.dark(),
          home: MainScreen(
            controller: c,
            settings: settings,
            registry: registry,
            shareIntake: _NoShare(),
          ),
        ),
      );
      await t.pump();
    }

    testWidgets('layout: status, tabs, quick actions, 48 dp labelled targets', (
      t,
    ) async {
      final c = controllerFor(t);
      await pump(t, c);
      expect(find.text('Living room TV'), findsOneWidget);
      expect(find.text('Connected'), findsOneWidget);
      expect(find.byKey(const ValueKey('scene-preview')), findsOneWidget);
      for (final tab in ['image', 'frame', 'guides', 'values', 'timer']) {
        expect(find.byKey(ValueKey('tab-$tab')), findsOneWidget);
      }
      for (final label in [
        'Undo',
        'Redo',
        'Lock',
        'Settings',
        'Mirror',
        'Fit',
        'Image',
        'Frame',
        'Guides',
        'Values',
        'Timer',
      ]) {
        expect(find.text(label), findsWidgets, reason: label);
      }
      for (final key in [
        'undo',
        'redo',
        'lock',
        'settings',
        'mirror-h',
        'fit',
        'tab-image',
        'tab-frame',
        'tab-guides',
        'tab-values',
        'tab-timer',
        'status-chip',
      ]) {
        final size = t.getSize(find.byKey(ValueKey(key)));
        expect(size.height, greaterThanOrEqualTo(48), reason: key);
        expect(size.width, greaterThanOrEqualTo(48), reason: key);
      }
      // Every control is reachable by a screen reader.
      final handle = t.ensureSemantics();
      for (final label in ['Undo', 'Redo', 'Lock', 'Settings', 'Mirror']) {
        expect(find.bySemanticsLabel(RegExp('^$label')), findsWidgets);
      }
      handle.dispose();
    });

    testWidgets(
      'undo and redo are visible and disabled while history is empty',
      (t) async {
        final c = controllerFor(t);
        await pump(t, c);
        expect(
          t
              .widget<InkWell>(
                find.descendant(
                  of: find.byKey(const ValueKey('undo')),
                  matching: find.byType(InkWell),
                ),
              )
              .onTap,
          isNull,
        );
        expect(
          t
              .widget<InkWell>(
                find.descendant(
                  of: find.byKey(const ValueKey('redo')),
                  matching: find.byType(InkWell),
                ),
              )
              .onTap,
          isNull,
        );
      },
    );

    testWidgets('a tab with nothing registered says so', (t) async {
      final c = controllerFor(t);
      await pump(t, c, registry: ToolPanelRegistry());
      await t.tap(find.byKey(const ValueKey('tab-timer')));
      await t.pumpAndSettle();
      expect(find.text('This tool arrives in a later update'), findsOneWidget);
      expect(find.byKey(const ValueKey('panel-reset')), findsNothing);
    });

    testWidgets('the registry opens a registered panel with a Reset action', (
      t,
    ) async {
      final c = controllerFor(t);
      var resets = 0;
      final registry = ToolPanelRegistry()
        ..register(
          ToolPanel(
            tab: ToolTab.guides,
            title: 'Guides test',
            builder: (context, tools) => const Text('guide body'),
            onReset: (tools) => resets++,
          ),
        );
      await pump(t, c, registry: registry);
      await t.tap(find.byKey(const ValueKey('tab-guides')));
      await t.pumpAndSettle();
      expect(find.text('Guides test'), findsOneWidget);
      expect(find.text('guide body'), findsOneWidget);
      // Docked sheet at half height, with no scrim over the preview.
      final sheet = t.getSize(find.byKey(const ValueKey('docked-sheet')));
      expect(
        sheet.height,
        closeTo(t.view.physicalSize.height / t.view.devicePixelRatio * 0.5, 60),
      );
      await t.tap(find.byKey(const ValueKey('panel-reset')));
      await t.pump();
      expect(resets, 1);
      expect(registry.panelFor(ToolTab.frame), isNull);
    });

    testWidgets('Frame panel: rotate, mirror, fit and reset reach the TV', (
      t,
    ) async {
      final c = controllerFor(t);
      c.view.value = const ViewState(scale: 2, rot: 0);
      await pump(t, c);
      await t.tap(find.byKey(const ValueKey('tab-frame')));
      await t.pumpAndSettle();
      Future<void> press(String key) async {
        // The grouped panel scrolls inside the half-height sheet.
        await t.ensureVisible(find.byKey(ValueKey(key)));
        await t.pump();
        await t.tap(find.byKey(ValueKey(key)));
        await t.pump();
      }

      await press('frame-rotate-right');
      expect((requests.last['v'] as Map)['rot'], 90);
      await press('frame-rotate-left');
      await press('frame-rotate-left');
      expect((requests.last['v'] as Map)['rot'], 270);
      await press('frame-mirror-h');
      expect((requests.last['v'] as Map)['flipH'], isTrue);
      await press('frame-mirror-v');
      expect((requests.last['v'] as Map)['flipV'], isTrue);
      await press('frame-fit');
      final fit = requests.last['v'] as Map;
      expect(fit['scale'], 1);
      expect(fit['flipH'], isTrue);
      await t.tap(find.byKey(const ValueKey('panel-reset')));
      await t.pump();
      expect(requests.last['t'], 'view.reset');
      await press('frame-reset');
      expect(requests.last['t'], 'view.reset');
    });

    testWidgets('Frame panel actions are disabled offline', (t) async {
      final c = controllerFor(
        t,
        state: const HubClientState(
          phase: HubConnectionPhase.offline,
          hubName: 'TV',
          knownPairing: true,
        ),
      );
      await pump(t, c);
      await t.tap(find.byKey(const ValueKey('tab-frame')));
      await t.pumpAndSettle();
      expect(
        t
            .widget<ButtonStyleButton>(
              find.byKey(const ValueKey('frame-rotate-right')),
            )
            .onPressed,
        isNull,
      );
      expect(
        t
            .widget<TextButton>(find.byKey(const ValueKey('panel-reset')))
            .onPressed,
        isNull,
      );
    });

    testWidgets('chip shows the active mirror, x clears it', (t) async {
      final c = controllerFor(t);
      c.view.value = const ViewState(flipH: true);
      await pump(t, c);
      expect(find.byKey(const ValueKey('chip-mirror-h')), findsOneWidget);
      expect(find.text('Mirror'), findsWidgets);
      await t.tap(find.byKey(const ValueKey('chip-mirror-h')));
      await t.pump();
      expect((requests.last['v'] as Map)['flipH'], isFalse);
      expect(find.byKey(const ValueKey('chip-mirror-h')), findsNothing);
    });

    testWidgets('lock mode hides the preview; Next steps; unlock needs a '
        'long press', (t) async {
      final c = controllerFor(t);
      await pump(t, c);
      await t.tap(find.byKey(const ValueKey('lock')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('scene-preview')), findsNothing);
      for (final label in [
        'Previous image',
        'Next image',
        'Mirror',
        'Fit',
        'Pause timer',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      expect(
        t
            .widget<ButtonStyleButton>(find.byKey(const ValueKey('lock-pause')))
            .onPressed,
        isNull,
      );
      await t.tap(find.byKey(const ValueKey('lock-next')));
      await t.pump();
      expect(requests.last, {'t': 'scene.step', 'delta': 1});
      await t.tap(find.byKey(const ValueKey('lock-prev')));
      await t.pump();
      expect(requests.last, {'t': 'scene.step', 'delta': -1});
      await t.tap(find.byKey(const ValueKey('lock-mirror')));
      await t.pump();
      expect(requests.last['t'], 'view.set');

      await t.tap(find.byKey(const ValueKey('lock-unlock')));
      await t.pump();
      expect(find.byKey(const ValueKey('scene-preview')), findsNothing);
      await t.longPress(find.byKey(const ValueKey('lock-unlock')));
      await t.drag(
        find.byKey(const ValueKey('lock-unlock')),
        const Offset(60, 0),
      );
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('scene-preview')), findsNothing);
      await t.drag(
        find.byKey(const ValueKey('lock-unlock')),
        const Offset(900, 0),
      );
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('scene-preview')), findsOneWidget);
    });

    testWidgets('offline: greyed preview, disabled controls, banner', (
      t,
    ) async {
      final c = controllerFor(
        t,
        state: const HubClientState(
          phase: HubConnectionPhase.offline,
          hubName: 'Living room TV',
          knownPairing: true,
        ),
      );
      await pump(t, c);
      expect(find.text('TV not found'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text('Scan QR code'), findsOneWidget);
      final opacity = t.widget<Opacity>(
        find.ancestor(
          of: find.byKey(const ValueKey('scene-preview')),
          matching: find.byType(Opacity),
        ),
      );
      expect(opacity.opacity, lessThan(1));
      for (final key in ['mirror-h', 'fit', 'lock']) {
        final w = find.byKey(ValueKey(key));
        final onTap = key == 'lock'
            ? t
                  .widget<InkWell>(
                    find.descendant(of: w, matching: find.byType(InkWell)),
                  )
                  .onTap
            : t.widget<LabeledIconButton>(w).onPressed;
        expect(onTap, isNull, reason: key);
      }
    });

    testWidgets('left-handed mirrors the top bar and quick actions', (t) async {
      final c = controllerFor(t);
      final settings = PhoneSettingsController();
      await pump(t, c, settings: settings);
      final screen = t.getSize(find.byType(MainScreen)).width;
      double x(String key) => t.getCenter(find.byKey(ValueKey(key))).dx;
      expect(x('settings'), greaterThan(screen / 2));
      expect(x('mirror-h'), greaterThan(screen / 2));
      expect(x('undo'), lessThan(x('settings')));
      settings.update((s) => s.copyWith(leftHanded: true));
      await t.pump();
      expect(x('settings'), lessThan(screen / 2));
      expect(x('mirror-h'), lessThan(screen / 2));
      expect(x('undo'), greaterThan(x('settings')));
    });

    testWidgets('toast names the other phone, once per 5 s per phone', (
      t,
    ) async {
      var now = DateTime(2026, 11, 21, 12);
      final c = controllerFor(t, now: () => now);
      await pump(t, c);
      Map<String, dynamic> changed(String by) => {
        't': 'event',
        'module': 'scene',
        'kind': 'view.changed',
        'data': {'v': const ViewState(scale: 2).toJson(), 'by': by, 'rev': 9},
      };
      final seen = <String>[];
      final sub = c.toasts.listen(seen.add);
      addTearDown(sub.cancel);

      c.debugHandleEvent(changed('anna'));
      await t.pump();
      expect(find.text("Anna's phone changed the view"), findsOneWidget);
      c.debugHandleEvent(changed('anna'));
      now = now.add(const Duration(seconds: 4));
      c.debugHandleEvent(changed('anna'));
      expect(seen.length, 1);
      now = now.add(const Duration(seconds: 2));
      await t.pump();
      c.debugHandleEvent({
        't': 'event',
        'module': 'scene',
        'kind': 'scene.image',
        'data': {
          'imageId': 'img_2',
          'v': ViewState.fit.toJson(),
          'rev': 10,
          'by': 'anna',
        },
      });
      await t.pump();
      expect(seen, [
        "Anna's phone changed the view",
        "Anna's phone changed the image",
      ]);
      // Own changes and unknown phones are silent.
      now = now.add(const Duration(seconds: 20));
      c.debugHandleEvent(changed('me'));
      c.debugHandleEvent(changed('ghost'));
      await t.pump();
      expect(seen.length, 2);
      await t.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('lock mode: a failed step shows a snackbar', (t) async {
      final c = controllerFor(t);
      await pump(t, c);
      await t.tap(find.byKey(const ValueKey('lock')));
      await t.pumpAndSettle();
      failing = true;
      await t.tap(find.byKey(const ValueKey('lock-next')));
      await t.pump();
      await t.pump();
      expect(find.text('Could not reach the TV, try again'), findsOneWidget);
      await t.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('a panel reset that throws shows feedback', (t) async {
      final c = controllerFor(t);
      final registry = ToolPanelRegistry()
        ..register(
          ToolPanel(
            tab: ToolTab.guides,
            title: 'Guides test',
            builder: (context, tools) => const Text('body'),
            onReset: (tools) => throw StateError('boom'),
          ),
        );
      await pump(t, c, registry: registry);
      await t.tap(find.byKey(const ValueKey('tab-guides')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('panel-reset')));
      await t.pump();
      await t.pump();
      expect(find.text("Couldn't reset. Try again."), findsOneWidget);
      await t.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('phone name: limited to 40 characters, control characters '
        'rejected', (t) async {
      tall(t);
      final c = controllerFor(t);
      await pump(t, c, settings: PhoneSettingsController());
      await t.tap(find.byKey(const ValueKey('settings')));
      await t.pumpAndSettle();
      final field = find.byKey(const ValueKey('phone-name-field'));
      await scrollTo(t, field);
      await t.enterText(field, 'x' * 60);
      final text = t.widget<TextField>(field).controller!.text;
      expect(text.length, 40);
      await t.enterText(field, 'a\tb');
      await t.tap(find.byKey(const ValueKey('phone-name-save')));
      await t.pump();
      expect(find.textContaining('plain characters'), findsOneWidget);
      expect(requests.where((r) => r['t'] == 'device.rename'), isEmpty);
    });

    testWidgets('settings sheet: toggles persist and rename rejects empty', (
      t,
    ) async {
      tall(t);
      final c = controllerFor(t);
      final settings = PhoneSettingsController();
      await pump(t, c, settings: settings);
      await t.tap(find.byKey(const ValueKey('settings')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('setting-haptics')));
      await t.tap(find.byKey(const ValueKey('setting-keep-awake')));
      await scrollTo(t, find.text('Data saver'));
      await t.tap(find.text('Data saver'));
      await scrollTo(t, find.byKey(const ValueKey('setting-upload-info')));
      expect(find.textContaining('4096 px'), findsOneWidget);
      await t.pump();
      expect(settings.value.haptics, isFalse);
      expect(settings.value.keepScreenOn, isTrue);
      expect(settings.value.dataSaver, isTrue);

      final field = find.byKey(const ValueKey('phone-name-field'));
      await scrollTo(t, field);
      await t.enterText(field, '   ');
      await t.tap(find.byKey(const ValueKey('phone-name-save')));
      await t.pump();
      expect(find.text('Enter a name'), findsOneWidget);
      expect(requests.where((r) => r['t'] == 'device.rename'), isEmpty);
    });
  });

  group('PhoneApp', () {
    SavedHubPairing pairing(
      String id,
      String name, {
      String host = '10.0.0.5',
    }) => SavedHubPairing(
      hubId: id,
      token: 'tok_$id',
      lastHost: host,
      lastPort: 8771,
      hubName: name,
    );

    Future<HubClient> pumpApp(
      WidgetTester t,
      PhoneSettingsController settings, {
      MemoryHubTokenStore? store,
      Future<void> Function(bool)? wakelock,
    }) async {
      final client = HubClient(
        tokenStore: store ?? MemoryHubTokenStore(),
        clientName: 'UI',
        scanner: _NoScan(),
      );
      await t.pumpWidget(
        phone.PhoneApp(
          client: client,
          scanner: _NoScan(),
          settings: settings,
          shareIntake: _NoShare(),
          wakelock: wakelock,
        ),
      );
      await t.pump();
      client.state.value = const HubClientState(
        phase: HubConnectionPhase.connected,
        hubId: 'h1',
        hubName: 'Living room TV',
        knownPairing: true,
        device: _me,
      );
      await t.pump();
      await client.tokenStore.savePairing(
        pairing('h1', 'Living room TV', host: ''),
      );
      addTearDown(client.dispose);
      return client;
    }

    Future<void> done(WidgetTester t, HubClient c) async {
      await t.pumpWidget(const SizedBox());
      await c.disconnect();
    }

    testWidgets('first run: guide, then the coach mark once; neither returns '
        'after a restart', (t) async {
      var settings = await PhoneSettingsController.load();
      var client = await pumpApp(t, settings);
      expect(find.text('Your TV is the picture frame'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('guide-next')));
      await t.pump();
      expect(
        find.text('On the TV press Back, then Pair a phone.'),
        findsOneWidget,
      );
      await t.tap(find.byKey(const ValueKey('guide-next')));
      await t.pump();
      expect(find.text('Scan the QR code'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('guide-next')));
      await t.pump();
      expect(find.byKey(const ValueKey('tab-image')), findsOneWidget);
      expect(find.text('Pinch to zoom, the TV follows'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('coach-dismiss')));
      await t.pump();
      expect(find.byKey(const ValueKey('coach-mark')), findsNothing);

      // Restart.
      await t.pumpWidget(const SizedBox());
      await client.disconnect();
      settings = await PhoneSettingsController.load();
      expect(settings.value.guideSeen, isTrue);
      expect(settings.value.coachSeen, isTrue);
      client = await pumpApp(t, settings);
      expect(find.text('Your TV is the picture frame'), findsNothing);
      expect(find.byKey(const ValueKey('coach-mark')), findsNothing);
      expect(find.byKey(const ValueKey('tab-image')), findsOneWidget);
      await done(t, client);
    });

    testWidgets('wakelock: on when connected with the setting, off when the '
        'phase leaves, off when the setting goes, off on dispose', (t) async {
      final calls = <bool>[];
      final settings = PhoneSettingsController(
        const PhoneSettings(
          guideSeen: true,
          coachSeen: true,
          keepScreenOn: true,
        ),
      );
      final client = await pumpApp(
        t,
        settings,
        wakelock: (on) async => calls.add(on),
      );
      await t.pump();
      expect(calls, [true]);
      client.state.value = const HubClientState(
        phase: HubConnectionPhase.offline,
        hubId: 'h1',
        knownPairing: true,
      );
      await t.pump();
      expect(calls, [true, false]);
      client.state.value = const HubClientState(
        phase: HubConnectionPhase.connected,
        hubId: 'h1',
        knownPairing: true,
        device: _me,
      );
      await t.pump();
      expect(calls, [true, false, true]);
      settings.update((x) => x.copyWith(keepScreenOn: false));
      await t.pump();
      expect(calls, [true, false, true, false]);
      settings.update((x) => x.copyWith(keepScreenOn: true));
      await t.pump();
      expect(calls.last, isTrue);
      await t.pumpWidget(const SizedBox());
      expect(calls.last, isFalse);
      expect(calls.length, 6);
      await client.disconnect();
    });

    testWidgets('boot: a reconnect that changes nothing still clears the '
        'spinner', (t) async {
      final store = MemoryHubTokenStore();
      await store.savePairing(pairing('h1', 'TV'));
      final client = _StillClient(store);
      addTearDown(client.dispose);
      await t.pumpWidget(
        phone.PhoneApp(
          client: client,
          scanner: _NoScan(),
          settings: PhoneSettingsController(
            const PhoneSettings(guideSeen: true, coachSeen: true),
          ),
          shareIntake: _NoShare(),
        ),
      );
      await t.pump();
      await t.pump();
      expect(find.text('Scan QR code on the TV'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await client.disconnect();
    });

    testWidgets('the coach mark shows once, and not again after a restart', (
      t,
    ) async {
      var settings = await PhoneSettingsController.load();
      settings.markGuideSeen();
      var client = await pumpApp(t, settings);
      await t.pump();
      expect(find.byKey(const ValueKey('coach-mark')), findsOneWidget);
      expect(settings.value.coachSeen, isTrue); // No touch, no "Got it".
      await t.pumpWidget(const SizedBox());
      await client.disconnect();
      settings = await PhoneSettingsController.load();
      client = await pumpApp(t, settings);
      await t.pump();
      expect(find.byKey(const ValueKey('coach-mark')), findsNothing);
      await done(t, client);
    });

    testWidgets('skip is allowed at any step', (t) async {
      final settings = await PhoneSettingsController.load();
      final client = await pumpApp(t, settings);
      await t.tap(find.byKey(const ValueKey('guide-next')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('guide-skip')));
      await t.pump();
      expect(settings.value.guideSeen, isTrue);
      expect(find.byKey(const ValueKey('tab-image')), findsOneWidget);
      await done(t, client);
    });

    testWidgets('touching the preview also dismisses the coach mark', (
      t,
    ) async {
      final settings = PhoneSettingsController(
        const PhoneSettings(guideSeen: true),
      );
      final client = await pumpApp(t, settings);
      expect(find.byKey(const ValueKey('coach-mark')), findsOneWidget);
      final g = await t.startGesture(
        t.getTopLeft(find.byKey(const ValueKey('scene-preview'))) +
            const Offset(20, 120),
      );
      await g.up();
      await t.pump();
      expect(settings.value.coachSeen, isTrue);
      expect(find.byKey(const ValueKey('coach-mark')), findsNothing);
      await done(t, client);
    });

    testWidgets('Help replays the guide and the coach mark with it', (t) async {
      tall(t);
      final settings = PhoneSettingsController(
        const PhoneSettings(guideSeen: true, coachSeen: true),
      );
      final client = await pumpApp(t, settings);
      await t.tap(find.byKey(const ValueKey('settings')));
      await t.pumpAndSettle();
      final replay = find.byKey(const ValueKey('help-replay'));
      await scrollTo(t, replay);
      await t.tap(replay);
      await t.pumpAndSettle();
      expect(find.text('Your TV is the picture frame'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('guide-skip')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('coach-mark')), findsOneWidget);
      await done(t, client);
    });

    testWidgets('dark theme is applied app-wide, even on a light system', (
      t,
    ) async {
      var settings = await PhoneSettingsController.load();
      settings.update((s) => s.copyWith(guideSeen: true, coachSeen: true));
      var client = await pumpApp(t, settings);
      expect(
        t.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark,
      );
      expect(
        Theme.of(t.element(find.byKey(const ValueKey('tab-image')))).brightness,
        Brightness.dark,
      );
      await t.pumpWidget(const SizedBox());
      await client.disconnect();
      settings = await PhoneSettingsController.load();
      client = await pumpApp(t, settings);
      expect(
        Theme.of(t.element(find.byKey(const ValueKey('tab-image')))).brightness,
        Brightness.dark,
      );
      await done(t, client);
    });

    testWidgets('saved TVs: list, label, switch, forget, forget active', (
      t,
    ) async {
      tall(t);
      final store = MemoryHubTokenStore();
      final settings = PhoneSettingsController(
        const PhoneSettings(guideSeen: true, coachSeen: true),
      );
      final client = await pumpApp(t, settings, store: store);
      await store.savePairing(pairing('h2', 'Studio TV', host: ''));
      await store.savePairing(pairing('h1', 'Living room TV', host: ''));
      await store.setActive('h1');

      await t.tap(find.byKey(const ValueKey('settings')));
      await t.pumpAndSettle();
      final tvs = find.byKey(const ValueKey('tv-h2'));
      await scrollTo(t, tvs);
      expect(find.byKey(const ValueKey('tv-h1')), findsOneWidget);
      expect(find.byKey(const ValueKey('tv-h2')), findsOneWidget);
      expect(find.text('Active'), findsOneWidget);

      // Rename is a local label.
      await t.tap(find.byKey(const ValueKey('tv-rename-h2')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('tv-label-field')), 'Den');
      await t.tap(find.byKey(const ValueKey('tv-label-save')));
      await t.pumpAndSettle();
      expect(find.text('Den'), findsOneWidget);
      expect((await store.getPairing('h2'))!.label, 'Den');
      expect((await store.getPairing('h2'))!.hubName, 'Studio TV');

      // Forget the other TV after a confirm: its token is gone.
      await t.tap(find.byKey(const ValueKey('tv-forget-h2')));
      await t.pumpAndSettle();
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(await store.getPairing('h2'), isNotNull);
      await t.tap(find.byKey(const ValueKey('tv-forget-h2')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('tv-forget-confirm')));
      await t.pumpAndSettle();
      expect(await store.getPairing('h2'), isNull);
      expect(find.byKey(const ValueKey('tv-h2')), findsNothing);
      expect(client.state.value.phase, HubConnectionPhase.connected);

      // Forgetting the active TV returns to Connect.
      await t.tap(find.byKey(const ValueKey('tv-forget-h1')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('tv-forget-confirm')));
      await t.pump(const Duration(milliseconds: 500));
      expect(await store.getPairing('h1'), isNull);
      expect(client.state.value.phase, HubConnectionPhase.disconnected);
      expect(find.text('Scan QR code on the TV'), findsOneWidget);
      await done(t, client);
    });

    testWidgets('saved TVs: switching makes the other TV active', (t) async {
      tall(t);
      final store = MemoryHubTokenStore();
      final settings = PhoneSettingsController(
        const PhoneSettings(guideSeen: true, coachSeen: true),
      );
      final client = await pumpApp(t, settings, store: store);
      await store.savePairing(pairing('h2', 'Studio TV', host: ''));
      await store.savePairing(pairing('h1', 'Living room TV', host: ''));
      await store.setActive('h1');
      await t.tap(find.byKey(const ValueKey('settings')));
      await t.pumpAndSettle();
      final sw = find.byKey(const ValueKey('tv-switch-h2'));
      await scrollTo(t, sw);
      await t.tap(sw);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect((await store.getLastPairing())!.hubId, 'h2');
      expect(client.state.value.hubId, 'h2');
      await client.disconnect();
      await t.pump();
      await done(t, client);
    });

    testWidgets('Pair another TV opens Connect and keeps the pairings', (
      t,
    ) async {
      tall(t);
      final store = MemoryHubTokenStore();
      final settings = PhoneSettingsController(
        const PhoneSettings(guideSeen: true, coachSeen: true),
      );
      final client = await pumpApp(t, settings, store: store);
      await t.tap(find.byKey(const ValueKey('settings')));
      await t.pumpAndSettle();
      final pair = find.byKey(const ValueKey('pair-another-tv'));
      await scrollTo(t, pair);
      await t.tap(pair);
      await t.pumpAndSettle();
      expect(client.state.value.phase, HubConnectionPhase.disconnected);
      expect(find.text('Scan QR code on the TV'), findsOneWidget);
      expect(await store.getPairing('h1'), isNotNull);
      await done(t, client);
    });
  });

  group('token stores and switching', () {
    SavedHubPairing p(String id) => SavedHubPairing(
      hubId: id,
      token: 'tok$id',
      lastHost: '',
      lastPort: 1,
      hubName: id,
    );

    Future<void> forgetActive(HubTokenStore store) async {
      await store.savePairing(p('h1'));
      await store.savePairing(p('h2')); // Active.
      expect((await store.getLastPairing())!.hubId, 'h2');
      await store.removePairing('h2');
      expect((await store.getLastPairing())!.hubId, 'h1');
      await store.removePairing('h1');
      expect(await store.getLastPairing(), isNull);
    }

    test('forgetting the active TV falls back to a remaining one (memory)', () {
      return forgetActive(MemoryHubTokenStore());
    });

    test('forgetting the active TV falls back to a remaining one (secure)', () {
      FlutterSecureStorage.setMockInitialValues({});
      return forgetActive(SecureHubTokenStore());
    });

    test('switchToSaved with a missing pairing changes nothing', () async {
      final store = MemoryHubTokenStore();
      await store.savePairing(p('h1'));
      final client = HubClient(
        tokenStore: store,
        clientName: 'UI',
        scanner: _NoScan(),
      );
      addTearDown(client.dispose);
      client.state.value = const HubClientState(
        phase: HubConnectionPhase.connected,
        hubId: 'h1',
      );
      expect(await client.switchToSaved('nope'), isFalse);
      expect((await store.getLastPairing())!.hubId, 'h1');
      expect(client.state.value.phase, HubConnectionPhase.connected);
    });
  });

  group('on the real server', () {
    late Directory dir;
    late TestHubRig rig;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('drawaid_step_');
      rig = await TestHubRig.start(imageDir: dir, withScene: true);
    });
    tearDown(() async {
      await rig.dispose();
      await dir.delete(recursive: true);
    });

    test('scene.step walks the library in order and wraps', () async {
      final a = await rig.onboardPhone('A');
      final b = await rig.onboardPhone('B');
      // Empty library.
      var r = await a.request('scene.step', {'delta': 1});
      expect(r['t'], HubMsg.err);
      expect(r['code'], HubErrorCode.invalid);

      await rig.db.insertImage(
        id: 'i2',
        name: 'two',
        w: 4,
        h: 3,
        sha256: 'b' * 64,
        bytes: 3,
        nowMs: 20,
      );
      await rig.db.insertImage(
        id: 'i1',
        name: 'one',
        w: 4,
        h: 3,
        sha256: 'a' * 64,
        bytes: 3,
        nowMs: 10,
      );
      await rig.db.insertImage(
        id: 'i3',
        name: 'three',
        w: 4,
        h: 3,
        sha256: 'c' * 64,
        bytes: 3,
        nowMs: 30,
      );
      for (final id in ['i1', 'i2', 'i3']) {
        await rig.imageStore!.fileFor(id, 'full').writeAsBytes([1, 2, 3]);
      }
      Future<String?> step(int d) async {
        final res = await a.request('scene.step', {'delta': d});
        expect(res['t'], HubMsg.ok);
        return rig.scene!.current.imageId;
      }

      // Nothing shown yet: next starts at the first, previous at the last.
      expect(await step(1), 'i1');
      expect(await step(1), 'i2');
      expect(await step(1), 'i3');
      expect(await step(1), 'i1'); // wraps
      expect(await step(-1), 'i3'); // wraps back
      expect(await step(-1), 'i2');
      final ev = await b.expectEvent('scene.image');
      expect((ev['data'] as Map)['imageId'], isNotNull);
      expect(rig.scene!.view.value, ViewState.fit);

      final bad = await a.request('scene.step', {'delta': 2});
      expect(bad['code'], HubErrorCode.invalid);
      final missing = await a.request('scene.step', {});
      expect(missing['code'], HubErrorCode.invalid);
    });

    test('renaming this phone reaches the TV (device.rename)', () async {
      final client = HubClient(
        tokenStore: MemoryHubTokenStore(),
        clientName: 'Old name',
        scanner: _NoScan(),
      );
      addTearDown(client.dispose);
      rig.server.openPairingSession();
      expect(
        await client.connectFromQrUri(rig.server.currentQrUri('127.0.0.1')!),
        isTrue,
      );
      final c = PhoneAppController(client: client);
      addTearDown(c.dispose);
      await c.rename('Studio phone');
      final names = [for (final d in await rig.db.allDevices()) d.name];
      expect(names, contains('Studio phone'));
    });

    test('scene.step skips a missing file for the next candidate', () async {
      final a = await rig.onboardPhone('A');
      for (final (i, id) in ['i1', 'i2', 'i3'].indexed) {
        await rig.db.insertImage(
          id: id,
          name: id,
          w: 4,
          h: 3,
          sha256: '${i}x'.padRight(64, '0'),
          bytes: 3,
          nowMs: 10 * (i + 1),
        );
      }
      await rig.imageStore!.fileFor('i1', 'full').writeAsBytes([1]);
      await rig.imageStore!.fileFor('i3', 'full').writeAsBytes([1]);
      expect((await a.request('scene.step', {'delta': 1}))['t'], HubMsg.ok);
      expect(rig.scene!.current.imageId, 'i1');
      expect((await a.request('scene.step', {'delta': 1}))['t'], HubMsg.ok);
      expect(rig.scene!.current.imageId, 'i3'); // i2 has no file.
      expect((await a.request('scene.step', {'delta': -1}))['t'], HubMsg.ok);
      expect(rig.scene!.current.imageId, 'i1');
    });

    test('a controller may step too (any role)', () async {
      await rig.addImage('only');
      await rig.onboardPhone('Owner');
      final c = await rig.onboardPhone('Controller');
      expect(c.role, 'controller');
      final r = await c.request('scene.step', {'delta': -1});
      expect(r['t'], HubMsg.ok);
      expect(rig.scene!.current.imageId, 'only');
    });
  });

  group('preview quality', () {
    testWidgets('data saver decodes the preview at 640 px', (t) async {
      await t.runAsync(() async {
        final jpg = img.encodeJpg(
          img.Image(width: 1280, height: 720),
          quality: 80,
        );
        final server = await HttpServer.bind('127.0.0.1', 0);
        addTearDown(() => server.close(force: true));
        server.listen((req) async {
          req.response
            ..headers.contentType = ContentType('image', 'jpeg')
            ..add(jpg);
          await req.response.close();
        });
        final store = MemoryHubTokenStore();
        await store.savePairing(
          const SavedHubPairing(
            hubId: 'h',
            token: 't',
            lastHost: '127.0.0.1',
            lastPort: 1,
            hubName: 'TV',
          ),
        );
        final client = HubClient(
          tokenStore: store,
          clientName: 'UI',
          scanner: _NoScan(),
        );
        client.state.value = HubClientState(
          phase: HubConnectionPhase.connected,
          hubId: 'h',
          host: '127.0.0.1',
          port: server.port,
          knownPairing: true,
        );
        final c = PhoneAppController(client: client);
        addTearDown(() async {
          c.dispose();
          await client.dispose();
        });
        final full = await c.loadPreview('x');
        final small = await c.loadPreview('x', maxEdge: 640);
        expect(full!.width, 1280);
        expect(small!.width, 640);
        expect(small.height, 360);
      });
    });
  });
}

class _StillClient extends HubClient {
  _StillClient(HubTokenStore store)
    : super(tokenStore: store, clientName: 'UI', scanner: _NoScan());

  @override
  Future<bool> reconnectSavedHub() async => false;
}
