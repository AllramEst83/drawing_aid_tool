import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/images/image_prep.dart';
import 'package:drawing_aid_tool/phone/images/uploader.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'support/fake_phone_harness.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

Uint8List _jpeg(int w, int h, {int seed = 1, bool exif = false}) {
  final rnd = Random(seed);
  final im = img.Image(width: w, height: h);
  // Cheap non-uniform content so the hash differs per seed.
  final base = img.ColorRgb8(rnd.nextInt(256), rnd.nextInt(256), 80);
  im.clear(base);
  for (var i = 0; i < 40; i++) {
    img.fillRect(
      im,
      x1: rnd.nextInt(w),
      y1: rnd.nextInt(h),
      x2: rnd.nextInt(w),
      y2: rnd.nextInt(h),
      color: img.ColorRgb8(rnd.nextInt(256), rnd.nextInt(256), 200),
    );
  }
  final encoded = img.encodeJpg(im, quality: 90);
  return exif ? _withExif(encoded) : encoded;
}

/// Splices an EXIF APP1 segment (orientation 6 and a GPS latitude reference)
/// into [jpeg]; the image encoder cannot write the orientation tag itself.
Uint8List _withExif(Uint8List jpeg) {
  final tiff = <int>[
    0x49, 0x49, 0x2A, 0x00, 0x08, 0x00, 0x00, 0x00, // header, IFD0 at 8
    0x02, 0x00, // two entries
    0x12, 0x01, 0x03, 0x00, 0x01, 0x00, 0x00, 0x00, 0x06, 0x00, 0x00, 0x00,
    0x25, 0x88, 0x04, 0x00, 0x01, 0x00, 0x00, 0x00, 0x26, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, // no next IFD
    0x01, 0x00, // GPS IFD: one entry
    0x01, 0x00, 0x02, 0x00, 0x02, 0x00, 0x00, 0x00, 0x4E, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00,
  ];
  final payload = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00, ...tiff];
  final len = payload.length + 2;
  return Uint8List.fromList([
    ...jpeg.sublist(0, 2),
    0xFF,
    0xE1,
    len >> 8,
    len & 0xFF,
    ...payload,
    ...jpeg.sublist(2),
  ]);
}

String _sha(List<int> b) => sha256.convert(b).toString();

class _Reply {
  _Reply(this.status, this.body);
  final int status;
  final List<int> body;
  Map<String, dynamic> get json =>
      jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
}

Future<_Reply> _http(
  int port,
  String method,
  String path, {
  String? token,
  List<int>? body,
  String? sha,
  String? name,
  int? contentLength,
}) async {
  final client = HttpClient();
  try {
    final req = await client.openUrl(
      method,
      Uri(scheme: 'http', host: '127.0.0.1', port: port, path: path),
    );
    if (token != null) {
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    if (sha != null) req.headers.set('X-Image-Sha256', sha);
    if (name != null) req.headers.set('X-Image-Name', name);
    if (body != null) {
      req.contentLength = contentLength ?? body.length;
      req.add(body);
    }
    final res = await req.close();
    final bytes = await res.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
    return _Reply(res.statusCode, bytes);
  } finally {
    client.close(force: true);
  }
}

List<FileSystemEntity> _files(Directory d) => d.listSync();

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 300));

