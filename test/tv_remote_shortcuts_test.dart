import 'dart:async';
import 'dart:io';

import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_aid_tool/main_tv.dart' as tv;
import 'package:drawing_aid_tool/tv/db/hub_database.dart';
import 'package:drawing_aid_tool/tv/library/image_store.dart';
import 'package:drawing_aid_tool/tv/scene/scene_module.dart';
import 'package:drawing_aid_tool/tv/drawer/remote_shortcuts_panel.dart';
import 'package:drawing_aid_tool/tv/remote/remote_shortcuts.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_aid_tool/tv/server/hub_server.dart';
import 'package:drawing_aid_tool/tv/settings/tv_settings.dart';
import 'package:drawing_aid_tool/tv/tv_store.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_phone_harness.dart';

/// A server whose local calls a test can intercept.
class _TestServer extends HubServer {
  _TestServer({required super.db, required super.store, required super.name});

  Future<Object?> Function(
    String type,
    Map<String, Object?> args,
    Future<Object?> Function() real,
  )?
  hook;

  @override
  Future<Object?> invokeLocal(
    String type, [
    Map<String, Object?> args = const {},
    DeviceInfo? asDevice,
  ]) {
    Future<Object?> real() => super.invokeLocal(type, args, asDevice);
    final h = hook;
    return h == null ? real() : h(type, args, real);
  }
}

