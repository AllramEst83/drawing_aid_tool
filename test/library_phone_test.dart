import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/images/uploader.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/tv/library/image_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'support/fake_phone_harness.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

Uint8List _jpeg(int seed) {
  final rnd = Random(seed);
  final im = img.Image(width: 80, height: 60)
    ..clear(img.ColorRgb8(rnd.nextInt(256), rnd.nextInt(256), 60));
  return img.encodeJpg(im, quality: 90);
}

Future<void> _until(bool Function() test) async {
  final end = DateTime.now().add(const Duration(seconds: 3));
  while (!test()) {
    if (DateTime.now().isAfter(end)) throw TimeoutException('condition');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late Directory dir;
  late TestHubRig rig;
  late HubClient client;
  late PhoneAppController phone;

  Future<void> start({LibraryLimits? limits}) async {
    dir = await Directory.systemTemp.createTemp('drawaid_libphone_');
    rig = await TestHubRig.start(
      imageDir: dir,
      withScene: true,
      limits: limits,
    );
    client = HubClient(
      tokenStore: MemoryHubTokenStore(),
      clientName: 'Phone',
      scanner: _NoScan(),
    );
    rig.server.openPairingSession();
    expect(
      await client.connectFromQrUri(rig.server.currentQrUri('127.0.0.1')!),
      isTrue,
    );
    phone = PhoneAppController(client: client);
  }

  tearDown(() async {
    phone.dispose();
    await client.dispose();
    await rig.dispose();
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  test('thumbnails load with the token header and are cached', () async {
    await start();
    await rig.addImage('img_a');
    await rig.imageStore!.fileFor('img_a', 'thumb').writeAsBytes([9, 8, 7]);
    expect(await phone.thumbs.get('img_a'), [9, 8, 7]);
    expect(phone.thumbs.contains('img_a'), isTrue);
    expect(await phone.thumbs.get('missing'), isNull);
    expect(phone.thumbs.contains('missing'), isFalse);
  });

  test('showing an image moves it to the top of Recent', () async {
    await start();
    await rig.addImage('img_a');
    await rig.addImage('img_b');
    expect((await phone.libraryList()).items.first.id, 'img_b');
    await phone.selectImage('img_a');
    final page = await phone.libraryList();
    expect(page.items.map((i) => i.id), ['img_a', 'img_b']);
    expect(page.items.first.favourite, isFalse);
    expect(rig.scene!.current.imageId, 'img_a');
  });

  test(
    'library events reload lists, evict thumbnails, clear the scene',
    () async {
      await start();
      await rig.addImage('img_a');
      await rig.imageStore!.fileFor('img_a', 'thumb').writeAsBytes([1]);
      await phone.selectImage('img_a');
      await _until(() => phone.scene.imageId == 'img_a');
      await phone.thumbs.get('img_a');
      final before = phone.libraryRevision.value;

      await phone.setFavourite('img_a', true);
      await _until(() => phone.libraryRevision.value > before);
      expect(
        (await phone.libraryList(view: 'favourites')).items.single.id,
        'img_a',
      );

      await phone.deleteImage('img_a'); // the first phone is the owner
      await _until(() => phone.scene.imageId == null);
      await _until(() => !phone.thumbs.contains('img_a'));
      expect((await phone.libraryList()).items, isEmpty);
    },
  );

  test('a full library: upload gets "Library full", owner cleans up, '
      'then the retry works; nothing is deleted before that', () async {
    await start(limits: LibraryLimits(maxCount: 2, maxBytes: 1 << 30));
    await rig.addImage('img_a');
    await rig.addImage('img_b');
    final signals = phone.libraryFullSignal.value;

    final item = phone.uploader.add([
      BytesUploadSource('new.jpg', _jpeg(5)),
    ]).first;
    await phone.uploader.whenIdle();
    expect(item.status, UploadStatus.failed);
    expect(item.error, ImageUploader.libraryFullMessage);
    expect(item.libraryFull, isTrue);
    // The pre-check refused it: no body reached the TV, so no event either.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(phone.libraryFullSignal.value, signals);
    expect(dir.listSync().where((f) => f.path.endsWith('.part')), isEmpty);
    expect(await rig.db.imageCount(), 2);

    expect(phone.isOwner, isTrue);
    final deleted = await phone.cleanupLibrary();
    expect(deleted, ['img_a']);
    phone.uploader.retry(item);
    await phone.uploader.whenIdle();
    expect(item.status, UploadStatus.done);
    expect(item.libraryFull, isFalse);
  });
}
