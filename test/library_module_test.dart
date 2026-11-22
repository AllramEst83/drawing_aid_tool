import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_aid_tool/tv/db/hub_database.dart';
import 'package:drawing_aid_tool/tv/library/image_routes.dart';
import 'package:drawing_aid_tool/tv/library/image_store.dart';
import 'package:drawing_aid_tool/tv/library/library_module.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'support/fake_phone_harness.dart';

Uint8List _jpeg(int seed) {
  final rnd = Random(seed);
  final im = img.Image(width: 64, height: 48)
    ..clear(img.ColorRgb8(rnd.nextInt(256), rnd.nextInt(256), 90));
  for (var i = 0; i < 10; i++) {
    img.fillRect(
      im,
      x1: rnd.nextInt(64),
      y1: rnd.nextInt(48),
      x2: rnd.nextInt(64),
      y2: rnd.nextInt(48),
      color: img.ColorRgb8(rnd.nextInt(256), rnd.nextInt(256), 200),
    );
  }
  return img.encodeJpg(im, quality: 90);
}

Future<({int status, Map<String, dynamic>? json})> _upload(
  int port,
  String token,
  Uint8List body,
) async {
  final client = HttpClient();
  try {
    final req = await client.openUrl(
      'POST',
      Uri(scheme: 'http', host: '127.0.0.1', port: port, path: '/images'),
    );
    req.headers
      ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
      ..set('X-Image-Sha256', sha256.convert(body).toString())
      ..set('X-Image-Name', 'upload');
    req.contentLength = body.length;
    req.add(body);
    final res = await req.close();
    final text = utf8.decode(
      await res.fold<List<int>>(<int>[], (a, b) => a..addAll(b)),
    );
    Map<String, dynamic>? json;
    try {
      json = jsonDecode(text) as Map<String, dynamic>;
    } catch (_) {}
    return (status: res.statusCode, json: json);
  } finally {
    client.close(force: true);
  }
}

