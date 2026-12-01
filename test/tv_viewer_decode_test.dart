import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drawing_aid_tool/tv/db/hub_database.dart';
import 'package:drawing_aid_tool/tv/library/image_store.dart';
import 'package:drawing_aid_tool/tv/scene/decode_plan.dart';
import 'package:drawing_aid_tool/tv/scene/scene_module.dart';
import 'package:drawing_aid_tool/tv/scene/viewer.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HubDatabase db;
  late Directory dir;
  late SceneModule module;

  setUp(() async {
    db = HubDatabase.inMemory();
    dir = await Directory.systemTemp.createTemp('drawaid_decode_');
    module = SceneModule(
      db: db,
      images: ImageStore(db: db, dir: dir),
      now: DateTime.now,
    );
  });

  Future<void> addImage(WidgetTester t, String id, int w, int h) => t.runAsync(
    () async {
      await db.insertImage(
        id: id,
        name: id,
        w: w,
        h: h,
        sha256: id.padRight(64, '0'),
        bytes: 1,
        nowMs: 1,
      );
      await ImageStore(db: db, dir: dir).fileFor(id, 'full').writeAsBytes([1]);
    },
  );

  Future<void> call(WidgetTester t, String type, Map<String, Object?> args) =>
      t.runAsync(() async {
        await module.handlers[type]!.handler(
          HubCall(
            type: type,
            device: DeviceInfo.tv,
            args: args,
            connectionId: 'x',
          ),
        );
      });

  Future<void> flush(WidgetTester t, [int ms = 30]) async {
    await t.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
    await t.pump();
  }

  void useFourK(WidgetTester t) {
    t.view.physicalSize = const Size(3840, 2160);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  Future<ui.Image> pixelImage(WidgetTester t, int w, int h) async =>
      (await t.runAsync(() => createTestImage(width: w, height: h)))!;

  /// Decoded images made up front: a decoder callback runs inside the test's
  /// real-async zone and cannot make more.
  Future<List<ui.Image>> pool(WidgetTester t, int n) async => [
    for (var i = 0; i < n; i++) await pixelImage(t, 8, 6),
  ];

  testWidgets('an image is decoded at the size it is shown at', (t) async {
    useFourK(t);
    await addImage(t, 'a', 4096, 3072);
    final asked = <(String, int)>[];
    final images = await pool(t, 4);
    await t.pumpWidget(
      MaterialApp(
        home: TvViewer(
          module: module,
          decoder: (_) async => null,
          sizedDecoder: (id, edge) async {
            asked.add((id, edge));
            return images.removeLast();
          },
        ),
      ),
    );
    await call(t, 'image.select', {'imageId': 'a'});
    await t.pump();
    await flush(t);
    expect(asked.length, 1);
    // 4096x3072 fitted on 3840x2160: 2880 px wide, not the old 2560 cap.
    expect(asked.single.$2, inInclusiveRange(2879, 2880));
  });

  testWidgets('zooming decodes sharper once, after the view rests, and the '
      'old picture stays until the new one is ready', (t) async {
    useFourK(t);
    await addImage(t, 'a', 4096, 3072);
    final asked = <int>[];
    final first = await pixelImage(t, 8, 6);
    final second = await pixelImage(t, 16, 12);
    Completer<ui.Image?>? gate;
    await t.pumpWidget(
      MaterialApp(
        home: TvViewer(
          module: module,
          redecodeDelay: const Duration(milliseconds: 50),
          decoder: (_) async => null,
          sizedDecoder: (id, edge) {
            asked.add(edge);
            if (asked.length == 1) return Future.value(first);
            gate = Completer<ui.Image?>();
            return gate!.future;
          },
        ),
      ),
    );
    await call(t, 'image.select', {'imageId': 'a'});
    await t.pump();
    await flush(t);
    expect(asked.length, 1);

    // Live zoom frames: nothing is decoded while the view moves.
    for (var i = 1; i <= 20; i++) {
      module.view.value = ViewState(scale: 1 + i * 0.1);
      await t.pump(const Duration(milliseconds: 5));
    }
    expect(asked.length, 1);
    // The view rests: one sharper decode starts.
    await t.pump(const Duration(milliseconds: 80));
    await flush(t, 10);
    expect(asked.length, 2);
    expect(asked.last, 4096); // 3x zoom, capped at the stored size
    // While it decodes, the first picture is still the one on screen.
    expect(
      identical(
        t.widget<FilteredImage>(find.byType(FilteredImage)).image,
        first,
      ),
      isTrue,
    );
    gate!.complete(second);
    await flush(t, 10);
    await t.pump();
    expect(
      identical(
        t.widget<FilteredImage>(find.byType(FilteredImage)).image,
        second,
      ),
      isTrue,
    );
    await t.pump();
    expect(first.debugDisposed, isTrue); // the old decode was released
    // No more work: the picture fits what is shown.
    await t.pump(const Duration(milliseconds: 100));
    await flush(t, 10);
    expect(asked.length, 2);
  });

  testWidgets('zooming back out decodes smaller to free memory', (t) async {
    useFourK(t);
    await addImage(t, 'a', 4096, 3072);
    final asked = <int>[];
    final images = await pool(t, 4);
    await t.pumpWidget(
      MaterialApp(
        home: TvViewer(
          module: module,
          redecodeDelay: const Duration(milliseconds: 20),
          decoder: (_) async => null,
          sizedDecoder: (id, edge) async {
            asked.add(edge);
            return images.removeLast();
          },
        ),
      ),
    );
    await call(t, 'image.select', {'imageId': 'a'});
    await t.pump();
    await flush(t);
    expect(asked, [2880]);
    module.view.value = const ViewState(scale: 3);
    await t.pump(const Duration(milliseconds: 40));
    await flush(t, 10);
    expect(asked, [2880, 4096]);
    module.view.value = const ViewState(scale: 0.3);
    await t.pump(const Duration(milliseconds: 40));
    await flush(t, 10);
    await flush(t, 10);
    expect(asked.length, 3);
    expect(asked.last, lessThan(1000));
  });

  testWidgets('six large layers are decoded within the budget', (t) async {
    useFourK(t);
    for (var i = 1; i <= 6; i++) {
      await addImage(t, 'i$i', 4096, 3072);
    }
    final asked = <String, int>{};
    final images = await pool(t, 24);
    await t.pumpWidget(
      MaterialApp(
        home: TvViewer(
          module: module,
          redecodeDelay: const Duration(milliseconds: 20),
          decoder: (_) async => null,
          sizedDecoder: (id, edge) async {
            asked[id] = edge;
            return images.removeLast();
          },
        ),
      ),
    );
    await call(t, 'image.select', {'imageId': 'i1'});
    for (var i = 2; i <= 6; i++) {
      await call(t, 'layer.add', {'imageId': 'i$i'});
    }
    module.view.value = const ViewState(scale: 2);
    await t.pump(const Duration(milliseconds: 40));
    for (var k = 0; k < 8; k++) {
      await flush(t, 15);
    }
    expect(asked.length, 6);
    var bytes = 0.0;
    for (final edge in asked.values) {
      bytes += edge * edge * 0.75 * 4;
    }
    expect(bytes, lessThanOrEqualTo(kDecodeBudgetBytes * 1.02));
  });

  testWidgets('without a sized decoder the plain decoder is used once', (
    t,
  ) async {
    useFourK(t);
    await addImage(t, 'a', 4096, 3072);
    var plain = 0;
    final img = await pixelImage(t, 8, 6);
    await t.pumpWidget(
      MaterialApp(
        home: TvViewer(
          module: module,
          redecodeDelay: const Duration(milliseconds: 10),
          decoder: (_) async {
            plain++;
            return img;
          },
        ),
      ),
    );
    await call(t, 'image.select', {'imageId': 'a'});
    await t.pump();
    await flush(t);
    module.view.value = const ViewState(scale: 3);
    await t.pump(const Duration(milliseconds: 40));
    await flush(t);
    expect(plain, 1);
  });
}
