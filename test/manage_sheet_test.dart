import 'dart:async';

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/library/manage_sheet.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

Map<String, Object?> _img(
  String id,
  String name,
  int bytes, {
  bool onScreen = false,
  int scenes = 0,
}) => {
  'id': id,
  'name': name,
  'w': 4096,
  'h': 3072,
  'favourite': false,
  'bytes': bytes,
  'onScreen': onScreen,
  'scenes': scenes,
};

void main() {
  late List<Map<String, Object?>> requests;
  late PhoneAppController c;
  late List<Map<String, Object?>> items;
  Object? failDelete;

  setUp(() {
    requests = [];
    failDelete = null;
    items = [
      _img('a', 'Alpha', 4000000, onScreen: true),
      _img('b', 'Bravo', 12000000, scenes: 2),
      _img('c', 'Charlie', 800000, scenes: 1),
    ];
    final client = HubClient(
      tokenStore: MemoryHubTokenStore(),
      clientName: 'UI',
      scanner: _NoScan(),
    );
    c = PhoneAppController(
      client: client,
      sendFrame: (type, fields) {},
      sendRequest: (type, args) async {
        requests.add({'t': type, ...args});
        switch (type) {
          case 'library.list':
            final sorted = [...items];
            if (args['sort'] == 'size') {
              sorted.sort(
                (x, y) => (y['bytes']! as int).compareTo(x['bytes']! as int),
              );
            }
            return {'items': sorted};
          case 'library.stats':
            return {
              'count': items.length,
              'bytes': 16800000,
              'maxCount': 500,
              'maxBytes': 3000000000,
            };
          case 'library.delete':
            if (failDelete != null) throw failDelete!;
            final ids = (args['ids']! as List).cast<String>();
            items.removeWhere((i) => ids.contains(i['id']));
            return {'deleted': ids};
        }
        return {};
      },
    );
    addTearDown(() async {
      c.dispose();
      await client.dispose();
    });
  });

  Future<void> pump(WidgetTester t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ManageSheet(controller: c)),
      ),
    );
    await t.pump();
    await t.pump();
  }

  testWidgets('shows usage, and size, resolution and scene use per image', (
    t,
  ) async {
    await pump(t);
    expect(find.text('16.8 MB of 3.0 GB · 3 of 500 images'), findsOneWidget);
    expect(find.text('4096×3072 · 4.0 MB'), findsOneWidget);
    expect(find.text('4096×3072 · 12.0 MB'), findsOneWidget);
    expect(find.byKey(const ValueKey('badge-on-screen')), findsOneWidget);
    expect(find.text('In 2 scenes'), findsOneWidget);
    expect(find.text('In 1 scene'), findsOneWidget);
    expect(
      t
          .widget<FilledButton>(find.byKey(const ValueKey('manage-delete')))
          .onPressed,
      isNull,
    );
  });

  testWidgets('selection shows the space it frees; select all and clear', (
    t,
  ) async {
    await pump(t);
    await t.tap(find.byKey(const ValueKey('manage-row-a')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('manage-row-b')));
    await t.pump();
    expect(find.text('Delete 2 (frees 16.0 MB)'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('manage-select-all')));
    await t.pump();
    expect(find.text('Delete 3 (frees 16.8 MB)'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('manage-select-all')));
    await t.pump();
    expect(find.text('Select images to delete'), findsOneWidget);
  });

  testWidgets('delete asks once, warns about scenes and the screen, then '
      'sends one request', (t) async {
    await pump(t);
    await t.tap(find.byKey(const ValueKey('manage-row-a')));
    await t.tap(find.byKey(const ValueKey('manage-row-b')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('manage-delete')));
    await t.pumpAndSettle();
    expect(find.text('Delete 2 images? Frees 16.0 MB.'), findsOneWidget);
    expect(find.textContaining('1 is used in a saved scene'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('manage-confirm-onscreen')),
      findsOneWidget,
    );
    // Cancel changes nothing.
    await t.tap(find.byKey(const ValueKey('manage-confirm-cancel')));
    await t.pumpAndSettle();
    expect(requests.where((r) => r['t'] == 'library.delete'), isEmpty);
    // Confirm.
    await t.tap(find.byKey(const ValueKey('manage-delete')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('manage-confirm-delete')));
    await t.pumpAndSettle();
    final del = requests.where((r) => r['t'] == 'library.delete').single;
    expect(del['ids'], ['a', 'b']);
    expect(find.text('Deleted 2 images'), findsOneWidget);
    // The list reloaded without them.
    expect(find.byKey(const ValueKey('manage-row-a')), findsNothing);
    expect(find.byKey(const ValueKey('manage-row-c')), findsOneWidget);
  });

  testWidgets('a failed delete says so and keeps the list', (t) async {
    await pump(t);
    failDelete = const HubError(HubErrorCode.forbidden);
    await t.tap(find.byKey(const ValueKey('manage-row-c')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('manage-delete')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('manage-confirm-delete')));
    await t.pumpAndSettle();
    expect(find.text('Only the owner can delete images'), findsOneWidget);
    expect(find.byKey(const ValueKey('manage-row-c')), findsOneWidget);
  });

  testWidgets('sorting by size asks the TV and reorders', (t) async {
    await pump(t);
    await t.tap(find.text('Size'));
    await t.pumpAndSettle();
    expect(
      requests.where((r) => r['t'] == 'library.list').last['sort'],
      'size',
    );
    final b = t.getTopLeft(find.byKey(const ValueKey('manage-row-b'))).dy;
    final a = t.getTopLeft(find.byKey(const ValueKey('manage-row-a'))).dy;
    expect(b, lessThan(a)); // 12 MB before 4 MB
  });

  testWidgets('an empty library says so', (t) async {
    items.clear();
    await pump(t);
    expect(find.byKey(const ValueKey('manage-empty')), findsOneWidget);
  });

  test('formatBytes reads like a person would', () {
    expect(formatBytes(900), '900 B');
    expect(formatBytes(48000), '48 KB');
    expect(formatBytes(48200000), '48.2 MB');
    expect(formatBytes(2100000000), '2.1 GB');
  });
}
