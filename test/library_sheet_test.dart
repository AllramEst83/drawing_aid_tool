import 'dart:async';
import 'dart:typed_data';

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/library/library_sheet.dart';
import 'package:drawing_aid_tool/phone/library/thumb_cache.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

/// 1x1 transparent PNG.
final _png = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

/// In-memory stand-in for the TV's library requests.
class _FakeTv {
  _FakeTv() {
    for (final n in ['Sunset', 'Mountain', 'Portrait']) {
      images.add({
        'id': 'img_${n.toLowerCase()}',
        'name': n,
        'w': 10,
        'h': 10,
        'favourite': false,
      });
    }
  }

  final List<Map<String, Object?>> images = [];
  final List<Map<String, Object?>> albums = [];
  final List<(String, Map<String, Object?>)> calls = [];
  List<String> cleanupResult = ['img_x'];

  int count(String type) => calls.where((c) => c.$1 == type).length;

  Future<Map<String, dynamic>> call(String type, Map<String, Object?> a) async {
    calls.add((type, a));
    switch (type) {
      case 'library.list':
        final q = ((a['q'] as String?) ?? '').toLowerCase();
        final view = a['view'];
        return {
          'items': [
            for (final i in images)
              if ((view != 'favourites' || i['favourite'] == true) &&
                  (i['name'] as String).toLowerCase().contains(q))
                i,
          ],
        };
      case 'library.albums':
        return {'albums': albums};
      case 'library.rename':
        images.firstWhere((i) => i['id'] == a['id'])['name'] = a['name'];
      case 'library.favourite':
        images.firstWhere((i) => i['id'] == a['id'])['favourite'] = a['on'];
      case 'library.delete':
        images.removeWhere((i) => i['id'] == a['id']);
      case 'album.create':
        albums.add({'id': 'alb_1', 'name': a['name'], 'count': 0});
        return {'id': 'alb_1'};
      case 'album.add':
        albums.first['count'] =
            (albums.first['count'] as int) + (a['imageIds'] as List).length;
      case 'library.cleanup':
        return {'deleted': cleanupResult};
    }
    return {};
  }
}

PhoneAppController _controller({
  required _FakeTv tv,
  required bool owner,
  ThumbFetcher? fetch,
}) {
  final client = HubClient(
    tokenStore: MemoryHubTokenStore(),
    clientName: 'UI',
    scanner: _NoScan(),
  );
  client.state.value = HubClientState(
    phase: HubConnectionPhase.connected,
    hubName: 'TV',
    device: DeviceInfo(
      id: 'd',
      name: 'Phone',
      role: owner ? DeviceRole.owner : DeviceRole.controller,
    ),
  );
  final c = PhoneAppController(
    client: client,
    sendRequest: tv.call,
    fetchThumb: fetch ?? (_) async => _png,
  );
  addTearDown(() async {
    c.dispose();
    await client.dispose();
  });
  return c;
}

