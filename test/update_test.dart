import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drawing_aid_tool/lan/advertiser.dart';
import 'package:drawing_aid_tool/tv/app_shutdown.dart';
import 'package:drawing_aid_tool/tv/db/hub_database.dart';
import 'package:drawing_aid_tool/tv/library/image_store.dart';
import 'package:drawing_aid_tool/tv/scene/scene_module.dart';
import 'package:drawing_aid_tool/tv/server/hub_server.dart';
import 'package:drawing_aid_tool/tv/tv_store.dart';
import 'package:drawing_aid_tool/tv/update/update_manifest.dart';
import 'package:drawing_aid_tool/tv/update/updater.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shelf/shelf.dart';

import '../tool/serve_tv_update.dart' as serve;

void main() {
  group('UpdateManifest', () {
    test('parses and resolves a relative apk', () {
      final m = UpdateManifest.tryParse(
        '{"versionCode": 4, "versionName": "0.2.0", '
        '"apk": "drawing-aid-tv.apk", "sha256": "${'A' * 64}"}',
      )!;
      expect(m.sha256, 'a' * 64);
      expect(m.isNewerThan(3), isTrue);
      expect(m.isNewerThan(4), isFalse);
      expect(
        m.apkUri(Uri.parse('http://192.168.0.10:8099/update.json')).toString(),
        'http://192.168.0.10:8099/drawing-aid-tv.apk',
      );
    });

    test('rejects bad bodies and non-http apk', () {
      expect(UpdateManifest.tryParse('nope'), isNull);
      expect(UpdateManifest.tryParse('{"versionCode": "1"}'), isNull);
      final m = UpdateManifest.tryParse(
        '{"versionCode": 1, "versionName": "a", "apk": "file:///x.apk"}',
      )!;
      expect(m.apkUri(Uri.parse('http://h/update.json')), isNull);
    });

    test('pubspec version and address validation', () {
      final v = parsePubspecVersion('name: x\nversion: 0.3.1+7\n')!;
      expect((v.name, v.code), ('0.3.1', 7));
      expect(isValidUpdateAddress('http://1.2.3.4:8099/update.json'), isTrue);
      expect(isValidUpdateAddress('ftp://x'), isFalse);
      expect(
        TvUpdater.normalizeAddress('10.0.0.5:8099'),
        'http://10.0.0.5:8099/update.json',
      );
      expect(
        TvUpdater.normalizeAddress('http://h/custom.json'),
        'http://h/custom.json',
      );
      expect(TvUpdater.normalizeAddress('  '), '');
    });
  });

  group('TvUpdater', () {
    late Directory dir;
    late MemoryTvStore store;
    var installedCode = 1;
    final apkBytes = utf8.encode('apk-bytes');
    final apkSha = sha256.convert(apkBytes).toString();

    setUp(() async {
      installedCode = 1;
      dir = await Directory.systemTemp.createTemp('drawaid_upd_');
      store = MemoryTvStore();
      await store.setUpdateSource('http://10.0.0.5:8099/update.json');
    });
    tearDown(() => dir.delete(recursive: true));

    TvUpdater make({
      String? sha,
      bool noSha = false,
      InstallResult result = InstallResult.started,
      List<String>? installed,
      String? apkUrl,
      Future<int> Function()? installedVersion,
      Future<String> Function(Uri)? fetch,
      Future<void> Function(Uri, File, void Function(double))? download,
    }) {
      final useSha = noSha ? null : (sha ?? apkSha);
      final body =
          '{"versionCode": 2, "versionName": "0.2.0", '
          '"apk": "${apkUrl ?? 'drawing-aid-tv.apk'}"'
          '${useSha == null ? '' : ', "sha256": "$useSha"'}}';
      return TvUpdater(
        store: store,
        installedVersionCode: installedVersion ?? () async => installedCode,
        fetch: fetch ?? (_) async => body,
        download:
            download ??
            (uri, file, onProgress) async {
              onProgress(0.5);
              await file.writeAsBytes(apkBytes);
            },
        installer: (path) async {
          installed?.add(path);
          return result;
        },
        tempDir: () async => dir,
      );
    }

    test('downloads, verifies sha256 and opens the installer', () async {
      final installed = <String>[];
      final u = make(sha: apkSha, installed: installed);
      await u.checkNow();
      expect(u.state.value.phase, UpdatePhase.available);
      await u.install();
      expect(u.state.value.phase, UpdatePhase.installing);
      expect(installed.single, startsWith(dir.path));
    });

    test('sha mismatch deletes the file and reports damage', () async {
      final installed = <String>[];
      final u = make(sha: 'f' * 64, installed: installed);
      await u.checkNow();
      await u.install();
      expect(u.state.value.phase, UpdatePhase.error);
      expect(u.state.value.message, 'Download damaged, try again');
      expect(installed, isEmpty);
      expect(dir.listSync(), isEmpty);
    });

    test('blocked installs report needsPermission', () async {
      final u = make(sha: apkSha, result: InstallResult.needsPermission);
      await u.checkNow();
      await u.install();
      expect(u.state.value.phase, UpdatePhase.needsPermission);
      expect(u.state.value.canInstall, isTrue);
    });

    test('download failure gives an error that can be retried', () async {
      final u = make(download: (_, _, _) async => throw Exception('x'));
      await u.checkNow();
      await u.install();
      expect(u.state.value.phase, UpdatePhase.error);
      expect(u.state.value.canInstall, isTrue);
    });

    test('no saved source asks for the address', () async {
      await store.setUpdateSource(null);
      final u = make();
      await u.checkNow();
      expect(u.state.value.message, 'Enter the update address');
    });

    test('quiet check stays silent when up to date', () async {
      final u = TvUpdater(
        store: store,
        installedVersionCode: () async => 5,
        fetch: (_) async =>
            '{"versionCode": 2, "versionName": "x", "apk": "a.apk"}',
      );
      await u.check();
      expect(u.state.value.phase, UpdatePhase.none);
    });

    test('missing sha256 is refused without download or install', () async {
      var downloads = 0;
      final installed = <String>[];
      final u = make(
        noSha: true,
        installed: installed,
        download: (_, _, _) async => downloads++,
      );
      await u.checkNow();
      await u.install();
      expect(u.state.value.phase, UpdatePhase.error);
      expect(
        u.state.value.message,
        'This update has no checksum, so it was not installed',
      );
      expect(downloads, 0);
      expect(installed, isEmpty);
    });

    test('apk on a different host makes the manifest invalid', () async {
      final u = make(apkUrl: 'http://evil.example/x.apk');
      await u.checkNow();
      expect(u.state.value.phase, UpdatePhase.checkFailed);
      final same = make(apkUrl: 'http://10.0.0.5:9999/x.apk');
      await same.checkNow();
      expect(same.state.value.phase, UpdatePhase.checkFailed);
    });

    test('a stalled download fails, deletes the partial file', () async {
      final u = make(
        download: (uri, file, onProgress) async {
          await file.writeAsBytes([1, 2]);
          throw TimeoutException('stalled');
        },
      );
      await u.checkNow();
      await u.install();
      expect(u.state.value.phase, UpdatePhase.error);
      expect(u.state.value.canInstall, isTrue);
      expect(dir.listSync(), isEmpty);
    });

    test(
      'cached apk: wrong file is replaced, correct file skips download',
      () async {
        final file = File('${dir.path}/drawing-aid-tv-update.apk');
        var downloads = 0;
        Future<void> dl(Uri uri, File f, void Function(double) p) async {
          downloads++;
          await f.writeAsBytes(apkBytes);
        }

        file.writeAsBytesSync([9, 9, 9]);
        final u = make(download: dl);
        await u.checkNow();
        await u.install();
        expect(downloads, 1);
        expect(u.state.value.phase, UpdatePhase.installing);
        expect(file.readAsBytesSync(), apkBytes);

        final again = make(download: dl);
        await again.checkNow();
        await again.install();
        expect(downloads, 1, reason: 'correct cached file is reused');
      },
    );

    group('installerClosed', () {
      Future<TvUpdater> installing({
        Future<int> Function()? installedVersion,
      }) async {
        final u = make(installedVersion: installedVersion);
        await u.checkNow();
        await u.install();
        expect(u.state.value.phase, UpdatePhase.installing);
        return u;
      }

      test(
        'installed version at or above the manifest clears the state',
        () async {
          final u = await installing();
          installedCode = 2;
          await u.installerClosed();
          expect(u.state.value.phase, UpdatePhase.none);
        },
      );

      test('still older offers Install again', () async {
        final u = await installing();
        await u.installerClosed();
        expect(u.state.value.phase, UpdatePhase.error);
        expect(u.state.value.canInstall, isTrue);
      });

      test('a throwing version lookup is handled', () async {
        var fail = false;
        final u = await installing(
          installedVersion: () async {
            if (fail) throw StateError('no package info');
            return 1;
          },
        );
        fail = true;
        await u.installerClosed();
        expect(u.state.value.phase, UpdatePhase.error);
        expect(u.state.value.canInstall, isTrue);
      });
    });

    test('a late quiet check does not overwrite installing', () async {
      final gate = Completer<String>();
      final u = make(fetch: (_) => gate.future);
      final check = u.check();
      await Future<void>.delayed(Duration.zero);
      u.state.value = const UpdateState(
        phase: UpdatePhase.installing,
        versionName: '0.2.0',
      );
      gate.complete(
        '{"versionCode": 2, "versionName": "0.2.0", '
        '"apk": "drawing-aid-tv.apk", "sha256": "$apkSha"}',
      );
      await check;
      expect(u.state.value.phase, UpdatePhase.installing);
    });

    test('normalizeAddress accepts an uppercase scheme', () {
      expect(
        TvUpdater.normalizeAddress('HTTP://10.0.0.5:8099'),
        'http://10.0.0.5:8099/update.json',
      );
    });

    test('setSource rejects invalid addresses', () async {
      final u = make();
      await expectLater(u.setSource('   '), throwsFormatException);
    });
  });

  group('serve_tv_update handler', () {
    late Directory dir;
    late File apk;
    late String pubspec;
    late Handler handler;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('drawaid_serve_');
      apk = File('${dir.path}/app.apk')..writeAsBytesSync([1, 2, 3, 4]);
      pubspec = 'version: 1.2.3+9\n';
      handler = serve.buildHandler(apk: apk, readPubspec: () => pubspec);
    });
    tearDown(() => dir.delete(recursive: true));

    Request req(String method, String path) =>
        Request(method, Uri.parse('http://h/$path'));

    test('GET update.json', () async {
      final r = await handler(req('GET', 'update.json'));
      expect(r.statusCode, 200);
      final json = jsonDecode(await r.readAsString()) as Map;
      expect(json['versionCode'], 9);
      expect(json['versionName'], '1.2.3');
      expect(json['apk'], 'drawing-aid-tv.apk');
      expect(json['sha256'], sha256.convert([1, 2, 3, 4]).toString());
    });

    test('rebuilding the APK while running serves the new checksum', () async {
      await handler(req('GET', 'update.json'));
      apk.writeAsBytesSync([5, 6, 7, 8, 9]);
      pubspec = 'version: 1.2.4+10\n';
      final r = await handler(req('GET', 'update.json'));
      final json = jsonDecode(await r.readAsString()) as Map;
      expect(json['versionCode'], 10);
      expect(json['sha256'], sha256.convert([5, 6, 7, 8, 9]).toString());
    });

    test('a pubspec version without +build fails loudly', () async {
      pubspec = 'version: 1.2.3\n';
      final r = await handler(req('GET', 'update.json'));
      expect(r.statusCode, 500);
      expect(await r.readAsString(), contains('+build'));
    });

    test('GET apk returns bytes with length', () async {
      final r = await handler(req('GET', 'drawing-aid-tv.apk'));
      expect(r.headers['content-length'], '4');
      expect(await r.read().expand((c) => c).toList(), [1, 2, 3, 4]);
    });

    test('HEAD apk returns headers only', () async {
      final r = await handler(req('HEAD', 'drawing-aid-tv.apk'));
      expect(r.statusCode, 200);
      expect(r.headers['content-length'], '4');
      expect(await r.read().expand((c) => c).toList(), isEmpty);
    });

    test('POST is 405, unknown path 404, missing apk 404', () async {
      expect((await handler(req('POST', 'update.json'))).statusCode, 405);
      expect((await handler(req('GET', 'nope'))).statusCode, 404);
      apk.deleteSync();
      expect((await handler(req('GET', 'drawing-aid-tv.apk'))).statusCode, 404);
    });
  });

  group('AppShutdown', () {
    late HubDatabase db;
    late HubServer server;
    late SceneModule scene;

    setUp(() {
      db = HubDatabase.inMemory();
      server = HubServer(db: db, store: MemoryTvStore(), name: 'T');
      scene = SceneModule(
        db: db,
        images: ImageStore(db: db, dir: Directory.systemTemp),
        now: () => server.currentTime,
      );
    });

    test('flushes, stops advertiser and server, then exits', () async {
      final adv = _Adv();
      var exited = false;
      final s = AppShutdown(
        scene: scene,
        server: server,
        advertiser: adv,
        exit: () async => exited = true,
      );
      await server.start();
      await s.run();
      expect(adv.stopped, isTrue);
      expect(exited, isTrue);
      expect(server.port, 0);
    });

    test('throwing steps still reach the exit hook', () async {
      var exits = 0;
      final s = AppShutdown(
        scene: _ThrowingScene(db, server),
        server: _ThrowingServer(db),
        advertiser: _ThrowingAdv(),
        exit: () async => exits++,
      );
      await s.run();
      expect(exits, 1);
    });

    test('a second run calls exit once', () async {
      var exits = 0;
      final s = AppShutdown(
        scene: scene,
        server: server,
        exit: () async => exits++,
      );
      await s.run();
      await s.run();
      expect(exits, 1);
    });

    test('a failing exit hook allows a retry', () async {
      var calls = 0;
      final s = AppShutdown(
        scene: scene,
        server: server,
        exit: () async {
          calls++;
          if (calls == 1) throw StateError('no activity');
        },
      );
      await s.run();
      await s.run();
      expect(calls, 2);
    });
  });
}

class _ThrowingScene extends SceneModule {
  _ThrowingScene(HubDatabase db, HubServer server)
    : super(
        db: db,
        images: ImageStore(db: db, dir: Directory.systemTemp),
        now: () => server.currentTime,
      );

  @override
  Future<void> flush() async => throw StateError('flush');
}

class _ThrowingServer extends HubServer {
  _ThrowingServer(HubDatabase db)
    : super(db: db, store: MemoryTvStore(), name: 'T');

  @override
  Future<void> stop() async => throw StateError('stop');
}

class _ThrowingAdv extends _Adv {
  @override
  Future<void> stop() async => throw StateError('adv');
}

class _Adv implements TvAdvertiser {
  bool stopped = false;

  @override
  Future<void> start({
    required String name,
    required String id,
    required int port,
  }) async {}

  @override
  Future<void> stop() async => stopped = true;
}
