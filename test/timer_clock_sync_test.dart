import 'dart:async';
import 'dart:io';

import 'package:drawing_aid_tool/lan/clock_offset.dart';
import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_phone_harness.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

Future<void> until(bool Function() ok) async {
  final end = DateTime.now().add(const Duration(seconds: 3));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) throw TimeoutException('until');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late Directory dir;
  late TestHubRig rig;
  late TestPhone remote;
  final disposables = <Future<void> Function()>[];

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('drawaid_sync_');
    rig = await TestHubRig.start(
      imageDir: dir,
      withScene: true,
      fakeTimers: true,
    );
    for (final id in ['i1', 'i2', 'i3']) {
      await rig.addImage(id);
    }
    remote = await rig.onboardPhone('Remote');
  });
  tearDown(() async {
    for (final d in disposables) {
      await d();
    }
    disposables.clear();
    await rig.dispose();
    await dir.delete(recursive: true);
  });

  /// A phone app whose clock runs [skew] behind the TV's.
  Future<PhoneAppController> phone(Duration skew) async {
    final client = HubClient(
      tokenStore: MemoryHubTokenStore(),
      clientName: 'Phone',
      scanner: _NoScan(),
      now: () => rig.clock.now().subtract(skew),
      pingInterval: const Duration(minutes: 5),
      directTimeout: const Duration(milliseconds: 800),
      mdnsTimeout: const Duration(milliseconds: 100),
    );
    rig.server.openPairingSession();
    expect(
      await client.connectFromQrUri(rig.server.currentQrUri('127.0.0.1')!),
      isTrue,
    );
    final c = PhoneAppController(client: client);
    disposables.add(() async {
      c.dispose();
      await client.dispose();
    });
    return c;
  }

  int tvNow() => rig.clock.now().millisecondsSinceEpoch;

  test(
    'a phone clock 250 ms off shows the TV countdown within 100 ms',
    () async {
      final c = await phone(const Duration(milliseconds: 250));
      await remote.request('timer.start', {
        'mode': 'gesture',
        'seconds': 60,
        'breakSeconds': 10,
        'playlist': ['i1', 'i2', 'i3'],
      });
      await until(() => c.timer.mode == 'gesture');

      int tvLeft() => rig.scene!.current.timer.remainingMs(tvNow())!;
      int phoneLeft() => c.timer.remainingMs(c.tvNowMs())!;

      expect((phoneLeft() - tvLeft()).abs(), lessThan(100));
      // Without the correction the two would be 250 ms apart.
      final raw = rig.clock.now().subtract(const Duration(milliseconds: 250));
      expect(
        (c.timer.remainingMs(raw.millisecondsSinceEpoch)! - tvLeft()).abs(),
        250,
      );
      for (final s in [7, 13, 21]) {
        rig.timers!.advance(Duration(seconds: s));
        expect((phoneLeft() - tvLeft()).abs(), lessThan(100));
      }
    },
  );

  test(
    'pause freezes both, resume carries on with the remaining time',
    () async {
      final c = await phone(const Duration(milliseconds: 250));
      await remote.request('timer.start', {
        'mode': 'gesture',
        'seconds': 60,
        'playlist': ['i1', 'i2'],
      });
      rig.timers!.advance(const Duration(seconds: 15));
      await remote.request('timer.pause');
      await until(() => c.timer.isPaused);
      rig.timers!.advance(const Duration(seconds: 100));
      final tv = rig.scene!.current.timer.remainingMs(tvNow());
      expect(tv, 45000);
      expect(c.timer.remainingMs(c.tvNowMs()), 45000);
      await remote.request('timer.resume');
      await until(() => !c.timer.isPaused);
      rig.timers!.advance(const Duration(seconds: 5));
      expect(c.timer.remainingMs(c.tvNowMs()), 40000);
      expect(rig.scene!.current.timer.remainingMs(tvNow()), 40000);
    },
  );

  test(
    'a phone that connects mid-session gets the timer and counts on',
    () async {
      await remote.request('timer.start', {
        'mode': 'gesture',
        'seconds': 60,
        'playlist': ['i1', 'i2'],
      });
      rig.timers!.advance(const Duration(seconds: 20));
      final late = await phone(const Duration(milliseconds: 250));
      await until(() => late.timer.mode == 'gesture');
      expect(late.timer.remainingMs(late.tvNowMs()), 40000);
      rig.timers!.advance(const Duration(seconds: 10));
      expect(late.timer.remainingMs(late.tvNowMs()), 30000);
    },
  );

  test('right after connecting, before any pong, the countdown is within '
      '100 ms', () async {
    await remote.request('timer.start', {
      'mode': 'gesture',
      'seconds': 60,
      'playlist': ['i1', 'i2'],
    });
    rig.timers!.advance(const Duration(seconds: 12));
    final c = await phone(const Duration(milliseconds: 250));
    await until(() => c.timer.mode == 'gesture');
    final tv = rig.scene!.current.timer.remainingMs(tvNow())!;
    expect((c.timer.remainingMs(c.tvNowMs())! - tv).abs(), lessThan(100));
    // A timer.changed seeds the clock too, for a client with no samples.
    final client = HubClient(
      tokenStore: MemoryHubTokenStore(),
      clientName: 'x',
      scanner: _NoScan(),
      now: () => rig.clock.now().subtract(const Duration(milliseconds: 250)),
    );
    addTearDown(client.dispose);
    expect(client.tvNowMs(), tvNow() - 250);
    client.noteTvNow(tvNow());
    expect(client.tvNowMs(), tvNow());
  });

  test('the best clock sample is the one with the lowest round trip', () {
    final e = ClockOffsetEstimator();
    // A slow round trip suggests +400; a quick one is closer to the truth.
    e.addSample(sentTs: 1000, receivedAt: 1800, tvNow: 1000 + 250 + 400);
    e.addSample(sentTs: 2000, receivedAt: 2010, tvNow: 2000 + 250 + 5);
    expect(e.offsetMs, 250);
  });
}
