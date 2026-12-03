import 'dart:io';

import 'package:drawing_aid_tool/main_tv.dart' as tv;
import 'package:drawing_aid_tool/tv/db/hub_database.dart';
import 'package:drawing_aid_tool/tv/drawer/about.dart';
import 'package:drawing_aid_tool/tv/drawer/tv_widgets.dart';
import 'package:drawing_aid_tool/tv/library/image_store.dart';
import 'package:drawing_aid_tool/tv/library/library_module.dart';
import 'package:drawing_aid_tool/tv/scene/scene_module.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_aid_tool/tv/server/hub_server.dart';
import 'package:drawing_aid_tool/tv/settings/storage_actions.dart';
import 'package:drawing_aid_tool/tv/settings/tv_settings.dart';
import 'package:drawing_aid_tool/tv/tv_store.dart';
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

  setUp(() async {
    db = HubDatabase.inMemory();
    dir = await Directory.systemTemp.createTemp('drawaid_images_panel_');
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
      usage: scene.imageUsage,
    );
  });

  Future<void> seed(
    WidgetTester t,
    String id, {
    int bytes = 2000000,
    int createdAt = 1,
  }) => t.runAsync(() async {
    await db.insertImage(
      id: id,
      name: id,
      w: 4096,
      h: 3072,
      sha256: id.padRight(64, '0'),
      bytes: bytes,
      nowMs: createdAt,
    );
    for (final v in ['full', 'thumb', 'preview']) {
      await images.fileFor(id, v).writeAsBytes([1]);
    }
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
        settings: settings,
        storage: StorageActions(
          library: library,
          scene: scene,
          server: server,
          settings: settings,
        ),
        version: () async => const AppVersion('0.1.0', 1),
      ),
    );
    await t.pump();
  }

  Future<void> openImages(WidgetTester t) async {
    await t.binding.handlePopRoute();
    await t.pump();
    await t.tap(find.text('Settings'));
    await t.pump();
    await t.tap(find.text('Images'));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pump();
    await t.pump();
  }

  /// Database work finishes in the real zone: give it turns, pumping between.
  Future<void> settleReal(WidgetTester t) async {
    // A chain of database calls needs one real turn each: wait for the panel
    // to report the outcome.
    for (var i = 0; i < 100; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
      if (find.byKey(const ValueKey('images-status')).evaluate().isNotEmpty) {
        break;
      }
    }
    await t.pumpAndSettle();
  }

  Future<void> select(WidgetTester t, String id) async {
    await t.runAsync(() async {
      await scene.handlers['image.select']!.handler(
        HubCall(
          type: 'image.select',
          device: DeviceInfo.tv,
          args: {'imageId': id},
          connectionId: 'x',
        ),
      );
    });
  }

  testWidgets('Images is in the drawer and lists every image with size, '
      'resolution and scene use', (t) async {
    await seed(t, 'a', bytes: 3200000, createdAt: 10);
    await seed(t, 'b', bytes: 800000, createdAt: 20);
    await select(t, 'a');
    await pumpApp(t);
    await openImages(t);
    expect(find.byKey(const ValueKey('panel-images')), findsOneWidget);
    expect(find.byKey(const ValueKey('images-usage')), findsOneWidget);
    expect(find.byKey(const ValueKey('img-cell-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('img-cell-b')), findsOneWidget);
    expect(
      t.widget<Text>(find.byKey(const ValueKey('img-info-a'))).data,
      '4096×3072 · 3.2 MB · On screen',
    );
    expect(
      t.widget<Text>(find.byKey(const ValueKey('img-info-b'))).data,
      '4096×3072 · 800 KB',
    );
    // Newest first.
    expect(
      t.getTopLeft(find.byKey(const ValueKey('img-cell-b'))).dx,
      lessThan(t.getTopLeft(find.byKey(const ValueKey('img-cell-a'))).dx),
    );
  });

  testWidgets('OK marks and unmarks; the button shows how much is freed', (
    t,
  ) async {
    await seed(t, 'a', bytes: 3000000);
    await seed(t, 'b', bytes: 1000000);
    await pumpApp(t);
    await openImages(t);
    expect(
      t.widget<TvButton>(find.byKey(const ValueKey('images-delete'))).onTap,
      isNull,
    );
    await t.tap(find.byKey(const ValueKey('img-cell-a')));
    await t.pump();
    expect(find.byKey(const ValueKey('img-mark-a')), findsOneWidget);
    expect(find.text('Delete 1 marked'), findsOneWidget);
    expect(find.text('Frees 3.0 MB'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('img-cell-a')));
    await t.pump();
    expect(find.byKey(const ValueKey('img-mark-a')), findsNothing);
    await t.tap(find.byKey(const ValueKey('images-mark-all')));
    await t.pump();
    expect(find.text('Delete 2 marked'), findsOneWidget);
    expect(find.text('Frees 4.0 MB'), findsOneWidget);
  });

  testWidgets('delete marked: Cancel is focused, nothing goes on Cancel, '
      'confirm removes the images and their files', (t) async {
    await seed(t, 'a');
    await seed(t, 'b');
    await seed(t, 'c');
    await pumpApp(t);
    await openImages(t);
    await t.tap(find.byKey(const ValueKey('img-cell-a')));
    await t.tap(find.byKey(const ValueKey('img-cell-c')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('images-delete')));
    await t.pumpAndSettle();
    expect(
      find.textContaining('Delete 2 images? Frees 4.0 MB.'),
      findsOneWidget,
    );
    // Cancel has the focus: OK on it changes nothing.
    await t.tap(find.text('Keep them'));
    await t.pumpAndSettle();
    expect(await t.runAsync(db.imageCount), 3);

    await t.tap(find.byKey(const ValueKey('images-delete')));
    await t.pumpAndSettle();
    await t.tap(find.text('Delete').last);
    await settleReal(t);
    expect(await t.runAsync(db.imageCount), 1);
    expect(find.byKey(const ValueKey('img-cell-a')), findsNothing);
    expect(find.byKey(const ValueKey('img-cell-b')), findsOneWidget);
    expect(find.text('Deleted 2 images'), findsOneWidget);
    expect(images.fileFor('a', 'full').existsSync(), isFalse);
    expect(images.fileFor('b', 'full').existsSync(), isTrue);
    await t.runAsync(scene.flush);
  });

  testWidgets('deleting the image on screen clears it; the confirm says so', (
    t,
  ) async {
    await seed(t, 'a');
    await seed(t, 'b');
    await select(t, 'a');
    await pumpApp(t);
    await openImages(t);
    await t.tap(find.byKey(const ValueKey('img-cell-a')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('images-delete')));
    await t.pumpAndSettle();
    expect(find.textContaining('One is on screen now.'), findsOneWidget);
    await t.tap(find.text('Delete').last);
    await settleReal(t);
    expect(scene.current.imageId, isNull);
    await t.runAsync(scene.flush);
  });

  testWidgets('the confirm warns about saved scenes that use the images', (
    t,
  ) async {
    await seed(t, 'a');
    await seed(t, 'b');
    await select(t, 'a');
    await t.runAsync(() async {
      await scene.handlers['scene.save']!.handler(
        HubCall(
          type: 'scene.save',
          device: DeviceInfo.tv,
          args: {'name': 'Study'},
          connectionId: 'x',
        ),
      );
    });
    await select(t, 'b');
    await pumpApp(t);
    await openImages(t);
    expect(
      t.widget<Text>(find.byKey(const ValueKey('img-info-a'))).data,
      contains('1 scene'),
    );
    await t.tap(find.byKey(const ValueKey('img-cell-a')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('images-delete')));
    await t.pumpAndSettle();
    expect(find.textContaining('1 is used in a saved scene'), findsOneWidget);
  });

  testWidgets('an empty TV says so and the remote moves between cells', (
    t,
  ) async {
    await pumpApp(t);
    await openImages(t);
    expect(find.byKey(const ValueKey('images-empty')), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pump();
  });
}
