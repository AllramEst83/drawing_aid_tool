import 'dart:convert';
import 'dart:io';

import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_aid_tool/main_tv.dart' as tv;
import 'package:drawing_aid_tool/tv/db/hub_database.dart';
import 'package:drawing_aid_tool/tv/library/image_store.dart';
import 'package:drawing_aid_tool/tv/scene/scene_module.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_aid_tool/tv/server/hub_server.dart';
import 'package:drawing_aid_tool/tv/tv_store.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() => HttpOverrides.global = null);

  late HubDatabase db;
  late Directory dir;
  late HubServer server;
  late SceneModule scene;
  late ImageStore images;

  setUp(() async {
    db = HubDatabase.inMemory();
    dir = await Directory.systemTemp.createTemp('drawaid_tvapp_');
    server = HubServer(db: db, store: MemoryTvStore(), name: 'Test TV');
    images = ImageStore(db: db, dir: dir);
    scene = SceneModule(db: db, images: images, now: () => server.currentTime);
    server.registerModule(scene);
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
      ),
    );
  }

  testWidgets('pausing the app saves the scene without waiting for the '
      'debounce', (t) async {
    await pumpApp(t);
    await t.runAsync(() async {
      await db.insertImage(
        id: 'img_1',
        name: 'n',
        w: 4,
        h: 3,
        sha256: 'a' * 64,
        bytes: 1,
        nowMs: 1,
      );
      await ImageStore(
        db: db,
        dir: dir,
      ).fileFor('img_1', 'full').writeAsBytes([1]);
      Future<void> call(String type, Map<String, Object?> args) =>
          scene.handlers[type]!.handler(
            HubCall(
              type: type,
              device: DeviceInfo.tv,
              args: args,
              connectionId: 'x',
            ),
          );
      await call('image.select', {'imageId': 'img_1'});
      await call('view.set', {'v': const ViewState(scale: 2).toJson()});
      expect(await db.loadSceneJson(), isNull, reason: 'still debounced');

      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final saved = Scene.fromJson(jsonDecode((await db.loadSceneJson())!));
      expect(saved.imageId, 'img_1');
      expect(saved.view.scale, 2);
    });
  });

  testWidgets('the pairing dialog closes when a phone finishes pairing', (
    t,
  ) async {
    await pumpApp(t);
    final ws = await t.runAsync(() async {
      await server.start();
      final socket = await WebSocket.connect(
        'ws://127.0.0.1:${server.port}$kWsPath',
      );
      final frames = socket
          .map((e) => jsonDecode(e as String))
          .asBroadcastStream();
      socket.add(
        encodeFrame(HubMsg.hello, {'v': kProtocolVersion, 'client': 'Phone'}),
      );
      await frames.firstWhere((f) => f['t'] == HubMsg.pairRequired);
      return (socket: socket, frames: frames);
    });
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byType(Dialog), findsOneWidget, reason: 'PIN dialog is up');

    await t.runAsync(() async {
      ws!.socket.add(
        encodeFrame(HubMsg.pair, {'pin': server.pairingCredentials.value!.pin}),
      );
      await ws.frames.firstWhere((f) => f['t'] == HubMsg.ready);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byType(Dialog), findsNothing, reason: 'closed after pairing');

    await t.runAsync(() async {
      await ws!.socket.close();
      await server.stop();
    });
  });

  testWidgets('a second pair request does not stack another dialog', (t) async {
    await pumpApp(t);
    final sockets = <WebSocket>[];
    await t.runAsync(() async {
      await server.start();
      for (var i = 0; i < 2; i++) {
        final ws = await WebSocket.connect(
          'ws://127.0.0.1:${server.port}$kWsPath',
        );
        sockets.add(ws);
        ws.add(
          encodeFrame(HubMsg.hello, {'v': kProtocolVersion, 'client': 'P$i'}),
        );
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
    });
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('PIN:'), findsOneWidget);
    expect(find.byType(Dialog), findsOneWidget);
    await t.runAsync(() async {
      for (final s in sockets) {
        await s.close();
      }
      await server.stop();
    });
  });
}