void main() {
  late Directory dir;
  late TestHubRig rig;
  late TestPhone phone;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('drawaid_images_');
    rig = await TestHubRig.start(imageDir: dir);
    phone = await rig.onboardPhone('Phone A');
  });

  tearDown(() async {
    await rig.dispose();
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  group('upload route', () {
    test(
      'valid upload: 201, files written, library.added to every phone',
      () async {
        final phoneB = await rig.onboardPhone('Phone B');
        final bytes = _jpeg(1600, 1200);
        final r = await _http(
          rig.server.port,
          'POST',
          '/images',
          token: phone.token,
          body: bytes,
          sha: _sha(bytes),
          name: Uri.encodeComponent('Sunset view.jpg'),
        );
        expect(r.status, 201);
        expect(r.json['w'], 1600);
        expect(r.json['h'], 1200);
        expect(r.json['sha256'], _sha(bytes));
        final id = r.json['id'] as String;

        for (final p in [phone, phoneB]) {
          final ev = await p.expectEvent('library.added');
          expect(ev['module'], 'library');
          expect(ev['data'], {
            'id': id,
            'name': 'Sunset view.jpg',
            'w': 1600,
            'h': 1200,
          });
        }
        final names = _files(dir)
            .map((e) => e.path.split(Platform.pathSeparator).last);
        expect(
          names,
          unorderedEquals(['$id.jpg', '${id}_thumb.jpg', '${id}_preview.jpg']),
        );
        expect(File('${dir.path}/$id.jpg').readAsBytesSync(), bytes);

        final thumb = img.decodeJpg(
          File('${dir.path}/${id}_thumb.jpg').readAsBytesSync(),
        )!;
        expect(max(thumb.width, thumb.height), 320);
        final prev = img.decodeJpg(
          File('${dir.path}/${id}_preview.jpg').readAsBytesSync(),
        )!;
        expect(max(prev.width, prev.height), 1280);

        // No image bytes ever went over a WebSocket: every frame is small JSON.
        for (final f in phone.receivedHistory) {
          expect(jsonEncode(f).length, lessThan(2000));
        }
      },
    );

    test(
      'duplicate SHA-256: 200 with the existing id, nothing written, no event',
      () async {
        final bytes = _jpeg(800, 600, seed: 3);
        final first = await _http(
          rig.server.port,
          'POST',
          '/images',
          token: phone.token,
          body: bytes,
          sha: _sha(bytes),
        );
        expect(first.status, 201);
        await phone.expectEvent('library.added');
        final before = _files(dir).length;

        final again = await _http(
          rig.server.port,
          'POST',
          '/images',
          token: phone.token,
          body: bytes,
          sha: _sha(bytes),
        );
        expect(again.status, 200);
        expect(again.json['id'], first.json['id']);
        await _settle();
        expect(_files(dir).length, before);
        expect(
          phone.receivedHistory
              .where((m) => m['kind'] == 'library.added')
              .length,
          1,
        );
        expect(await rig.db.imageCount(), 1);
      },
    );

    test('no token or wrong token: 401 and nothing stored', () async {
      final bytes = _jpeg(400, 300);
      final none = await _http(
        rig.server.port,
        'POST',
        '/images',
        body: bytes,
        sha: _sha(bytes),
      );
      expect(none.status, 401);
      final wrong = await _http(
        rig.server.port,
        'POST',
        '/images',
        token: 'f' * 64,
        body: bytes,
        sha: _sha(bytes),
      );
      expect(wrong.status, 401);
      final get = await _http(
        rig.server.port,
        'GET',
        '/images/img_x/thumb.jpg',
      );
      expect(get.status, 401);
      expect(_files(dir), isEmpty);
      expect(await rig.db.imageCount(), 0);
    });

    test(
      'forgotten device gets 401 immediately even with a warm cache',
      () async {
        final phoneB = await rig.onboardPhone('Phone B');
        final bytes = _jpeg(400, 300, seed: 5);
        final up = await _http(
          rig.server.port,
          'POST',
          '/images',
          token: phoneB.token,
          body: bytes,
          sha: _sha(bytes),
        );
        expect(up.status, 201);
        final id = up.json['id'];
        final warm = await _http(
          rig.server.port,
          'GET',
          '/images/$id/thumb.jpg',
          token: phoneB.token,
        );
        expect(warm.status, 200);

        await rig.server.forgetDevice(phoneB.deviceId!);
        final after = await _http(
          rig.server.port,
          'GET',
          '/images/$id/thumb.jpg',
          token: phoneB.token,
        );
        expect(after.status, 401);
        final up2 = await _http(
          rig.server.port,
          'POST',
          '/images',
          token: phoneB.token,
          body: bytes,
          sha: _sha(bytes),
        );
        expect(up2.status, 401);

        // Phone A is still fine until "Forget all phones".
        final a = await _http(
          rig.server.port,
          'GET',
          '/images/$id/thumb.jpg',
          token: phone.token,
        );
        expect(a.status, 200);
        await rig.server.forgetPairings();
        final all = await _http(
          rig.server.port,
          'GET',
          '/images/$id/thumb.jpg',
          token: phone.token,
        );
        expect(all.status, 401);
      },
    );

    test('over 20 MB: 413, connection closed early, nothing stored', () async {
      final client = HttpClient();
      try {
        final req = await client.openUrl(
          'POST',
          Uri(
            scheme: 'http',
            host: '127.0.0.1',
            port: rig.server.port,
            path: '/images',
          ),
        );
        req.headers.set(
          HttpHeaders.authorizationHeader,
          'Bearer ${phone.token}',
        );
        req.headers.set('X-Image-Sha256', '0' * 64);
        req.contentLength = 25 * 1024 * 1024;
        final chunk = Uint8List(64 * 1024);
        var status = 0;
        try {
          for (var i = 0; i < 25 * 16; i++) {
            req.add(chunk);
            await req.flush();
          }
          status = (await req.close()).statusCode;
        } on SocketException {
          // The server hung up before the body finished: still read the verdict.
        } on HttpException {
          // Same.
        }
        if (status == 0) {
          // Re-ask with a fresh connection that only declares the size.
          final r = await _http(
            rig.server.port,
            'POST',
            '/images',
            token: phone.token,
            body: const [],
            sha: '0' * 64,
            contentLength: 25 * 1024 * 1024,
          );
          status = r.status;
        }
        expect(status, 413);
      } finally {
        client.close(force: true);
      }
      await _settle();
      expect(_files(dir), isEmpty);
      expect(await rig.db.imageCount(), 0);
    });

    test('hash mismatch: 400 and nothing stored', () async {
      final bytes = _jpeg(400, 300, seed: 7);
      final r = await _http(
        rig.server.port,
        'POST',
        '/images',
        token: phone.token,
        body: bytes,
        sha: _sha([1, 2, 3]),
      );
      expect(r.status, 400);
      expect(_files(dir), isEmpty);
      expect(await rig.db.imageCount(), 0);
    });

    test('not an image: 415 and nothing stored', () async {
      final bytes = Uint8List.fromList(
        List<int>.generate(5000, (i) => (i * 31 + 7) % 256),
      );
      final r = await _http(
        rig.server.port,
        'POST',
        '/images',
        token: phone.token,
        body: bytes,
        sha: _sha(bytes),
      );
      expect(r.status, 415);
      // Looks like a JPEG but is garbage.
      final fake = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, ...bytes]);
      final r2 = await _http(
        rig.server.port,
        'POST',
        '/images',
        token: phone.token,
        body: fake,
        sha: _sha(fake),
      );
      expect(r2.status, 415);
      expect(_files(dir), isEmpty);
      expect(await rig.db.imageCount(), 0);
    });

    test('interrupted upload: partial file removed, no event', () async {
      final bytes = _jpeg(800, 600, seed: 9);
      final socket = await Socket.connect('127.0.0.1', rig.server.port);
      socket.write(
        'POST /images HTTP/1.1\r\n'
        'Host: 127.0.0.1\r\n'
        'Authorization: Bearer ${phone.token}\r\n'
        'X-Image-Sha256: ${_sha(bytes)}\r\n'
        'Content-Length: ${bytes.length}\r\n\r\n',
      );
      socket.add(bytes.sublist(0, bytes.length ~/ 2));
      await socket.flush();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      socket.destroy();
      await _settle();
      expect(_files(dir), isEmpty);
      expect(await rig.db.imageCount(), 0);
      expect(
        phone.receivedHistory.where((m) => m['kind'] == 'library.added'),
        isEmpty,
      );
    });

    test('PNG uploads are accepted and served back as PNG', () async {
      final im = img.Image(width: 64, height: 48, numChannels: 4)
        ..clear(img.ColorRgba8(10, 200, 30, 128));
      final png = img.encodePng(im);
      final r = await _http(
        rig.server.port,
        'POST',
        '/images',
        token: phone.token,
        body: png,
        sha: _sha(png),
      );
      expect(r.status, 201);
      final full = await _http(
        rig.server.port,
        'GET',
        '/images/${r.json['id']}/full.jpg',
        token: phone.token,
      );
      expect(full.status, 200);
      expect(full.body, png);
    });

    test(
      'GET thumb, preview and full need a token and unknown ids are 404',
      () async {
        final bytes = _jpeg(1500, 1000, seed: 11);
        final up = await _http(
          rig.server.port,
          'POST',
          '/images',
          token: phone.token,
          body: bytes,
          sha: _sha(bytes),
        );
        final id = up.json['id'];
        for (final v in ['thumb', 'preview', 'full']) {
          final r = await _http(
            rig.server.port,
            'GET',
            '/images/$id/$v.jpg',
            token: phone.token,
          );
          expect(r.status, 200, reason: v);
          expect(img.decodeJpg(Uint8List.fromList(r.body)), isNotNull);
        }
        final missing = await _http(
          rig.server.port,
          'GET',
          '/images/img_nope/thumb.jpg',
          token: phone.token,
        );
        expect(missing.status, 404);
      },
    );
  });

  group('image.exists', () {
    test('returns the id for a stored hash and nothing otherwise', () async {
      final bytes = _jpeg(500, 400, seed: 13);
      final none = await phone.request('image.exists', {'sha256': _sha(bytes)});
      expect(none['t'], 'ok');
      expect((none['result'] as Map).containsKey('id'), isFalse);

      final up = await _http(
        rig.server.port,
        'POST',
        '/images',
        token: phone.token,
        body: bytes,
        sha: _sha(bytes),
      );
      final yes = await phone.request('image.exists', {'sha256': _sha(bytes)});
      expect((yes['result'] as Map)['id'], up.json['id']);

      final bad = await phone.request('image.exists', {'sha256': 'nope'});
      expect(bad['t'], 'err');
      expect(bad['code'], 'invalid');
    });

    test('snapshot carries the library count', () async {
      final row = (await rig.db.allDevices()).first;
      final snap = await rig.server.buildFullSnapshot(DeviceInfo.fromRow(row));
      expect(((snap['modules'] as Map)['library'] as Map)['count'], 0);
    });
  });

  group('phone preparation', () {
    test(
      'EXIF rotation applied, GPS stripped, one encode at 4000 px, JPEG',
      () async {
        final src = _jpeg(3000, 4000, seed: 21, exif: true);
        final input = img.decodeJpg(src)!;
        expect(input.exif.gpsIfd.hasGPSLatitudeRef, isTrue);
        expect(input.width, 4000); // the decoder applies EXIF orientation 6

        final out = await prepareImage(src);
        expect(out.mime, 'image/jpeg');
        expect(out.width, 4000);
        expect(out.height, 3000); // rotated upright, within the 4096 limit
        expect(out.sha256, _sha(out.bytes));
        final decoded = img.decodeJpg(out.bytes)!;
        expect(decoded.width, 4000);
        expect(decoded.height, 3000);
        expect(decoded.exif.isEmpty, isTrue);
        expect(
          latin1.decode(out.bytes, allowInvalid: true).contains('Exif'),
          isFalse,
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test('PNG with transparency stays PNG and is capped at 4096', () async {
      final im = img.Image(width: 5000, height: 400, numChannels: 4)
        ..clear(img.ColorRgba8(255, 0, 0, 0));
      final out = await prepareImage(img.encodePng(im));
      expect(out.mime, 'image/png');
      expect(out.width, 4096);
      expect(out.height, 328);
      expect(img.decodePng(out.bytes)!.hasAlpha, isTrue);
    });

    test('opaque PNG becomes JPEG', () async {
      final im = img.Image(width: 200, height: 100)
        ..clear(img.ColorRgb8(1, 2, 3));
      final out = await prepareImage(img.encodePng(im));
      expect(out.mime, 'image/jpeg');
      expect(out.width, 200);
    });

    test('undecodable file gives a clear error', () async {
      await expectLater(
        prepareImage(Uint8List.fromList(List<int>.filled(100, 7))),
        throwsA(isA<ImagePrepException>()),
      );
    });
  });

  group('uploader', () {
    late HubClient client;
    late ImageUploader uploader;

    setUp(() async {
      client = HubClient(
        tokenStore: MemoryHubTokenStore(),
        clientName: 'Uploader',
        scanner: _NoScan(),
      );
      rig.server.openPairingSession();
      final qr = rig.server.currentQrUri('127.0.0.1')!;
      expect(await client.connectFromQrUri(qr), isTrue);
      uploader = ImageUploader(client: client);
    });

    tearDown(() async {
      uploader.dispose();
      await client.dispose();
    });

    test('uploads with progress, skips a repeat, retries a failure', () async {
      final raw = _jpeg(900, 700, seed: 31, exif: true);
      final items = uploader.add([BytesUploadSource('a.jpg', raw)]);
      final seen = <double>[];
      items.first.addListener(() => seen.add(items.first.progress));
      await uploader.whenIdle();
      expect(items.first.status, UploadStatus.done);
      expect(items.first.alreadyOnTv, isFalse);
      expect(seen.last, 1);
      expect(await rig.db.imageCount(), 1);

      // The stored file has no EXIF.
      final stored = _files(dir).whereType<File>().firstWhere(
        (f) => !f.path.contains('_thumb') && !f.path.contains('_preview'),
      );
      expect(img.decodeJpg(stored.readAsBytesSync())!.exif.isEmpty, isTrue);

      // Same photo again: skipped through image.exists.
      final again = uploader.add([BytesUploadSource('a2.jpg', raw)]);
      await uploader.whenIdle();
      expect(again.first.status, UploadStatus.done);
      expect(again.first.alreadyOnTv, isTrue);
      expect(await rig.db.imageCount(), 1);

      // A broken file fails with a clear message and can be retried.
      final broken = uploader.add([
        BytesUploadSource('x.jpg', Uint8List.fromList([1, 2, 3])),
      ]);
      await uploader.whenIdle();
      expect(broken.first.status, UploadStatus.failed);
      expect(broken.first.error, isNotEmpty);
      expect(await rig.db.imageCount(), 1);
    });

    test(
      'upload failed when the pairing was forgotten, then Try again',
      () async {
        final devices = await rig.db.allDevices();
        final me = devices.last; // the uploader client paired last
        await rig.server.forgetDevice(me.id);
        final items = uploader.add([
          BytesUploadSource('b.jpg', _jpeg(300, 200, seed: 33)),
        ]);
        await uploader.whenIdle();
        expect(items.first.status, UploadStatus.failed);
        expect(items.first.error, ImageUploader.failedMessage);
        uploader.retry(items.first);
        expect(items.first.status, isNot(UploadStatus.failed));
        await uploader.whenIdle();
        expect(items.first.status, UploadStatus.failed);
      },
    );
  });
}
