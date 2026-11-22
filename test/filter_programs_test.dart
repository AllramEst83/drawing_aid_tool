import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/tools/tool_panel_registry.dart';
import 'package:drawing_aid_tool/phone/tools/values_panel.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

void main() {
  setUp(FilterPrograms.resetForTest);
  tearDown(FilterPrograms.resetForTest);

  test('the package shaders are bundled into the app', () async {
    final programs = await FilterPrograms.load();
    expect(programs, isNotNull);
  });

  test('a failed load is not remembered', () async {
    var calls = 0;
    FilterPrograms.loadOverride = () async {
      calls++;
      return null;
    };
    expect(await FilterPrograms.load(), isNull);
    expect(await FilterPrograms.load(), isNull);
    expect(calls, 2, reason: 'the second call tried again');
    FilterPrograms.loadOverride = null;
    expect(await FilterPrograms.load(), isNotNull);
    // A good result is kept.
    var again = 0;
    FilterPrograms.loadOverride = () async {
      again++;
      return null;
    };
    expect(await FilterPrograms.load(), isNotNull);
    expect(again, 0);
  });

  testWidgets('the Values panel says when Notan and Outline cannot run', (
    t,
  ) async {
    final client = HubClient(
      tokenStore: MemoryHubTokenStore(),
      clientName: 'UI',
      scanner: _NoScan(),
    );
    final c = PhoneAppController(client: client);
    addTearDown(() async {
      c.dispose();
      await client.dispose();
    });
    Widget panel() => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: ValuesPanel(
            tools: ToolPanelContext(controller: c, online: true, close: () {}),
          ),
        ),
      ),
    );
    await t.pumpWidget(panel());
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pump();
    expect(find.byKey(const ValueKey('values-no-shaders')), findsNothing);

    FilterPrograms.resetForTest();
    FilterPrograms.loadOverride = () async => null;
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(panel());
    await t.pump();
    await t.pump();
    expect(
      find.text('Notan and Outline are not available on this device'),
      findsOneWidget,
    );
  });
}
