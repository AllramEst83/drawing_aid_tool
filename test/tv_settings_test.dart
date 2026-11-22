import 'dart:convert';
import 'dart:io';

import 'package:drawing_aid_tool/lan/advertiser.dart';
import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_aid_tool/tv/db/hub_database.dart';
import 'package:drawing_aid_tool/tv/library/image_store.dart';
import 'package:drawing_aid_tool/tv/scene/scene_module.dart';
import 'package:drawing_aid_tool/tv/server/hub_server.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:drawing_aid_tool/tv/settings/settings_binding.dart';
import 'package:drawing_aid_tool/tv/settings/settings_module.dart';
import 'package:drawing_aid_tool/tv/settings/storage_actions.dart';
import 'package:drawing_aid_tool/tv/settings/tv_settings.dart';
import 'package:drawing_aid_tool/tv/tv_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_phone_harness.dart';

void main() {
  group('TvSettings model', () {
    test('defaults follow settings.md', () {
      const s = TvSettings();
      expect(s.tvName, 'Drawing Aid TV');
      expect(s.statusStrip, StatusStripMode.auto);
      expect(s.background, TvBackground.grey18);
      expect(s.overlayColor, '#FFFFFF');
      expect(s.overlayOpacity, 60);
      expect(s.keepScreenOn, isTrue);
      expect(s.dimMinutes, 10);
      expect(s.endOfPose, EndOfPose.flash);
      expect(s.restoreLastScene, isTrue);
      expect(s.maxImages, 500);
      expect(s.maxBytes, 1500 * 1000 * 1000);
      expect(s.allowPairing, isTrue);
      expect(s.checkUpdatesAtStart, isTrue);
      expect(s.showIpPort, isFalse);
      expect(s.overscan.isZero, isTrue);
    });

    test('json round trip', () {
      final s = const TvSettings().copyWith(
        tvName: 'Den',
        overscan: const OverscanInsets(left: 2.5, top: 3, right: 1, bottom: 0),
        statusStrip: StatusStripMode.always,
        dimMinutes: 30,
        maxGb: 2.5,
        allowPairing: false,
      );
      expect(TvSettings.fromJson(jsonDecode(jsonEncode(s.toJson()))), s);
    });

    test('tolerant fromJson: unknown keys ignored, bad values default, '
        'never throws', () {
      final s = TvSettings.fromJson({
        'bogus': 1,
        'tvName': '',
        'dimMinutes': 7,
        'overscan': {'left': 50, 'top': 2},
        'maxImages': 'many',
        'keepScreenOn': false,
      });
      expect(s.tvName, 'Drawing Aid TV');
      expect(s.dimMinutes, 10);
      expect(s.overscan.left, 0);
      expect(s.overscan.top, 2);
      expect(s.maxImages, 500);
      expect(s.keepScreenOn, isFalse);
      expect(TvSettings.fromJson('garbage'), const TvSettings());
      expect(TvSettings.fromJson(null), const TvSettings());
    });

    test('strict merge validates every key', () {
      const s = TvSettings();
      for (final bad in <Map<String, Object?>>[
        {'overscan': 50},
        {'overscan': 0.3},
        {
          'overscan': {'left': 11},
        },
        {'dimMinutes': 7},
        {'tvName': ''},
        {'tvName': 'x' * 41},
        {'maxImages': 99},
        {'maxImages': 2001},
        {'maxGb': 0.4},
        {'maxGb': 4.1},
        {'overlayOpacity': 9},
        {'overlayColor': 'red'},
        {'statusStrip': 'sometimes'},
        {'allowPairing': 'yes'},
        {'unknownKey': true},
      ]) {
        expect(
          () => s.merge(bad, strict: true),
          throwsFormatException,
          reason: '$bad',
        );
      }
      final ok = s.merge({
        'overscan': 3,
        'tvName': ' Den ',
        'overlayColor': '#abcdef',
        'dimMinutes': 0,
      }, strict: true);
      expect(
        ok.overscan,
        const OverscanInsets(left: 3, top: 3, right: 3, bottom: 3),
      );
      expect(ok.tvName, 'Den');
      expect(ok.overlayColor, '#ABCDEF');
      expect(ok.dimMinutes, 0);
    });
  });

  group('TvSettingsController', () {
    test('changes apply at once and survive a restart', () async {
      final store = MemoryTvStore();
      final c = await TvSettingsController.load(store);
      expect(c.value, const TvSettings());
      final saved = c.change((s) => s.copyWith(showIpPort: true));
      expect(c.value.showIpPort, isTrue, reason: 'applied before the save');
      await saved;
      final again = await TvSettingsController.load(store);
      expect(again.value.showIpPort, isTrue);
    });

    test('corrupt stored JSON gives defaults', () async {
      final store = MemoryTvStore();
      await store.setSettingsJson('{not json');
      expect(
        (await TvSettingsController.load(store)).value,
        const TvSettings(),
      );
      await store.setSettingsJson('[1,2]');
      expect(
        (await TvSettingsController.load(store)).value,
        const TvSettings(),
      );
    });

    test('a name from an older build is kept on first load', () async {
      final store = MemoryTvStore();
      await store.setTvName('Old name');
      expect((await TvSettingsController.load(store)).value.tvName, 'Old name');
    });

    test('a bad partial changes nothing', () async {
      final c = TvSettingsController(store: MemoryTvStore());
      await expectLater(
        c.setPartial({'statusStrip': 'off', 'dimMinutes': 7}),
        throwsFormatException,
      );
      expect(c.value, const TvSettings());
    });
  });

  group('settings module over the hub', () {
    late TestHubRig rig;
    late TvSettingsController settings;
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('drawaid_settings_');
      rig = await TestHubRig.start(imageDir: dir, withScene: true);
      settings = TvSettingsController(store: rig.store);
      rig.server.registerModule(SettingsModule(settings));
    });

    tearDown(() async {
      await rig.dispose();
      await dir.delete(recursive: true);
    });

    test('snapshot carries the settings', () async {
      final owner = await rig.onboardPhone('Owner');
      await owner.waitFor((m) => m["t"] == HubMsg.snapshot).then((snap) {
        final m = snap['modules'] as Map<String, dynamic>;
        expect((m['settings'] as Map)['settings'], settings.value.toJson());
      });
    });

    test(
      'owner sets, everyone gets settings.changed, value is saved',
      () async {
        final owner = await rig.onboardPhone('Owner');
        final other = await rig.onboardPhone('Other');
        final res = await owner.request('settings.set', {'statusStrip': 'off'});
        expect(res['t'], HubMsg.ok);
        expect(settings.value.statusStrip, StatusStripMode.off);
        final ev = await other.expectEvent('settings.changed');
        expect((ev['data'] as Map)['settings']['statusStrip'], 'off');
        expect(
          jsonDecode((await rig.store.settingsJson())!)['statusStrip'],
          'off',
        );
      },
    );

    test('a controller is refused and nothing changes', () async {
      await rig.onboardPhone('Owner');
      final ctl = await rig.onboardPhone('Controller');
      final res = await ctl.request('settings.set', {'statusStrip': 'off'});
      expect(res['t'], HubMsg.err);
      expect(res['code'], HubErrorCode.forbidden);
      expect(settings.value, const TvSettings());
    });

    test('bad values are invalid and nothing changes', () async {
      final owner = await rig.onboardPhone('Owner');
      for (final bad in <Map<String, Object?>>[
        {'overscan': 50},
        {'dimMinutes': 7},
        {'tvName': ''},
        {'tvName': 'n' * 41},
      ]) {
        final res = await owner.request('settings.set', bad);
        expect(res['code'], HubErrorCode.invalid, reason: '$bad');
      }
      // One good and one bad key: all or nothing.
      final res = await owner.request('settings.set', {
        'showIpPort': true,
        'dimMinutes': 7,
      });
      expect(res['code'], HubErrorCode.invalid);
      expect(settings.value, const TvSettings());
    });

    test('the TV remote changing a setting also reaches phones', () async {
      final owner = await rig.onboardPhone('Owner');
      await settings.change((s) => s.copyWith(showIpPort: true));
      final ev = await owner.expectEvent('settings.changed');
      expect((ev['data'] as Map)['settings']['showIpPort'], true);
    });

    test('binding applies name, caps, pairing and re-announces', () async {
      final ad = NoopAdvertiser();
      var started = <String>[];
      final recording = _RecordingAdvertiser(ad, started);
      final stop = bindSettings(
        settings: settings,
        server: rig.server,
        images: rig.imageStore!,
        scene: rig.scene,
        advertiser: recording,
      );
      await settings.change(
        (s) => s.copyWith(
          tvName: 'Studio',
          maxImages: 120,
          maxGb: 2,
          allowPairing: false,
        ),
      );
      expect(rig.server.name, 'Studio');
      expect(rig.server.allowPairing, isFalse);
      expect(rig.imageStore!.limits.maxCount, 120);
      expect(rig.imageStore!.limits.maxBytes, 2000 * 1000 * 1000);
      await pumpEventQueue();
      expect(started, ['Studio']);
      stop();
      await settings.change((s) => s.copyWith(tvName: 'Again'));
      expect(rig.server.name, 'Studio', reason: 'unbound');
    });

    test('ready carries the renamed TV', () async {
      bindSettings(
        settings: settings,
        server: rig.server,
        images: rig.imageStore!,
      );
      await settings.change((s) => s.copyWith(tvName: 'Studio'));
      final p = await rig.connectPhone();
      rig.server.openPairingSession();
      final ready = await p.pairWithQr(rig.server.currentQrUri('127.0.0.1')!);
      expect(ready['name'], 'Studio');
    });

    test(
      'pairing off: new phones are refused, paired phones connect',
      () async {
        final paired = await rig.onboardPhone('Paired');
        final token = paired.token!;
        await paired.close();
        rig.server.allowPairing = false;

        // hello without a token.
        final fresh = await rig.connectPhone();
        fresh.send(HubMsg.hello, {'v': kProtocolVersion, 'client': 'New'});
        final err = await fresh.expectType(HubMsg.err);
        expect(err['code'], HubErrorCode.forbidden);
        expect(err['msg'], 'Pairing is turned off');

        // hello with a one-time QR code.
        rig.server.openPairingSession();
        final qr = PairQrData.tryParse(rig.server.currentQrUri('127.0.0.1')!)!;
        final viaQr = await rig.connectPhone();
        viaQr.send(HubMsg.hello, {
          'v': kProtocolVersion,
          'client': 'New',
          'pairCode': qr.pairCode,
        });
        expect((await viaQr.expectType(HubMsg.err))['code'], 'forbidden');
        rig.server.closePairingSession();

        // A paired phone keeps working.
        final back = await rig.connectPhone();
        final ready = await back.helloWithToken(token);
        expect(ready['t'], HubMsg.ready);

        // Turned on again: pairing works.
        rig.server.allowPairing = true;
        final again = await rig.onboardPhone('Again');
        expect(again.deviceId, isNotNull);
      },
    );

    test('storage actions: cleanup count, delete all, factory reset', () async {
      final owner = await rig.onboardPhone('Owner');
      for (var i = 0; i < 4; i++) {
        await rig.addImage('img$i');
      }
      await rig.db.touchImage('img0', 10);
      await rig.db.touchImage('img1', 20);
      await rig.db.touchImage('img2', 30);
      await rig.db.touchImage('img3', 40);
      final library = rig.library!;
      final actions = StorageActions(
        library: library,
        scene: rig.scene!,
        server: rig.server,
        settings: settings,
      );
      await settings.change((s) => s.copyWith(showIpPort: true, tvName: 'X'));
      rig.imageStore!.limits.maxCount = 4; // 90 % target: 3.6 -> keep 3.
      final removed = await actions.removeOldestUnused();
      expect(removed, 1);
      expect(await rig.db.imageCount(), 3);

      await rig.scene!.handlers['image.select']!.handler(
        HubCall(
          type: 'image.select',
          device: DeviceInfo.tv,
          args: {'imageId': 'img3'},
          connectionId: 'x',
        ),
      );
      expect(rig.scene!.current.imageId, 'img3');

      await actions.factoryReset();
      expect(await rig.db.imageCount(), 0);
      expect(rig.scene!.current.imageId, isNull);
      expect(settings.value, const TvSettings());
      expect(await rig.db.allDevices(), isEmpty, reason: 'pairings forgotten');
      expect(rig.server.onlineDeviceIds, isEmpty);
      await owner.close();
    });

    test(
      'lowering the cap under the count keeps images, next upload is 507',
      () async {
        await rig.onboardPhone('Owner');
        await rig.addImage('a');
        await rig.addImage('b');
        rig.imageStore!.limits.maxCount = 1;
        expect(await rig.db.imageCount(), 2);
        expect(await rig.imageStore!.wouldExceed(1), isTrue);
      },
    );
    test('control characters in the name are invalid', () async {
      final owner = await rig.onboardPhone('Owner');
      for (final bad in ['a\u0007b', 'tab\there', 'x\u007Fy', 'two\nlines']) {
        final res = await owner.request('settings.set', {'tvName': bad});
        expect(
          res['code'],
          HubErrorCode.invalid,
          reason: bad.codeUnits.join(','),
        );
      }
      expect(settings.value.tvName, 'Drawing Aid TV');
    });

    test(
      'profilingOverlay flips scene.trackLiveStats and the live gap',
      () async {
        bindSettings(
          settings: settings,
          server: rig.server,
          images: rig.imageStore!,
          scene: rig.scene,
        );
        final owner = await rig.onboardPhone('Owner');
        await rig.addImage('a');
        await owner.request('image.select', {'imageId': 'a'});
        final v = ViewState.fit.toJson();
        Future<void> frames(int from) async {
          owner.send('view.live', {'seq': from, 'v': v});
          owner.send('view.live', {'seq': from + 1, 'v': v});
          await owner.request('library.stats'); // Same queue: frames are done.
        }

        expect(rig.scene!.trackLiveStats, isFalse);
        await frames(1);
        expect(rig.scene!.liveGapMs.value, 0);
        await settings.change((s) => s.copyWith(profilingOverlay: true));
        expect(rig.scene!.trackLiveStats, isTrue);
        await frames(3);
        expect(rig.scene!.liveGapMs.value, greaterThan(0));
        await settings.change((s) => s.copyWith(profilingOverlay: false));
        expect(rig.scene!.trackLiveStats, isFalse);
      },
    );

    test('factory reset: default background, albums, update source and the '
        'old name are gone', () async {
      await rig.onboardPhone('Owner');
      final scene = SceneModule(
        db: rig.db,
        images: rig.imageStore!,
        now: () => rig.server.currentTime,
        settings: settings,
      );
      await settings.change(
        (s) => s.copyWith(tvName: 'X', background: TvBackground.white),
      );
      await rig.store.setTvName('Legacy');
      await rig.store.setUpdateSource('http://1.2.3.4/update.json');
      await rig.db.insertAlbum(id: 'alb1', name: 'Album', nowMs: 1);
      final actions = StorageActions(
        library: rig.library!,
        scene: scene,
        server: rig.server,
        settings: settings,
      );
      await actions.factoryReset();
      await scene.flush();
      expect(scene.current.background.color, TvBackground.grey18.hex);
      expect(await rig.db.albumsWithCounts(), isEmpty);
      expect(await rig.store.updateSource(), isNull);
      expect(await rig.store.tvName(), isNull);
      expect(
        (await TvSettingsController.load(rig.store)).value.tvName,
        'Drawing Aid TV',
      );
    });

    test('remove oldest unused removes nothing under the cap', () async {
      await rig.addImage('a');
      final actions = StorageActions(
        library: rig.library!,
        scene: rig.scene!,
        server: rig.server,
        settings: settings,
      );
      expect(await actions.removeOldestUnused(), 0);
    });
  });

  test('applyInitialSettings: pairing off is in force before start', () async {
    final db = HubDatabase.inMemory();
    final dir = await Directory.systemTemp.createTemp('drawaid_init_');
    final server = HubServer(db: db, store: MemoryTvStore(), name: 'T');
    final images = ImageStore(db: db, dir: dir);
    applyInitialSettings(
      settings: const TvSettings(
        allowPairing: false,
        tvName: 'Boot',
        maxImages: 150,
      ),
      server: server,
      images: images,
    );
    expect(server.name, 'Boot');
    expect(images.limits.maxCount, 150);
    await server.start();
    final p = await TestPhone.connect(server.port);
    p.send(HubMsg.hello, {'v': kProtocolVersion, 'client': 'New'});
    final err = await p.expectType(HubMsg.err);
    expect(err['code'], HubErrorCode.forbidden);
    await p.close();
    await server.stop();
    await db.close();
    await dir.delete(recursive: true);
  });
}

class _RecordingAdvertiser implements TvAdvertiser {
  _RecordingAdvertiser(this._inner, this.names);
  final TvAdvertiser _inner;
  final List<String> names;

  @override
  Future<void> start({
    required String name,
    required String id,
    required int port,
  }) {
    names.add(name);
    return _inner.start(name: name, id: id, port: port);
  }

  @override
  Future<void> stop() => _inner.stop();
}
