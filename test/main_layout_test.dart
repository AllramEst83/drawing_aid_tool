import 'dart:async';
import 'dart:convert';

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/images/share_intake.dart';
import 'package:drawing_aid_tool/phone/layers/guide_thumb.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/phone/scene/scene_preview.dart';
import 'package:drawing_aid_tool/phone/screens/docked_sheet.dart';
import 'package:drawing_aid_tool/phone/screens/main_screen.dart';
import 'package:drawing_aid_tool/phone/settings/phone_settings.dart';
import 'package:drawing_aid_tool/phone/theme/phone_theme.dart';
import 'package:drawing_aid_tool/phone/tools/tool_panel_registry.dart';
import 'package:drawing_scene/drawing_scene.dart';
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
      // One row: the status and the two buttons share a middle line.
      final bar = t.getRect(find.byKey(const ValueKey('status-chip')));
      for (final k in ['lock', 'settings']) {
        expect(
          t.getRect(find.byKey(ValueKey(k))).center.dy,
          closeTo(bar.center.dy, 1),
          reason: k,
        );
      }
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

    testWidgets('the close button closes the sheet', (t) async {
      await pump(t, make(t));
      await t.tap(find.byKey(const ValueKey('tab-guides')));
      await t.pumpAndSettle();
      final close = find.byKey(const ValueKey('sheet-close'));
      expect(close, findsOneWidget);
      expect(t.getSize(close).width, greaterThanOrEqualTo(kTapTarget));
      expect(t.getSize(close).height, greaterThanOrEqualTo(kTapTarget));
      await t.tap(close);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('docked-sheet')), findsNothing);
    });

    testWidgets('a firm fling down on the header closes from half', (t) async {
      await pump(t, make(t));
      await t.tap(find.byKey(const ValueKey('tab-guides')));
      await t.pumpAndSettle();
      final sheet = find.byKey(const ValueKey('docked-sheet'));
      expect(t.getRect(sheet).height, closeTo(900 * SheetSnap.half, 2));
      // From the title, not the grab bar: the whole header is a handle.
      await t.fling(find.text('Guides test'), const Offset(0, 160), 1800);
      await t.pumpAndSettle();
      expect(sheet, findsNothing);
    });

    testWidgets('a slow drag that stays above the close line snaps back', (
      t,
    ) async {
      await pump(t, make(t));
      await t.tap(find.byKey(const ValueKey('tab-guides')));
      await t.pumpAndSettle();
      await t.drag(
        find.byKey(const ValueKey('sheet-header')),
        const Offset(0, 120),
      );
      await t.pumpAndSettle();
      final sheet = find.byKey(const ValueKey('docked-sheet'));
      expect(sheet, findsOneWidget);
      expect(t.getRect(sheet).height, closeTo(900 * SheetSnap.peek, 2));
    });

    testWidgets('a tap on the canvas leaves the sheet open', (t) async {
      await pump(t, make(t));
      await t.tap(find.byKey(const ValueKey('tab-guides')));
      await t.pumpAndSettle();
      await t.tapAt(t.getCenter(find.byType(ScenePreview)));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('docked-sheet')), findsOneWidget);
    });
  });

  group('canvas size', () {
    Future<void> turn(WidgetTester t, Size size) async {
      t.view.physicalSize = size;
      await t.pump();
      await t.pump();
    }

    testWidgets('portrait: the preview has a 3dp margin, not a gutter', (
      t,
    ) async {
      await pump(t, make(t));
      final rect = t.getRect(find.byType(ScenePreview));
      expect(rect.left, kPreviewMargin);
      expect(rect.width, closeTo(412 - 2 * kPreviewMargin, 0.5));
      expect(rect.width / rect.height, closeTo(16 / 9, 0.02));
    });

    testWidgets('landscape: full height, centred, only the rail beside it', (
      t,
    ) async {
      await pump(t, make(t));
      await turn(t, const Size(1000, 412));
      final rect = t.getRect(find.byType(ScenePreview));
      expect(rect.height, closeTo(412, 0.5));
      expect(rect.center.dx, closeTo(500, 0.5));
      expect(rect.width / rect.height, closeTo(16 / 9, 0.02));
      // Undo, Fit and the status dot; no toolbar, chips, Mirror or Recent.
      expect(find.byKey(const ValueKey('landscape-rail')), findsOneWidget);
      expect(find.byKey(const ValueKey('undo')), findsOneWidget);
      expect(find.byKey(const ValueKey('fit')), findsOneWidget);
      expect(find.byKey(const ValueKey('status-chip')), findsOneWidget);
      expect(find.byKey(const ValueKey('tab-guides')), findsNothing);
      expect(find.byKey(const ValueKey('mirror-h')), findsNothing);
      expect(find.byKey(const ValueKey('redo')), findsNothing);
    });

    testWidgets('landscape is bigger than portrait on the same phone', (
      t,
    ) async {
      await pump(t, make(t));
      final portrait = t.getSize(find.byType(ScenePreview)).width;
      await turn(t, const Size(900, 412));
      expect(t.getSize(find.byType(ScenePreview)).width, greaterThan(portrait));
    });

    testWidgets('turning sideways and back keeps the sheet and the preview', (
      t,
    ) async {
      await pump(t, make(t));
      await t.tap(find.byKey(const ValueKey('tab-guides')));
      await t.pumpAndSettle();
      await t.fling(
        find.byKey(const ValueKey('sheet-handle')),
        const Offset(0, -400),
        2000,
      );
      await t.pumpAndSettle();
      final preview = t.state(find.byType(ScenePreview));
      final height = t
          .getSize(find.byKey(const ValueKey('docked-sheet')))
          .height;

      await turn(t, const Size(1000, 412));
      expect(find.byKey(const ValueKey('docked-sheet')), findsNothing);
      await turn(t, const Size(412, 900));
      await t.pumpAndSettle();

      expect(find.byKey(const ValueKey('docked-sheet')), findsOneWidget);
      expect(
        t.getSize(find.byKey(const ValueKey('docked-sheet'))).height,
        height,
      );
      expect(identical(t.state(find.byType(ScenePreview)), preview), isTrue);
    });

    testWidgets('left-handed puts the rail on the left', (t) async {
      await pump(
        t,
        make(t),
        settings: const PhoneSettings(
          guideSeen: true,
          coachSeen: true,
          leftHanded: true,
        ),
      );
      await turn(t, const Size(1000, 412));
      final rail = t.getRect(find.byKey(const ValueKey('landscape-rail')));
      expect(rail.center.dx, lessThan(500));
    });

    testWidgets('every landscape control is at least 48dp', (t) async {
      await pump(t, make(t));
      await turn(t, const Size(1000, 412));
      for (final k in ['status-chip', 'undo', 'fit']) {
        final size = t.getSize(find.byKey(ValueKey(k)));
        expect(size.width, greaterThanOrEqualTo(kTapTarget), reason: k);
        expect(size.height, greaterThanOrEqualTo(kTapTarget), reason: k);
      }
    });
  });

  group('control polish', () {
    testWidgets('the quick row reads as one set: same button, same size', (
      t,
    ) async {
      await pump(t, make(t));
      final keys = ['undo', 'redo', 'layers-open', 'mirror-h', 'fit'];
      for (final k in keys) {
        expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
        expect(
          t.widget(find.byKey(ValueKey(k))),
          isA<LabeledIconButton>(),
          reason: k,
        );
      }
      final heights = {
        for (final k in keys) k: t.getSize(find.byKey(ValueKey(k))).height,
      };
      expect(heights.values.toSet().length, 1, reason: '$heights');
      // And they sit on one line.
      final tops = {
        for (final k in keys) t.getRect(find.byKey(ValueKey(k))).center.dy,
      };
      expect(
        tops.reduce((a, b) => a > b ? a : b) -
            tops.reduce((a, b) => a < b ? a : b),
        lessThan(1),
      );
    });

    testWidgets('the open tab sits in a pill, and only that one', (t) async {
      await pump(t, make(t));
      expect(find.byKey(const ValueKey('selected-pill')), findsNothing);
      await t.tap(find.byKey(const ValueKey('tab-guides')));
      await t.pumpAndSettle();
      final pill = find.byKey(const ValueKey('selected-pill'));
      expect(pill, findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('tab-guides')),
          matching: pill,
        ),
        findsOneWidget,
      );
      final box = t.widget<Container>(pill).decoration! as BoxDecoration;
      expect(box.color, isNotNull);
      expect(box.borderRadius, isNotNull);
      await t.tap(find.byKey(const ValueKey('tab-timer')));
      await t.pumpAndSettle();
      expect(pill, findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('tab-timer')),
          matching: pill,
        ),
        findsOneWidget,
      );
    });

    testWidgets('the top bar is 56 dp and the status is one pill', (t) async {
      await pump(t, make(t));
      // Nothing is above the preview but the top bar.
      expect(t.getRect(find.byType(ScenePreview)).top, 56);
      final chip = find.byKey(const ValueKey('status-chip'));
      final pill = find.descendant(
        of: chip,
        matching: find.byWidgetPredicate(
          (w) =>
              w is DecoratedBox &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).color == Neutral.i200,
        ),
      );
      expect(pill, findsOneWidget);
      // The TV's name and its state are inside it.
      expect(
        find.descendant(of: pill, matching: find.text('Connected')),
        findsOneWidget,
      );
      expect(t.getSize(chip).height, greaterThanOrEqualTo(kTapTarget));
    });

    testWidgets('every control on the main screen is at least 48 dp', (
      t,
    ) async {
      await pump(t, make(t));
      for (final k in [
        'lock',
        'settings',
        'status-chip',
        'undo',
        'redo',
        'layers-open',
        'mirror-h',
        'fit',
        'tab-image',
        'tab-frame',
        'tab-guides',
        'tab-values',
        'tab-timer',
      ]) {
        final finder = find.byKey(ValueKey(k));
        if (finder.evaluate().isEmpty) continue;
        final size = t.getSize(finder);
        expect(size.width, greaterThanOrEqualTo(kTapTarget - 1), reason: k);
        expect(size.height, greaterThanOrEqualTo(kTapTarget - 1), reason: k);
      }
    });
  });

  group('layers drawer and the picked-guide bar', () {
    Layer image(String id, String imageId, int w, int h) =>
        Layer.fit(id, imageId, w, h);

    /// Taps a drawer row on its label, clear of the buttons at its end.
    Future<void> tapRow(WidgetTester t, String key) => t.tapAt(
      t.getTopLeft(find.byKey(ValueKey(key))) + const Offset(110, 28),
    );

    PhoneAppController composite(WidgetTester t) {
      final c = make(t);
      final guides = [
        const OverlaySpec(id: 'a1', kind: 'thirds', layerId: 'L1'),
        const OverlaySpec(id: 'a2', kind: 'grid', layerId: 'L1'),
        const OverlaySpec(id: 'b1', kind: 'golden_spiral', layerId: 'L2'),
      ];
      c.scene = Scene(
        layers: [
          image('L1', 'a', 400, 300),
          image('L2', 'b', 200, 200).copyWith(x: 100, y: 100, scale: 0.5),
        ],
        canvas: const Rect.fromLTWH(0, 0, 640, 360),
        overlays: guides,
        rev: 2,
      );
      c.liveOverlays.value = guides;
      c.liveLayers.value = c.scene.layers;
      return c;
    }

    testWidgets('the Layers button opens and closes the drawer', (t) async {
      await pump(t, composite(t));
      expect(find.byKey(const ValueKey('layers-drawer')), findsNothing);
      await t.tap(find.byKey(const ValueKey('layers-open')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('layers-drawer')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('layers-close')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('layers-drawer')), findsNothing);
    });

    testWidgets('one stack, front first: guides above images by default', (
      t,
    ) async {
      await pump(t, composite(t));
      await t.tap(find.byKey(const ValueKey('layers-open')));
      await t.pumpAndSettle();
      double y(String k) => t.getTopLeft(find.byKey(ValueKey(k))).dy;
      // Guides start on top of every image; image 2 is above image 1.
      expect(y('drawer-guide-b1'), lessThan(y('drawer-guide-a2')));
      expect(y('drawer-guide-a2'), lessThan(y('drawer-guide-a1')));
      expect(y('drawer-guide-a1'), lessThan(y('drawer-image-L2')));
      expect(y('drawer-image-L2'), lessThan(y('drawer-image-L1')));
    });

    testWidgets('a guide that sits under an image is listed under it', (
      t,
    ) async {
      final c = composite(t);
      c.scene = c.scene.copyWith(
        overlays: [
          c.scene.overlays.first.copyWith(under: 'L2'),
          ...c.scene.overlays.skip(1),
        ],
      );
      c.liveOverlays.value = c.scene.overlays;
      await pump(t, c);
      await t.tap(find.byKey(const ValueKey('layers-open')));
      await t.pumpAndSettle();
      double y(String k) => t.getTopLeft(find.byKey(ValueKey(k))).dy;
      // a1 sits just beneath image 2, above image 1.
      expect(y('drawer-guide-a1'), greaterThan(y('drawer-image-L2')));
      expect(y('drawer-guide-a1'), lessThan(y('drawer-image-L1')));
    });

    testWidgets('every row is at least 48dp and shows a drawn preview', (
      t,
    ) async {
      await pump(t, composite(t));
      await t.tap(find.byKey(const ValueKey('layers-open')));
      await t.pumpAndSettle();
      for (final k in [
        'drawer-image-L1',
        'drawer-guide-a1',
        'drawer-guide-b1',
      ]) {
        expect(
          t.getSize(find.byKey(ValueKey(k))).height,
          greaterThanOrEqualTo(kTapTarget),
          reason: k,
        );
      }
      // A thumbnail per guide: its own picture, not an icon in a list.
      expect(find.byType(GuideThumb), findsNWidgets(3));
    });

    testWidgets('tapping a guide row picks it; the bar names it', (t) async {
      final c = composite(t);
      await pump(t, c);
      await t.tap(find.byKey(const ValueKey('layers-open')));
      await t.pumpAndSettle();
      await tapRow(t, 'drawer-guide-a2');
      await t.pumpAndSettle();
      expect(c.selectedGuide.value, 'a2');
      expect(find.byKey(const ValueKey('guide-caption')), findsOneWidget);
      expect(find.byKey(const ValueKey('guide-lock')), findsOneWidget);
      expect(find.byKey(const ValueKey('guide-remove-picked')), findsOneWidget);
      expect(find.byKey(const ValueKey('guide-edit')), findsOneWidget);
      // The drawer has its own footer for what is picked.
      expect(find.byKey(const ValueKey('drawer-footer')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('drawer-done')));
      await t.pumpAndSettle();
      expect(c.selectedGuide.value, isNull);
      expect(find.byKey(const ValueKey('guide-caption')), findsNothing);
    });

    testWidgets('the eye and the padlock ask the TV', (t) async {
      final c = composite(t);
      await pump(t, c);
      await t.tap(find.byKey(const ValueKey('layers-open')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('drawer-guide-visible-a1')));
      await t.pump();
      var r = requests.lastWhere((r) => r['t'] == 'overlay.place');
      expect(r['id'], 'a1');
      expect(r['visible'], false);
      await t.tap(find.byKey(const ValueKey('drawer-guide-lock-b1')));
      await t.pump();
      r = requests.lastWhere((r) => r['t'] == 'overlay.place');
      expect(r['id'], 'b1');
      expect(r['locked'], true);
    });

    testWidgets('a hidden guide is drawn faint in the list', (t) async {
      final c = composite(t);
      c.scene = c.scene.copyWith(
        overlays: [
          c.scene.overlays.first.copyWith(visible: false),
          ...c.scene.overlays.skip(1),
        ],
      );
      c.liveOverlays.value = c.scene.overlays;
      await pump(t, c);
      await t.tap(find.byKey(const ValueKey('layers-open')));
      await t.pumpAndSettle();
      final thumb = find.descendant(
        of: find.byKey(const ValueKey('drawer-guide-a1')),
        matching: find.byType(GuideThumb),
      );
      expect(t.widget<GuideThumb>(thumb).dimmed, isTrue);
    });

    testWidgets('dragging a guide below an image puts it under that image', (
      t,
    ) async {
      final c = composite(t);
      await pump(t, c);
      await t.tap(find.byKey(const ValueKey('layers-open')));
      await t.pumpAndSettle();
      // Front first: b1, a2, a1, image 2, image 1. Drag a1 below image 2.
      final handle = find.descendant(
        of: find.byKey(const ValueKey('drawer-guide-a1')),
        matching: find.byKey(const ValueKey('drawer-handle')),
      );
      await t.timedDrag(
        handle,
        const Offset(0, 60),
        const Duration(milliseconds: 400),
      );
      await t.pumpAndSettle();
      final r = requests.lastWhere((r) => r['t'] == 'stack.set');
      final order = (r['order'] as List).cast<String>();
      expect(order.length, 5);
      // Back first: a1 is now below image 2 (L2) and above image 1.
      expect(order.indexOf('a1'), lessThan(order.indexOf('L2')));
      expect(order.indexOf('a1'), greaterThan(order.indexOf('L1')));
    });

    testWidgets('dragging an image above a guide moves it past the guide', (
      t,
    ) async {
      final c = composite(t);
      await pump(t, c);
      await t.tap(find.byKey(const ValueKey('layers-open')));
      await t.pumpAndSettle();
      final handle = find.descendant(
        of: find.byKey(const ValueKey('drawer-image-L2')),
        matching: find.byKey(const ValueKey('drawer-handle')),
      );
      await t.timedDrag(
        handle,
        const Offset(0, -90),
        const Duration(milliseconds: 400),
      );
      await t.pumpAndSettle();
      final order =
          (requests.lastWhere((r) => r['t'] == 'stack.set')['order'] as List)
              .cast<String>();
      // L2 is now above a1.
      expect(order.indexOf('L2'), greaterThan(order.indexOf('a1')));
    });

    testWidgets('the eye hides an image', (t) async {
      final c = composite(t);
      await pump(t, c);
      await t.tap(find.byKey(const ValueKey('layers-open')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('drawer-image-visible-L2')));
      await t.pump();
      expect(
        requests.lastWhere((r) => r['t'] == 'layer.set')['visible'],
        false,
      );
    });

    testWidgets('left-handed puts the drawer on the left', (t) async {
      await pump(
        t,
        composite(t),
        settings: const PhoneSettings(
          guideSeen: true,
          coachSeen: true,
          leftHanded: true,
        ),
      );
      await t.tap(find.byKey(const ValueKey('layers-open')));
      await t.pumpAndSettle();
      final r = t.getRect(find.byKey(const ValueKey('layers-drawer')));
      expect(r.center.dx, lessThan(412 / 2));
      // Right-handed is the other side.
    });

    testWidgets('right-handed puts it on the right', (t) async {
      await pump(t, composite(t));
      await t.tap(find.byKey(const ValueKey('layers-open')));
      await t.pumpAndSettle();
      final r = t.getRect(find.byKey(const ValueKey('layers-drawer')));
      expect(r.center.dx, greaterThan(412 / 2));
    });

    testWidgets(
      'Edit opens the Guides sheet on that guide and closes the drawer',
      (t) async {
        final c = composite(t);
        await pump(t, c);
        await t.tap(find.byKey(const ValueKey('layers-open')));
        await t.pumpAndSettle();
        await tapRow(t, 'drawer-guide-a1');
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('drawer-guide-edit')));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('layers-drawer')), findsNothing);
        expect(find.byKey(const ValueKey('docked-sheet')), findsOneWidget);
        // The guide stays picked, so the sheet's editor opens on it.
        expect(c.selectedGuide.value, 'a1');
        expect(find.text('Guides test'), findsOneWidget);
      },
    );

    testWidgets('the picked guide can be removed from the bar', (t) async {
      final c = composite(t);
      await pump(t, c);
      c.selectedGuide.value = 'a1';
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('guide-remove-picked')));
      await t.pump();
      expect(requests.lastWhere((r) => r['t'] == 'overlay.remove')['id'], 'a1');
    });

    testWidgets('a picked image that hangs over offers Bring inside', (
      t,
    ) async {
      final c = composite(t);
      c.scene = c.scene.copyWith(
        layers: [
          c.scene.layers.first,
          c.scene.layers.last.copyWith(x: 640, y: 100),
        ],
      );
      c.liveLayers.value = c.scene.layers;
      await pump(t, c);
      c.selectedLayer.value = 'L2';
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('layer-inside-picked')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('layer-inside-picked')));
      await t.pump();
      expect(requests.where((r) => r['t'] == 'layer.set'), isNotEmpty);
    });

    testWidgets(
      'landscape: the rail has Layers and the drawer stands beside it',
      (t) async {
        await pump(t, composite(t));
        t.view.physicalSize = const Size(1000, 412);
        await t.pump();
        await t.pump();
        await t.tap(find.byKey(const ValueKey('layers-open')));
        await t.pumpAndSettle();
        final drawer = t.getRect(find.byKey(const ValueKey('layers-drawer')));
        final rail = t.getRect(find.byKey(const ValueKey('landscape-rail')));
        expect(drawer.overlaps(rail), isFalse);
        expect(drawer.right, lessThanOrEqualTo(rail.left + 1));
      },
    );
  });

  group('close rule', () {
    test(
      'a fling closes from any snap, a slow release only below the line',
      () {
        for (final f in SheetSnap.all) {
          expect(SheetSnap.closes(f, SheetSnap.flingClose), isTrue);
          expect(SheetSnap.closes(f, 0), isFalse);
        }
        expect(SheetSnap.closes(0.2, 0), isTrue);
        expect(SheetSnap.closes(0.2, -300), isFalse);
        expect(SheetSnap.closes(SheetSnap.peek, 200), isFalse);
      },
    );
  });
}
