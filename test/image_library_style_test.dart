import 'dart:async';
import 'dart:convert';

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/library/library_sheet.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/phone/theme/phone_theme.dart';
import 'package:drawing_aid_tool/phone/tools/image_panel.dart';
import 'package:drawing_aid_tool/phone/tools/tool_panel_registry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);

void main() {
  PhoneAppController make(WidgetTester t) {
    final client = HubClient(
      tokenStore: MemoryHubTokenStore(),
      clientName: 'UI',
      scanner: _NoScan(),
    );
    client.state.value = const HubClientState(
      phase: HubConnectionPhase.connected,
      hubName: 'Living room TV',
      device: DeviceInfo.tv,
    );
    final c = PhoneAppController(
      client: client,
      fetchThumb: (_) async => _png,
      sendRequest: (type, args) async {
        switch (type) {
          case 'library.list':
            return {
              'items': [
                {
                  'id': 'a',
                  'name': 'a.jpg',
                  'w': 4,
                  'h': 3,
                  'onScreen': true,
                  'favourite': true,
                },
                {'id': 'b', 'name': 'b.jpg', 'w': 4, 'h': 3},
              ],
            };
          case 'library.albums':
            return {
              'albums': [
                {'id': 'x', 'name': 'Hands', 'count': 24},
                {'id': 'y', 'name': 'Portraits', 'count': 1},
              ],
            };
        }
        return const {};
      },
    );
    addTearDown(() async {
      c.dispose();
      await client.dispose();
    });
    return c;
  }

  Future<void> pumpSheet(WidgetTester t, PhoneAppController c) async {
    t.view.physicalSize = const Size(412, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: PhoneTheme.dark(),
        home: Scaffold(body: LibrarySheet(controller: c)),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('the picture on the TV is ringed and labelled; favourites '
      'carry an amber star', (t) async {
    await pumpSheet(t, make(t));
    expect(find.byKey(const ValueKey('on-tv-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('on-tv-b')), findsNothing);
    expect(find.text('On TV'), findsOneWidget);
    final star = t.widget<Icon>(find.byIcon(Icons.star));
    expect(star.color, DarkroomColors.dark.warn);
  });

  testWidgets('albums are two columns with a dashed New album tile', (t) async {
    await pumpSheet(t, make(t));
    await t.tap(find.text('Albums'));
    await t.pumpAndSettle();
    final hands = t.getRect(find.byKey(const ValueKey('album-x')));
    final portraits = t.getRect(find.byKey(const ValueKey('album-y')));
    expect(portraits.left, greaterThan(hands.right - 1));
    expect(hands.top, portraits.top);
    expect(find.text('24 images'), findsOneWidget);
    expect(find.text('1 image'), findsOneWidget);
    final fresh = find.byKey(const ValueKey('new-album'));
    expect(fresh, findsOneWidget);
    expect(
      find.descendant(of: fresh, matching: find.byType(CustomPaint)),
      findsWidgets,
    );
    // It follows the albums in the grid, not a floating button.
    expect(find.byType(FloatingActionButton), findsNothing);
  });

  testWidgets('item menu: 56 dp rows, Delete last behind a rule in coral', (
    t,
  ) async {
    final c = make(t);
    await pumpSheet(t, c);
    await t.longPress(find.byKey(const ValueKey('tile-b')));
    await t.pumpAndSettle();
    final del = find.widgetWithText(ListTile, 'Delete');
    expect(del, findsOneWidget);
    expect(t.getSize(del).height, greaterThanOrEqualTo(56));
    final text = t.widget<Text>(
      find.descendant(of: del, matching: find.text('Delete')),
    );
    expect(text.style?.color, PhoneTheme.dark().colorScheme.error);
    final divider = t.getRect(find.byType(Divider).last);
    expect(divider.bottom, lessThanOrEqualTo(t.getRect(del).top + 1));
  });

  testWidgets('Image tab: Library, Add images and Camera are equal', (t) async {
    final c = make(t);
    t.view.physicalSize = const Size(412, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: PhoneTheme.dark(),
        home: Scaffold(
          body: ImagePanel(
            picker: ImagePicker(),
            tools: ToolPanelContext(controller: c, online: true, close: () {}),
          ),
        ),
      ),
    );
    final sizes = [
      for (final k in ['open-library', 'add-gallery', 'add-camera'])
        t.getSize(find.byKey(ValueKey(k))),
    ];
    expect(sizes[0].width, closeTo(sizes[1].width, 0.5));
    expect(sizes[1].width, closeTo(sizes[2].width, 0.5));
    expect(sizes[0].height, greaterThanOrEqualTo(kTapTarget));
  });
}
