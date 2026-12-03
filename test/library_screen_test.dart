import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/images/share_intake.dart';
import 'package:drawing_aid_tool/phone/images/uploader.dart';
import 'package:drawing_aid_tool/phone/library/library_sheet.dart';
import 'package:drawing_aid_tool/phone/library/thumb_cache.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/phone/screens/main_screen.dart';
import 'package:drawing_aid_tool/tv/library/image_store.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'support/fake_phone_harness.dart';
import 'support/portrait.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

class _NoShare extends ShareIntake {
  @override
  void listen() {}

  @override
  void stop() {}

  @override
  Future<List<UploadSource>> takePending() async => [];
}

Uint8List _jpeg(int seed) {
  final rnd = Random(seed);
  final im = img.Image(width: 80, height: 60)
    ..clear(img.ColorRgb8(rnd.nextInt(256), rnd.nextInt(256), 60));
  return img.encodeJpg(im, quality: 90);
}

/// A POST that reaches the TV (what a refused upload looks like on the wire).
Future<int> _rawUpload(int port, String token, Uint8List body) async {
  final client = HttpClient();
  try {
    final req = await client.openUrl(
      'POST',
      Uri(scheme: 'http', host: '127.0.0.1', port: port, path: '/images'),
    );
    req.headers
      ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
      ..set('X-Image-Sha256', sha256.convert(body).toString());
    req.contentLength = body.length;
    req.add(body);
    final res = await req.close();
    await res.drain<void>();
    return res.statusCode;
  } finally {
    client.close(force: true);
  }
}

