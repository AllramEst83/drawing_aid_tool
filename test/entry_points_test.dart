import 'dart:io';

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/main_phone.dart' as phone;
import 'package:drawing_aid_tool/main_tv.dart' as tv;
import 'package:drawing_aid_tool/phone/settings/phone_settings.dart';
import 'package:drawing_aid_tool/tv/db/hub_database.dart';
import 'package:drawing_aid_tool/tv/library/image_store.dart';
import 'package:drawing_aid_tool/tv/scene/scene_module.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_aid_tool/tv/server/hub_server.dart';
import 'package:drawing_aid_tool/tv/tv_store.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/portrait.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

PhoneSettingsController _seen() => PhoneSettingsController(
  const PhoneSettings(guideSeen: true, coachSeen: true),
);

HubClient _client() => HubClient(
  tokenStore: MemoryHubTokenStore(),
  clientName: 'Test',
  scanner: _NoScan(),
);

void main() {
  startInPortrait();
  testWidgets(
    'tv entry point: dark theme, Back opens the drawer, "Pair a phone" opens '
    'QR + PIN dialog',
    (tester) async {
      final db = HubDatabase.inMemory();
      final server = HubServer(db: db, store: MemoryTvStore(), name: 'Test TV');
      final images = ImageStore(db: db, dir: Directory.systemTemp);
      final scene = SceneModule(
        db: db,
        images: images,
        now: () => server.currentTime,
      );
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        tv.TvApp(
          server: server,
          scene: scene,
          images: images,
          decoder: (_) async => null,
          lanResolver: () async => '192.168.0.2',
        ),
      );
      expect(find.byType(SceneCanvas), findsOneWidget);
      expect(find.byKey(const ValueKey('welcome-card')), findsOneWidget);
      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.theme?.brightness, Brightness.dark);
      expect(find.text('Pair a phone'), findsNothing);

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.tap(find.text('Settings'));
      await tester.pump();
      expect(find.text('Pair a phone'), findsOneWidget);
      await tester.tap(find.text('Pair a phone'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('PIN:'), findsOneWidget);
      expect(server.pairingCredentials.value, isNotNull);

      // Close the dialog: credentials are dropped again.
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(server.pairingCredentials.value, isNull);
    },
  );

  testWidgets('phone entry point: pairing screen when nothing is paired', (
    tester,
  ) async {
    await tester.pumpWidget(
      phone.PhoneApp(client: _client(), scanner: _NoScan(), settings: _seen()),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Scan QR code on the TV'), findsOneWidget);
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.theme?.brightness, Brightness.dark);
  });

  group('phone main screen', () {
    Future<HubClient> pump(WidgetTester tester, HubClientState s) async {
      final client = _client();
      await client.tokenStore.savePairing(
        const SavedHubPairing(
          hubId: 'h',
          token: 't',
          lastHost: '',
          lastPort: 8771,
          hubName: 'Living room TV',
        ),
      );
      // Skip the boot reconnect: an empty host makes it fail fast offline.
      await tester.pumpWidget(
        phone.PhoneApp(client: client, scanner: _NoScan(), settings: _seen()),
      );
      await tester.pump();
      client.state.value = s;
      await tester.pump();
      return client;
    }

    testWidgets('shows TV name and state when connected', (tester) async {
      final client = await pump(
        tester,
        const HubClientState(
          phase: HubConnectionPhase.connected,
          hubName: 'Living room TV',
          knownPairing: true,
          device: DeviceInfo(
            id: 'd1',
            name: 'Me',
            role: DeviceRole.owner,
            online: true,
          ),
        ),
      );
      expect(find.text('Living room TV'), findsOneWidget);
      expect(find.text('Connected'), findsOneWidget);
      expect(find.byKey(const ValueKey('tab-image')), findsOneWidget);
      expect(find.text('TV not found'), findsNothing);
      await client.disconnect();
    });

    testWidgets('app closed banner', (tester) async {
      final client = await pump(
        tester,
        const HubClientState(
          phase: HubConnectionPhase.appNotOpen,
          hubName: 'Living room TV',
          knownPairing: true,
        ),
      );
      expect(
        find.text("Drawing Aid isn't open on the TV. Open it with the remote."),
        findsOneWidget,
      );
      await client.disconnect();
    });

    testWidgets('TV not found banner with actions', (tester) async {
      final client = await pump(
        tester,
        const HubClientState(
          phase: HubConnectionPhase.offline,
          hubName: 'Living room TV',
          knownPairing: true,
        ),
      );
      expect(find.text('TV not found'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text('Scan QR code'), findsOneWidget);
      await client.disconnect();
    });
  });
}
