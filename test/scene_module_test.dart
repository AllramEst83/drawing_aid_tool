import 'dart:convert';
import 'dart:io';

import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_aid_tool/tv/db/hub_database.dart';
import 'package:drawing_aid_tool/tv/library/image_store.dart';
import 'package:drawing_aid_tool/tv/scene/scene_module.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_phone_harness.dart';

Map<String, Object?> live(int seq, double scale, {int sceneRev = 0}) => {
  'seq': seq,
  'sceneRev': sceneRev,
  'v': ViewState(scale: scale).toJson(),
};

Future<void> settle([int ms = 150]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

List<Map<String, dynamic>> liveFrames(TestPhone p) =>
    p.receivedHistory.where((m) => m['t'] == 'view.live').toList();

void main() {
  late Directory dir;
  late TestHubRig rig;
  late TestPhone a;
  late TestPhone b;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('drawaid_scene_');
    rig = await TestHubRig.start(imageDir: dir, withScene: true);
    await rig.addImage('img_a');
    await rig.addImage('img_b');
    a = await rig.onboardPhone('A');
    b = await rig.onboardPhone('B');
  });
  tearDown(() async {
    await rig.dispose();
    await dir.delete(recursive: true);
  });

  test(
    'select: ok, event to all, TV scene follows, view reset to fit',
    () async {
      final r = await a.request('image.select', {'imageId': 'img_a'});
      expect(r['t'], HubMsg.ok);
      final ev = await b.expectEvent('scene.image');
      expect((ev['data'] as Map)['imageId'], 'img_a');
      expect((ev['data'] as Map)['v'], ViewState.fit.toJson());
      expect(rig.scene!.current.imageId, 'img_a');
      expect(rig.scene!.view.value, ViewState.fit);
    },
  );

  test('select of an unknown image is not_found', () async {
    final r = await a.request('image.select', {'imageId': 'nope'});
    expect(r['code'], HubErrorCode.notFound);
    expect(rig.scene!.current.imageId, isNull);
  });

  test('1,000 live frames reach the other phone in order, no DB writes, '
      'and the sender gets none', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    await settle(); // Let the select and its save finish.
    final writes = rig.counter.writes;
    for (var i = 1; i <= 1000; i++) {
      a.send('view.live', live(i, 1 + i / 1000, sceneRev: 1));
    }
    await b.waitFor((m) => m['t'] == 'view.live' && m['seq'] == 1000);
    final seqs = [for (final m in liveFrames(b)) m['seq'] as int];
    expect(seqs.length, 1000);
    expect(seqs, [for (var i = 1; i <= 1000; i++) i]);
    expect(rig.counter.writes, writes);
    expect(liveFrames(a), isEmpty);
    expect(rig.scene!.view.value.scale, closeTo(2.0, 1e-9));
    expect(liveFrames(b).first['by'], a.deviceId);
  });

  test('a stale or repeated seq is dropped', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    a.send('view.live', live(5, 2, sceneRev: 1));
    a.send('view.live', live(5, 3, sceneRev: 1));
    a.send('view.live', live(4, 4, sceneRev: 1));
    a.send('view.live', live(6, 5, sceneRev: 1));
    await b.waitFor((m) => m['t'] == 'view.live' && m['seq'] == 6);
    expect([for (final m in liveFrames(b)) m['seq']], [5, 6]);
    expect(rig.scene!.view.value.scale, 5);
  });

  test('a malformed live frame is dropped silently', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    a.send('view.live', {'seq': 1, 'v': 'junk'});
    a.send('view.live', {
      'seq': 2,
      'v': {'scale': -1},
    });
    a.send('view.live', {'seq': 'x', 'v': ViewState.fit.toJson()});
    a.send('view.live', live(3, 2, sceneRev: 1));
    await b.waitFor((m) => m['t'] == 'view.live');
    expect([for (final m in liveFrames(b)) m['seq']], [3]);
    expect(a.closed, isFalse);
  });

  test('claim: B is dropped within 300 ms of A, accepted after', () async {
    final c = await rig.onboardPhone('C');
    await a.request('image.select', {'imageId': 'img_a'});
    a.send('view.live', live(1, 2, sceneRev: 1));
    await c.waitFor((m) => m['t'] == 'view.live' && m['seq'] == 1);

    rig.clock.advance(const Duration(milliseconds: 299));
    b.send('view.live', live(1, 3, sceneRev: 1));
    // Round trip on the same ordered queue proves B's frame was handled.
    await b.request('view.reset');
    expect(rig.scene!.view.value.scale, 1); // reset ran; check frames next
    expect([for (final m in liveFrames(c)) m['by']], [a.deviceId]);

    // A keeps the claim while it keeps sending.
    a.send('view.live', live(2, 4, sceneRev: 3));
    await c.waitFor((m) => m['t'] == 'view.live' && m['seq'] == 2);
    rig.clock.advance(const Duration(milliseconds: 301));
    b.send('view.live', live(2, 6, sceneRev: 3));
    await c.waitFor((m) => m['t'] == 'view.live' && m['by'] == b.deviceId);
    expect(rig.scene!.view.value.scale, 6);
  });

  test(
    'view.set: ok, view.changed to all, saved once after the debounce',
    () async {
      await a.request('image.select', {'imageId': 'img_a'});
      await settle();
      final writes = rig.counter.writes;
      final v = const ViewState(scale: 2, cx: 0.3, rot: 90, flipH: true);
      final r = await a.request('view.set', {'v': v.toJson()});
      expect(r['t'], HubMsg.ok);
      for (final p in [a, b]) {
        final ev = await p.expectEvent('view.changed');
        expect((ev['data'] as Map)['v'], v.toJson());
        expect((ev['data'] as Map)['by'], a.deviceId);
      }
      expect(rig.counter.writes, writes); // Not yet: debounced.
      await settle();
      // The scene, and the image's setup (its own row): two writes, once.
      expect(rig.counter.writes, writes + 2);
      final saved = Scene.fromJson(jsonDecode((await rig.db.loadSceneJson())!));
      expect(saved.view, v);
      expect(saved.imageId, 'img_a');
    },
  );

  test('view.set with an invalid view is err invalid', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    for (final bad in <Object?>[
      {'scale': 0},
      {'scale': -2},
      {'scale': 'x'},
      'junk',
      null,
    ]) {
      final r = await a.request('view.set', {'v': bad});
      expect(r['code'], HubErrorCode.invalid, reason: '$bad');
    }
    expect(rig.scene!.view.value, ViewState.fit);
  });

  test('view.reset returns to fit and is broadcast', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    await a.request('view.set', {'v': const ViewState(scale: 3).toJson()});
    final r = await b.request('view.reset');
    expect(r['t'], HubMsg.ok);
    expect(rig.scene!.view.value, ViewState.fit);
  });

  test('a phone that reconnects gets the current scene and view', () async {
    await a.request('image.select', {'imageId': 'img_b'});
    final v = const ViewState(scale: 1.5, cx: 0.2);
    await a.request('view.set', {'v': v.toJson()});
    a.send('view.live', live(1, 2.5, sceneRev: 3));
    await b.waitFor((m) => m['t'] == 'view.live');
    await b.close();

    final c = await rig.connectPhone();
    await c.helloWithToken(b.token!);
    final snap = await c.waitFor((m) => m['t'] == HubMsg.snapshot);
    final scene = Scene.fromJson(
      ((snap['modules'] as Map)['scene'] as Map)['scene'],
    );
    expect(scene.imageId, 'img_b');
    expect(scene.view.scale, 2.5);
  });

  test('a reconnecting phone may restart its seq at 1', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    a.send('view.live', live(50, 2, sceneRev: 1));
    await b.waitFor((m) => m['t'] == 'view.live');
    final token = a.token!;
    await a.close();
    await settle();
    rig.clock.advance(const Duration(seconds: 1));
    final a2 = await rig.connectPhone();
    await a2.helloWithToken(token);
    a2.send('view.live', live(1, 3, sceneRev: 1));
    await b.waitFor((m) => m['t'] == 'view.live' && m['seq'] == 1);
  });

  test('TV restart: the same image and view come back', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    final v = const ViewState(scale: 2, cx: 0.7, cy: 0.4, rot: 180);
    await a.request('view.set', {'v': v.toJson()});
    await settle();

    final again = SceneModule(
      db: rig.db,
      images: rig.imageStore!,
      now: rig.clock.now,
    );
    await again.restore();
    expect(again.current.imageId, 'img_a');
    expect(again.view.value, v);
  });

  test('TV restart with the image file gone gives an empty scene', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    await settle();
    await rig.imageStore!.fileFor('img_a', 'full').delete();
    final again = SceneModule(
      db: rig.db,
      images: rig.imageStore!,
      now: rig.clock.now,
    );
    await again.restore();
    expect(again.current.imageId, isNull);
    expect(again.view.value, ViewState.fit);
  });

  test('flush saves immediately (app pause)', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    expect(await rig.db.loadSceneJson(), isNull);
    await rig.scene!.flush();
    expect(await rig.db.loadSceneJson(), isNotNull);
  });

  test('a live frame with a sceneRev below the image rev is dropped', () async {
    await a.request('image.select', {'imageId': 'img_a'}); // rev 1
    await a.request('image.select', {'imageId': 'img_b'}); // rev 2
    a.send('view.live', live(1, 2, sceneRev: 1));
    a.send('view.live', live(2, 3, sceneRev: 2));
    await b.waitFor((m) => m['t'] == 'view.live');
    expect([for (final m in liveFrames(b)) m['seq']], [2]);
  });

  test('a live frame before any select is dropped', () async {
    a.send('view.live', live(1, 2));
    await a.request('image.select', {'imageId': 'img_a'});
    a.send('view.live', live(2, 3, sceneRev: 1));
    await b.waitFor((m) => m['t'] == 'view.live');
    expect([for (final m in liveFrames(b)) m['seq']], [2]);
  });

  test('invalid live frames and a huge seq are dropped and do not lock the '
      'phone out', () async {
    await a.request('image.select', {'imageId': 'img_a'});
    a.send('view.live', {
      'seq': 1,
      'sceneRev': 1,
      'v': {'scale': 0},
    });
    a.send('view.live', {
      'seq': 2,
      'sceneRev': 1,
      'v': {'scale': 1e300},
    });
    a.send('view.live', {
      'seq': 3,
      'sceneRev': 1,
      'v': {'scale': 1, 'cx': 1e9},
    });
    a.send('view.live', {
      'seq': 4,
      'sceneRev': 1,
      'v': {'scale': 1, 'rot': 1e9},
    });
    a.send('view.live', {
      'seq': 99999999999999999,
      'sceneRev': 1,
      'v': ViewState.fit.toJson(),
    });
    a.send('view.live', live(5, 2, sceneRev: 1));
    await b.waitFor((m) => m['t'] == 'view.live');
    expect([for (final m in liveFrames(b)) m['seq']], [5]);
  });

  test(
    'view.set with a stale sceneRev is a conflict; no image is invalid',
    () async {
      final none = await a.request('view.set', {'v': ViewState.fit.toJson()});
      expect(none['code'], HubErrorCode.invalid);
      expect((await a.request('view.reset'))['code'], HubErrorCode.invalid);
      expect(rig.scene!.current.rev, 0);

      await a.request('image.select', {'imageId': 'img_a'});
      await a.request('image.select', {'imageId': 'img_b'});
      final stale = await a.request('view.set', {
        'sceneRev': 1,
        'v': const ViewState(scale: 2).toJson(),
      });
      expect(stale['code'], HubErrorCode.conflict);
      expect(rig.scene!.view.value, ViewState.fit);
      final ok = await a.request('view.set', {
        'sceneRev': 2,
        'v': const ViewState(scale: 2).toJson(),
      });
      expect(ok['t'], HubMsg.ok);
      final absurd = await a.request('view.set', {
        'v': const ViewState(scale: 1e300).toJson(),
      });
      expect(absurd['code'], HubErrorCode.invalid);
    },
  );

  test('select with the image file missing is not_found', () async {
    await rig.imageStore!.fileFor('img_b', 'full').delete();
    final r = await a.request('image.select', {'imageId': 'img_b'});
    expect(r['code'], HubErrorCode.notFound);
  });

  test('corrupt saved JSON restores an empty scene', () async {
    await rig.db.saveSceneJson('{not json', 1);
    final again = SceneModule(
      db: rig.db,
      images: rig.imageStore!,
      now: rig.clock.now,
    );
    await again.restore();
    expect(again.current.imageId, isNull);
  });

  test('flush keeps the change after a failed save and retries', () async {
    final db = _FlakyDatabase();
    final module = SceneModule(
      db: db,
      images: ImageStore(db: db, dir: dir),
      now: rig.clock.now,
      saveDebounce: const Duration(milliseconds: 30),
    );
    await db.insertImage(
      id: 'img_z',
      name: 'z',
      w: 1,
      h: 1,
      sha256: 'z'.padRight(64, '0'),
      bytes: 1,
      nowMs: 1,
    );
    await rig.imageStore!.fileFor('img_z', 'full').writeAsBytes([1]);
    await module.handlers['image.select']!.handler(
      HubCall(
        type: 'image.select',
        device: DeviceInfo.tv,
        args: {'imageId': 'img_z'},
        connectionId: 'c',
      ),
    );
    db.failing = true;
    await module.flush();
    expect(await db.loadSceneJson(), isNull);
    db.failing = false;
    await settle(200); // The automatic retry.
    expect(await db.loadSceneJson(), isNotNull);
    await module.dispose();
    await db.close();
  });

  test('schema 3 migration keeps older data and adds the scene row', () async {
    final tmp = await Directory.systemTemp.createTemp('drawaid_db3_');
    addTearDown(() => tmp.delete(recursive: true));
    final file = File('${tmp.path}/v2.sqlite');
    final db = HubDatabase(
      NativeDatabase(
        file,
        setup: (raw) {
          if (raw.select('PRAGMA user_version').first.values.first != 0) return;
          raw.execute('''
CREATE TABLE devices (id TEXT NOT NULL, name TEXT NOT NULL,
  role TEXT NOT NULL, created_at INTEGER NOT NULL, PRIMARY KEY (id))''');
          raw.execute('''
CREATE TABLE images (id TEXT NOT NULL, name TEXT NOT NULL, w INTEGER NOT NULL,
  h INTEGER NOT NULL, sha256 TEXT NOT NULL UNIQUE, bytes INTEGER NOT NULL,
  created_at INTEGER NOT NULL, last_used_at INTEGER NOT NULL,
  PRIMARY KEY (id))''');
          raw.execute("INSERT INTO devices VALUES ('d_1','Old','owner',5)");
          raw.execute("INSERT INTO images VALUES ('i','n',1,2,'s',3,4,5)");
          raw.execute('PRAGMA user_version = 2');
        },
      ),
    );
    addTearDown(db.close);
    expect((await db.allDevices()).single.id, 'd_1');
    expect(await db.imageCount(), 1);
    expect(await db.loadSceneJson(), isNull);
    await db.saveSceneJson('{"a":1}', 9);
    await db.saveSceneJson('{"a":2}', 10);
    expect(await db.loadSceneJson(), '{"a":2}');
  });
}

class _FlakyDatabase extends HubDatabase {
  _FlakyDatabase() : super(NativeDatabase.memory());
  bool failing = false;

  @override
  Future<void> saveSceneJson(String json, int nowMs) => failing
      ? Future.error(StateError('disk full'))
      : super.saveSceneJson(json, nowMs);
}