Future<void> _open(
  WidgetTester t,
  PhoneAppController c, {
  VoidCallback? onShown,
  VoidCallback? onAdd,
}) async {
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: LibrarySheet(controller: c, onShown: onShown, onAdd: onAdd),
      ),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  group('ThumbCache', () {
    test(
      'keeps at most 200 entries and evicts the least recently used',
      () async {
        final cache = ThumbCache(fetch: (id) async => Uint8List.fromList([1]));
        for (var i = 0; i < 200; i++) {
          await cache.get('img_$i');
        }
        expect(cache.length, 200);
        cache.peek('img_0'); // img_0 is now the freshest, img_1 the oldest.
        await cache.get('img_200');
        expect(cache.length, 200);
        expect(cache.contains('img_1'), isFalse);
        expect(cache.contains('img_0'), isTrue);
        expect(cache.contains('img_200'), isTrue);
      },
    );

    test('shares one download, caches hits, does not cache failures', () async {
      var fetches = 0;
      var fail = true;
      final gate = Completer<void>();
      final cache = ThumbCache(
        capacity: 3,
        fetch: (id) async {
          fetches++;
          await gate.future;
          return fail ? null : Uint8List.fromList([7]);
        },
      );
      final a = cache.get('x');
      final b = cache.get('x');
      gate.complete();
      expect(await a, isNull);
      expect(await b, isNull);
      expect(fetches, 1);
      expect(cache.contains('x'), isFalse);
      fail = false;
      expect(await cache.get('x'), [7]);
      expect(await cache.get('x'), [7]);
      expect(fetches, 2);
      cache.evict('x');
      expect(cache.contains('x'), isFalse);
    });
  });

  group('LibrarySheet', () {
    testWidgets('lists images; tapping one shows it on the TV', (t) async {
      final tv = _FakeTv();
      var shown = 0;
      await _open(t, _controller(tv: tv, owner: true), onShown: () => shown++);
      expect(find.byKey(const ValueKey('tile-img_sunset')), findsOneWidget);
      expect(find.byKey(const ValueKey('tile-img_mountain')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('tile-img_mountain')));
      await t.pumpAndSettle();
      expect(tv.calls.last.$1, 'image.select');
      expect(tv.calls.last.$2['imageId'], 'img_mountain');
      expect(shown, 1);
    });

    testWidgets('name search filters the grid', (t) async {
      final tv = _FakeTv();
      await _open(t, _controller(tv: tv, owner: true));
      await t.enterText(find.byKey(const ValueKey('library-search')), 'SUN');
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      expect(tv.calls.where((c) => c.$1 == 'library.list').last.$2['q'], 'SUN');
      expect(find.byKey(const ValueKey('tile-img_sunset')), findsOneWidget);
      expect(find.byKey(const ValueKey('tile-img_mountain')), findsNothing);
      await t.enterText(find.byKey(const ValueKey('library-search')), 'zzz');
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      expect(find.textContaining('No images match'), findsOneWidget);
    });

    testWidgets('long-press favourite shows under Favourites', (t) async {
      final tv = _FakeTv();
      await _open(t, _controller(tv: tv, owner: false));
      await t.longPress(find.byKey(const ValueKey('tile-img_sunset')));
      await t.pumpAndSettle();
      await t.tap(find.text('Add to favourites'));
      await t.pumpAndSettle();
      expect(tv.images.first['favourite'], isTrue);
      await t.tap(find.text('Favourites'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('tile-img_sunset')), findsOneWidget);
      expect(find.byKey(const ValueKey('tile-img_mountain')), findsNothing);
    });

    testWidgets('rename from the long-press menu', (t) async {
      final tv = _FakeTv();
      await _open(t, _controller(tv: tv, owner: false));
      await t.longPress(find.byKey(const ValueKey('tile-img_sunset')));
      await t.pumpAndSettle();
      await t.tap(find.text('Rename'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).last, '  Dawn ');
      await t.pump();
      await t.tap(find.widgetWithText(FilledButton, 'Rename'));
      await t.pumpAndSettle();
      expect(tv.calls.where((c) => c.$1 == 'library.rename').single.$2, {
        'id': 'img_sunset',
        'name': 'Dawn',
      });
    });

    testWidgets('owner deletes after confirming; controller has no Delete', (
      t,
    ) async {
      final tv = _FakeTv();
      await _open(t, _controller(tv: tv, owner: false));
      await t.longPress(find.byKey(const ValueKey('tile-img_sunset')));
      await t.pumpAndSettle();
      expect(find.text('Rename'), findsOneWidget);
      expect(find.text('Delete'), findsNothing);
      await t.tapAt(const Offset(5, 5)); // dismiss the menu
      await t.pumpAndSettle();

      await t.pumpWidget(const SizedBox());
      final ownerTv = _FakeTv();
      await _open(t, _controller(tv: ownerTv, owner: true));
      await t.longPress(find.byKey(const ValueKey('tile-img_sunset')));
      await t.pumpAndSettle();
      await t.tap(find.text('Delete'));
      await t.pumpAndSettle();
      expect(find.text('Delete this image?'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(ownerTv.count('library.delete'), 0);

      await t.longPress(find.byKey(const ValueKey('tile-img_sunset')));
      await t.pumpAndSettle();
      await t.tap(find.text('Delete'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Delete'));
      await t.pumpAndSettle();
      expect(ownerTv.calls.where((c) => c.$1 == 'library.delete').single.$2, {
        'id': 'img_sunset',
      });
    });

    testWidgets('multi-select adds several images to a new album', (t) async {
      final tv = _FakeTv();
      await _open(t, _controller(tv: tv, owner: false));
      await t.longPress(find.byKey(const ValueKey('tile-img_sunset')));
      await t.pumpAndSettle();
      await t.tap(find.text('Select several'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('tile-img_portrait')));
      await t.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      // Selecting does not show anything on the TV.
      expect(tv.count('image.select'), 0);
      await t.tap(find.byTooltip('Add to album'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('new-album-option')));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).last, 'Study');
      await t.pump();
      await t.tap(find.widgetWithText(FilledButton, 'Create'));
      await t.pumpAndSettle();
      expect(tv.calls.where((c) => c.$1 == 'album.add').single.$2, {
        'albumId': 'alb_1',
        'imageIds': ['img_sunset', 'img_portrait'],
      });
      expect(find.text('2 selected'), findsNothing);
    });

    testWidgets('Albums tab creates and lists albums', (t) async {
      final tv = _FakeTv();
      await _open(t, _controller(tv: tv, owner: false));
      await t.tap(find.text('Albums'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('new-album')));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).last, 'Hands');
      await t.pump();
      await t.tap(find.widgetWithText(FilledButton, 'Create'));
      await t.pumpAndSettle();
      expect(find.text('Hands'), findsOneWidget);
      expect(find.text('0 images'), findsOneWidget);
    });
  });

  group('Library full dialog', () {
    Future<void> openDialog(WidgetTester t, PhoneAppController c) async {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showLibraryFullDialog(context, c),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('go'));
      await t.pumpAndSettle();
    }

    testWidgets('owner gets "Remove oldest unused"; it runs cleanup', (
      t,
    ) async {
      final tv = _FakeTv();
      await openDialog(t, _controller(tv: tv, owner: true));
      expect(find.text('Library full'), findsOneWidget);
      expect(tv.count('library.cleanup'), 0); // never without the tap
      await t.tap(find.byKey(const ValueKey('remove-oldest')));
      await t.pumpAndSettle();
      expect(tv.count('library.cleanup'), 1);
      expect(find.text('Removed 1 image'), findsOneWidget);
    });

    testWidgets('a controller sees the message without the action', (t) async {
      final tv = _FakeTv();
      await openDialog(t, _controller(tv: tv, owner: false));
      expect(find.text('Library full'), findsOneWidget);
      expect(find.byKey(const ValueKey('remove-oldest')), findsNothing);
      expect(find.text('Remove oldest unused'), findsNothing);
    });
  });
}
