import 'dart:async';

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/phone/scene/scene_preview.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

void main() {
  late List<Map<String, Object?>> sent;
  final requests = <Map<String, Object?>>[];
  late PhoneAppController controller;

  setUp(() {
    sent = [];
    requests.clear();
    final client = HubClient(
      tokenStore: MemoryHubTokenStore(),
      clientName: 'UI',
      scanner: _NoScan(),
    );
    controller = PhoneAppController(
      client: client,
      sendFrame: (type, fields) => sent.add({'t': type, ...fields}),
      sendRequest: (type, args) async {
        requests.add({'t': type, ...args});
        return {};
      },
    );
    addTearDown(() async {
      controller.dispose();
      await client.dispose();
    });
  });

  Future<void> pumpPreview(WidgetTester t) async {
    final img = (await t.runAsync(
      () => createTestImage(width: 160, height: 90),
    ))!;
    controller.scene = const Scene(imageId: 'img_1', rev: 4);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 320,
              child: ScenePreview(
                controller: controller,
                loader: (_) async => img,
              ),
            ),
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump();
    expect(find.byType(FilteredImage), findsOneWidget);
  }

  List<Map<String, Object?>> lives() =>
      sent.where((m) => m['t'] == 'view.live').toList();

  testWidgets('one finger pans at once and sends one live frame per display '
      'frame', (t) async {
    await pumpPreview(t);
    final box = t.getTopLeft(find.byKey(const ValueKey('scene-preview')));
    final g = await t.startGesture(box + const Offset(160, 90));
    // No drag slop: the very first small move already pans.
    for (var i = 1; i <= 5; i++) {
      await g.moveBy(const Offset(4, 0));
    }
    expect(lives(), isEmpty, reason: 'nothing is sent between frames');
    await t.pump();
    expect(lives().length, 1);
    final first = lives().single;
    expect(first['seq'], 1);
    expect(first['sceneRev'], 4);
    expect(((first['v'] as Map)['cx'] as double), lessThan(0.5));
    // The phone shows the same view before the TV does.
    expect(controller.view.value.cx, (first['v'] as Map)['cx']);

    for (var i = 1; i <= 7; i++) {
      await g.moveBy(const Offset(3, 2));
    }
    await t.pump();
    expect(lives().length, 2);
    expect(lives().last['seq'], 2);
    await t.pump(); // No movement: no extra frame.
    expect(lives().length, 2);
    await g.up();
    expect(controller.gestureActive, isFalse);
  });

  testWidgets('two fingers pinch and twist; the end snaps the view', (t) async {
    await pumpPreview(t);
    final box = t.getTopLeft(find.byKey(const ValueKey('scene-preview')));
    final c = box + const Offset(160, 90);
    final a = await t.startGesture(c + const Offset(-20, 0));
    final b = await t.startGesture(c + const Offset(20, 0));
    await a.moveTo(c + const Offset(-40, 0));
    await b.moveTo(c + const Offset(40, 0));
    await t.pump();
    expect(controller.view.value.scale, closeTo(2, 1e-6));
    expect(lives().length, 1);

    // Back to roughly fit and a slight twist: snaps to scale 1 and rot 0.
    await a.moveTo(c + const Offset(-20, -0.5));
    await b.moveTo(c + const Offset(20, 0.5));
    await t.pump();
    expect(controller.view.value.rot, isNot(0));
    await a.up();
    await b.up();
    await t.pump();
    expect(controller.view.value.scale, 1);
    expect(controller.view.value.rot, 0);
    expect(controller.gestureActive, isFalse);
  });

  testWidgets('a finger lifting does not make the image jump', (t) async {
    await pumpPreview(t);
    final box = t.getTopLeft(find.byKey(const ValueKey('scene-preview')));
    final c = box + const Offset(160, 90);
    final a = await t.startGesture(c + const Offset(-20, 0));
    final b = await t.startGesture(c + const Offset(20, 0));
    await a.moveTo(c + const Offset(-40, 0));
    await b.moveTo(c + const Offset(40, 0));
    await t.pump();
    final before = controller.view.value;
    await a.up();
    await t.pump();
    expect(controller.view.value, before);
    await b.moveBy(const Offset(10, 0));
    await t.pump();
    expect(controller.view.value.scale, before.scale);
    expect(controller.view.value.cx, lessThan(before.cx));
    await b.up();
  });

  testWidgets('remote views are ignored while a finger is down', (t) async {
    await pumpPreview(t);
    final box = t.getTopLeft(find.byKey(const ValueKey('scene-preview')));
    final g = await t.startGesture(box + const Offset(160, 90));
    expect(controller.gestureActive, isTrue);
    await g.moveBy(const Offset(10, 0));
    await t.pump();
    final mine = controller.view.value;
    // ignore: invalid_use_of_protected_member
    controller.notifyListeners();
    await t.pump();
    expect(controller.view.value, mine);
    await g.up();
  });

  testWidgets('mirror and fit actions set the view', (t) async {
    await pumpPreview(t);
    controller.view.value = const ViewState(scale: 2, cx: 0.3, rot: 90);
    await controller.mirror();
    expect(controller.view.value.flipH, isTrue);
    expect(controller.view.value.scale, 2);
    await controller.mirror(horizontal: false);
    expect(controller.view.value.flipV, isTrue);
    await controller.fitView();
    expect(controller.view.value, const ViewState(flipH: true, flipV: true));
    await controller.mirror();
    expect(controller.view.value.flipH, isFalse);
    await controller.rotateBy(-90);
    expect(controller.view.value.rot, 270);
    await controller.resetView();
    expect(controller.view.value, ViewState.fit);
    expect(requests.last['t'], 'view.reset');
  });

  testWidgets('disabled preview ignores fingers', (t) async {
    final img = (await t.runAsync(
      () => createTestImage(width: 16, height: 9),
    ))!;
    controller.scene = const Scene(imageId: 'img_1');
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScenePreview(
            controller: controller,
            enabled: false,
            loader: (_) async => img,
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump();
    final g = await t.startGesture(t.getCenter(find.byType(SceneCanvas)));
    await g.moveBy(const Offset(30, 0));
    await t.pump();
    await g.up();
    expect(lives(), isEmpty);
  });

  testWidgets('pointer cancel reverts to the start view without committing', (
    t,
  ) async {
    await pumpPreview(t);
    final box = t.getTopLeft(find.byKey(const ValueKey('scene-preview')));
    final g = await t.startGesture(box + const Offset(160, 90));
    await g.moveBy(const Offset(30, 0));
    await t.pump();
    expect(controller.view.value, isNot(ViewState.fit));
    await g.cancel();
    await t.pump();
    expect(controller.view.value, ViewState.fit);
    expect(controller.gestureActive, isFalse);
    expect(requests.where((r) => r['t'] == 'view.set'), isEmpty);
  });

  testWidgets('mirror and fit are ignored while a finger is down', (t) async {
    await pumpPreview(t);
    final box = t.getTopLeft(find.byKey(const ValueKey('scene-preview')));
    final g = await t.startGesture(box + const Offset(10, 10));
    await controller.mirror();
    expect(controller.view.value.flipH, isFalse);
    await g.up();
  });

  testWidgets('a loader that throws shows the retry', (t) async {
    controller.scene = const Scene(imageId: 'img_1');
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScenePreview(
            controller: controller,
            loader: (_) async => throw StateError('boom'),
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey('preview-retry')), findsOneWidget);
  });

  testWidgets('a failed preview is not retried until tapped', (t) async {
    var calls = 0;
    controller.scene = const Scene(imageId: 'img_1');
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScenePreview(
            controller: controller,
            loader: (_) async {
              calls++;
              return null;
            },
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump();
    expect(calls, 1);
    // ignore: invalid_use_of_protected_member
    controller.notifyListeners();
    // ignore: invalid_use_of_protected_member
    controller.notifyListeners();
    await t.pump();
    expect(calls, 1);
    expect(find.text('Preview unavailable, tap to retry'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('preview-retry')));
    await t.pump();
    await t.pump();
    expect(calls, 2);
  });
}
