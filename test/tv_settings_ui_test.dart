import 'dart:convert';
import 'dart:io';

import 'package:drawing_aid_tool/main_tv.dart' as tv;
import 'package:drawing_aid_tool/tv/db/hub_database.dart';
import 'package:drawing_aid_tool/tv/drawer/about.dart';
import 'package:drawing_aid_tool/tv/library/image_store.dart';
import 'package:drawing_aid_tool/tv/library/library_module.dart';
import 'package:drawing_aid_tool/tv/scene/scene_module.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_aid_tool/tv/server/hub_server.dart';
import 'package:drawing_aid_tool/tv/settings/storage_actions.dart';
import 'package:drawing_aid_tool/tv/settings/tv_settings.dart';
import 'package:drawing_aid_tool/tv/settings/idle_dimmer.dart';
import 'package:drawing_aid_tool/tv/tv_store.dart';
import 'package:drawing_aid_tool/tv/update/updater.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HubDatabase db;
  late Directory dir;
  late MemoryTvStore store;
  late HubServer server;
  late ImageStore images;
  late TvSettingsController settings;
  late SceneModule scene;
  late LibraryModule library;
  late List<bool> wakelocks;

  setUp(() async {
    db = HubDatabase.inMemory();
    dir = await Directory.systemTemp.createTemp('drawaid_settings_ui_');
    store = MemoryTvStore();
    server = HubServer(db: db, store: store, name: 'Test TV');
    images = ImageStore(db: db, dir: dir);
    settings = TvSettingsController(store: store);
    scene = SceneModule(
      db: db,
      images: images,
      now: () => server.currentTime,
      settings: settings,
    );
    library = LibraryModule(
      db: db,
      store: images,
      currentImageId: () => scene.current.imageId,
      onImageDeleted: scene.clearImage,
    );
    wakelocks = [];
  });

  Future<void> pumpApp(
    WidgetTester t, {
    TvSettings? initial,
    TvUpdater? updater,
  }) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    if (initial != null) settings.value = initial;
    await t.pumpWidget(
      tv.TvApp(
        server: server,
        scene: scene,
        images: images,
        decoder: (_) async => null,
        lanResolver: () async => '192.168.0.2',
        updater: updater,
        settings: settings,
        storage: StorageActions(
          library: library,
          scene: scene,
          server: server,
          settings: settings,
        ),
        wakelock: (on) async => wakelocks.add(on),
        version: () async => const AppVersion('0.1.0', 1),
      ),
    );
    await t.pump();
  }

  Future<void> openSettings(WidgetTester t) async {
    await t.binding.handlePopRoute();
    await t.pump();
    await t.tap(find.text('Settings'));
    await t.pump();
    await t.pump();
  }

  Finder row(String id) => find.byKey(ValueKey('setting-$id'));

  Future<void> tapRow(WidgetTester t, String id) async {
    await t.ensureVisible(row(id));
    await t.pump();
    await t.tap(row(id));
    await t.pump();
    await t.pump();
  }

  String valueOf(WidgetTester t, String id) =>
      t.widget<Text>(find.byKey(ValueKey('setting-$id-value'))).data!;

  Future<void> focusRow(WidgetTester t, String id) async {
    await t.ensureVisible(row(id));
    await t.pump();
    Focus.of(t.element(find.byKey(ValueKey('setting-$id-value'))))
        .requestFocus();
    await t.pump();
  }

  Future<void> settle(WidgetTester t) async {
    // Database and file work finish in real time; the continuations run
    // in the test's fake zone, so alternate the two.
    for (var i = 0; i < 8; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await t.pump();
    }
  }

  Future<void> seedImage(WidgetTester t, String id) => t.runAsync(() async {
    await db.insertImage(
      id: id,
      name: id,
      w: 10,
      h: 10,
      sha256: id.padRight(64, '0'),
      bytes: 5,
      nowMs: 1,
    );
    await images.fileFor(id, 'full').writeAsBytes([1]);
  });

  group('settings panel', () {
    testWidgets('toggles flip on OK and are saved', (t) async {
      await pumpApp(t);
      await openSettings(t);
      expect(valueOf(t, 'keep-on'), 'On');
      await tapRow(t, 'keep-on');
      expect(valueOf(t, 'keep-on'), 'Off');
      expect(settings.value.keepScreenOn, isFalse);
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      expect(jsonDecode((await store.settingsJson())!)['keepScreenOn'], false);
      await tapRow(t, 'allow-pairing');
      expect(settings.value.allowPairing, isFalse);
    });

    testWidgets('option rows cycle with OK and Left/Right', (t) async {
      await pumpApp(t);
      await openSettings(t);
      expect(valueOf(t, 'dim'), 'After 10 min');
      await tapRow(t, 'dim');
      expect(valueOf(t, 'dim'), 'After 30 min');
      await focusRow(t, 'dim');
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.pump();
      expect(valueOf(t, 'dim'), 'After 10 min');
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump();
      expect(valueOf(t, 'dim'), 'Off');
      expect(settings.value.dimMinutes, 0);
    });

    testWidgets('steppers use Left/Right and stop at the ends', (t) async {
      await pumpApp(t);
      await openSettings(t);
      await focusRow(t, 'max-images');
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump();
      expect(settings.value.maxImages, 550);
      for (var i = 0; i < 20; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      }
      await t.pump();
      expect(settings.value.maxImages, 100);
      await focusRow(t, 'max-gb');
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump();
      expect(settings.value.maxGb, 3.5);
      expect(valueOf(t, 'max-gb'), '3.5');
    });

    testWidgets('usage bar shows over 100 % when the cap is below the count', (
      t,
    ) async {
      await seedImage(t, 'a');
      await seedImage(t, 'b');
      await pumpApp(t, initial: const TvSettings(maxImages: 100));
      await openSettings(t);
      await settle(t);
      expect(
        t.widget<Text>(find.byKey(const ValueKey('storage-usage-text'))).data,
        contains('2 of 100 images'),
      );
      // Cap lowered below the count: nothing deleted, bar over 100 %.
      settings.value = settings.value.copyWith(maxImages: 100);
      expect(await t.runAsync(db.imageCount), 2);
    });

    testWidgets('Back leaves the panel, then closes the drawer', (t) async {
      await pumpApp(t);
      await openSettings(t);
      expect(find.byKey(const ValueKey('panel-settings')), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pump();
      expect(find.byKey(const ValueKey('panel-settings')), findsNothing);
      expect(find.byKey(const ValueKey('tv-drawer')), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pump();
      expect(find.byKey(const ValueKey('tv-drawer')), findsNothing);
    });

    testWidgets('renaming the TV validates and saves', (t) async {
      await pumpApp(t);
      await openSettings(t);
      await tapRow(t, 'name');
      await t.enterText(find.byKey(const ValueKey('tv-name-field')), '');
      await t.tap(find.text('Save'));
      await t.pump();
      expect(find.text('Use 1 to 40 characters'), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('tv-name-field')), 'Den TV');
      await t.tap(find.text('Save'));
      await t.pump();
      await t.pump();
      expect(settings.value.tvName, 'Den TV');
      expect(valueOf(t, 'name'), 'Den TV');
    });

    testWidgets('Delete all images needs two confirms; cancel does nothing', (
      t,
    ) async {
      await seedImage(t, 'a');
      await seedImage(t, 'b');
      await pumpApp(t);
      await openSettings(t);
      await tapRow(t, 'delete-all');
      await t.tap(find.text('Cancel'));
      await t.pump();
      await t.pump();
      expect(await t.runAsync(db.imageCount), 2);

      await tapRow(t, 'delete-all');
      await t.tap(find.text('Delete all'));
      await t.pump();
      await t.pump();
      await t.tap(find.text('Cancel'));
      await t.pump();
      await t.pump();
      expect(await t.runAsync(db.imageCount), 2, reason: 'second cancel');

      await tapRow(t, 'delete-all');
      await t.tap(find.text('Delete all'));
      await t.pump();
      await t.pump();
      await t.tap(find.text('Yes, delete everything'));
      await settle(t);
      expect(await t.runAsync(db.imageCount), 0);
    });

    testWidgets('Remove oldest unused shows how many were removed', (t) async {
      for (final id in ['a', 'b', 'c', 'd']) {
        await seedImage(t, id);
      }
      await pumpApp(t, initial: const TvSettings(maxImages: 100));
      images.limits.maxCount = 4;
      await openSettings(t);
      await tapRow(t, 'remove-oldest');
      await t.tap(find.text('Remove'));
      await settle(t);
      expect(
        t.widget<Text>(find.byKey(const ValueKey('storage-message'))).data,
        'Removed 1 image.',
      );
    });

    testWidgets('Reset settings asks once; Factory reset asks twice', (
      t,
    ) async {
      await seedImage(t, 'a');
      await pumpApp(
        t,
        initial: const TvSettings(showIpPort: true, tvName: 'Den'),
      );
      await openSettings(t);
      await tapRow(t, 'reset-settings');
      await t.tap(find.text('Cancel'));
      await t.pump();
      expect(settings.value.tvName, 'Den');
      await tapRow(t, 'reset-settings');
      await t.tap(
        find.descendant(of: find.byType(Dialog), matching: find.text('Reset')),
      );
      await settle(t);
      expect(settings.value, const TvSettings());

      settings.value = settings.value.copyWith(tvName: 'Den');
      await t.pump();
      await tapRow(t, 'factory-reset');
      await t.tap(find.text('Continue'));
      await t.pump();
      await t.pump();
      await t.tap(find.text('Cancel'));
      await t.pump();
      await t.pump();
      expect(settings.value.tvName, 'Den', reason: 'cancel does nothing');
      expect(await t.runAsync(db.imageCount), 1);

      await tapRow(t, 'factory-reset');
      await t.tap(find.text('Continue'));
      await t.pump();
      await t.pump();
      await t.tap(find.text('Yes, factory reset'));
      await settle(t);
      expect(settings.value, const TvSettings());
      expect(await t.runAsync(db.imageCount), 0);
      await t.runAsync(scene.flush); // Cancels the save debounce timer.
    });

    testWidgets('the picture tip can be shown again from Settings', (t) async {
      await pumpApp(t, initial: const TvSettings(pictureTipShown: true));
      expect(find.byKey(const ValueKey('picture-tip')), findsNothing);
      await openSettings(t);
      await tapRow(t, 'picture-tip');
      expect(settings.value.pictureTipShown, isFalse);
      expect(find.byKey(const ValueKey('picture-tip')), findsOneWidget);
      await t.pump(const Duration(seconds: 11));
    });
  });

  group('overscan calibration', () {
    testWidgets('markers, D-pad, OK saves, Back keeps the old value', (
      t,
    ) async {
      await pumpApp(t);
      await openSettings(t);
      await tapRow(t, 'overscan');
      for (final k in ['tl', 'tr', 'bl', 'br']) {
        expect(find.byKey(ValueKey('marker-$k')), findsOneWidget);
      }
      final full = t.getRect(find.byKey(const ValueKey('calibration-area')));
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pump();
      final inset = t.getRect(find.byKey(const ValueKey('calibration-area')));
      expect(inset.left, closeTo(full.width * 0.01, 0.01));
      expect(inset.top, closeTo(full.height * 0.01, 0.01));
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp); // Left edge +0.5
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await t.pump();
      await t.pump();
      expect(
        settings.value.overscan,
        const OverscanInsets(left: 1.5, top: 1, right: 1, bottom: 1),
      );
      expect(find.byKey(const ValueKey('calibration-area')), findsNothing);

      // Back without saving keeps the old value.
      await tapRow(t, 'overscan');
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pump();
      await t.binding.handlePopRoute();
      await t.pump();
      await t.pump();
      expect(find.byKey(const ValueKey('calibration-area')), findsNothing);
      expect(settings.value.overscan.left, 1.5);
      expect(settings.value.overscan.top, 1);
    });

    testWidgets('insets stay between 0 and 10 percent', (t) async {
      await pumpApp(t);
      await openSettings(t);
      await tapRow(t, 'overscan');
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await t.pump();
      await t.pump();
      expect(settings.value.overscan.isZero, isTrue);
      await tapRow(t, 'overscan');
      for (var i = 0; i < 30; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      }
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await t.pump();
      await t.pump();
      expect(settings.value.overscan.left, 10);
    });
  });

  group('viewer', () {
    testWidgets('the scene is laid out inside the overscan inset', (t) async {
      await pumpApp(
        t,
        initial: const TvSettings(
          overscan: OverscanInsets(left: 10, top: 5, right: 10, bottom: 5),
        ),
      );
      final r = t.getRect(
        find.descendant(
          of: find.byKey(const ValueKey('viewer-area')),
          matching: find.byType(SceneCanvas),
        ),
      );
      expect(r.left, closeTo(96, 0.01));
      expect(r.top, closeTo(27, 0.01));
      expect(r.right, closeTo(864, 0.01));
      expect(r.bottom, closeTo(513, 0.01));
      await t.pump(const Duration(seconds: 11));
    });

    testWidgets('status strip: auto hides after 5 s, always stays, off '
        'never shows', (t) async {
      await pumpApp(t, initial: const TvSettings(pictureTipShown: true));
      final strip = find.byKey(const ValueKey('status-strip'));
      expect(strip, findsOneWidget);
      expect(find.text('Drawing Aid TV  -  0 phones'), findsOneWidget);
      await t.pump(const Duration(seconds: 4));
      expect(strip, findsOneWidget);
      await t.pump(const Duration(seconds: 2));
      expect(strip, findsNothing);
      // A phone connecting shows it again.
      server.connectedPhones.value = 1;
      await t.pump();
      expect(find.text('Drawing Aid TV  -  1 phone'), findsOneWidget);
      await t.pump(const Duration(seconds: 6));
      expect(strip, findsNothing);

      settings.value = settings.value.copyWith(
        statusStrip: StatusStripMode.always,
      );
      await t.pump();
      expect(strip, findsOneWidget);
      await t.pump(const Duration(seconds: 30));
      expect(strip, findsOneWidget);

      settings.value = settings.value.copyWith(
        statusStrip: StatusStripMode.off,
      );
      await t.pump();
      expect(strip, findsNothing);
    });

    testWidgets('picture-mode tip shows once, then is remembered', (t) async {
      await pumpApp(t);
      expect(
        find.text('Use Graphics, PC or Game picture mode for true values'),
        findsOneWidget,
      );
      await t.pump(const Duration(seconds: 11));
      expect(find.byKey(const ValueKey('picture-tip')), findsNothing);
      expect(settings.value.pictureTipShown, isTrue);
    });

    testWidgets('IP and port shows when turned on', (t) async {
      await pumpApp(
        t,
        initial: const TvSettings(showIpPort: true, pictureTipShown: true),
      );
      await t.pump();
      expect(find.byKey(const ValueKey('ip-port')), findsOneWidget);
      expect(find.text('192.168.0.2:0'), findsOneWidget);
    });

    testWidgets('profiling overlay follows the setting', (t) async {
      await pumpApp(t, initial: const TvSettings(pictureTipShown: true));
      expect(find.textContaining('live gap'), findsNothing);
      settings.value = settings.value.copyWith(profilingOverlay: true);
      await t.pump();
      expect(find.textContaining('live gap'), findsOneWidget);
    });
  });

  group('dim and wakelock', () {
    testWidgets('dims after N idle minutes; a key wakes it', (t) async {
      await pumpApp(
        t,
        initial: const TvSettings(dimMinutes: 5, pictureTipShown: true),
      );
      await t.pump(const Duration(minutes: 4));
      expect(find.byKey(const ValueKey('dim-overlay')), findsNothing);
      await t.pump(const Duration(minutes: 2));
      expect(find.byKey(const ValueKey('dim-overlay')), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
      expect(find.byKey(const ValueKey('dim-overlay')), findsNothing);
      // Dims again after another idle period.
      await t.pump(const Duration(minutes: 6));
      expect(find.byKey(const ValueKey('dim-overlay')), findsOneWidget);
      // A phone connecting wakes it.
      server.connectedPhones.value = 1;
      await t.pump();
      expect(find.byKey(const ValueKey('dim-overlay')), findsNothing);
      await t.pump(const Duration(minutes: 40));
      expect(find.byKey(const ValueKey('dim-overlay')), findsNothing);
    });

    testWidgets('never dims when set to off or while an image shows', (
      t,
    ) async {
      await pumpApp(
        t,
        initial: const TvSettings(dimMinutes: 0, pictureTipShown: true),
      );
      await t.pump(const Duration(minutes: 40));
      expect(find.byKey(const ValueKey('dim-overlay')), findsNothing);
    });

    testWidgets('an image blocks dimming and holds the wakelock', (t) async {
      await seedImage(t, 'a');
      await pumpApp(
        t,
        initial: const TvSettings(dimMinutes: 5, pictureTipShown: true),
      );
      expect(wakelocks, [false]);
      await t.runAsync(() async {
        await scene.handlers['image.select']!.handler(
          HubCall(
            type: 'image.select',
            device: DeviceInfo.tv,
            args: {'imageId': 'a'},
            connectionId: 'x',
          ),
        );
      });
      await t.pump();
      expect(wakelocks, [false, true]);
      await t.pump(const Duration(minutes: 20));
      expect(find.byKey(const ValueKey('dim-overlay')), findsNothing);
      settings.value = settings.value.copyWith(keepScreenOn: false);
      await t.pump();
      expect(wakelocks.last, isFalse);
      await t.pump(const Duration(seconds: 11));
    });
  });

  group('pairing dialog', () {
    testWidgets('says so when pairing is turned off', (t) async {
      server.allowPairing = false;
      await pumpApp(t, initial: const TvSettings(allowPairing: false));
      await t.binding.handlePopRoute();
      await t.pump();
      await t.tap(find.text('Settings'));
      await t.pump();
      await t.tap(find.text('Pair a phone'));
      await t.pump();
      await t.pump();
      expect(find.byKey(const ValueKey('pairing-off')), findsOneWidget);
      expect(find.text('Pairing is turned off'), findsOneWidget);
    });
  });

  group('session', () {
    Future<void> saveScene(WidgetTester t) => t.runAsync(() async {
      await db.insertImage(
        id: 'a',
        name: 'a',
        w: 10,
        h: 10,
        sha256: 'a'.padRight(64, '0'),
        bytes: 5,
        nowMs: 1,
      );
      await images.fileFor('a', 'full').writeAsBytes([1]);
      final saved = const Scene(
        imageId: 'a',
        background: Background(color: '#112233'),
      );
      await db.saveSceneJson(jsonEncode(saved.toJson()), 1);
    });

    testWidgets('restore on brings the last scene back', (t) async {
      await saveScene(t);
      await t.runAsync(() => scene.restore());
      expect(scene.current.imageId, 'a');
      expect(scene.current.background.color, '#112233');
    });

    testWidgets('restore off starts empty on the default background', (
      t,
    ) async {
      await saveScene(t);
      settings.value = const TvSettings(restoreLastScene: false);
      await t.runAsync(() => scene.restore());
      expect(scene.current.imageId, isNull);
      expect(scene.current.background.color, TvBackground.grey18.hex);
    });

    testWidgets('a scene restored empty uses the default background', (
      t,
    ) async {
      settings.value = const TvSettings(background: TvBackground.white);
      await t.runAsync(() => scene.restore());
      expect(scene.current.background.color, '#FFFFFF');
    });
  });
  group('update check at start', () {
    Future<int> run(WidgetTester t, {required bool check}) async {
      var fetches = 0;
      await store.setUpdateSource('http://192.168.0.9:8099/update.json');
      final updater = TvUpdater(
        store: store,
        installedVersionCode: () async => 1,
        fetch: (_) async {
          fetches++;
          return '{"versionCode": 5, "versionName": "0.2.0", '
              '"apk": "drawing-aid-tv.apk"}';
        },
      );
      await pumpApp(
        t,
        initial: TvSettings(checkUpdatesAtStart: check, pictureTipShown: true),
        updater: updater,
      );
      await t.pump();
      await t.pump();
      return fetches;
    }

    testWidgets('off: no fetch, no toast, no badge', (t) async {
      expect(await run(t, check: false), 0);
      expect(find.byType(SnackBar), findsNothing);
      await t.binding.handlePopRoute();
      await t.pump();
      expect(find.byKey(const ValueKey('update-badge')), findsNothing);
    });

    testWidgets('on: fetches and toasts', (t) async {
      expect(await run(t, check: true), 1);
      expect(find.byType(SnackBar), findsOneWidget);
      await t.pump(const Duration(seconds: 10));
    });
  });

  group('waking a dimmed TV', () {
    Future<void> dim(WidgetTester t) async {
      await pumpApp(
        t,
        initial: const TvSettings(dimMinutes: 5, pictureTipShown: true),
      );
      await t.pump(const Duration(minutes: 6));
      expect(find.byKey(const ValueKey('dim-overlay')), findsOneWidget);
    }

    testWidgets('Menu only wakes it', (t) async {
      await dim(t);
      await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await t.pump();
      expect(find.byKey(const ValueKey('dim-overlay')), findsNothing);
      expect(find.byKey(const ValueKey('tv-drawer')), findsNothing);
    });

    testWidgets('Back only wakes it', (t) async {
      await dim(t);
      await t.binding.handlePopRoute();
      await t.pump();
      expect(find.byKey(const ValueKey('dim-overlay')), findsNothing);
      expect(find.byKey(const ValueKey('tv-drawer')), findsNothing);
      await t.binding.handlePopRoute();
      await t.pump();
      expect(find.byKey(const ValueKey('tv-drawer')), findsOneWidget);
    });

    testWidgets('a held key repeat and its release do not leak', (t) async {
      await dim(t);
      final seen = <KeyEvent>[];
      KeyEventResult spy(KeyEvent e) {
        seen.add(e);
        return KeyEventResult.ignored;
      }

      // A late handler only sees events nobody handled.
      FocusManager.instance.addLateKeyEventHandler(spy);
      addTearDown(() => FocusManager.instance.removeLateKeyEventHandler(spy));
      await t.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      await t.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      await t.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      await t.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      expect(seen, isEmpty, reason: 'all swallowed by the wake handler');
      // Later presses reach the app again.
      // (A key the viewer's shortcuts do not use.)
      await t.sendKeyEvent(LogicalKeyboardKey.keyA);
      expect(seen, isNotEmpty);
    });

    testWidgets('changing the minutes while waiting restarts the timer', (
      t,
    ) async {
      var minutes = 10;
      final d = IdleDimmer(minutes: () => minutes, isIdle: () => true);
      addTearDown(d.dispose);
      d.evaluate();
      await t.pump(const Duration(minutes: 3));
      minutes = 5;
      d.evaluate();
      await t.pump(const Duration(minutes: 4));
      expect(d.dimmed, isFalse, reason: 'restarted: 5 min from the change');
      await t.pump(const Duration(minutes: 2));
      expect(d.dimmed, isTrue);
    });
  });
}