void main() {
  late Directory dir;
  late TestHubRig rig;
  late TestPhone owner;

  Future<void> seed(
    String id, {
    String? name,
    int usedAt = 100,
    int bytes = 10,
  }) async {
    await rig.db.insertImage(
      id: id,
      name: name ?? id,
      w: 400,
      h: 300,
      sha256: id.padRight(64, '0'),
      bytes: bytes,
      nowMs: usedAt,
    );
    for (final v in ['full', 'thumb', 'preview']) {
      await rig.imageStore!.fileFor(id, v).writeAsBytes([1, 2, 3]);
    }
  }

  Future<void> start({
    LibraryLimits? limits,
    Future<void> Function(String id)? beforeCleanupDelete,
  }) async {
    dir = await Directory.systemTemp.createTemp('drawaid_lib_');
    rig = await TestHubRig.start(
      imageDir: dir,
      withScene: true,
      limits: limits,
      beforeCleanupDelete: beforeCleanupDelete,
    );
    owner = await rig.onboardPhone('Owner');
  }

  tearDown(() async {
    await rig.dispose();
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  List<String> ids(Map<String, dynamic> reply) => [
    for (final i in (reply['result']['items'] as List)) i['id'] as String,
  ];

  group('library.list', () {
    test('recent: the most recently selected image comes first', () async {
      await start();
      await seed('img_a', usedAt: 100);
      await seed('img_b', usedAt: 200);
      await seed('img_c', usedAt: 300);
      expect(ids(await owner.request('library.list', {'view': 'recent'})), [
        'img_c',
        'img_b',
        'img_a',
      ]);
      await owner.request('image.select', {'imageId': 'img_a'});
      final r = await owner.request('library.list', {'view': 'recent'});
      expect(ids(r), ['img_a', 'img_c', 'img_b']);
      final first = (r['result']['items'] as List).first as Map;
      expect(first.keys, containsAll(['id', 'name', 'w', 'h', 'favourite']));
    });

    test('search is a case-insensitive substring match', () async {
      await start();
      await seed('img_a', name: 'Sunset beach');
      await seed('img_b', name: 'Mountain');
      await seed('img_c', name: 'SUNNY day');
      final r = await owner.request('library.list', {'q': 'sun'});
      expect(ids(r).toSet(), {'img_a', 'img_c'});
      final none = await owner.request('library.list', {'q': 'zzz'});
      expect(none['t'], HubMsg.ok);
      expect(ids(none), isEmpty);
    });

    test('130 images page 60, 60, 10 and a bad cursor is invalid', () async {
      await start();
      for (var i = 0; i < 130; i++) {
        await seed('img_${i.toString().padLeft(3, '0')}', usedAt: 100 + i);
      }
      final p1 = await owner.request('library.list', {'view': 'recent'});
      expect(ids(p1).length, 60);
      final p2 = await owner.request('library.list', {
        'cursor': p1['result']['next'],
      });
      expect(ids(p2).length, 60);
      final p3 = await owner.request('library.list', {
        'cursor': p2['result']['next'],
      });
      expect(ids(p3).length, 10);
      expect(p3['result'].containsKey('next'), isFalse);
      expect({...ids(p1), ...ids(p2), ...ids(p3)}.length, 130);
      for (final bad in ['abc', '-1', 5]) {
        final r = await owner.request('library.list', {'cursor': bad});
        expect(r['code'], HubErrorCode.invalid);
      }
      final badView = await owner.request('library.list', {'view': 'x'});
      expect(badView['code'], HubErrorCode.invalid);
    });
  });

  group('favourites, rename, albums', () {
    test('favourite lists the image, emits library.updated', () async {
      await start();
      await seed('img_a');
      await seed('img_b');
      final other = await rig.onboardPhone('Controller');
      expect(other.role, 'controller');
      final r = await other.request('library.favourite', {
        'id': 'img_b',
        'on': true,
      });
      expect(r['t'], HubMsg.ok);
      final ev = await owner.expectEvent('library.updated');
      expect(ev['data'], {'id': 'img_b', 'name': 'img_b', 'favourite': true});
      final fav = await owner.request('library.list', {'view': 'favourites'});
      expect(ids(fav), ['img_b']);
      await other.request('library.favourite', {'id': 'img_b', 'on': false});
      expect(
        ids(await owner.request('library.list', {'view': 'favourites'})),
        isEmpty,
      );
      expect(
        (await owner.request('library.favourite', {
          'id': 'nope',
          'on': true,
        }))['code'],
        HubErrorCode.notFound,
      );
      expect(
        (await owner.request('library.favourite', {
          'id': 'img_a',
          'on': 'x',
        }))['code'],
        HubErrorCode.invalid,
      );
    });

    test('rename trims, notifies all phones, validates length', () async {
      await start();
      await seed('img_a');
      final other = await rig.onboardPhone('Controller');
      final r = await other.request('library.rename', {
        'id': 'img_a',
        'name': '  New name  ',
      });
      expect(r['t'], HubMsg.ok);
      for (final p in [owner, other]) {
        final ev = await p.expectEvent('library.updated');
        expect((ev['data'] as Map)['name'], 'New name');
      }
      for (final bad in ['', '   ', 'x' * 81]) {
        final e = await owner.request('library.rename', {
          'id': 'img_a',
          'name': bad,
        });
        expect(e['code'], HubErrorCode.invalid);
      }
      final ok = await owner.request('library.rename', {
        'id': 'img_a',
        'name': 'x' * 80,
      });
      expect(ok['t'], HubMsg.ok);
      expect(
        (await owner.request('library.rename', {
          'id': 'nope',
          'name': 'a',
        }))['code'],
        HubErrorCode.notFound,
      );
    });

    test('album: create, add 2, remove 1, delete keeps the images', () async {
      await start();
      await seed('img_a');
      await seed('img_b');
      await seed('img_c');
      final other = await rig.onboardPhone('Controller');
      final created = await other.request('album.create', {'name': 'Faces'});
      final albumId = created['result']['id'] as String;
      await owner.expectEvent('library.albums.changed');
      await other.request('album.add', {
        'albumId': albumId,
        'imageIds': ['img_a', 'img_b'],
      });
      await other.request('album.remove', {
        'albumId': albumId,
        'imageIds': ['img_a'],
      });
      var albums = (await owner.request('library.albums'))['result']['albums'];
      expect(albums, [
        {'id': albumId, 'name': 'Faces', 'count': 1},
      ]);
      final inAlbum = await owner.request('library.list', {
        'view': 'album',
        'albumId': albumId,
      });
      expect(ids(inAlbum), ['img_b']);
      expect(ids(await owner.request('library.list')).length, 3);

      await owner.request('album.rename', {
        'albumId': albumId,
        'name': 'People',
      });
      albums = (await owner.request('library.albums'))['result']['albums'];
      expect(albums.single['name'], 'People');

      await owner.request('album.delete', {'albumId': albumId});
      expect(
        (await owner.request('library.albums'))['result']['albums'],
        isEmpty,
      );
      expect(ids(await owner.request('library.list')).length, 3);

      for (final t in ['album.add', 'album.remove']) {
        final e = await owner.request(t, {
          'albumId': 'nope',
          'imageIds': ['img_a'],
        });
        expect(e['code'], HubErrorCode.notFound);
      }
      expect(
        (await owner.request('album.rename', {
          'albumId': 'nope',
          'name': 'a',
        }))['code'],
        HubErrorCode.notFound,
      );
      expect(
        (await owner.request('album.delete', {'albumId': 'nope'}))['code'],
        HubErrorCode.notFound,
      );
      expect(
        (await owner.request('album.create', {'name': ''}))['code'],
        HubErrorCode.invalid,
      );
    });
  });

  group('delete', () {
    test('owner deletes the current image: files, row, album, scene', () async {
      await start();
      await seed('img_a');
      await seed('img_b');
      final other = await rig.onboardPhone('Controller');
      final album = (await owner.request('album.create', {
        'name': 'A',
      }))['result']['id'];
      await owner.request('album.add', {
        'albumId': album,
        'imageIds': ['img_a'],
      });
      await owner.request('image.select', {'imageId': 'img_a'});
      expect(rig.scene!.current.imageId, 'img_a');

      final r = await owner.request('library.delete', {'id': 'img_a'});
      expect(r['t'], HubMsg.ok);
      final deleted = await other.expectEvent('library.deleted');
      expect(deleted['data'], {'id': 'img_a'});
      final cleared = await other.waitFor(
        (m) =>
            m['t'] == HubMsg.event &&
            m['kind'] == 'scene.image' &&
            (m['data'] as Map)['imageId'] == null,
      );
      expect(cleared['kind'], 'scene.image');
      expect(rig.scene!.current.imageId, isNull);
      expect(await rig.db.imageById('img_a'), isNull);
      for (final v in ['full', 'thumb', 'preview']) {
        expect(rig.imageStore!.fileFor('img_a', v).existsSync(), isFalse);
      }
      expect(rig.imageStore!.fileFor('img_b', 'full').existsSync(), isTrue);
      expect(
        (await owner.request(
          'library.albums',
        ))['result']['albums'].single['count'],
        0,
      );
      expect(
        (await owner.request('library.delete', {'id': 'img_a'}))['code'],
        HubErrorCode.notFound,
      );
    });

    test('a controller gets forbidden and nothing is removed', () async {
      await start();
      await seed('img_a');
      final other = await rig.onboardPhone('Controller');
      final r = await other.request('library.delete', {'id': 'img_a'});
      expect(r['code'], HubErrorCode.forbidden);
      expect(await rig.db.imageById('img_a'), isNotNull);
      expect(rig.imageStore!.fileFor('img_a', 'full').existsSync(), isTrue);
    });
  });

  group('image management', () {
    test('list carries size, and sorts by size or name', () async {
      await start();
      await seed('img_a', name: 'Zebra', bytes: 500, usedAt: 300);
      await seed('img_b', name: 'apple', bytes: 9000, usedAt: 200);
      await seed('img_c', name: 'Mango', bytes: 40, usedAt: 100);
      final r = await owner.request('library.list', {'sort': 'size'});
      expect(ids(r), ['img_b', 'img_a', 'img_c']);
      final first = (r['result']['items'] as List).first as Map;
      expect(first['bytes'], 9000);
      expect(first['onScreen'], isFalse);
      expect(first['scenes'], 0);
      expect(
        ids(await owner.request('library.list', {'sort': 'name'})),
        ['img_b', 'img_c', 'img_a'], // apple, Mango, Zebra
      );
      expect(ids(await owner.request('library.list', {'sort': 'added'})), [
        'img_a',
        'img_b',
        'img_c',
      ]);
      expect(
        (await owner.request('library.list', {'sort': 'colour'}))['code'],
        HubErrorCode.invalid,
      );
    });

    test('list says what is on screen and which scenes use an image', () async {
      await start();
      await seed('img_a');
      await seed('img_b');
      await seed('img_c');
      await owner.request('image.select', {'imageId': 'img_a'});
      await owner.request('layer.add', {'imageId': 'img_b'});
      expect(
        (await owner.request('scene.save', {'name': 'Both'}))['t'],
        HubMsg.ok,
      );
      await owner.request('image.select', {'imageId': 'img_c'});
      final r = await owner.request('library.list', {});
      final by = {
        for (final i in r['result']['items'] as List) i['id']: i as Map,
      };
      expect(by['img_c']!['onScreen'], isTrue);
      expect(by['img_c']!['scenes'], 0);
      expect(by['img_a']!['onScreen'], isFalse);
      expect(by['img_a']!['scenes'], 1);
      expect(by['img_b']!['scenes'], 1);
    });

    test('delete ids removes many, skips unknown, one event each', () async {
      await start();
      for (final id in ['img_a', 'img_b', 'img_c']) {
        await seed(id);
      }
      final other = await rig.onboardPhone('Other');
      final r = await owner.request('library.delete', {
        'ids': ['img_a', 'img_c', 'nope', 'img_a'],
      });
      expect(r['t'], HubMsg.ok);
      expect(r['result']['deleted'], ['img_a', 'img_c']);
      await other.waitFor(
        (m) =>
            m['t'] == HubMsg.event &&
            m['kind'] == 'library.deleted' &&
            (m['data'] as Map)['id'] == 'img_c',
      );
      expect(await rig.db.imageById('img_a'), isNull);
      expect(await rig.db.imageById('img_c'), isNull);
      expect(await rig.db.imageById('img_b'), isNotNull);
      for (final v in ['full', 'thumb', 'preview']) {
        expect(rig.imageStore!.fileFor('img_a', v).existsSync(), isFalse);
      }
    });

    test('deleting an image removes its layer from the composite', () async {
      await start();
      await seed('img_a');
      await seed('img_b');
      await owner.request('image.select', {'imageId': 'img_a'});
      await owner.request('layer.add', {'imageId': 'img_b'});
      await owner.request('library.delete', {
        'ids': ['img_b'],
      });
      expect(rig.scene!.current.layers.map((l) => l.imageId), ['img_a']);
    });

    test('bad ids and a controller are refused, nothing removed', () async {
      await start();
      await seed('img_a');
      for (final bad in <Object?>[
        'img_a',
        <Object?>[],
        [1],
        [''],
        List.generate(kMaxDeleteBatch + 1, (i) => 'x$i'),
      ]) {
        expect(
          (await owner.request('library.delete', {'ids': bad}))['code'],
          HubErrorCode.invalid,
        );
      }
      final other = await rig.onboardPhone('Controller');
      final r = await other.request('library.delete', {
        'ids': ['img_a'],
      });
      expect(r['code'], HubErrorCode.forbidden);
      expect(await rig.db.imageById('img_a'), isNotNull);
    });
  });

  group('cap and cleanup', () {
    test('stats report usage and the caps', () async {
      await start(limits: LibraryLimits(maxCount: 7, maxBytes: 1000));
      await seed('img_a', bytes: 40);
      await seed('img_b', bytes: 2);
      final r = await owner.request('library.stats');
      expect(r['result'], {
        'count': 2,
        'bytes': 42,
        'maxCount': 7,
        'maxBytes': 1000,
      });
    });

    test('upload over the count cap: 507, nothing stored, event', () async {
      await start(limits: LibraryLimits(maxCount: 2, maxBytes: 1 << 30));
      await seed('img_a');
      await seed('img_b');
      final fullEvent = owner.expectEvent('library.full');
      final r = await _upload(rig.server.port, owner.token!, _jpeg(1));
      expect(r.status, 507);
      expect(r.json, {'code': 'library_full'});
      final ev = await fullEvent;
      expect((ev['data'] as Map)['maxCount'], 2);
      expect(await rig.db.imageCount(), 2);
      expect(dir.listSync().where((f) => f.path.endsWith('.part')), isEmpty);
      // Nothing was deleted either.
      expect(rig.imageStore!.fileFor('img_a', 'full').existsSync(), isTrue);
      expect(rig.imageStore!.fileFor('img_b', 'full').existsSync(), isTrue);
    });

    test('upload over the byte cap: 507', () async {
      await start(limits: LibraryLimits(maxCount: 100, maxBytes: 1000));
      await seed('img_a', bytes: 995);
      final r = await _upload(rig.server.port, owner.token!, _jpeg(2));
      expect(r.status, 507);
      expect(await rig.db.imageCount(), 1);
    });

    test('upload under the cap works and counts thumbnails too', () async {
      await start(limits: LibraryLimits(maxCount: 5, maxBytes: 1 << 30));
      final body = _jpeg(3);
      final r = await _upload(rig.server.port, owner.token!, body);
      expect(r.status, 201);
      final stats = await rig.imageStore!.stats();
      expect(stats.count, 1);
      expect(stats.bytes, greaterThan(body.length));
    });

    test('cleanup deletes the oldest unused down to under 90 %, '
        'sparing current, favourites and album members', () async {
      await start(limits: LibraryLimits(maxCount: 10, maxBytes: 1 << 30));
      // Oldest first: img_0 is current, img_1 favourite, img_2 in an album.
      for (var i = 0; i < 10; i++) {
        await seed('img_$i', usedAt: 100 + i);
      }
      await owner.request('library.favourite', {'id': 'img_1', 'on': true});
      final album = (await owner.request('album.create', {
        'name': 'Keep',
      }))['result']['id'];
      await owner.request('album.add', {
        'albumId': album,
        'imageIds': ['img_2'],
      });
      // Selecting touches lastUsedAt, so pick it first and age it back.
      await owner.request('image.select', {'imageId': 'img_0'});
      await rig.db.touchImage('img_0', 1);

      final other = await rig.onboardPhone('Controller');
      final denied = await other.request('library.cleanup');
      expect(denied['code'], HubErrorCode.forbidden);
      expect(await rig.db.imageCount(), 10);

      final r = await owner.request('library.cleanup');
      expect(r['t'], HubMsg.ok);
      // 10 images, cap 10: under 90 % means at most 8, so two go.
      expect(r['result']['deleted'], ['img_3', 'img_4']);
      expect(await rig.db.imageCount(), 8);
      for (final keep in ['img_0', 'img_1', 'img_2']) {
        expect(await rig.db.imageById(keep), isNotNull);
      }
      final ev = await other.expectEvent('library.deleted');
      expect(ev['data'], {'id': 'img_3'});
    });

    test('cleanup with nothing deletable returns an empty list', () async {
      await start(limits: LibraryLimits(maxCount: 2, maxBytes: 1 << 30));
      await seed('img_a');
      await seed('img_b');
      await owner.request('library.favourite', {'id': 'img_a', 'on': true});
      await owner.request('image.select', {'imageId': 'img_b'});
      final r = await owner.request('library.cleanup');
      expect(r['result']['deleted'], isEmpty);
      expect(await rig.db.imageCount(), 2);
    });

    test('cleanup on a library under 90 % deletes nothing', () async {
      await start(limits: LibraryLimits(maxCount: 100, maxBytes: 1 << 30));
      await seed('img_a');
      final r = await owner.request('library.cleanup');
      expect(r['result']['deleted'], isEmpty);
      expect(await rig.db.imageCount(), 1);
    });
  });

  group('review fixes', () {
    test('uploading an already stored image to a full library is a 200 '
        'with the existing id and no library.full event', () async {
      await start(limits: LibraryLimits(maxCount: 1, maxBytes: 1 << 30));
      final body = _jpeg(7);
      final first = await _upload(rig.server.port, owner.token!, body);
      expect(first.status, 201);
      final again = await _upload(rig.server.port, owner.token!, body);
      expect(again.status, 200);
      expect(again.json!['id'], first.json!['id']);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(
        owner.receivedHistory.where((m) => m['kind'] == 'library.full'),
        isEmpty,
      );
      expect(await rig.db.imageCount(), 1);
    });

    test('cleanup with the byte cap frees by bytes', () async {
      await start(limits: LibraryLimits(maxCount: 100, maxBytes: 1000));
      for (var i = 0; i < 10; i++) {
        await seed('img_$i', usedAt: 100 + i, bytes: 95); // 950 of 1000
      }
      final r = await owner.request('library.cleanup');
      // Under 90 % (900) after one removal: 855.
      expect(r['result']['deleted'], ['img_0']);
      expect(r['result']['remaining'], {'count': 9, 'bytes': 855});
    });

    test('cleanup re-checks protection right before each delete', () async {
      late TestHubRig r;
      await start(
        limits: LibraryLimits(maxCount: 10, maxBytes: 1 << 30),
        beforeCleanupDelete: (id) async {
          // A phone favourites the oldest candidate after it was picked.
          if (id == 'img_0') await rig.db.setFavourite('img_0', true);
        },
      );
      r = rig;
      for (var i = 0; i < 10; i++) {
        await seed('img_$i', usedAt: 100 + i);
      }
      final res = await owner.request('library.cleanup');
      expect(res['result']['deleted'], ['img_1', 'img_2']);
      expect(await r.db.imageById('img_0'), isNotNull);
    });

    test(
      'a select racing a delete never leaves the scene on the image',
      () async {
        await start();
        await seed('img_a');
        await seed('img_b');
        // The delete finished: a select that passed its checks earlier must
        // not show the image.
        await rig.scene!.clearImage('img_a');
        final late = await owner.request('image.select', {'imageId': 'img_a'});
        expect(late['code'], HubErrorCode.notFound);
        expect(rig.scene!.current.imageId, isNull);

        // Fired together, either order ends with no scene image.
        final results = await Future.wait([
          owner.request('image.select', {'imageId': 'img_b'}),
          owner.request('library.delete', {'id': 'img_b'}),
        ]);
        expect(results[1]['t'], HubMsg.ok);
        expect(rig.scene!.current.imageId, isNull);
        expect(await rig.db.imageById('img_b'), isNull);
      },
    );

    test('1000 image ids in one album request are chunked; unknown ids '
        'are reported as skipped', () async {
      await start();
      final all = [for (var i = 0; i < 1000; i++) 'i$i'];
      for (final id in all) {
        await rig.db.insertImage(
          id: id,
          name: id,
          w: 1,
          h: 1,
          sha256: id.padLeft(64, '0'),
          bytes: 1,
          nowMs: 1,
        );
      }
      final album = (await owner.request('album.create', {
        'name': 'Big',
      }))['result']['id'];
      final add = await owner.request('album.add', {
        'albumId': album,
        'imageIds': [...all.take(997), 'ghost1', 'ghost2', 'ghost3'],
      });
      expect(add['t'], HubMsg.ok);
      expect(add['result']['skipped'], ['ghost1', 'ghost2', 'ghost3']);
      var albums = (await owner.request('library.albums'))['result']['albums'];
      expect(albums.single['count'], 997);
      final rm = await owner.request('album.remove', {
        'albumId': album,
        'imageIds': all,
      });
      expect(rm['t'], HubMsg.ok);
      albums = (await owner.request('library.albums'))['result']['albums'];
      expect(albums.single['count'], 0);
    });

    test('names are capped at 80 characters on runes, rename and upload '
        'agree', () async {
      final emoji = String.fromCharCode(0x1F600);
      final capped = cleanImageName(emoji * 100);
      expect(capped.runes.length, 80);
      expect(capped.runes.every((r) => r == 0x1F600), isTrue);
      await start();
      await seed('img_a');
      final ok = await owner.request('library.rename', {
        'id': 'img_a',
        'name': emoji * 80,
      });
      expect(ok['t'], HubMsg.ok);
      final bad = await owner.request('library.rename', {
        'id': 'img_a',
        'name': emoji * 81,
      });
      expect(bad['code'], HubErrorCode.invalid);
    });
  });

  group('schema 4 migration', () {
    test('v3 database gains favourite, albums and album_images', () async {
      final tmp = await Directory.systemTemp.createTemp('drawaid_db4_');
      addTearDown(() => tmp.delete(recursive: true));
      final db = HubDatabase(
        NativeDatabase(
          File('${tmp.path}/v3.sqlite'),
          setup: (raw) {
            if (raw.select('PRAGMA user_version').first.values.first != 0) {
              return;
            }
            raw.execute('''
CREATE TABLE devices (id TEXT NOT NULL, name TEXT NOT NULL,
  role TEXT NOT NULL, created_at INTEGER NOT NULL, PRIMARY KEY (id))''');
            raw.execute('''
CREATE TABLE pairings (token_hash TEXT NOT NULL,
  device_id TEXT NOT NULL REFERENCES devices (id) ON DELETE CASCADE,
  client_name TEXT NOT NULL, created_at INTEGER NOT NULL,
  last_seen_at INTEGER NOT NULL, PRIMARY KEY (token_hash))''');
            raw.execute('''
CREATE TABLE images (id TEXT NOT NULL, name TEXT NOT NULL,
  w INTEGER NOT NULL, h INTEGER NOT NULL, sha256 TEXT NOT NULL UNIQUE,
  bytes INTEGER NOT NULL, created_at INTEGER NOT NULL,
  last_used_at INTEGER NOT NULL, PRIMARY KEY (id))''');
            raw.execute('''
CREATE TABLE scene_states (id INTEGER NOT NULL, json TEXT NOT NULL,
  updated_at INTEGER NOT NULL, PRIMARY KEY (id))''');
            raw.execute("INSERT INTO devices VALUES ('d_1','Old','owner',5)");
            raw.execute(
              "INSERT INTO images VALUES ('img_1','Old',1,2,'${'a' * 64}',3,4,5)",
            );
            raw.execute('PRAGMA user_version = 3');
          },
        ),
      );
      addTearDown(db.close);

      expect((await db.allDevices()).single.id, 'd_1');
      final old = await db.imageById('img_1');
      expect(old!.favourite, isFalse);
      expect(old.name, 'Old');
      await db.setFavourite('img_1', true);
      expect((await db.listImages(view: 'favourites')).single.id, 'img_1');
      await db.insertAlbum(id: 'alb_1', name: 'A', nowMs: 1);
      await db.addToAlbum('alb_1', ['img_1'], 2);
      expect((await db.albumsWithCounts()).single.count, 1);
      await db.deleteImageRow('img_1');
      expect((await db.albumsWithCounts()).single.count, 0);
    });
  });
}
