import 'dart:io';

import 'package:drawing_aid_tool/lan/advertiser.dart';
import 'package:drawing_aid_tool/main_tv.dart' as tv;
import 'package:drawing_aid_tool/tv/app_shutdown.dart';
import 'package:drawing_aid_tool/tv/db/hub_database.dart';
import 'package:drawing_aid_tool/tv/drawer/about.dart';
import 'package:drawing_aid_tool/tv/library/image_store.dart';
import 'package:drawing_aid_tool/tv/scene/scene_module.dart';
import 'package:drawing_aid_tool/tv/server/hub_server.dart';
import 'package:drawing_aid_tool/tv/tv_store.dart';
import 'package:drawing_aid_tool/tv/update/updater.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAdvertiser implements TvAdvertiser {
  bool stopped = false;

  @override
  Future<void> start({
    required String name,
    required String id,
    required int port,
  }) async {}

  @override
  Future<void> stop() async => stopped = true;
}

const _manifestNew =
    '{"versionCode": 5, "versionName": "0.2.0", "apk": "drawing-aid-tv.apk"}';
const _manifestSame =
    '{"versionCode": 1, "versionName": "0.1.0", "apk": "drawing-aid-tv.apk"}';

void main() {
  late HubDatabase db;
  late MemoryTvStore store;
  late HubServer server;
  late SceneModule scene;
  late ImageStore images;
  late _FakeAdvertiser advertiser;
  late int exits;
  late String manifestBody;
  late bool serverDown;
  late InstallResult installResult;
  late TvUpdater updater;
  late int installedCode;

  setUp(() {
    db = HubDatabase.inMemory();
    store = MemoryTvStore();
    server = HubServer(db: db, store: store, name: 'Test TV');
    images = ImageStore(db: db, dir: Directory.systemTemp);
    scene = SceneModule(db: db, images: images, now: () => server.currentTime);
    advertiser = _FakeAdvertiser();
    exits = 0;
    installedCode = 1;
    manifestBody = _manifestNew;
    serverDown = false;
    installResult = InstallResult.started;
    updater = TvUpdater(
      store: store,
      installedVersionCode: () async => installedCode,
      fetch: (_) async {
        if (serverDown) throw const SocketException('down');
        return manifestBody;
      },
      download: (uri, file, onProgress) async {},
      installer: (_) async => installResult,
      tempDir: () async => Directory.systemTemp,
    );
  });

  Future<void> pumpApp(WidgetTester t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      tv.TvApp(
        server: server,
        scene: scene,
        images: images,
        decoder: (_) async => null,
        lanResolver: () async => '192.168.0.2',
        updater: updater,
        version: () async => const AppVersion('0.1.0', 1),
        shutdown: AppShutdown(
          scene: scene,
          server: server,
          advertiser: advertiser,
          exit: () async => exits++,
        ),
      ),
    );
    await t.pump();
  }

  Future<void> openDrawer(WidgetTester t) async {
    await t.binding.handlePopRoute();
    await t.pump();
  }

  Future<void> openPanel(WidgetTester t, String item) async {
    await openDrawer(t);
    // The drawer keeps Settings, About and Exit; the rest is on the Settings
    // screen.
    if (!const ['Settings', 'About', 'Exit app'].contains(item)) {
      await t.tap(find.text('Settings'));
      await t.pump();
      await t.pump();
    }
    await t.ensureVisible(find.text(item));
    await t.pump();
    await t.tap(find.text(item));
    await t.pump();
    await t.pump();
  }

  testWidgets('Back opens the drawer with the first item focused; Back closes '
      'it and never exits', (t) async {
    await pumpApp(t);
    expect(find.byKey(const ValueKey('tv-drawer')), findsNothing);
    await openDrawer(t);
    expect(find.byKey(const ValueKey('tv-drawer')), findsOneWidget);
    for (final label in ['Settings', 'About', 'Exit app']) {
      expect(find.text(label), findsOneWidget);
    }
    // The rest moved to the Settings screen.
    for (final label in ['Pair a phone', 'Connected phones', 'Images']) {
      expect(find.text(label), findsNothing);
    }
    final focus = FocusManager.instance.primaryFocus!.context!;
    expect(
      find.descendant(
        of: find.byElementPredicate((e) => e == focus),
        matching: find.text('Settings'),
      ),
      findsOneWidget,
    );
    await t.binding.handlePopRoute();
    await t.pump();
    expect(find.byKey(const ValueKey('tv-drawer')), findsNothing);
    expect(exits, 0);
  });

  testWidgets('Menu key opens the drawer, D-pad moves down the items', (
    t,
  ) async {
    await pumpApp(t);
    await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await t.pump();
    expect(find.byKey(const ValueKey('tv-drawer')), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pump();
    final focus = FocusManager.instance.primaryFocus!.context!;
    expect(
      find.descendant(
        of: find.byElementPredicate((e) => e == focus),
        matching: find.text('About'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('nothing is cut off at the bottom: drawer and Settings fit', (
    t,
  ) async {
    await pumpApp(t);
    await openDrawer(t);
    // 1920x1080 at a ratio of 2 is 960x540 logical.
    expect(t.getBottomLeft(find.text('Exit app')).dy, lessThan(540));
    await t.tap(find.text('Settings'));
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey('settings-screen')), findsOneWidget);
    for (final label in [
      'Pair a phone',
      'Connected phones',
      'Images',
      'Preferences',
      'Remote shortcuts',
      'Check for updates',
    ]) {
      expect(
        t.getBottomLeft(find.text(label)).dy,
        lessThan(540),
        reason: label,
      );
    }
    // Back returns to the drawer.
    await t.binding.handlePopRoute();
    await t.pump();
    expect(find.byKey(const ValueKey('settings-screen')), findsNothing);
    expect(find.text('Exit app'), findsOneWidget);
  });

  testWidgets('Settings opens the settings panel', (t) async {
    await pumpApp(t);
    await openPanel(t, 'Settings');
    expect(find.byKey(const ValueKey('panel-settings')), findsOneWidget);
    expect(find.text('TV name'), findsOneWidget);
  });

  testWidgets('Exit asks first, Cancel does nothing, confirm shuts down', (
    t,
  ) async {
    await pumpApp(t);
    await openPanel(t, 'Exit app');
    expect(
      find.text('Close Drawing Aid? Connected phones will go offline.'),
      findsOneWidget,
    );
    await t.tap(find.text('Stay'));
    await t.pumpAndSettle();
    expect(exits, 0);
    expect(advertiser.stopped, isFalse);

    await t.ensureVisible(find.text('Exit app'));
    await t.pump();
    await t.tap(find.text('Exit app'));
    await t.pumpAndSettle();
    await t.tap(find.text('Exit'));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await t.pump();
    expect(exits, 1);
    expect(advertiser.stopped, isTrue);
  });

  testWidgets('Forget all phones: Cancel keeps them, confirm deletes them', (
    t,
  ) async {
    await pumpApp(t);
    await db.insertDevice(id: 'd1', name: 'Pixel', role: 'owner', nowMs: 1);
    await openPanel(t, 'Connected phones');
    await t.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('Pixel'), findsOneWidget);

    await t.tap(find.text('Forget all phones'));
    await t.pumpAndSettle();
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect((await db.allDevices()).length, 1);

    await t.tap(find.text('Forget all phones'));
    await t.pumpAndSettle();
    await t.tap(find.text('Forget all'));
    await t.pumpAndSettle();
    expect(await db.allDevices(), isEmpty);
    expect(find.text('No phones paired yet.'), findsOneWidget);
  });

  testWidgets('Check for updates: no source asks for the address', (t) async {
    await pumpApp(t);
    await openPanel(t, 'Check for updates');
    expect(find.text('Installed version: 0.1.0'), findsOneWidget);
    await t.tap(find.text('Check now'));
    await t.pump();
    await t.pump();
    expect(find.text('Enter the update address'), findsOneWidget);
    final focus = FocusManager.instance.primaryFocus!.context!;
    expect(
      find.descendant(
        of: find.byElementPredicate((e) => e == focus),
        matching: find.text('Change address'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('Check for updates: up to date, available, unreachable', (
    t,
  ) async {
    await store.setUpdateSource('http://10.0.0.5:8099/update.json');
    manifestBody = _manifestSame;
    await pumpApp(t);
    await openPanel(t, 'Check for updates');
    await t.tap(find.text('Check now'));
    await t.pump();
    await t.pump();
    expect(find.text('You have the latest version (0.1.0)'), findsOneWidget);

    manifestBody = _manifestNew;
    await t.tap(find.text('Check now'));
    await t.pump();
    await t.pump();
    expect(find.text('Update available: version 0.2.0'), findsOneWidget);
    expect(find.text('Install'), findsOneWidget);

    serverDown = true;
    updater.state.value = const UpdateState();
    await t.tap(find.text('Check now'));
    await t.pump();
    await t.pump();
    expect(
      find.textContaining(
        'Could not reach the update server at http://10.0.0.5:8099/update.json',
      ),
      findsOneWidget,
    );
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('Install shows progress and the blocked-installs help', (
    t,
  ) async {
    await store.setUpdateSource('http://10.0.0.5:8099/update.json');
    await pumpApp(t);
    await openPanel(t, 'Check for updates');
    updater.state.value = const UpdateState(
      phase: UpdatePhase.downloading,
      versionName: '0.2.0',
      progress: 0.5,
    );
    await t.pump();
    expect(find.text('Downloading 0.2.0... 50%'), findsOneWidget);
    expect(find.byKey(const ValueKey('download-progress')), findsOneWidget);

    updater.state.value = const UpdateState(
      phase: UpdatePhase.needsPermission,
      versionName: '0.2.0',
    );
    await t.pump();
    expect(find.byKey(const ValueKey('needs-permission')), findsOneWidget);
    expect(
      find.textContaining('Allow Drawing Aid to install apps'),
      findsOneWidget,
    );
  });

  testWidgets('Quiet check: newer version gives one toast and a badge', (
    t,
  ) async {
    await store.setUpdateSource('http://10.0.0.5:8099/update.json');
    await pumpApp(t);
    await t.pump();
    await t.pump();
    expect(find.textContaining('Update 0.2.0 available'), findsOneWidget);
    await openDrawer(t);
    expect(find.byKey(const ValueKey('update-badge')), findsOneWidget);
  });

  testWidgets('Quiet check without a source or on error stays silent', (
    t,
  ) async {
    await pumpApp(t);
    await t.pump();
    expect(find.byType(SnackBar), findsNothing);

    await store.setUpdateSource('http://10.0.0.5:8099/update.json');
    serverDown = true;
    final t2 = TvUpdater(
      store: store,
      installedVersionCode: () async => 1,
      fetch: (_) async => throw const SocketException('down'),
    );
    await t2.check();
    expect(t2.state.value.phase, UpdatePhase.none);
  });

  testWidgets('About shows version, address, hub id and library usage', (
    t,
  ) async {
    await pumpApp(t);
    await openPanel(t, 'About');
    await t.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('0.1.0 (code 1)'), findsOneWidget);
    expect(find.textContaining('192.168.0.2'), findsOneWidget);
    expect(find.textContaining('0 images'), findsOneWidget);
  });

  testWidgets('a second available result does not show a second toast', (
    t,
  ) async {
    await store.setUpdateSource('http://10.0.0.5:8099/update.json');
    await pumpApp(t);
    await t.pump();
    await t.pump();
    expect(find.textContaining('Update 0.2.0 available'), findsOneWidget);
    ScaffoldMessenger.of(t.element(find.byType(Scaffold).first))
        .clearSnackBars();
    await t.pumpAndSettle();
    await t.runAsync(() => updater.check());
    await t.pump();
    await t.pump();
    expect(updater.state.value.phase, UpdatePhase.available);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('resuming the app resolves a finished install attempt', (
    t,
  ) async {
    await store.setUpdateSource('http://10.0.0.5:8099/update.json');
    await pumpApp(t);
    await t.pump();
    await t.pump();
    expect(updater.state.value.phase, UpdatePhase.available);

    updater.state.value = const UpdateState(
      phase: UpdatePhase.installing,
      versionName: '0.2.0',
    );
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    await t.pump();
    expect(updater.state.value.phase, UpdatePhase.error);
    expect(updater.state.value.canInstall, isTrue);

    updater.state.value = const UpdateState(
      phase: UpdatePhase.installing,
      versionName: '0.2.0',
    );
    installedCode = 5;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    await t.pump();
    expect(updater.state.value.phase, UpdatePhase.none);
  });

  testWidgets('Forget on one row removes only that device', (t) async {
    await pumpApp(t);
    await db.insertDevice(id: 'd1', name: 'Pixel', role: 'owner', nowMs: 1);
    await db.insertDevice(
      id: 'd2',
      name: 'Galaxy',
      role: 'controller',
      nowMs: 2,
    );
    await openPanel(t, 'Connected phones');
    await t.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('Pixel'), findsOneWidget);
    expect(find.textContaining('Galaxy'), findsOneWidget);

    await t.tap(find.text('Forget').first);
    await t.pumpAndSettle();
    await t.tap(
      find.descendant(of: find.byType(Dialog), matching: find.text('Forget')),
    );
    await t.pumpAndSettle();
    expect((await db.allDevices()).map((d) => d.id), ['d2']);
    expect(find.textContaining('Pixel'), findsNothing);
    expect(find.textContaining('Galaxy'), findsOneWidget);
  });
}
