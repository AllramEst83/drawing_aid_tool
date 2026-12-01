import 'dart:convert';
import 'dart:io';

import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_aid_tool/tv/db/hub_database.dart';
import 'package:drawing_aid_tool/tv/scene/scene_module.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_phone_harness.dart';

ViewState vs(double scale) => ViewState(scale: scale);

Map<String, Object?> setArgs(double scale) => {'v': vs(scale).toJson()};

void main() {
  late Directory dir;
  late TestHubRig rig;
  late TestPhone a; // owner
  late TestPhone b; // controller

  SceneModule scene() => rig.scene!;
  SceneSnapshot snap() => SceneSnapshot.of(scene().current);

  Future<Map<String, dynamic>> counts(TestPhone p) async {
    // A no-op view.set (equal to the current view) replies and carries the
    // counts in its event without adding a step.
    final r = await p.request('view.reset');
    expect(r['t'], HubMsg.ok);
    final ev = await p.waitFor(
      (m) =>
          m['kind'] == 'view.changed' &&
          (m['data'] as Map)['rev'] == r['result']['rev'],
    );
    return (ev['data'] as Map)['history'] as Map<String, dynamic>;
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('drawaid_hist_');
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

  group('history', () {
    test('undo a view change restores the exact previous scene', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      final before = scene().current;
      await a.request('view.set', setArgs(2));
      expect(scene().view.value.scale, 2);
      final r = await a.request('scene.undo');
      expect(r['t'], HubMsg.ok);
      expect(r['result']['label'], 'View changed');
      final now = scene().current;
      expect(now.toJson()..remove('rev'), before.toJson()..remove('rev'));
      expect(now.rev, greaterThan(before.rev));
      expect(scene().view.value, before.view);
      for (final p in [a, b]) {
        final ev = await p.waitFor((m) => m['kind'] == 'scene.restored');
        final data = ev['data'] as Map;
        expect(data['by'], a.deviceId);
        expect(Scene.fromJson(data['scene']).view, before.view);
        expect(data['history'], {'undo': 1, 'redo': 1});
      }
    });

    test('undo an image change shows the previous image and view', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      await a.request('view.set', setArgs(3));
      final withA = scene().current;
      await a.request('image.select', {'imageId': 'img_b'});
      expect(scene().current.imageId, 'img_b');
      final r = await b.request('scene.undo');
      expect(r['result']['label'], 'Image changed');
      expect(scene().current.imageId, 'img_a');
      expect(scene().view.value, withA.view);
      expect(SceneSnapshot.of(scene().current), SceneSnapshot.of(withA));
    });

    test('redo returns the undone state; nothing to redo is invalid', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      await a.request('view.set', setArgs(2));
      final after = snap();
      await a.request('scene.undo');
      final r = await a.request('scene.redo');
      expect(r['t'], HubMsg.ok);
      expect(r['result']['label'], 'View changed');
      expect(snap(), after);
      expect((await a.request('scene.redo'))['code'], HubErrorCode.invalid);
    });

    test('nothing to undo is invalid', () async {
      expect((await a.request('scene.undo'))['code'], HubErrorCode.invalid);
      await a.request('image.select', {'imageId': 'img_a'});
      await a.request('scene.undo');
      expect((await a.request('scene.undo'))['code'], HubErrorCode.invalid);
    });

    test('a new change after undo clears redo', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      await a.request('view.set', setArgs(2));
      await a.request('scene.undo');
      await a.request('view.set', setArgs(4));
      final ev = await a.waitFor(
        (m) =>
            m['kind'] == 'view.changed' &&
            ((m['data'] as Map)['v'] as Map)['scale'] == 4,
      );
      expect((ev['data'] as Map)['history'], {'undo': 2, 'redo': 0});
      expect((await a.request('scene.redo'))['code'], HubErrorCode.invalid);
    });

    test('a view equal to the current one creates no step', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      await a.request('view.set', setArgs(2));
      await a.request('view.set', setArgs(2));
      final c = await counts(a); // reset is a real change: 2 -> fit
      expect(c, {'undo': 3, 'redo': 0});
      final again = await counts(a); // fit -> fit: no step
      expect(again, {'undo': 3, 'redo': 0});
    });

    test('selecting the image already shown creates no step', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      await a.request('image.select', {'imageId': 'img_a'});
      await a.request('scene.undo');
      expect(scene().current.imageId, isNull);
      expect((await a.request('scene.undo'))['code'], HubErrorCode.invalid);
    });

    test('depth: 60 changes leave 50 undos, the oldest gone', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      for (var i = 1; i <= 60; i++) {
        await a.request('view.set', setArgs(1 + i / 10));
      }
      for (var i = 0; i < 50; i++) {
        final r = await a.request('scene.undo');
        expect(r['t'], HubMsg.ok, reason: 'undo ${i + 1}');
      }
      expect((await a.request('scene.undo'))['code'], HubErrorCode.invalid);
      // 61 changes in total; the 50 kept bring back scale 1 + 10/10 = 2.
      expect(scene().view.value.scale, closeTo(2.0, 1e-9));
    });

    test('100 live frames then view.set make exactly one step', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      for (var i = 1; i <= 100; i++) {
        a.send('view.live', {
          'seq': i,
          'sceneRev': 1,
          'v': vs(1 + i / 100).toJson(),
        });
      }
      await a.request('view.set', setArgs(2));
      expect(scene().view.value.scale, 2);
      expect(
        (await a.request('scene.undo'))['result']['label'],
        'View changed',
      );
      expect(scene().view.value, ViewState.fit);
      // The next undo is the image select, not a live frame.
      expect(
        (await a.request('scene.undo'))['result']['label'],
        'Image changed',
      );
      expect(scene().current.imageId, isNull);
    });

    test('a deleted image is purged from history', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      await a.request('view.set', setArgs(2));
      await a.request('image.select', {'imageId': 'img_b'});
      await a.request('view.set', setArgs(3));
      final r = await a.request('library.delete', {'id': 'img_a'});
      expect(r['t'], HubMsg.ok);
      final ev = await b.waitFor((m) => m['kind'] == 'scene.history');
      expect(((ev['data'] as Map)['history'] as Map)['undo'], 2);
      // Undo walks back over img_b states only, then to the empty scene.
      await a.request('scene.undo');
      expect(scene().current.imageId, 'img_b');
      expect(scene().view.value, ViewState.fit);
      await a.request('scene.undo');
      expect(scene().current.imageId, isNull);
      expect((await a.request('scene.undo'))['code'], HubErrorCode.invalid);
    });

    test(
      'deleting the shown image clears the scene and is not undoable',
      () async {
        await a.request('image.select', {'imageId': 'img_a'});
        await a.request('library.delete', {'id': 'img_a'});
        expect(scene().current.imageId, isNull);
        // The delete cannot be undone: the image never comes back.
        await a.request('scene.undo');
        expect(scene().current.imageId, isNull);
        await a.request('scene.redo');
        expect(scene().current.imageId, isNull);
      },
    );

    test(
      'snapshot and events carry history counts; restart is empty',
      () async {
        await a.request('image.select', {'imageId': 'img_a'});
        await a.request('view.set', setArgs(2));
        final c = await rig.onboardPhone('C');
        final snapshot = await c.waitFor((m) => m['t'] == HubMsg.snapshot);
        final mod = (snapshot['modules'] as Map)['scene'] as Map;
        expect(mod['history'], {'undo': 2, 'redo': 0});

        await scene().flush();
        final again = SceneModule(
          db: rig.db,
          images: rig.imageStore!,
          now: rig.clock.now,
        );
        await again.restore();
        expect(again.current.imageId, 'img_a');
        expect((await again.snapshotFor(DeviceInfo.tv))['history'], {
          'undo': 0,
          'redo': 0,
        });
        await again.dispose();
      },
    );

    test('the timer is not part of history', () async {
      expect(
        SceneSnapshot.of(const Scene(timer: TimerState(mode: 'stopwatch'))),
        SceneSnapshot.of(const Scene()),
      );
    });

    test('two phones: A undoes, B receives scene.restored', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      await a.request('view.set', setArgs(2));
      await a.request('scene.undo');
      final ev = await b.waitFor((m) => m['kind'] == 'scene.restored');
      final data = ev['data'] as Map;
      expect(data['by'], a.deviceId);
      expect(Scene.fromJson(data['scene']).view, ViewState.fit);
      expect(data['history'], {'undo': 1, 'redo': 1});
    });
  });

  group('review fixes', () {
    test('undo after live frames with no closing view.set', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      for (var i = 1; i <= 5; i++) {
        a.send('view.live', {
          'seq': i,
          'sceneRev': 1,
          'v': vs(1 + i / 10).toJson(),
        });
      }
      final r = await a.request('scene.undo');
      expect(r['result']['label'], 'View changed');
      expect(scene().view.value, ViewState.fit);
      expect((await a.request('scene.redo'))['t'], HubMsg.ok);
      expect(scene().view.value.scale, closeTo(1.5, 1e-9));
    });

    test('scene.step with delta 1.0 is invalid', () async {
      final r = await a.request('scene.step', {'delta': 1.0});
      expect(r['code'], HubErrorCode.invalid);
    });

    test('factory reset clears saved scenes', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      await a.request('scene.save', {'name': 'one'});
      expect(await rig.db.savedSceneCount(), 1);
      await scene().resetScene();
      expect(await rig.db.savedSceneCount(), 0);
    });

    test('missing when the image row exists but its file is gone', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      await a.request('scene.save', {'name': 'one'});
      await rig.imageStore!.fileFor('img_a', 'full').delete();
      final list = (await a.request('scene.list'))['result']['scenes'] as List;
      expect(list.single['missing'], isTrue);
    });

    test('concurrent saves of one new name: one row, one conflict', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      final rs = await Future.wait([
        a.request('scene.save', {'name': 'Same'}),
        b.request('scene.save', {'name': 'Same'}),
      ]);
      expect(rs.where((r) => r['t'] == HubMsg.ok).length, 1);
      expect(rs.where((r) => r['code'] == HubErrorCode.conflict).length, 1);
      expect(await rig.db.savedSceneCount(), 1);
    });

    test('concurrent saves at 49 scenes never exceed 50', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      for (var i = 0; i < 49; i++) {
        await a.request('scene.save', {'name': 'S$i'});
      }
      final rs = await Future.wait([
        a.request('scene.save', {'name': 'X1'}),
        b.request('scene.save', {'name': 'X2'}),
        a.request('scene.save', {'name': 'X3'}),
      ]);
      expect(rs.where((r) => r['t'] == HubMsg.ok).length, 1);
      expect(await rig.db.savedSceneCount(), 50);
    });

    test('loading an identical scene: unchanged, no step, no event', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      final id = (await a.request('scene.save', {'name': 'S'}))['result']['id'];
      final rev = scene().current.rev;
      final r = await a.request('scene.load', {'id': id});
      expect(r['result'], {'unchanged': true});
      expect(scene().current.rev, rev);
      await b.request('scene.list'); // Sync.
      expect(
        b.receivedHistory.any((m) => m['kind'] == 'scene.restored'),
        isFalse,
      );
      await a.request('scene.undo'); // Only the select is undoable.
      expect(scene().current.imageId, isNull);
      expect((await a.request('scene.undo'))['code'], HubErrorCode.invalid);
    });
  });

  group('named scenes', () {
    Future<String> save(TestPhone p, String name, {bool? overwrite}) async {
      final r = await p.request('scene.save', {
        'name': name,
        'overwrite': ?overwrite,
      });
      expect(r['t'], HubMsg.ok, reason: '$r');
      return (r['result'] as Map)['id'] as String;
    }

    test('save stores a row and tells every phone', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      await a.request('view.set', setArgs(2));
      final id = await save(b, '  Sunset  ');
      final ev = await a.expectEvent('scene.saved');
      expect((ev['data'] as Map)['id'], id);
      expect((ev['data'] as Map)['name'], 'Sunset');
      final row = (await rig.db.savedSceneById(id))!;
      final stored = jsonDecode(row.json) as Map;
      expect(stored.containsKey('timer'), isFalse);
      expect(stored.containsKey('rev'), isFalse);
      expect((stored['view'] as Map)['scale'], 2);
    });

    test('invalid names and no image', () async {
      expect(
        (await a.request('scene.save', {'name': 'x'}))['code'],
        HubErrorCode.invalid,
      ); // No image yet.
      await a.request('image.select', {'imageId': 'img_a'});
      for (final bad in ['', '   ', 'x' * 41, 'a\u0000b', 'a\nb', 5, null]) {
        final r = await a.request('scene.save', {'name': bad});
        expect(r['code'], HubErrorCode.invalid, reason: '$bad');
      }
      expect((await a.request('scene.save', {'name': 'x' * 40}))['t'], 'ok');
    });

    test('duplicate name conflicts; overwrite replaces', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      final id = await save(a, 'Pose');
      await a.request('view.set', setArgs(3));
      final dup = await a.request('scene.save', {'name': 'Pose'});
      expect(dup['code'], HubErrorCode.conflict);
      final again = await save(a, 'Pose', overwrite: true);
      expect(again, id);
      final list = await a.request('scene.list');
      expect((list['result']['scenes'] as List).length, 1);
      final row = (await rig.db.savedSceneById(id))!;
      expect(((jsonDecode(row.json) as Map)['view'] as Map)['scale'], 3);
    });

    test('the 51st scene is refused', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      for (var i = 0; i < 50; i++) {
        await save(a, 'S$i');
      }
      final r = await a.request('scene.save', {'name': 'one too many'});
      expect(r['code'], HubErrorCode.invalid);
      expect(r['msg'], 'Too many saved scenes');
      // Replacing an existing one still works.
      await save(a, 'S0', overwrite: true);
    });

    test('list shows image id, time and missing', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      await save(a, 'A scene');
      await a.request('image.select', {'imageId': 'img_b'});
      await save(a, 'B scene');
      await a.request('library.delete', {'id': 'img_a'});
      final list = (await b.request('scene.list'))['result']['scenes'] as List;
      final byName = {for (final s in list) s['name']: s as Map};
      expect(byName['A scene']!['missing'], isTrue);
      expect(byName['A scene']!['imageId'], 'img_a');
      expect(byName['B scene']!['missing'], isFalse);
      expect(byName['B scene']!['updatedAt'], isA<int>());
    });

    test('load applies one undoable step; undo returns to before', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      await a.request('view.set', setArgs(2));
      final id = await save(a, 'Two');
      await a.request('image.select', {'imageId': 'img_b'});
      final before = snap();
      final r = await b.request('scene.load', {'id': id});
      expect(r['t'], HubMsg.ok);
      expect(scene().current.imageId, 'img_a');
      expect(scene().view.value.scale, 2);
      final ev = await a.waitFor(
        (m) =>
            m['kind'] == 'scene.restored' &&
            (m['data'] as Map)['by'] == b.deviceId,
      );
      expect(Scene.fromJson((ev['data'] as Map)['scene']).imageId, 'img_a');
      await a.request('scene.undo');
      expect(snap(), before);
    });

    test(
      'load of a missing image or unknown id is not_found, unchanged',
      () async {
        await a.request('image.select', {'imageId': 'img_a'});
        final id = await save(a, 'Gone');
        await a.request('image.select', {'imageId': 'img_b'});
        await a.request('library.delete', {'id': 'img_a'});
        final rev = scene().current.rev;
        final r = await a.request('scene.load', {'id': id});
        expect(r['code'], HubErrorCode.notFound);
        expect(
          (await a.request('scene.load', {'id': 'nope'}))['code'],
          HubErrorCode.notFound,
        );
        expect(scene().current.rev, rev);
        expect(scene().current.imageId, 'img_b');
      },
    );

    test('delete is owner only', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      final id = await save(a, 'Keep');
      expect(
        (await b.request('scene.delete', {'id': id}))['code'],
        HubErrorCode.forbidden,
      );
      expect((await a.request('scene.delete', {'id': id}))['t'], 'ok');
      final ev = await b.expectEvent('scene.deleted');
      expect((ev['data'] as Map)['id'], id);
      expect(
        (await a.request('scene.delete', {'id': id}))['code'],
        HubErrorCode.notFound,
      );
    });

    test('a saved scene loads identically after a TV restart', () async {
      await a.request('image.select', {'imageId': 'img_a'});
      await a.request('view.set', {
        'v': const ViewState(scale: 2, cx: 0.2, rot: 90, flipH: true).toJson(),
      });
      final id = await save(a, 'Setup');
      final expected = snap();
      await scene().flush();

      final again = SceneModule(
        db: rig.db,
        images: rig.imageStore!,
        now: rig.clock.now,
      );
      await again.restore();
      await again.handlers['image.select']!.handler(
        HubCall(
          type: 'image.select',
          device: DeviceInfo.tv,
          args: {'imageId': 'img_b'},
          connectionId: 'c',
        ),
      );
      await again.handlers['scene.load']!.handler(
        HubCall(
          type: 'scene.load',
          device: DeviceInfo.tv,
          args: {'id': id},
          connectionId: 'c',
        ),
      );
      expect(SceneSnapshot.of(again.current), expected);
      await again.handlers['scene.undo']!.handler(
        HubCall(
          type: 'scene.undo',
          device: DeviceInfo.tv,
          args: const {},
          connectionId: 'c',
        ),
      );
      expect(again.current.imageId, 'img_b');
      await again.dispose();
    });
  });

  test('schema 5 migration adds SavedScenes and keeps older data', () async {
    final tmp = await Directory.systemTemp.createTemp('drawaid_db5_');
    addTearDown(() => tmp.delete(recursive: true));
    final file = File('${tmp.path}/v4.sqlite');
    final old = HubDatabase(
      NativeDatabase(
        file,
        setup: (raw) {
          if (raw.select('PRAGMA user_version').first.values.first != 0) return;
          raw.execute('''
CREATE TABLE devices (id TEXT NOT NULL, name TEXT NOT NULL,
  role TEXT NOT NULL, created_at INTEGER NOT NULL, PRIMARY KEY (id))''');
          raw.execute('''
CREATE TABLE scene_states (id INTEGER NOT NULL, json TEXT NOT NULL,
  updated_at INTEGER NOT NULL, PRIMARY KEY (id))''');
          raw.execute("INSERT INTO devices VALUES ('d_1','Old','owner',5)");
          raw.execute("INSERT INTO scene_states VALUES (1,'{}',7)");
          raw.execute('PRAGMA user_version = 4');
        },
      ),
    );
    addTearDown(old.close);
    expect((await old.allDevices()).single.id, 'd_1');
    expect(await old.loadSceneJson(), '{}');
    expect(await old.savedSceneCount(), 0);
    await old.insertSavedScene(id: 's', name: 'n', json: '{}', nowMs: 1);
    expect((await old.savedSceneByName('n'))!.id, 's');
    await old.deleteSavedScene('s');
    expect(await old.savedSceneCount(), 0);
  });
}
