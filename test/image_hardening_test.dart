import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drawing_aid_tool/image_header.dart';
import 'package:drawing_aid_tool/phone/images/image_prep.dart';
import 'package:drawing_aid_tool/tv/db/hub_database.dart';
import 'package:drawing_aid_tool/tv/library/image_routes.dart';
import 'package:drawing_aid_tool/tv/library/image_store.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'support/fake_phone_harness.dart';

/// 11000 x 11000 (121 MP) one-bit PNG: tiny on the wire, huge when decoded.
Uint8List _bombPng() => img.encodePng(
  img.Image(
    width: 11000,
    height: 11000,
    numChannels: 1,
    format: img.Format.uint1,
  ),
);

Future<String> _rawPost(
  int port,
  String head,
  Future<void> Function(Socket s) body,
) async {
  final socket = await Socket.connect('127.0.0.1', port);
  final buf = StringBuffer();
  socket.listen(
    (d) => buf.write(String.fromCharCodes(d)),
    onError: (_) {},
    cancelOnError: true,
  );
  socket.write(head);
  try {
    await body(socket);
  } catch (_) {
    // The server may hang up before we finish writing.
  }
  final end = DateTime.now().add(const Duration(seconds: 5));
  while (!buf.toString().contains('HTTP/1.1') && DateTime.now().isBefore(end)) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  socket.destroy();
  return buf.toString();
}

void main() {
  group('schema migration', () {
    test('v1 database upgrades to v2 keeping devices and pairings', () async {
      final tmp = await Directory.systemTemp.createTemp('drawaid_db_');
      addTearDown(() => tmp.delete(recursive: true));
      final file = File('${tmp.path}/v1.sqlite');
      final db = HubDatabase(
        NativeDatabase(
          file,
          setup: (raw) {
            final v = raw.select('PRAGMA user_version').first.values.first;
            if (v != 0) return;
            raw.execute('''
CREATE TABLE devices (id TEXT NOT NULL, name TEXT NOT NULL,
  role TEXT NOT NULL, created_at INTEGER NOT NULL, PRIMARY KEY (id))''');
            raw.execute('''
CREATE TABLE pairings (token_hash TEXT NOT NULL,
  device_id TEXT NOT NULL REFERENCES devices (id) ON DELETE CASCADE,
  client_name TEXT NOT NULL, created_at INTEGER NOT NULL,
  last_seen_at INTEGER NOT NULL, PRIMARY KEY (token_hash))''');
            raw.execute("INSERT INTO devices VALUES ('d_1','Old','owner',5)");
            raw.execute("INSERT INTO pairings VALUES ('h1','d_1','Old',5,5)");
            raw.execute('PRAGMA user_version = 1');
          },
        ),
      );
      addTearDown(db.close);

      expect((await db.allDevices()).single.id, 'd_1');
      expect((await db.allPairings()).single.tokenHash, 'h1');
      expect(await db.imageCount(), 0);
      await db.insertImage(
        id: 'img_1',
        name: 'n',
        w: 1,
        h: 2,
        sha256: 'a' * 64,
        bytes: 3,
        nowMs: 4,
      );
      expect((await db.imageBySha256('a' * 64))!.id, 'img_1');
      expect(await db.imageCount(), 1);
    });
  });

  group('ImageStore.init and name cleaning', () {
    test('init deletes stale .part files and keeps real images', () async {
      final dir = await Directory.systemTemp.createTemp('drawaid_init_');
      addTearDown(() => dir.delete(recursive: true));
      File('${dir.path}/upload_ab.part').writeAsBytesSync([1, 2, 3]);
      File('${dir.path}/img_1.jpg').writeAsBytesSync([9]);
      final db = HubDatabase.inMemory();
      addTearDown(db.close);
      await ImageStore(db: db, dir: dir).init();
      final names = dir.listSync().map((e) => e.uri.pathSegments.last).toList();
      expect(names, ['img_1.jpg']);
    });

    test('cleanImageName strips control chars, caps length, defaults', () {
      expect(cleanImageName('a\u0000b\u001Fc\u007F.jpg'), 'abc.jpg');
      expect(cleanImageName('x' * 300).length, 80);
      expect(cleanImageName(''), 'Image');
      expect(cleanImageName(null), 'Image');
      expect(cleanImageName('%01%02'), 'Image');
      expect(cleanImageName('%20Sun%20set%20'), 'Sun set');
    });
  });

  group('server limits', () {
    late Directory dir;
    late TestHubRig rig;
    late TestPhone phone;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('drawaid_limits_');
      rig = await TestHubRig.start(imageDir: dir);
      phone = await rig.onboardPhone('A');
    });

    tearDown(() async {
      await rig.dispose();
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });

    test(
      'chunked body over 20 MB: 413, no part files, nothing stored',
      () async {
        final reply = await _rawPost(
          rig.server.port,
          'POST /images HTTP/1.1\r\n'
          'Host: 127.0.0.1\r\n'
          'Authorization: Bearer ${phone.token}\r\n'
          'X-Image-Sha256: ${'0' * 64}\r\n'
          'Transfer-Encoding: chunked\r\n\r\n',
          (s) async {
            final mb = Uint8List(1024 * 1024);
            for (var i = 0; i < 22; i++) {
              s.add('100000\r\n'.codeUnits);
              s.add(mb);
              s.add('\r\n'.codeUnits);
              await s.flush();
            }
            s.add('0\r\n\r\n'.codeUnits);
            await s.flush();
          },
        );
        expect(reply, startsWith('HTTP/1.1 413'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(dir.listSync(), isEmpty);
        expect(await rig.db.imageCount(), 0);
      },
    );

    test('over 100 MP is refused with 422 and nothing stored', () async {
      final bytes = _bombPng();
      expect(bytes.length, lessThan(kMaxUploadBytes));
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final req = await client.postUrl(
        Uri.parse('http://127.0.0.1:${rig.server.port}/images'),
      );
      req.headers
        ..set('Authorization', 'Bearer ${phone.token}')
        ..set('X-Image-Sha256', _shaOf(bytes));
      req.contentLength = bytes.length;
      req.add(bytes);
      final res = await req.close();
      await res.drain<void>();
      expect(res.statusCode, 422);
      expect(dir.listSync(), isEmpty);
      expect(await rig.db.imageCount(), 0);
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group('phone prep limits', () {
    test('over 64 MP is refused before decoding', () async {
      await expectLater(
        prepareImage(_bombPng()),
        throwsA(
          isA<ImagePrepException>().having(
            (e) => e.message,
            'message',
            'This photo is too large to process',
          ),
        ),
      );
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('a transparent PNG over 20 MB is re-encoded as JPEG', () async {
      final rnd = Random(1);
      final im = img.Image(width: 2560, height: 2560, numChannels: 4);
      final d = im.data!.toUint8List();
      for (var i = 0; i < d.length; i++) {
        d[i] = rnd.nextInt(256);
      }
      for (var i = 3; i < d.length; i += 4) {
        d[i] = i % 8 == 3 ? 100 : 255;
      }
      final out = await prepareImage(img.encodePng(im, level: 1));
      expect(out.mime, 'image/jpeg');
      expect(out.bytes.length, lessThanOrEqualTo(kMaxUploadBytes));
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}

String _shaOf(List<int> b) => sha256.convert(b).toString();
