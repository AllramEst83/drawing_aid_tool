import 'dart:async';
import 'dart:convert';

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/images/share_intake.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/phone/scene/scene_preview.dart';
import 'package:drawing_aid_tool/phone/screens/docked_sheet.dart';
import 'package:drawing_aid_tool/phone/screens/main_screen.dart';
import 'package:drawing_aid_tool/phone/settings/phone_settings.dart';
import 'package:drawing_aid_tool/phone/theme/phone_theme.dart';
import 'package:drawing_aid_tool/phone/tools/tool_panel_registry.dart';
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

// A 1x1 PNG.
final _jpegStub = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);

void main() {
  late List<Map<String, Object?>> requests;

  PhoneAppController make(WidgetTester t, {bool online = true}) {
    requests = [];
    final client = HubClient(
      tokenStore: MemoryHubTokenStore(),
      clientName: 'UI',
      scanner: _NoScan(),
    );
    if (online) {
      client.state.value = const HubClientState(
        phase: HubConnectionPhase.connected,
        hubName: 'Living room TV',
      );
    }
    final c = PhoneAppController(
      client: client,
      fetchThumb: (_) async => _jpegStub,
      sendRequest: (type, args) async {
        requests.add({'t': type, ...args});
        if (type == 'library.list') {
          return {
            'items': [
              for (var i = 1; i <= 8; i++)
                {'id': 'img$i', 'name': 'pic$i.jpg', 'w': 400, 'h': 300},
            ],
          };
        }
        return const {};
      },
    );
    addTearDown(() async {
      c.dispose();
      await client.dispose();
    });
    return c;
  }

  Future<void> pump(
    WidgetTester t,
    PhoneAppController c, {
    PhoneSettings settings = const PhoneSettings(
      guideSeen: true,
      coachSeen: true,
    ),
  }) async {
    t.view.physicalSize = const Size(412, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final registry = ToolPanelRegistry()
      ..register(
        ToolPanel(
          tab: ToolTab.guides,
          title: 'Guides test',
          builder: (context, tools) => const Text('guide body'),
        ),
      );
    await t.pumpWidget(
      MaterialApp(
        theme: PhoneTheme.dark(),
        home: MainScreen(
          controller: c,
          settings: PhoneSettingsController(settings),
          registry: registry,
          shareIntake: _NoShare(),
        ),
      ),
    );
    await t.pump();
    await t.pump();
  }

  group('snapping', () {
    test('snaps to the nearest of peek, half and full', () {
      expect(SheetSnap.nearest(0.28), SheetSnap.peek);
      expect(SheetSnap.nearest(0.45), SheetSnap.half);
      expect(SheetSnap.nearest(0.80), SheetSnap.full);
    });

    test('a fast flick leans the snap that way', () {
      expect(SheetSnap.nearest(0.42, velocity: 2400), SheetSnap.peek);
      expect(SheetSnap.nearest(0.60, velocity: -2400), SheetSnap.full);
    });
  });

  group('main screen layout', () {
    testWidgets('top bar keeps status, Lock and Settings; Undo/Redo sit '
        'under the preview', (t) async {
      await pump(t, make(t));
      final preview = t.getRect(find.byType(ScenePreview));
      for (final k in ['undo', 'redo', 'mirror-h', 'fit']) {
        final r = t.getRect(find.byKey(ValueKey(k)));
        expect(r.top, greaterThanOrEqualTo(preview.bottom), reason: k);
        expect(r.height, greaterThanOrEqualTo(kTapTarget - 1), reason: k);
      }
      final bar = t.getRect(find.byKey(const ValueKey('status-chip')));
      expect(t.getRect(find.byKey(const ValueKey('lock'))).top, bar.top);
      expect(t.getRect(find.byKey(const ValueKey('settings'))).top, bar.top);
    });

    testWidgets('left-handed puts the thumb actions on the left', (t) async {
      final c = make(t);
      await pump(
        t,
        c,
        settings: const PhoneSettings(
          guideSeen: true,
          coachSeen: true,
          leftHanded: true,
        ),
      );
      final mirror = t.getRect(find.byKey(const ValueKey('mirror-h')));
      final undo = t.getRect(find.byKey(const ValueKey('undo')));
      expect(mirror.left, lessThan(undo.left));
      final lock = t.getRect(find.byKey(const ValueKey('lock')));
      final status = t.getRect(find.byKey(const ValueKey('status-chip')));
      expect(lock.left, lessThan(status.left));
    });

    testWidgets('Recent shows the last six; a tap shows that picture', (
      t,
    ) async {
      final c = make(t);
      await pump(t, c);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('recent-img1')), findsOneWidget);
      expect(find.byKey(const ValueKey('recent-img6')), findsOneWidget);
      expect(find.byKey(const ValueKey('recent-img7')), findsNothing);
      await t.tap(find.byKey(const ValueKey('recent-img2')));
      await t.pump();
      expect(
        requests.any((r) => r['t'] == 'image.select' && r['imageId'] == 'img2'),
        isTrue,
        reason: 'the tap asks the TV to show img2: $requests',
      );
    });

    testWidgets('Recent says so when the library is empty, and offline asks '
        'the TV nothing', (t) async {
      final c = make(t, online: false);
      await pump(t, c);
      expect(find.byKey(const ValueKey('recent-empty')), findsOneWidget);
      expect(requests.where((r) => r['t'] == 'library.list'), isEmpty);
    });
  });

  group('docked sheet', () {
    testWidgets('opens without a scrim and leaves the preview live', (t) async {
      await pump(t, make(t));
      await t.tap(find.byKey(const ValueKey('tab-guides')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('docked-sheet')), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) => w is ModalBarrier && w.color != null),
        findsNothing,
      );
      final sheet = t.getRect(find.byKey(const ValueKey('docked-sheet')));
      final preview = t.getRect(find.byType(ScenePreview));
      expect(preview.bottom, lessThanOrEqualTo(sheet.top + 1));
      expect(sheet.height, closeTo(900 * SheetSnap.half, 2));
      // A pointer on the preview reaches it: the sheet is not in the way.
      final hits = t
          .hitTestOnBinding(preview.center)
          .path
          .map((e) => e.target.runtimeType.toString());
      expect(hits.any((h) => h.contains('Scrim') || h == '_Barrier'), isFalse);
    });

    testWidgets('the open tab shows as selected and tapping it closes', (
      t,
    ) async {
      await pump(t, make(t));
      await t.tap(find.byKey(const ValueKey('tab-guides')));
      await t.pumpAndSettle();
      final tab = find.byKey(const ValueKey('tab-guides'));
      expect(t.widget<LabeledIconButton>(tab).selected, isTrue);
      await t.tap(tab);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('docked-sheet')), findsNothing);
    });

    testWidgets('another tab swaps the panel; Back closes it', (t) async {
      await pump(t, make(t));
      await t.tap(find.byKey(const ValueKey('tab-guides')));
      await t.pumpAndSettle();
      expect(find.text('guide body'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('tab-timer')));
      await t.pumpAndSettle();
      expect(find.text('guide body'), findsNothing);
      expect(find.byKey(const ValueKey('docked-sheet')), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('docked-sheet')), findsNothing);
    });

    testWidgets('dragging the handle snaps to full, then closes below peek', (
      t,
    ) async {
      await pump(t, make(t));
      await t.tap(find.byKey(const ValueKey('tab-guides')));
      await t.pumpAndSettle();
      final handle = find.byKey(const ValueKey('sheet-handle'));
      await t.fling(handle, const Offset(0, -400), 2000);
      await t.pumpAndSettle();
      final full = t.getRect(find.byKey(const ValueKey('docked-sheet')));
      expect(full.height, greaterThan(900 * SheetSnap.half + 100));
      await t.fling(handle, const Offset(0, 700), 3000);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('docked-sheet')), findsNothing);
    });
  });
}
