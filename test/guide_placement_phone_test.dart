import 'dart:async';
import 'dart:ui' show Rect;

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

Layer _layer(String id, String image, int w, int h) =>
    Layer.fit(id, image, w, h);

OverlaySpec _guide(String id, {String? layerId}) =>
    OverlaySpec(id: id, kind: 'thirds', layerId: layerId);

/// The phone's side of image-owned guides: owner on add, placement requests,
/// live placement, and the events that carry them.
void main() {
  late List<Map<String, Object?>> sent;
  late List<Map<String, Object?>> requests;
  late PhoneAppController c;
  Object? failWith;

  Scene start() => Scene(
    layers: [
      _layer('L1', 'a', 400, 300),
      _layer('L2', 'b', 200, 200).copyWith(x: 100, y: 100, scale: 0.5),
    ],
    canvas: const Rect.fromLTWH(0, 0, 640, 360),
    overlays: [
      _guide('g1', layerId: 'L1'),
      _guide('g2', layerId: 'L2'),
    ],
    rev: 3,
  );

  setUp(() {
    sent = [];
    requests = [];
    failWith = null;
    final client = HubClient(
      tokenStore: MemoryHubTokenStore(),
      clientName: 'UI',
      scanner: _NoScan(),
    );
    c = PhoneAppController(
      client: client,
      sendFrame: (type, fields) => sent.add({'t': type, ...fields}),
      sendRequest: (type, args) async {
        requests.add({'t': type, ...args});
        if (failWith != null) throw failWith!;
        return {'id': 'g3'};
      },
    );
    c.scene = start();
    c.liveOverlays.value = c.scene.overlays;
    addTearDown(() async {
      c.dispose();
      await client.dispose();
    });
  });

  group('adding', () {
    test('a new guide goes on the picked image', () async {
      c.selectedLayer.value = 'L2';
      expect(await c.addGuide('thirds'), 'g3');
      expect(requests.single['layerId'], 'L2');
    });

    test('with nothing picked the TV chooses the first image', () async {
      await c.addGuide('thirds');
      expect(requests.single.containsKey('layerId'), isFalse);
    });

    test('an image that is not there is not sent', () async {
      await c.addGuide('thirds', layerId: 'L9');
      expect(requests.single.containsKey('layerId'), isFalse);
    });
  });

  group('placing', () {
    test('shows the move at once and asks the TV', () async {
      final ok = await c.placeGuide(
        'g1',
        placement: const GuidePlacement(tx: 0.2, ts: 1.4),
      );
      expect(ok, isTrue);
      expect(c.guideById('g1')!.placement.tx, 0.2);
      expect(c.liveOverlays.value.first.placement.ts, 1.4);
      final r = requests.single;
      expect(r['t'], 'overlay.place');
      expect(r['id'], 'g1');
      expect(r['tx'], 0.2);
      expect(r['s'], 1.4);
    });

    test('lock and hide are sent alone', () async {
      await c.placeGuide('g1', locked: true);
      expect(requests.single['locked'], true);
      expect(requests.single.containsKey('tx'), isFalse);
      expect(c.guideById('g1')!.locked, isTrue);
    });

    test('a refusal puts the guide back', () async {
      failWith = StateError('offline');
      final ok = await c.placeGuide(
        'g1',
        placement: const GuidePlacement(tx: 0.5),
      );
      expect(ok, isFalse);
      expect(c.guideById('g1')!.placement, GuidePlacement.identity);
    });

    test('an unknown guide is a no-op', () async {
      expect(await c.placeGuide('nope', locked: true), isFalse);
      expect(requests, isEmpty);
    });

    testWidgets('a live move shows now and sends one frame per display frame', (
      t,
    ) async {
      c.liveGuidePlacement('g1', const GuidePlacement(tx: 0.1));
      c.liveGuidePlacement('g1', const GuidePlacement(tx: 0.2));
      c.liveGuidePlacement('g1', const GuidePlacement(tx: 0.3));
      expect(c.liveOverlays.value.first.placement.tx, 0.3);
      expect(c.scene.overlays.first.placement, GuidePlacement.identity);
      await t.pump();
      final frames = sent.where((f) => f['t'] == 'overlay.xlive').toList();
      expect(frames.length, 1);
      expect(frames.single['tx'], 0.3);
      expect(frames.single['id'], 'g1');
    });
  });

  group('events', () {
    test('overlay.placed replaces the guide', () {
      c.debugHandleEvent({
        't': 'event',
        'module': 'scene',
        'kind': 'overlay.placed',
        'data': {
          'overlay': _guide('g1', layerId: 'L1')
              .copyWith(placement: const GuidePlacement(ts: 2), locked: true)
              .toJson(),
          'rev': 8,
          'by': 'other',
        },
      });
      expect(c.guideById('g1')!.placement.ts, 2);
      expect(c.guideById('g1')!.locked, isTrue);
      expect(c.scene.rev, 8);
    });

    test('another phone moving a guide shows live', () {
      c.debugHandleEvent({
        't': 'overlay.xlive',
        'id': 'g2',
        'xf': {'tx': 0.4, 'ty': 0.0, 's': 1.0, 'r': 15.0},
      });
      expect(c.liveOverlays.value[1].placement.tx, 0.4);
      expect(c.liveOverlays.value[1].placement.tr, 15);
      expect(c.scene.overlays[1].placement, GuidePlacement.identity);
    });

    test('a guide we are dragging is not pulled away by another phone', () {
      c.liveGuidePlacement('g2', const GuidePlacement(tx: 0.1));
      c.debugHandleEvent({
        't': 'overlay.xlive',
        'id': 'g2',
        'xf': {'tx': 0.9},
      });
      expect(c.liveOverlays.value[1].placement.tx, 0.1);
    });

    test('scene.layers carries the guides that stay', () {
      c.selectedGuide.value = 'g2';
      c.debugHandleEvent({
        't': 'event',
        'module': 'scene',
        'kind': 'scene.layers',
        'data': {
          'layers': [_layer('L1', 'a', 400, 300).toJson()],
          'canvas': null,
          'v': ViewState.fit.toJson(),
          'overlays': [_guide('g1', layerId: 'L1').toJson()],
          'rev': 9,
        },
      });
      expect(c.scene.overlays.map((o) => o.id), ['g1']);
      expect(c.liveOverlays.value.map((o) => o.id), ['g1']);
      expect(c.selectedGuide.value, isNull, reason: 'its guide is gone');
    });

    test('a picked guide survives updates that keep it', () {
      c.selectedGuide.value = 'g1';
      c.debugHandleEvent({
        't': 'event',
        'module': 'scene',
        'kind': 'overlay.updated',
        'data': {
          'id': 'g1',
          'params': {'color': '#FF0000'},
          'rev': 10,
        },
      });
      expect(c.selectedGuide.value, 'g1');
    });
  });
}
