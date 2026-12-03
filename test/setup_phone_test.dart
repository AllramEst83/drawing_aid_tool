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

/// The phone shows each image with the guides and values the TV sends with it.
void main() {
  late PhoneAppController c;

  setUp(() {
    final client = HubClient(
      tokenStore: MemoryHubTokenStore(),
      clientName: 'UI',
      scanner: _NoScan(),
    );
    c = PhoneAppController(client: client);
    addTearDown(() async {
      c.dispose();
      await client.dispose();
    });
  });

  Map<String, Object?> imageEvent(Scene next, {int rev = 5}) => {
    't': 'event',
    'module': 'scene',
    'kind': 'scene.image',
    'data': {
      'imageId': next.imageId,
      'layers': [for (final l in next.layers) l.toJson()],
      'v': next.view.toJson(),
      'crop': next.crop.toJson(),
      'scene': next.toJson(),
      'rev': rev,
    },
  };

  test('an image with a saved setup brings its guides, values and view', () {
    final prepared = Scene(
      layers: [Layer.fit('L1', 'a', 400, 300)],
      overlays: const [OverlaySpec(id: 'g1', kind: 'thirds', params: {})],
      filters: const Filters(greyscale: true, contrast: 1.4),
      view: const ViewState(scale: 2, cx: 0.3, cy: 0.4),
    );
    c.debugHandleEvent(imageEvent(prepared));
    expect(c.scene.imageId, 'a');
    expect(c.scene.overlays.map((o) => o.kind), ['thirds']);
    expect(c.liveOverlays.value.map((o) => o.kind), ['thirds']);
    expect(c.scene.filters.greyscale, isTrue);
    expect(c.scene.filters.contrast, 1.4);
    expect(c.view.value.scale, 2);
    expect(c.scene.rev, 5);
  });

  test('the next, unprepared image opens clean', () {
    c.debugHandleEvent(
      imageEvent(
        Scene(
          layers: [Layer.fit('L1', 'a', 400, 300)],
          overlays: const [OverlaySpec(id: 'g1', kind: 'thirds', params: {})],
          filters: const Filters(greyscale: true),
        ),
      ),
    );
    c.debugHandleEvent(
      imageEvent(Scene(layers: [Layer.fit('L1', 'b', 200, 200)]), rev: 6),
    );
    expect(c.scene.imageId, 'b');
    expect(c.scene.overlays, isEmpty);
    expect(c.liveOverlays.value, isEmpty);
    expect(c.scene.filters, Filters.off);
    expect(c.view.value, ViewState.fit);
    expect(c.scene.rev, 6);
  });

  test('a composition arrives with its canvas', () {
    final board = const Rect.fromLTWH(0, 0, 533, 300);
    c.debugHandleEvent(
      imageEvent(
        Scene(
          layers: [
            Layer.fit('L1', 'a', 400, 300),
            Layer.fit('L2', 'b', 200, 200).copyWith(x: 100, y: 100),
          ],
          canvas: board,
        ),
      ),
    );
    expect(c.scene.layers.length, 2);
    expect(c.scene.canvas, board);
  });

  test('an older TV that sends no setup still works', () {
    c.debugHandleEvent({
      't': 'event',
      'module': 'scene',
      'kind': 'scene.image',
      'data': {
        'imageId': 'z',
        'layers': [Layer.fit('L1', 'z', 10, 10).toJson()],
        'v': ViewState.fit.toJson(),
        'rev': 9,
      },
    });
    expect(c.scene.imageId, 'z');
    expect(c.scene.rev, 9);
  });
}
