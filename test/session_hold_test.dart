import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:flutter_test/flutter_test.dart';

import 'pairing_and_roles_test.dart' show until;
import 'support/fake_phone_harness.dart';

/// A phone that drops keeps its place on the TV for the session hold (2 min).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TestHubRig rig;
  setUp(() async => rig = await TestHubRig.start());
  tearDown(() => rig.dispose());

  Future<Map<String, dynamic>> tryPair(String name) async {
    final p = await rig.connectPhone();
    rig.server.openPairingSession();
    final parsed = PairQrData.tryParse(rig.server.currentQrUri('127.0.0.1')!)!;
    p.send(HubMsg.hello, {'v': 1, 'client': name, 'pairCode': parsed.pairCode});
    return p.waitFor((m) => m['t'] == HubMsg.err || m['t'] == HubMsg.paired);
  }

  test('a dropped phone keeps its place against a newcomer', () async {
    final phones = [
      for (var i = 0; i < 8; i++) await rig.onboardPhone('Phone $i'),
    ];
    await phones.first.close();
    await until(() => rig.server.readyClientCount == 7);
    expect(rig.server.heldSlots(), 1);

    // Seven ready plus one held: the eighth place is not free for a stranger.
    final refused = await tryPair('Stranger');
    expect(refused['t'], HubMsg.err);
    expect(refused['code'], HubErrorCode.conflict);
  });

  test('the dropped phone comes back to its own place', () async {
    final phones = [
      for (var i = 0; i < 8; i++) await rig.onboardPhone('Phone $i'),
    ];
    final away = phones.first;
    await away.close();
    await until(() => rig.server.readyClientCount == 7);

    final back = await rig.connectPhone();
    final ready = await back.helloWithToken(away.token!);
    expect(ready['t'], HubMsg.ready);
    expect(rig.server.readyClientCount, 8);
    expect(rig.server.heldSlots(), 0);
  });

  test('the hold ends after two minutes', () async {
    for (var i = 0; i < 8; i++) {
      await rig.onboardPhone('Phone $i');
    }
    final first = rig.phones.first;
    await first.close();
    await until(() => rig.server.readyClientCount == 7);

    rig.clock.advance(const Duration(minutes: 1, seconds: 59));
    expect(rig.server.heldSlots(), 1);
    rig.clock.advance(const Duration(seconds: 2));
    expect(rig.server.heldSlots(), 0);

    final accepted = await tryPair('Newcomer');
    expect(accepted['t'], HubMsg.paired);
  });
}
