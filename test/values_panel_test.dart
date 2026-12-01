import 'dart:async';

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/phone/scene/scene_preview.dart';
import 'package:drawing_aid_tool/phone/settings/phone_settings.dart';
import 'package:drawing_aid_tool/phone/tools/active_tool_chips.dart';
import 'package:drawing_aid_tool/phone/tools/register_tools.dart';
import 'package:drawing_aid_tool/phone/tools/tool_panel_registry.dart';
import 'package:drawing_aid_tool/phone/tools/values_panel.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

void main() {
  late List<Map<String, Object?>> sent;
  late List<Map<String, Object?>> requests;
  late PhoneAppController c;
  late HubClient client;
  late PhoneSettingsController settings;
  Object? failWith;
  late List<String> toasts;

  setUp(() {
    sent = [];
    requests = [];
    settings = PhoneSettingsController();
    client = HubClient(
      tokenStore: MemoryHubTokenStore(),
      clientName: 'UI',
      scanner: _NoScan(),
    );
    client.state.value = const HubClientState(
      phase: HubConnectionPhase.connected,
      hubName: 'TV',
      device: DeviceInfo(
        id: 'me',
        name: 'Me',
        role: DeviceRole.owner,
        online: true,
      ),
    );
    c = PhoneAppController(
      client: client,
      sendFrame: (type, fields) => sent.add({'t': type, ...fields}),
      sendRequest: (type, args) async {
        requests.add({'t': type, ...args});
        if (failWith != null) throw failWith!;
        return {};
      },
    );
    failWith = null;
    toasts = [];
    c.toasts.listen(toasts.add);
    c.scene = const Scene(imageId: 'img');
    addTearDown(() async {
      c.dispose();
      await client.dispose();
    });
  });

  Future<void> pumpPanel(WidgetTester t, {bool online = true}) {
    t.view.physicalSize = const Size(400, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    return t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: c,
            builder: (context, _) => SingleChildScrollView(
              child: ValuesPanel(
                tools: ToolPanelContext(
                  controller: c,
                  settings: settings,
                  online: online,
                  close: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Map<String, Object?>> sets() =>
      requests.where((r) => r['t'] == 'filters.set').toList();

  List<Map<String, Object?>> peeks() =>
      sent.where((m) => m['t'] == 'filters.peek').toList();

  group('panel', () {
    testWidgets('shows presets, explanations and every control', (t) async {
      await pumpPanel(t);
      for (final id in ['original', 'greyscale', 'notan', 'squint']) {
        expect(find.byKey(ValueKey('values-preset-$id')), findsOneWidget);
      }
      expect(find.text('Values (notan 3)'), findsOneWidget);
      expect(find.text('Notan: shows only light and dark shapes'), findsOne);
      expect(
        find.text('Squint: blurs detail so you judge big shapes'),
        findsOneWidget,
      );
      for (final key in [
        'values-compare',
        'values-split',
        'values-greyscale',
        'values-blur',
        'values-brightness',
        'values-contrast',
        'values-saturation',
        'values-edge',
        'values-invert',
        'values-save-preset',
        'values-notan-off',
        'values-notan-2',
        'values-notan-3',
        'values-notan-4',
        'values-notan-5',
      ]) {
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
      }
      expect(find.text('Hold to compare'), findsOneWidget);
      expect(find.text('Side by side'), findsOneWidget);
      expect(find.text('Save as preset'), findsOneWidget);
    });

    testWidgets('is registered into the Values tab', (t) async {
      final registry = buildToolRegistry();
      final panel = registry.panelFor(ToolTab.valuesTab);
      expect(panel, isNotNull);
      expect(panel!.title, 'Values');
      expect(panel.onReset, isNotNull);
    });

    testWidgets('value labels follow the filters', (t) async {
      c.scene = c.scene.copyWith(
        filters: const Filters(blur: 12, contrast: 1.5, edge: 0.25),
      );
      await pumpPanel(t);
      expect(find.text('12.0 px'), findsOneWidget);
      expect(
        t
            .widget<Text>(find.byKey(const ValueKey('values-contrast-value')))
            .data,
        '1.50',
      );
      expect(
        t.widget<Text>(find.byKey(const ValueKey('values-edge-value'))).data,
        '0.25',
      );
    });

    testWidgets('offline: everything is disabled', (t) async {
      await pumpPanel(t, online: false);
      await t.tap(find.byKey(const ValueKey('values-greyscale')));
      await t.tap(find.byKey(const ValueKey('values-preset-notan')));
      await t.tap(find.byKey(const ValueKey('values-notan-3')));
      await t.pump();
      expect(requests, isEmpty);
      final press = await t.startGesture(
        t.getCenter(find.byKey(const ValueKey('values-compare'))),
      );
      await t.pump();
      expect(peeks(), isEmpty);
      await press.up();
    });
  });

  group('presets', () {
    testWidgets('a built-in preset sets every filter at once', (t) async {
      await pumpPanel(t);
      await t.tap(find.byKey(const ValueKey('values-preset-notan')));
      await t.pump();
      final r = sets().single;
      expect(r['posterize'], 3);
      expect(r['greyscale'], false);
      expect(r['blur'], 0.0);
      expect(r.containsKey('thresholds'), isTrue);
      expect(r['thresholds'], isNull);
      expect(r.containsKey('split'), isFalse, reason: 'a look, not a view');
      expect(c.scene.filters, const Filters(posterize: 3));
    });

    testWidgets('Greyscale, Squint and Original', (t) async {
      await pumpPanel(t);
      await t.tap(find.byKey(const ValueKey('values-preset-greyscale')));
      await t.pump();
      expect(c.scene.filters, const Filters(greyscale: true));
      await t.tap(find.byKey(const ValueKey('values-preset-squint')));
      await t.pump();
      expect(c.scene.filters.blur, 10);
      expect(c.scene.filters.greyscale, isFalse);
      await t.tap(find.byKey(const ValueKey('values-preset-original')));
      await t.pump();
      expect(c.scene.filters.isOff, isTrue);
    });

    testWidgets('side by side survives a preset', (t) async {
      c.scene = c.scene.copyWith(filters: const Filters(split: true, blur: 4));
      await pumpPanel(t);
      await t.tap(find.byKey(const ValueKey('values-preset-notan')));
      await t.pump();
      expect(c.scene.filters.split, isTrue);
      expect(c.scene.filters.posterize, 3);
    });

    testWidgets('save as preset: name, stored in settings, one tap to apply', (
      t,
    ) async {
      c.scene = c.scene.copyWith(
        filters: const Filters(
          greyscale: true,
          posterize: 4,
          blur: 3,
          split: true,
        ),
      );
      await pumpPanel(t);
      await t.tap(find.byKey(const ValueKey('values-save-preset')));
      await t.pumpAndSettle();
      expect(
        t
            .widget<TextButton>(
              find.byKey(const ValueKey('values-preset-save')),
            )
            .onPressed,
        isNull,
        reason: 'no name yet',
      );
      await t.enterText(
        find.byKey(const ValueKey('values-preset-name')),
        '  Dark study ',
      );
      await t.pump();
      await t.tap(find.byKey(const ValueKey('values-preset-save')));
      await t.pumpAndSettle();
      final saved = settings.value.filterPresets.single;
      expect(saved.name, 'Dark study');
      expect(saved.filters.posterize, 4);
      expect(saved.filters.split, isFalse, reason: 'view mode is not saved');
      expect(find.byKey(const ValueKey('values-saved-Dark study')), findsOne);

      // It survives a restart of the settings.
      final reloaded = PhoneSettings.fromJson(
        settings.value.toJson(),
        units: LengthUnits.cm,
      );
      expect(reloaded.filterPresets, settings.value.filterPresets);

      // Reset, then apply the saved preset.
      await t.tap(find.byKey(const ValueKey('values-preset-original')));
      await t.pump();
      requests.clear();
      await t.tap(find.byKey(const ValueKey('values-saved-Dark study')));
      await t.pump();
      expect(c.scene.filters.posterize, 4);
      expect(c.scene.filters.greyscale, isTrue);
      expect(c.scene.filters.blur, 3);
      expect(sets(), hasLength(1));
    });

    testWidgets('saving the same name replaces it', (t) async {
      settings.savePreset('A', const Filters(blur: 2));
      settings.savePreset('A', const Filters(blur: 9));
      expect(settings.value.filterPresets, hasLength(1));
      expect(settings.value.filterPresets.single.filters.blur, 9);
    });

    testWidgets('at most 10 presets; the dialog says so', (t) async {
      for (var i = 0; i < 10; i++) {
        expect(settings.savePreset('P$i', Filters(blur: i + 1.0)), isTrue);
      }
      expect(settings.savePreset('one more', const Filters()), isFalse);
      expect(settings.value.filterPresets, hasLength(10));
      c.scene = c.scene.copyWith(filters: const Filters(blur: 4));
      await pumpPanel(t);
      await t.tap(find.byKey(const ValueKey('values-save-preset')));
      await t.pumpAndSettle();
      await t.enterText(
        find.byKey(const ValueKey('values-preset-name')),
        'Eleventh',
      );
      await t.pump();
      expect(find.textContaining('up to 10 presets'), findsOneWidget);
      expect(
        t
            .widget<TextButton>(
              find.byKey(const ValueKey('values-preset-save')),
            )
            .onPressed,
        isNull,
      );
      // An existing name is still fine: it replaces.
      await t.enterText(find.byKey(const ValueKey('values-preset-name')), 'P3');
      await t.pump();
      expect(find.textContaining('up to 10 presets'), findsNothing);
      expect(
        t
            .widget<TextButton>(
              find.byKey(const ValueKey('values-preset-save')),
            )
            .onPressed,
        isNotNull,
      );
    });

    testWidgets('delete asks first', (t) async {
      settings.savePreset('Keep me', const Filters(blur: 4));
      await pumpPanel(t);
      final chip = find.byKey(const ValueKey('values-saved-Keep me'));
      await t.tap(
        find.descendant(of: chip, matching: find.byIcon(Icons.close)),
      );
      await t.pumpAndSettle();
      expect(find.text('Delete preset "Keep me"?'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('values-delete-cancel')));
      await t.pumpAndSettle();
      expect(settings.value.filterPresets, hasLength(1));
      await t.tap(
        find.descendant(of: chip, matching: find.byIcon(Icons.close)),
      );
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('values-delete-confirm')));
      await t.pumpAndSettle();
      expect(settings.value.filterPresets, isEmpty);
      expect(chip, findsNothing);
    });

    test('damaged stored presets are dropped', () {
      final s = PhoneSettings.fromJson({
        'filterPresets': [
          {
            'name': 'Good',
            'filters': {'blur': 5},
          },
          'junk',
          {'name': '', 'filters': {}},
          {'name': 7},
          {
            'name': 'Good',
            'filters': {'blur': 9},
          },
          {'name': 'Odd', 'filters': 'nope'},
        ],
      }, units: LengthUnits.cm);
      expect([for (final p in s.filterPresets) p.name], ['Good']);
      expect(s.filterPresets.first.filters.blur, 5);
      expect(
        PhoneSettings.fromJson('x', units: LengthUnits.cm).filterPresets,
        isEmpty,
      );
    });
  });

  group('controls', () {
    testWidgets('switches send their filter', (t) async {
      await pumpPanel(t);
      await t.tap(find.byKey(const ValueKey('values-greyscale')));
      await t.pump();
      expect(sets().last, {'t': 'filters.set', 'greyscale': true});
      await t.tap(find.byKey(const ValueKey('values-invert')));
      await t.pump();
      expect(sets().last, {'t': 'filters.set', 'invert': true});
      await t.tap(find.byKey(const ValueKey('values-split')));
      await t.pump();
      expect(sets().last, {'t': 'filters.set', 'split': true});
      expect(
        c.scene.filters,
        const Filters(greyscale: true, invert: true, split: true),
      );
    });

    testWidgets('notan chips; threshold sliders appear from 2 bands', (
      t,
    ) async {
      await pumpPanel(t);
      expect(find.byKey(const ValueKey('values-threshold-0')), findsNothing);
      await t.tap(find.byKey(const ValueKey('values-notan-3')));
      await t.pump();
      expect(sets().last, {'t': 'filters.set', 'posterize': 3});
      expect(find.byKey(const ValueKey('values-threshold-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('values-threshold-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('values-threshold-2')), findsNothing);
      await t.tap(find.byKey(const ValueKey('values-notan-5')));
      await t.pump();
      for (var i = 0; i < 4; i++) {
        expect(find.byKey(ValueKey('values-threshold-$i')), findsOneWidget);
      }
      await t.tap(find.byKey(const ValueKey('values-notan-2')));
      await t.pump();
      expect(find.byKey(const ValueKey('values-threshold-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('values-threshold-1')), findsNothing);
      await t.tap(find.byKey(const ValueKey('values-notan-off')));
      await t.pump();
      expect(find.byKey(const ValueKey('values-threshold-0')), findsNothing);
      expect(c.scene.filters.posterize, 0);
    });

    testWidgets('a threshold slider keeps the edges in order', (t) async {
      c.scene = c.scene.copyWith(filters: const Filters(posterize: 3));
      await pumpPanel(t);
      // Drag the first edge far past the second.
      final slider = find.byKey(const ValueKey('values-threshold-0'));
      await t.drag(slider, const Offset(400, 0));
      await t.pump();
      final f = c.scene.filters;
      expect(f.thresholds, isNotNull);
      expect(f.thresholds![0] <= f.thresholds![1], isTrue);
      expect(f.thresholds![0], closeTo(f.thresholds![1], 1e-9));
      expect(sets().last['thresholds'], f.thresholds);
    });

    testWidgets('a slider updates the preview now and sends in steps of '
        '100 ms with a final one on release', (t) async {
      await pumpPanel(t);
      final slider = find.byKey(const ValueKey('values-blur'));
      final g = await t.startGesture(t.getCenter(slider));
      await t.pump();
      expect(c.scene.filters.blur, greaterThan(0));
      expect(sets(), hasLength(1), reason: 'the first change goes at once');
      for (var i = 0; i < 6; i++) {
        await g.moveBy(const Offset(8, 0));
        await t.pump(const Duration(milliseconds: 10));
      }
      expect(sets(), hasLength(1), reason: 'at most one per 100 ms');
      await t.pump(const Duration(milliseconds: 100));
      expect(sets(), hasLength(2));
      for (var i = 0; i < 2; i++) {
        await g.moveBy(const Offset(8, 0));
        await t.pump(const Duration(milliseconds: 10));
      }
      final before = sets().length;
      await g.up();
      await t.pump();
      expect(sets().length, before + 1, reason: 'a final one on release');
      expect(sets().last['blur'], c.scene.filters.blur);
      await t.pump(const Duration(milliseconds: 500));
      expect(sets().length, before + 1, reason: 'nothing more is waiting');
      // The sliders' value label shows it.
      expect(
        t.widget<Text>(find.byKey(const ValueKey('values-blur-value'))).data,
        '${c.scene.filters.blur.toStringAsFixed(1)} px',
      );
    });

    testWidgets('a failed send shows what the TV has and says so', (t) async {
      failWith = const HubError(HubErrorCode.invalid, 'Nope');
      await pumpPanel(t);
      await t.tap(find.byKey(const ValueKey('values-greyscale')));
      await t.pump();
      await t.pump();
      expect(c.scene.filters.greyscale, isFalse);
      expect(toasts, contains('Nope'));
    });
  });

  group('hold to compare', () {
    testWidgets('press sends peek, repeats every 2 s, release stops it', (
      t,
    ) async {
      await pumpPanel(t);
      final g = await t.startGesture(
        t.getCenter(find.byKey(const ValueKey('values-compare'))),
      );
      await t.pump();
      expect(peeks().last['on'], true);
      expect(c.peek.value, isTrue, reason: 'the phone preview shows it too');
      expect(find.text('Showing the original'), findsOneWidget);
      final n = peeks().length;
      await t.pump(const Duration(seconds: 2));
      expect(peeks().length, n + 1);
      expect(peeks().last['on'], true);
      await t.pump(const Duration(seconds: 2));
      expect(peeks().length, n + 2);
      await g.up();
      await t.pump();
      expect(peeks().last['on'], false);
      expect(c.peek.value, isFalse);
      final after = peeks().length;
      await t.pump(const Duration(seconds: 6));
      expect(peeks().length, after, reason: 'no more refreshes');
    });

    testWidgets('a cancelled touch releases', (t) async {
      await pumpPanel(t);
      final g = await t.startGesture(
        t.getCenter(find.byKey(const ValueKey('values-compare'))),
      );
      await t.pump();
      await g.cancel();
      await t.pump();
      expect(peeks().last['on'], false);
      expect(c.peek.value, isFalse);
    });

    testWidgets('closing the panel while held releases', (t) async {
      await pumpPanel(t);
      await t.startGesture(
        t.getCenter(find.byKey(const ValueKey('values-compare'))),
      );
      await t.pump();
      expect(c.peek.value, isTrue);
      await t.pumpWidget(const SizedBox());
      expect(peeks().last['on'], false);
      expect(c.peek.value, isFalse);
    });

    test('another phone holding shows the original here too', () {
      c.debugHandleEvent({'t': 'filters.peek', 'by': 'p2', 'on': true});
      expect(c.peek.value, isTrue);
      c.debugHandleEvent({'t': 'filters.peek', 'by': 'p3', 'on': true});
      c.debugHandleEvent({'t': 'filters.peek', 'by': 'p2', 'on': false});
      expect(c.peek.value, isTrue, reason: 'p3 still holds');
      c.debugHandleEvent({'t': 'filters.peek', 'by': 'p3', 'on': false});
      expect(c.peek.value, isFalse);
    });

    test('a snapshot taken during a peek starts with it on', () {
      c.debugHandleSnapshot({
        'modules': {
          'scene': {
            'scene': const Scene(imageId: 'img').toJson(),
            'history': {'undo': 0, 'redo': 0},
            'peeking': true,
          },
        },
      });
      expect(c.peek.value, isTrue);
      // Another phone's release does not end a holder we do not know...
      c.debugHandleEvent({
        't': 'filters.peek',
        'by': 'p2',
        'on': false,
        'peeking': true,
      });
      expect(c.peek.value, isTrue);
      // ...the TV saying nobody peeks does.
      c.debugHandleEvent({
        't': 'filters.peek',
        'by': 'p2',
        'on': false,
        'peeking': false,
      });
      expect(c.peek.value, isFalse);
      c.debugHandleSnapshot({
        'modules': {
          'scene': {
            'scene': const Scene(imageId: 'img').toJson(),
            'history': {'undo': 0, 'redo': 0},
            'peeking': false,
          },
        },
      });
      expect(c.peek.value, isFalse);
    });
  });

  group('chips', () {
    List<String> labels() => [for (final ch in filterChips(c)) ch.label];

    test('one chip per active filter, nothing when off', () {
      expect(filterChips(c), isEmpty);
      c.scene = c.scene.copyWith(
        filters: const Filters(
          greyscale: true,
          posterize: 3,
          blur: 5,
          contrast: 1.3,
          edge: 0.5,
          invert: true,
          split: true,
        ),
      );
      expect(labels(), [
        'Greyscale',
        'Notan 3',
        'Squint',
        'Contrast',
        'Outline',
        'Invert',
        'Side by side',
      ]);
    });

    test('x clears just that filter', () async {
      c.scene = c.scene.copyWith(
        filters: const Filters(greyscale: true, posterize: 3, blur: 5),
      );
      final chip = filterChips(c).firstWhere((x) => x.label == 'Notan 3');
      chip.onClear();
      await Future<void>.delayed(Duration.zero);
      expect(sets().last, {'t': 'filters.set', 'posterize': 0});
      expect(c.scene.filters, const Filters(greyscale: true, blur: 5));
      filterChips(c).firstWhere((x) => x.label == 'Squint').onClear();
      expect(c.scene.filters, const Filters(greyscale: true));
    });

    testWidgets('chips are shown over the preview', (t) async {
      c.scene = c.scene.copyWith(filters: const Filters(posterize: 3));
      final registry = buildToolRegistry();
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: c,
              builder: (context, _) =>
                  ActiveToolChips(chips: registry.chips(c)),
            ),
          ),
        ),
      );
      expect(find.text('Notan 3'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('chip-filter-notan')));
      await t.pump();
      expect(c.scene.filters.isOff, isTrue);
      expect(find.text('Notan 3'), findsNothing);
    });

    test('side by side clears with its chip', () {
      c.scene = c.scene.copyWith(filters: const Filters(split: true));
      filterChips(c).single.onClear();
      expect(c.scene.filters.split, isFalse);
    });
  });

  group('reset', () {
    testWidgets('the panel Reset switches every filter off', (t) async {
      c.scene = c.scene.copyWith(
        filters: const Filters(
          greyscale: true,
          posterize: 4,
          thresholds: [0.2, 0.4, 0.8],
          blur: 5,
          split: true,
        ),
      );
      final panel = valuesPanel();
      await panel.onReset!(
        ToolPanelContext(controller: c, online: true, close: () {}),
      );
      final r = sets().last;
      expect(r['greyscale'], false);
      expect(r['posterize'], 0);
      expect(r['split'], false);
      expect(r['thresholds'], isNull);
      expect(c.scene.filters.isOff, isTrue);
    });

    testWidgets('nothing to reset sends nothing', (t) async {
      await valuesPanel().onReset!(
        ToolPanelContext(controller: c, online: true, close: () {}),
      );
      expect(sets(), isEmpty);
    });
  });

  group('events from the TV', () {
    Map<String, dynamic> changed(Map<String, Object?> f, String by) => {
      't': 'event',
      'module': 'scene',
      'kind': 'filters.changed',
      'data': {'filters': f, 'by': by, 'rev': 9, 'history': {}},
    };

    test('another phone changed the filters: shown here', () {
      c.debugHandleEvent(changed(const Filters(posterize: 4).toJson(), 'p2'));
      expect(c.scene.filters.posterize, 4);
      expect(c.scene.rev, 9);
    });

    test('our own echo does not move a slider that is still being dragged', () {
      c.filtersLive({'blur': 7});
      c.filtersLive({'blur': 9});
      c.debugHandleEvent(changed(const Filters(blur: 7).toJson(), 'me'));
      expect(c.scene.filters.blur, 9);
    });

    test('undo and a restored scene bring the filters back', () {
      c.filtersLive({'blur': 9});
      c.debugHandleEvent({
        't': 'event',
        'module': 'scene',
        'kind': 'scene.restored',
        'data': {
          'scene': const Scene(imageId: 'img', rev: 3).toJson(),
          'by': 'p2',
          'rev': 3,
          'history': {},
        },
      });
      expect(c.scene.filters.isOff, isTrue);
    });
  });

  group('preview', () {
    testWidgets('the preview draws through the filters and the peek flag', (
      t,
    ) async {
      final img = (await t.runAsync(
        () => createTestImage(width: 160, height: 90),
      ))!;
      c.scene = const Scene(
        imageId: 'img',
        rev: 1,
        filters: Filters(greyscale: true),
      );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: c,
              builder: (context, _) => Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 320,
                  child: ScenePreview(controller: c, loader: (_) async => img),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      await t.pump();
      final shown = t.widget<FilteredImage>(find.byType(FilteredImage));
      expect(shown.filters.greyscale, isTrue);
      expect(shown.peek, same(c.peek));
      // A slider move reaches the preview at once.
      c.filtersLive({'blur': 6});
      await t.pump();
      expect(
        t.widget<FilteredImage>(find.byType(FilteredImage)).filters.blur,
        6,
      );
      await t.pump(const Duration(milliseconds: 200));
    });
  });

  group('review fixes', () {
    testWidgets('a slider near neutral snaps to it and the filter is off', (
      t,
    ) async {
      c.scene = c.scene.copyWith(filters: const Filters(contrast: 1.5));
      await pumpPanel(t);
      Slider slider(String id) =>
          t.widget<Slider>(find.byKey(ValueKey('values-$id')));
      slider('contrast').onChanged!(1.015);
      await t.pump();
      expect(c.scene.filters.contrast, 1.0);
      expect(sets().last['contrast'], 1.0);
      slider('brightness').onChanged!(-0.019);
      slider('saturation').onChanged!(0.99);
      await t.pump();
      expect(c.scene.filters.brightness, 0.0);
      expect(c.scene.filters.saturation, 1.0);
      expect(c.scene.filters.isOff, isTrue);
      expect(filterChips(c), isEmpty);
      expect(
        t
            .widget<ChoiceChip>(
              find.byKey(const ValueKey('values-preset-original')),
            )
            .selected,
        isTrue,
      );
      slider('contrast').onChanged!(1.05);
      await t.pump();
      expect(c.scene.filters.contrast, 1.05);
      await t.pump(const Duration(milliseconds: 200));
    });

    testWidgets('squint label shows one decimal', (t) async {
      c.scene = c.scene.copyWith(filters: const Filters(blur: 0.5));
      await pumpPanel(t);
      expect(find.text('0.5 px'), findsOneWidget);
    });

    test(
      'preset names: unique ignoring case, none built in, none while off',
      () {
        expect(settings.savePreset('Dark', const Filters(blur: 2)), isTrue);
        expect(settings.savePreset('dark', const Filters(blur: 5)), isTrue);
        expect(settings.value.filterPresets, hasLength(1));
        expect(settings.value.filterPresets.single.name, 'dark');
        expect(settings.value.filterPresets.single.filters.blur, 5);
        for (final n in [
          'original',
          'GREYSCALE',
          'Values (notan 3)',
          'squint',
        ]) {
          expect(
            settings.savePreset(n, const Filters(blur: 2)),
            isFalse,
            reason: n,
          );
        }
        expect(settings.savePreset('Nothing', Filters.off), isFalse);
        expect(
          settings.savePreset('Only split', const Filters(split: true)),
          isFalse,
        );
        expect(settings.value.filterPresets, hasLength(1));
      },
    );

    testWidgets('Save as preset is off while every filter is off', (t) async {
      await pumpPanel(t);
      expect(
        t
            .widget<OutlinedButton>(
              find.byKey(const ValueKey('values-save-preset')),
            )
            .onPressed,
        isNull,
      );
    });

    test(
      'stored presets with damaged filters, duplicates, built-in names go',
      () {
        final s = PhoneSettings.fromJson({
          'filterPresets': [
            {
              'name': 'A',
              'filters': {'blur': 5},
            },
            {
              'name': 'a',
              'filters': {'blur': 6},
            },
            {
              'name': 'Bad',
              'filters': {'blur': 'x'},
            },
            {
              'name': 'Bad2',
              'filters': {
                'posterize': 3,
                'thresholds': [0.9, 0.1],
              },
            },
            {'name': 'Off', 'filters': {}},
            {
              'name': 'squint',
              'filters': {'blur': 3},
            },
            {
              'name': 'Fine',
              'filters': {'greyscale': true, 'junk': 1},
            },
          ],
        }, units: LengthUnits.cm);
        expect([for (final p in s.filterPresets) p.name], ['A', 'Fine']);
      },
    );

    testWidgets('a disconnect during a hold releases it and stops refreshes', (
      t,
    ) async {
      await pumpPanel(t);
      final g = await t.startGesture(
        t.getCenter(find.byKey(const ValueKey('values-compare'))),
      );
      await t.pump();
      expect(c.peek.value, isTrue);
      client.state.value = const HubClientState(
        phase: HubConnectionPhase.offline,
      );
      await t.pump();
      expect(c.peek.value, isFalse);
      expect(peeks().last['on'], false);
      final n = peeks().length;
      await t.pump(const Duration(seconds: 7));
      expect(peeks().length, n, reason: 'the refresh timer is stopped');
      await g.up();
      await t.pump();
    });

    testWidgets('a remote holder lapses 8 s after its last refresh', (t) async {
      c.debugHandleEvent({'t': 'filters.peek', 'by': 'p2', 'on': true});
      expect(c.peek.value, isTrue);
      await t.pump(const Duration(seconds: 5));
      c.debugHandleEvent({'t': 'filters.peek', 'by': 'p2', 'on': true});
      await t.pump(const Duration(seconds: 5));
      expect(c.peek.value, isTrue, reason: 'refreshed 5 s ago');
      await t.pump(const Duration(seconds: 4));
      expect(c.peek.value, isFalse, reason: 'missed release: it expired');
    });

    testWidgets('waiting thresholds survive a same band count only', (t) async {
      c.scene = c.scene.copyWith(
        filters: const Filters(posterize: 3, thresholds: [0.3, 0.6]),
      );
      // Start a send gap, then queue thresholds, then notan.
      c.filtersLive({'blur': 1});
      c.filtersLive({
        'thresholds': [0.2, 0.7],
      });
      await c.setFilters({'posterize': 3});
      expect(sets().last['thresholds'], [0.2, 0.7], reason: 'same count');
      expect(c.scene.filters.thresholds, [0.2, 0.7]);

      c.filtersLive({'blur': 2});
      c.filtersLive({
        'thresholds': [0.25, 0.5],
      });
      await c.setFilters({'posterize': 4});
      expect(sets().last.containsKey('thresholds'), isFalse);
      expect(sets().last['posterize'], 4);
      expect(c.scene.filters.thresholds, isNull);
      await t.pump(const Duration(milliseconds: 300));
    });

    testWidgets('a reconnect snapshot clears what was waiting to be sent', (
      t,
    ) async {
      c.filtersLive({'blur': 1});
      c.filtersLive({'blur': 5});
      final n = sets().length;
      c.debugHandleSnapshot({
        'modules': {
          'scene': {
            'scene': const Scene(imageId: 'img').toJson(),
            'history': {'undo': 0, 'redo': 0},
          },
        },
      });
      await t.pump(const Duration(milliseconds: 300));
      expect(sets().length, n, reason: 'nothing stale was sent afterwards');
      expect(c.scene.filters.isOff, isTrue);
    });

    testWidgets('a failed send puts back what the TV has, not off', (t) async {
      c.debugHandleEvent({
        't': 'event',
        'module': 'scene',
        'kind': 'filters.changed',
        'data': {
          'filters': const Filters(blur: 4).toJson(),
          'by': 'p2',
          'rev': 2,
        },
      });
      expect(c.scene.filters.blur, 4);
      failWith = const HubError(HubErrorCode.invalid, 'Nope');
      expect(await c.setFilters({'greyscale': true}), isFalse);
      expect(c.scene.filters, const Filters(blur: 4));
      await t.pump();
      expect(toasts, contains('Nope'));
    });
  });
}
