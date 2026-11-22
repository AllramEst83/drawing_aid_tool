import 'dart:io';
import 'dart:typed_data';

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/images/uploader.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'pairing_and_roles_test.dart' show newClient, until;
import 'support/fake_phone_harness.dart';

Uint8List _jpeg(int w, int h, int shade) {
  final im = img.Image(width: w, height: h)
    ..clear(img.ColorRgb8(shade, 120, 200));
  img.fillRect(
    im,
    x1: 0,
    y1: 0,
    x2: w ~/ 2,
    y2: h ~/ 2,
    color: img.ColorRgb8(255 - shade, 10, 10),
  );
  return Uint8List.fromList(img.encodeJpg(im, quality: 90));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => HttpOverrides.global = null);

  late Directory dir;
  late TestHubRig rig;
  late HubClient client;
  late PhoneAppController controller;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('drawaid_flow_');
    rig = await TestHubRig.start(imageDir: dir, withScene: true);
    rig.server.openPairingSession();
    client = newClient(MemoryHubTokenStore());
    expect(
      await client.connectFromQrUri(rig.server.currentQrUri('127.0.0.1')!),
      isTrue,
    );
    controller = PhoneAppController(client: client);
  });

  tearDown(() async {
    controller.dispose();
    await client.dispose();
    await rig.dispose();
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  test('the first uploaded image is selected when the TV shows nothing, a '
      'later one is not', () async {
    controller.uploader.add([
      BytesUploadSource('one.jpg', _jpeg(640, 480, 40)),
    ]);
    await controller.uploader.whenIdle();
    await until(() => rig.scene!.current.imageId != null);
    final first = rig.scene!.current.imageId;
    await until(() => controller.scene.imageId == first);

    controller.uploader.add([
      BytesUploadSource('two.jpg', _jpeg(640, 480, 90)),
    ]);
    await controller.uploader.whenIdle();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(rig.scene!.current.imageId, first);
  });

  test('another phone moves the view; local gesture wins; sendLive reaches '
      'it', () async {
    final id = await rig.addImage('img_x');
    final other = await rig.onboardPhone('Other');
    await controller.selectImage(id);
    await until(() => controller.scene.imageId == id);

    // Remote live frame and release are applied.
    other.send('view.live', {
      'seq': 1,
      'sceneRev': 1,
      'v': const ViewState(scale: 2).toJson(),
    });
    await until(() => controller.view.value.scale == 2);
    await other.request('view.set', {'v': const ViewState(scale: 3).toJson()});
    await until(() => controller.view.value.scale == 3);

    // While a finger is down the remote view is ignored.
    controller.gestureActive = true;
    await other.request('view.set', {'v': const ViewState(scale: 5).toJson()});
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(controller.view.value.scale, 3);
    controller.gestureActive = false;

    // Frames from this phone reach the other one, with a rising seq.
    rig.clock.advance(const Duration(seconds: 1)); // The other claim lapsed.
    controller.sendLive(const ViewState(scale: 1.5));
    controller.sendLive(const ViewState(scale: 1.6));
    final f = await other.waitFor(
      (m) => m['t'] == 'view.live' && m['seq'] == 2,
    );
    expect((f['v'] as Map)['scale'], 1.6);
    expect(rig.scene!.view.value.scale, 1.6);

    // A release persists through the request path.
    await controller.setView(const ViewState(scale: 1.7));
    expect(rig.scene!.current.view.scale, 1.7);
  });

  test('a joining phone gets the scene from the snapshot', () async {
    final id = await rig.addImage('img_y');
    await controller.selectImage(id);
    await until(() => controller.scene.imageId == id);
    await controller.setView(const ViewState(scale: 2.5, cx: 0.4));
    final c2 = PhoneAppController(
      client: (() {
        final c = newClient(MemoryHubTokenStore());
        rig.server.openPairingSession();
        return c;
      })(),
    );
    addTearDown(() async {
      c2.dispose();
      await c2.client.dispose();
    });
    expect(
      await c2.client.connectFromQrUri(rig.server.currentQrUri('127.0.0.1')!),
      isTrue,
    );
    await until(() => c2.scene.imageId == id);
    expect(c2.view.value.scale, 2.5);
  });

  test('preview downloads over HTTP with the token in a header', () async {
    controller.uploader.add([BytesUploadSource('p.jpg', _jpeg(1600, 900, 70))]);
    await controller.uploader.whenIdle();
    await until(() => controller.scene.imageId != null);
    final image = await controller.loadPreview(controller.scene.imageId!);
    expect(image, isNotNull);
    expect(image!.width, 1280);
    expect(await controller.loadPreview('img_missing'), isNull);
  });
}