void main() {
  startInPortrait();
  setUpAll(() => HttpOverrides.global = null);

  group('ThumbCache and view rollback', () {
    test('a load finishing after evict does not cache stale bytes', () async {
      final gate = Completer<void>();
      final cache = ThumbCache(
        fetch: (id) async {
          await gate.future;
          return Uint8List.fromList([1]);
        },
      );
      final pending = cache.get('x');
      cache.evict('x');
      gate.complete();
      expect(await pending, [1]);
      expect(cache.contains('x'), isFalse);
    });

    test(
      'setView failure keeps a newer scene instead of rolling back',
      () async {
        final client = HubClient(
          tokenStore: MemoryHubTokenStore(),
          clientName: 'P',
          scanner: _NoScan(),
        );
        addTearDown(client.dispose);
        final gate = Completer<void>();
        final c = PhoneAppController(
          client: client,
          sendRequest: (t, a) async {
            await gate.future;
            throw StateError('refused');
          },
        );
        addTearDown(c.dispose);
        final first = c.setView(const ViewState(scale: 2));
        c.scene = c.scene.copyWith(rev: c.scene.rev + 1); // something newer
        gate.complete();
        await first;
        expect(c.scene.view.scale, 2);

        // Nothing changed since: the failed view is rolled back.
        final g2 = Completer<void>();
        final c2 = PhoneAppController(
          client: client,
          sendRequest: (t, a) async {
            await g2.future;
            throw StateError('refused');
          },
        );
        addTearDown(c2.dispose);
        final second = c2.setView(const ViewState(scale: 3));
        g2.complete();
        await second;
        expect(c2.scene.view, ViewState.fit);
      },
    );
  });

  group('MainScreen with a full library', () {
    late Directory dir;
    late TestHubRig rig;
    final clients = <HubClient>[];
    final controllers = <PhoneAppController>[];

    Future<PhoneAppController> pair(String name) async {
      final client = HubClient(
        tokenStore: MemoryHubTokenStore(),
        clientName: name,
        scanner: _NoScan(),
      );
      rig.server.openPairingSession();
      expect(
        await client.connectFromQrUri(rig.server.currentQrUri('127.0.0.1')!),
        isTrue,
      );
      final c = PhoneAppController(client: client);
      clients.add(client);
      controllers.add(c);
      return c;
    }

    Future<void> setUpRig(WidgetTester t) async {
      await t.runAsync(() async {
        dir = await Directory.systemTemp.createTemp('drawaid_screen_');
        rig = await TestHubRig.start(
          imageDir: dir,
          withScene: true,
          limits: LibraryLimits(maxCount: 2, maxBytes: 1 << 30),
        );
        await rig.addImage('img_a');
        await rig.addImage('img_b');
      });
    }

    tearDown(() async {
      for (final c in controllers) {
        c.dispose();
      }
      for (final c in clients) {
        await c.dispose();
      }
      controllers.clear();
      clients.clear();
      await rig.dispose();
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });

    Widget screen(PhoneAppController c) => MaterialApp(
      home: MainScreen(controller: c, shareIntake: _NoShare()),
    );

    testWidgets('owner sees the dialog once; its row offers cleanup and '
        'retries after it; a second phone sees no dialog', (t) async {
      await setUpRig(t);
      late PhoneAppController owner;
      late PhoneAppController other;
      await t.runAsync(() async {
        owner = await pair('Owner');
        other = await pair('Other');
      });
      expect(owner.isOwner, isTrue);
      expect(other.isOwner, isFalse);

      await t.pumpWidget(screen(owner));
      await t.runAsync(() async {
        owner.uploader.add([
          BytesUploadSource('one.jpg', _jpeg(1)),
          BytesUploadSource('two.jpg', _jpeg(2)),
        ]);
        await owner.uploader.whenIdle();
      });
      await t.pump();
      await t.pump();
      expect(find.byType(AlertDialog), findsOneWidget); // once, not per image
      expect(find.byKey(const ValueKey('remove-oldest')), findsOneWidget);
      await t.tap(find.text('Close'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      await t.tap(find.byKey(const ValueKey('tab-image')));
      await t.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('upload-remove-oldest')),
        findsNWidgets(2),
      );

      // The TV broadcasts library.full to everyone; the other phone, whose
      // own uploads were not refused, shows nothing.
      await t.pumpWidget(screen(other));
      await t.runAsync(() async {
        await _rawUpload(
          rig.server.port,
          owner.client.state.value.hubId == null
              ? ''
              : (await owner.client.tokenStore.getPairing(
                  owner.client.state.value.hubId!,
                ))!.token,
          _jpeg(9),
        );
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await t.pump();
      expect(find.byType(AlertDialog), findsNothing);

      // Owner row: cleanup, then the uploads are retried.
      await t.pumpWidget(screen(owner));
      await t.pumpAndSettle();
      if (find
          .byKey(const ValueKey('upload-remove-oldest'))
          .evaluate()
          .isEmpty) {
        await t.tap(find.byKey(const ValueKey('tab-image')));
        await t.pumpAndSettle();
      }
      await t.runAsync(() async {
        final remove = find.byKey(const ValueKey('upload-remove-oldest')).first;
        await t.ensureVisible(remove);
        await t.pump();
        await t.tap(remove);
        await Future<void>.delayed(const Duration(milliseconds: 400));
        await owner.uploader.whenIdle();
      });
      await t.pump();
      expect(owner.uploader.items.first.status, UploadStatus.done);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    });

    testWidgets('a controller whose upload failed sees the message without '
        'the owner action', (t) async {
      await setUpRig(t);
      late PhoneAppController other;
      await t.runAsync(() async {
        await pair('Owner');
        other = await pair('Other');
      });
      await t.pumpWidget(screen(other));
      await t.runAsync(() async {
        other.uploader.add([BytesUploadSource('x.jpg', _jpeg(3))]);
        await other.uploader.whenIdle();
      });
      await t.pump();
      await t.pump();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byKey(const ValueKey('remove-oldest')), findsNothing);
      await t.tap(find.text('Close'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('tab-image')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('upload-remove-oldest')), findsNothing);
      expect(find.text('Ask the owner to free space'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    });

    testWidgets('the Library button opens the library sheet', (t) async {
      await setUpRig(t);
      final client = HubClient(
        tokenStore: MemoryHubTokenStore(),
        clientName: 'UI',
        scanner: _NoScan(),
      );
      client.state.value = const HubClientState(
        phase: HubConnectionPhase.connected,
        hubName: 'TV',
      );
      final owner = PhoneAppController(
        client: client,
        sendRequest: (type, args) async => {'items': [], 'albums': []},
      );
      addTearDown(() async {
        owner.dispose();
        await client.dispose();
      });
      await t.pumpWidget(screen(owner));
      await t.tap(find.byKey(const ValueKey('tab-image')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('open-library')));
      await t.pumpAndSettle();
      expect(find.byType(LibrarySheet), findsOneWidget);
      expect(find.text('Recent'), findsOneWidget);
    });
  });
}
