import 'dart:async';
import 'dart:convert';

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/library/manage_sheet.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/phone/theme/phone_theme.dart';
import 'package:drawing_aid_tool/phone/tools/frame_panel.dart';
import 'package:drawing_aid_tool/phone/tools/tool_panel_registry.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);

void main() {
  PhoneAppController make(WidgetTester t, {required int bytes}) {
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
                for (var i = 1; i <= 3; i++)
                  {
                    'id': 'i$i',
                    'name': 'pic$i.jpg',
                    'w': 400,
                    'h': 300,
                    'bytes': 1000000,
                  },
              ],
            };
          case 'library.stats':
            return {
              'count': 3,
              'bytes': bytes,
              'maxCount': 500,
              'maxBytes': 1000,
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

  Future<void> pumpManage(WidgetTester t, PhoneAppController c) async {
    t.view.physicalSize = const Size(412, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: PhoneTheme.dark(),
        home: ManageSheet(controller: c),
      ),
    );
    await t.pumpAndSettle();
  }

  group('Manage storage', () {
    testWidgets('summary card shows the used figure and an accent bar', (
      t,
    ) async {
      await pumpManage(t, make(t, bytes: 400));
      expect(find.byKey(const ValueKey('manage-used')), findsOneWidget);
      final bar = t.widget<LinearProgressIndicator>(
        find.byKey(const ValueKey('manage-bar')),
      );
      expect(bar.color, kFocus);
      expect(find.byKey(const ValueKey('manage-almost-full')), findsNothing);
    });

    testWidgets('the bar turns amber at 80% and coral at 95% with a note', (
      t,
    ) async {
      await pumpManage(t, make(t, bytes: 850));
      var bar = t.widget<LinearProgressIndicator>(
        find.byKey(const ValueKey('manage-bar')),
      );
      expect(bar.color, DarkroomColors.dark.warn);
      await t.pumpWidget(const SizedBox());
      await pumpManage(t, make(t, bytes: 980));
      bar = t.widget<LinearProgressIndicator>(
        find.byKey(const ValueKey('manage-bar')),
      );
      expect(bar.color, PhoneTheme.dark().colorScheme.error);
      expect(find.byKey(const ValueKey('manage-almost-full')), findsOneWidget);
    });

    testWidgets('delete confirm names the count, worded cancel, red fill only '
        'on the confirm', (t) async {
      await pumpManage(t, make(t, bytes: 400));
      await t.tap(find.byKey(const ValueKey('manage-select-all')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('manage-delete')));
      await t.pumpAndSettle();
      expect(find.text('Keep them'), findsOneWidget);
      final confirm = t.widget<FilledButton>(
        find.byKey(const ValueKey('manage-confirm-delete')),
      );
      expect(
        confirm.style?.backgroundColor?.resolve({}),
        DarkroomColors.dark.dangerFill,
      );
      expect(find.text('Delete 3 images'), findsOneWidget);
    });
  });

  testWidgets('Frame panel groups its controls and shows the zoom figure', (
    t,
  ) async {
    final c = make(t, bytes: 0);
    c.view.value = const ViewState(scale: 1.25);
    t.view.physicalSize = const Size(412, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: PhoneTheme.dark(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: FramePanel(
              tools: ToolPanelContext(
                controller: c,
                online: true,
                close: () {},
              ),
            ),
          ),
        ),
      ),
    );
    for (final h in ['FIT ON THE TV', 'TURN', 'ZOOM', 'CROP', 'BACKGROUND']) {
      expect(find.text(h), findsOneWidget, reason: h);
    }
    expect(find.text('125%'), findsOneWidget);
    c.view.value = const ViewState(scale: 2);
    await t.pump();
    expect(find.text('200%'), findsOneWidget);
  });
}