void main() {
  setUpAll(() => HttpOverrides.global = null);

  late HubDatabase db;
  late Directory dir;
  late _TestServer server;
  late SceneModule scene;
  late ImageStore images;

  setUp(() async {
    db = HubDatabase.inMemory();
    dir = await Directory.systemTemp.createTemp('drawaid_remote_');
    server = _TestServer(db: db, store: MemoryTvStore(), name: 'Test TV');
    images = ImageStore(db: db, dir: dir);
    scene = SceneModule(db: db, images: images, now: () => server.currentTime);
    server.registerModule(scene);
  });

  Future<void> pumpApp(
    WidgetTester t, {
    int count = 3,
    bool show = true,
    TvSettings? initial,
  }) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      for (var i = 1; i <= count; i++) {
        await db.insertImage(
          id: 'img_$i',
          name: 'n$i',
          w: 4,
          h: 3,
          sha256: '$i'.padRight(64, '0'),
          bytes: 1,
          nowMs: i,
        );
        await images.fileFor('img_$i', 'full').writeAsBytes([1]);
      }
      if (show && count > 0) {
        await server.invokeLocal('image.select', {'imageId': 'img_1'});
      }
    });
    await t.pumpWidget(
      tv.TvApp(
        server: server,
        scene: scene,
        images: images,
        decoder: (_) async => null,
        lanResolver: () async => '192.168.0.2',
        settings: initial == null
            ? null
            : TvSettingsController(initial: initial),
      ),
    );
    await t.pump();
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 4; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await t.pump();
    }
  }

  Future<void> tap(WidgetTester t, LogicalKeyboardKey key) async {
    await t.sendKeyDownEvent(key);
    await t.sendKeyUpEvent(key);
    await settle(t);
  }

  Finder label(String text) => find.descendant(
    of: find.byKey(const ValueKey('shortcut-label')),
    matching: find.text(text),
  );

  Future<void> drain(WidgetTester t) async {
    await t.pump(const Duration(seconds: 7));
  }

  const right = LogicalKeyboardKey.arrowRight;
  const left = LogicalKeyboardKey.arrowLeft;
  const up = LogicalKeyboardKey.arrowUp;
  const down = LogicalKeyboardKey.arrowDown;
  const ok = LogicalKeyboardKey.select;

  testWidgets('next, wrap and previous with a position label that fades', (
    t,
  ) async {
    await pumpApp(t);
    await tap(t, right);
    expect(scene.current.imageId, 'img_2');
    expect(label('Image 2 of 3'), findsOneWidget);
    await tap(t, right);
    expect(label('Image 3 of 3'), findsOneWidget);
    await tap(t, right);
    expect(scene.current.imageId, 'img_1', reason: 'wraps');
    expect(label('Image 1 of 3'), findsOneWidget);
    await tap(t, left);
    expect(scene.current.imageId, 'img_3');
    expect(label('Image 3 of 3'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 1300));
    expect(find.byKey(const ValueKey('shortcut-label')), findsNothing);
    await drain(t);
  });

  testWidgets('a held right key steps once', (t) async {
    await pumpApp(t);
    await t.sendKeyDownEvent(right);
    await t.sendKeyRepeatEvent(right);
    await t.sendKeyRepeatEvent(right);
    await t.sendKeyUpEvent(right);
    await settle(t);
    expect(scene.current.imageId, 'img_2');
    await drain(t);
  });

  testWidgets('grid toggles, remembers its parameters and is undoable', (
    t,
  ) async {
    await pumpApp(t);
    await tap(t, up);
    expect(label('Grid on'), findsOneWidget);
    var g = scene.current.overlays.single;
    expect(g.kind, 'grid');
    expect(g.params['cols'], 3);
    expect(g.params['rows'], 3);

    await t.runAsync(() async {
      await server.invokeLocal('overlay.update', {
        'id': g.id,
        'params': {'cols': 5, 'rows': 4},
      });
    });
    await tap(t, up);
    expect(label('Grid off'), findsOneWidget);
    expect(scene.current.overlays, isEmpty);
    await tap(t, up);
    g = scene.current.overlays.single;
    expect([g.params['cols'], g.params['rows']], [5, 4]);

    await t.runAsync(() => server.invokeLocal('scene.undo'));
    expect(
      scene.current.overlays,
      isEmpty,
      reason: 'undoable like a phone add',
    );
    await drain(t);
  });

  testWidgets('grid at the guide limit says so', (t) async {
    await pumpApp(t);
    await t.runAsync(() async {
      for (var i = 0; i < kMaxGuides; i++) {
        await server.invokeLocal('overlay.add', {'kind': 'thirds'});
      }
    });
    await tap(t, up);
    expect(label('Guide limit reached'), findsOneWidget);
    expect(scene.current.overlays.length, kMaxGuides);
    await drain(t);
  });

  testWidgets('greyscale toggles and keeps other filters', (t) async {
    await pumpApp(t);
    await t.runAsync(() => server.invokeLocal('filters.set', {'invert': true}));
    await tap(t, down);
    expect(scene.current.filters.greyscale, isTrue);
    expect(label('Greyscale on'), findsOneWidget);
    await tap(t, down);
    expect(scene.current.filters.greyscale, isFalse);
    expect(label('Greyscale off'), findsOneWidget);
    expect(scene.current.filters.invert, isTrue);
    await drain(t);
  });

  testWidgets('OK toggles hide all guides without a timer', (t) async {
    await pumpApp(t);
    await tap(t, ok);
    expect(scene.current.guidesHidden, isTrue);
    expect(label('Guides hidden'), findsOneWidget);
    await tap(t, ok);
    expect(scene.current.guidesHidden, isFalse);
    expect(label('Guides shown'), findsOneWidget);
    expect(scene.current.imageId, 'img_1', reason: 'OK never changes image');
    await drain(t);
  });

  testWidgets('OK pauses and resumes a running timer', (t) async {
    await pumpApp(t);
    await t.runAsync(
      () => server.invokeLocal('timer.start', {'mode': 'stopwatch'}),
    );
    await t.pump();
    await tap(t, ok);
    expect(scene.current.timer.isPaused, isTrue);
    expect(label('Timer paused'), findsOneWidget);
    expect(scene.current.guidesHidden, isFalse);
    await tap(t, ok);
    expect(scene.current.timer.isPaused, isFalse);
    expect(label('Timer resumed'), findsOneWidget);
    await t.runAsync(() => server.invokeLocal('timer.stop'));
    await drain(t);
  });

  testWidgets('OK held 600 ms resets the view once, release does nothing', (
    t,
  ) async {
    await pumpApp(t);
    await t.runAsync(
      () => server.invokeLocal('view.set', {
        'v': const ViewState(scale: 2).toJson(),
      }),
    );
    await t.sendKeyDownEvent(ok);
    await t.pump(const Duration(milliseconds: 400));
    expect(scene.current.view.scale, 2, reason: 'not yet');
    await t.pump(const Duration(milliseconds: 250));
    await settle(t);
    expect(scene.current.view.scale, 1);
    expect(label('View reset'), findsOneWidget);
    await t.sendKeyUpEvent(ok);
    await settle(t);
    expect(scene.current.guidesHidden, isFalse);
    expect(label('View reset'), findsOneWidget);
    await drain(t);
  });

  testWidgets('gesture session: right skips, left says no previous pose', (
    t,
  ) async {
    await pumpApp(t);
    await t.runAsync(
      () => server.invokeLocal('timer.start', {
        'mode': 'gesture',
        'seconds': 60,
        'playlist': ['img_1', 'img_2', 'img_3'],
      }),
    );
    await t.pump();
    final before = scene.current.timer.index;
    await tap(t, right);
    expect(label('Next pose'), findsOneWidget);
    expect(scene.current.timer.index, isNot(before));
    final shown = scene.current.imageId;
    await tap(t, left);
    expect(label('No previous pose'), findsOneWidget);
    expect(scene.current.imageId, shown);
    await t.runAsync(() => server.invokeLocal('timer.stop'));
    await drain(t);
  });

  testWidgets('drawer open: shortcuts are inactive and the panel lists them', (
    t,
  ) async {
    await pumpApp(t);
    await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await t.pump();
    expect(find.byKey(const ValueKey('tv-drawer')), findsOneWidget);
    await t.sendKeyEvent(right);
    await t.sendKeyEvent(up);
    await settle(t);
    expect(scene.current.imageId, 'img_1');
    expect(scene.current.overlays, isEmpty);
    expect(find.byKey(const ValueKey('shortcut-label')), findsNothing);

    await t.tap(find.text('Settings'));
    await t.pump();
    await t.tap(find.text('Remote shortcuts'));
    await t.pump();
    expect(find.byKey(const ValueKey('remote-shortcuts')), findsOneWidget);
    await drain(t);
  });

  testWidgets('no image: arrows do nothing and show no label', (t) async {
    await pumpApp(t, show: false);
    for (final k in [right, left, up, down]) {
      await tap(t, k);
    }
    expect(scene.current.imageId, isNull);
    expect(scene.current.overlays, isEmpty);
    expect(scene.current.filters.greyscale, isFalse);
    expect(find.byKey(const ValueKey('shortcut-label')), findsNothing);
    await drain(t);
  });

  testWidgets('empty library: right does nothing', (t) async {
    await pumpApp(t, count: 0);
    await tap(t, right);
    expect(scene.current.imageId, isNull);
    expect(find.byKey(const ValueKey('shortcut-label')), findsNothing);
    await drain(t);
  });

  /// Runs a one-image gesture session to its done phase.
  Future<void> finishSession(WidgetTester t) async {
    await t.runAsync(() async {
      await server.invokeLocal('timer.start', {
        'mode': 'gesture',
        'seconds': 60,
        'playlist': ['img_1'],
      });
      await server.invokeLocal('timer.skip');
    });
    await t.pump();
    expect(scene.current.timer.phase, TimerState.phaseDone);
  }

  testWidgets('a finished timer: OK toggles guides and right steps', (t) async {
    await pumpApp(t);
    await finishSession(t);
    await tap(t, ok);
    expect(scene.current.guidesHidden, isTrue);
    await tap(t, right);
    expect(scene.current.imageId, 'img_2');
    expect(label('Image 2 of 3'), findsOneWidget);
    await drain(t);
  });

  testWidgets('OK held, then the drawer opens: no reset, next press works', (
    t,
  ) async {
    await pumpApp(t);
    await t.runAsync(
      () => server.invokeLocal('view.set', {
        'v': const ViewState(scale: 2).toJson(),
      }),
    );
    await t.sendKeyDownEvent(ok);
    await t.binding.handlePopRoute(); // Back opens the drawer
    await t.pump();
    await t.pump(const Duration(milliseconds: 700));
    await settle(t);
    expect(scene.current.view.scale, 2);
    expect(find.byKey(const ValueKey('shortcut-label')), findsNothing);
    await t.sendKeyUpEvent(ok);
    await t.binding.handlePopRoute(); // closes it
    await t.pump();
    await tap(t, ok);
    expect(scene.current.guidesHidden, isTrue);
    await drain(t);
  });

  testWidgets('Menu while OK is held cancels the press', (t) async {
    await pumpApp(t);
    await t.runAsync(
      () => server.invokeLocal('view.set', {
        'v': const ViewState(scale: 2).toJson(),
      }),
    );
    await t.sendKeyDownEvent(ok);
    await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await t.pump(const Duration(milliseconds: 700));
    await settle(t);
    expect(scene.current.view.scale, 2);
    await t.sendKeyUpEvent(ok);
    await t.sendKeyEvent(LogicalKeyboardKey.contextMenu); // closes
    await t.pump();
    await tap(t, ok);
    expect(scene.current.guidesHidden, isTrue);
    await drain(t);
  });

  test('a long press that comes due while inactive does nothing', () async {
    final rs = TvRemoteShortcuts(
      server: server,
      scene: scene,
      longPress: const Duration(milliseconds: 20),
      isActive: () => false,
    );
    addTearDown(rs.dispose);
    final down = KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.enter,
      logicalKey: ok,
      timeStamp: Duration.zero,
    );
    rs.handleKey(down);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(rs.label.value, isNull);
    // A stuck state is cleared by the next press.
    rs.handleKey(down);
    rs.handleKey(down);
    rs.cancelPending();
  });

  testWidgets('Back after a wake with no key-up still opens the drawer', (
    t,
  ) async {
    await pumpApp(
      t,
      show: false,
      initial: const TvSettings(dimMinutes: 5, pictureTipShown: true),
    );
    await t.pump(const Duration(minutes: 6));
    expect(find.byKey(const ValueKey('dim-overlay')), findsOneWidget);
    await t.sendKeyDownEvent(
      LogicalKeyboardKey.goBack,
      physicalKey: PhysicalKeyboardKey.escape,
    ); // wakes, no key-up
    await t.binding.handlePopRoute();
    await t.pump();
    expect(find.byKey(const ValueKey('tv-drawer')), findsNothing);
    await t.sendKeyDownEvent(
      LogicalKeyboardKey.goBack,
      physicalKey: PhysicalKeyboardKey.escape,
    );
    await t.binding.handlePopRoute();
    await t.pump();
    expect(find.byKey(const ValueKey('tv-drawer')), findsOneWidget);
    await t.sendKeyUpEvent(
      LogicalKeyboardKey.goBack,
      physicalKey: PhysicalKeyboardKey.escape,
    );
    await t.pump(const Duration(minutes: 6));
  });

  testWidgets('a rapid double Up adds one grid', (t) async {
    await pumpApp(t);
    final gate = Completer<void>();
    server.hook = (type, args, real) async {
      if (type == 'overlay.add') await gate.future; // a slow first press
      return real();
    };
    await t.sendKeyDownEvent(up);
    await t.sendKeyUpEvent(up);
    await t.sendKeyDownEvent(up);
    await t.sendKeyUpEvent(up);
    gate.complete();
    await settle(t);
    expect(scene.current.overlays.where((o) => o.kind == 'grid').length, 1);
    await drain(t);
  });

  testWidgets('Up with hidden guides shows them again', (t) async {
    await pumpApp(t);
    await t.runAsync(() => server.invokeLocal('guides.set', {'hidden': true}));
    await tap(t, up);
    expect(scene.current.overlays.length, 1);
    expect(scene.current.guidesHidden, isFalse);
    await drain(t);
  });

  testWidgets('several grids go in one press even if one removal fails', (
    t,
  ) async {
    await pumpApp(t);
    await t.runAsync(() async {
      await server.invokeLocal('overlay.add', {'kind': 'grid'});
      await server.invokeLocal('overlay.add', {'kind': 'grid'});
      await server.invokeLocal('overlay.add', {'kind': 'grid'});
    });
    var failed = false;
    server.hook = (type, args, real) {
      if (type == 'overlay.remove' && !failed) {
        failed = true;
        throw const HubError(HubErrorCode.notFound, 'gone');
      }
      return real();
    };
    await tap(t, up);
    expect(failed, isTrue);
    expect(scene.current.overlays.length, 1, reason: 'the failed one stays');
    expect(label('Grid off'), findsOneWidget);
    await drain(t);
  });

  testWidgets('a remembered grid that no longer validates falls back to 3x3', (
    t,
  ) async {
    await pumpApp(t);
    await tap(t, up);
    await t.runAsync(() async {
      await server.invokeLocal('overlay.update', {
        'id': scene.current.overlays.single.id,
        'params': {'cols': 5, 'rows': 4},
      });
    });
    await tap(t, up); // off, remembers 5x4
    server.hook = (type, args, real) {
      final params = args['params'];
      if (type == 'overlay.add' && params is Map && params['cols'] == 5) {
        throw const HubError(HubErrorCode.invalid, 'bad grid');
      }
      return real();
    };
    await tap(t, up);
    final g = scene.current.overlays.single;
    expect([g.params['cols'], g.params['rows']], [3, 3]);
    expect(label('Grid on'), findsOneWidget);
    await drain(t);
  });

  testWidgets('the label position comes from the scene.step reply', (t) async {
    await pumpApp(t);
    Object? reply;
    server.hook = (type, args, real) async {
      final r = await real();
      if (type == 'scene.step') reply = r;
      return r;
    };
    await tap(t, right);
    expect((reply! as Map)['position'], 2);
    expect((reply! as Map)['count'], 3);
    // A reply without a place says the image changed.
    server.hook = (type, args, real) async {
      await real();
      return type == 'scene.step' ? <String, Object?>{} : null;
    };
    await tap(t, right);
    expect(label('Image changed'), findsOneWidget);
    await drain(t);
  });

  testWidgets('an unexpected failure shows Not available', (t) async {
    await pumpApp(t);
    server.hook = (type, args, real) {
      if (type == 'filters.set') throw StateError('db down');
      return real();
    };
    await tap(t, down);
    expect(label('Not available'), findsOneWidget);
    await drain(t);
  });

  testWidgets('the panel lists every row of the key map', (t) async {
    await t.pumpWidget(
      const MaterialApp(home: Scaffold(body: RemoteShortcutsPanel())),
    );
    for (final r in kRemoteShortcuts) {
      expect(find.text(r.keyText), findsOneWidget);
      expect(find.text(r.text), findsOneWidget);
    }
    expect(find.textContaining('Numpad Enter'), findsOneWidget);
    expect(find.textContaining('Hold 600 ms'), findsOneWidget);
    expect(find.textContaining('No previous pose'), findsOneWidget);
    expect(find.textContaining('finished one'), findsOneWidget);
  });

  testWidgets('a connected phone sees every change', (t) async {
    await pumpApp(t);
    final phone = await t.runAsync(() async {
      await server.start();
      final p = await TestPhone.connect(server.port);
      server.openPairingSession();
      await p.pairWithQr(server.currentQrUri('127.0.0.1')!);
      return p;
    });
    await t.pump();
    await tap(t, right);
    await tap(t, down);
    await tap(t, up);
    await t.runAsync(() async {
      final img = await phone!.expectEvent('scene.image');
      expect((img['data'] ?? img)['imageId'] ?? img['imageId'], 'img_2');
      await phone.expectEvent('filters.changed');
      await phone.expectEvent('overlay.added');
    });
    await drain(t);
    await t.runAsync(() async {
      await phone!.close();
      // Scene saves started under fake time can stall a graceful stop.
      await server.stop().timeout(const Duration(seconds: 3), onTimeout: () {});
    });
  });
}
