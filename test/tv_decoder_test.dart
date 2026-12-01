import 'dart:io';
import 'dart:typed_data';

import 'package:drawing_aid_tool/tv/db/hub_database.dart';
import 'package:drawing_aid_tool/tv/library/image_store.dart';
import 'package:drawing_aid_tool/tv/scene/viewer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HubDatabase db;
  late Directory dir;
  late ImageStore store;

  setUp(() async {
    db = HubDatabase.inMemory();
    dir = await Directory.systemTemp.createTemp('drawaid_decoder_');
    store = ImageStore(db: db, dir: dir);
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<String> add(String id, int w, int h, {Uint8List? bytes}) async {
    await db.insertImage(
      id: id,
      name: id,
      w: w,
      h: h,
      sha256: id.padRight(64, '0'),
      bytes: 1,
      nowMs: 1,
    );
    await store
        .fileFor(id, 'full')
        .writeAsBytes(
          bytes ??
              Uint8List.fromList(
                img.encodeJpg(
                  img.Image(width: w, height: h)
                    ..clear(img.ColorRgb8(90, 140, 200)),
                ),
              ),
        );
    return id;
  }

  test(
    'large images are capped at 2560 on the long edge, aspect kept',
    () async {
      final decode = storeDecoder(store);
      final wide = (await decode(await add('wide', 4000, 1000)))!;
      expect((wide.width, wide.height), (2560, 640));
      final tall = (await decode(await add('tall', 1000, 4000)))!;
      expect((tall.width, tall.height), (640, 2560));
    },
  );

  test('a small image is not upscaled', () async {
    final small = (await storeDecoder(store)(await add('small', 400, 300)))!;
    expect((small.width, small.height), (400, 300));
  });

  group('sized decoder', () {
    test('decodes at the asked long edge, aspect kept', () async {
      final decode = storeSizedDecoder(store);
      final wide = (await decode(await add('wide', 4000, 1000), 2000))!;
      expect((wide.width, wide.height), (2000, 500));
      final tall = (await decode(await add('tall', 1000, 4000), 1000))!;
      expect((tall.width, tall.height), (250, 1000));
    });

    test('is not above the stored size even when asked for more', () async {
      final decode = storeSizedDecoder(store);
      final img = (await decode(await add('small', 400, 300), 4096))!;
      expect((img.width, img.height), (400, 300));
      final big = (await decode(await add('big', 4096, 3072), 9000))!;
      expect((big.width, big.height), (4096, 3072));
    });

    test('a missing id and a corrupt file give null', () async {
      final decode = storeSizedDecoder(store);
      expect(await decode('nope', 1000), isNull);
      await add('bad', 100, 100, bytes: Uint8List.fromList([1, 2, 3, 4]));
      expect(await decode('bad', 100), isNull);
    });
  });

  test('a missing id and a corrupt file give null', () async {
    final decode = storeDecoder(store);
    expect(await decode('nope'), isNull);
    await add('bad', 100, 100, bytes: Uint8List.fromList([1, 2, 3, 4]));
    expect(await decode('bad'), isNull);
  });
}
