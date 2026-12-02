import 'dart:convert';
import 'dart:io';

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'pairing_and_roles_test.dart' show EmptyScanner, until;

/// A TV that says ready, and answers pings only when [answerPings] is set.
class _Tv {
  _Tv(this.server);
  final HttpServer server;
  bool answerPings = true;
  final List<WebSocket> sockets = [];
  int hellos = 0;
  int pings = 0;

  static Future<_Tv> start() async {
    final tv = _Tv(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    tv.server.forEach((req) async {
      final ws = await WebSocketTransformer.upgrade(req);
      tv.sockets.add(ws);
      ws.listen((raw) {
        final msg = jsonDecode(raw as String) as Map<String, dynamic>;
        if (msg['t'] == HubMsg.hello) {
          tv.hellos++;
          ws.add(
            encodeFrame(HubMsg.ready, {
              'v': 1,
              'id': 'fake',
              'name': 'Fake TV',
              'now': 0,
              'device': {'id': 'd', 'name': 'x', 'role': 'owner'},
            }),
          );
          ws.add(
            encodeFrame(HubMsg.snapshot, {'rev': 0, 'now': 0, 'modules': {}}),
          );
        } else if (msg['t'] == HubMsg.ping) {
          tv.pings++;
          if (tv.answerPings) {
            ws.add(encodeFrame(HubMsg.pong, {'ts': msg['ts'], 'now': 0}));
          }
        }
      });
    });
    return tv;
  }

  HubEndpoint get endpoint => HubEndpoint(
    host: '127.0.0.1',
    port: server.port,
    name: 'Fake TV',
    id: 'fake',
  );

  Future<void> close() async {
    for (final s in sockets) {
      s.close();
    }
    await server.close(force: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Tv tv;
  late HubClient client;

  Future<void> connect({
    Duration pingInterval = const Duration(milliseconds: 40),
    Duration deadAfter = const Duration(milliseconds: 250),
    Duration resumeGrace = const Duration(milliseconds: 200),
  }) async {
    tv = await _Tv.start();
    client = HubClient(
      tokenStore: MemoryHubTokenStore(),
      clientName: 'Phone',
      scanner: EmptyScanner(),
      pingInterval: pingInterval,
      deadAfter: deadAfter,
      resumeGrace: resumeGrace,
      directTimeout: const Duration(milliseconds: 800),
      mdnsTimeout: const Duration(milliseconds: 100),
      reconnectBackoff: const [Duration(milliseconds: 50)],
    );
    await client.tokenStore.savePairing(
      SavedHubPairing(
        hubId: 'fake',
        token: 't',
        lastHost: '127.0.0.1',
        lastPort: tv.server.port,
        hubName: 'Fake TV',
      ),
    );
    await client.connectEndpoint(tv.endpoint);
    expect(client.state.value.phase, HubConnectionPhase.connected);
    addTearDown(() async {
      await client.dispose();
      await tv.close();
    });
  }

  test(
    'silence while in the background is not counted as a dead link',
    () async {
      await connect();
      tv.answerPings = false; // A frozen phone hears nothing either way.
      client.appPaused();
      final phases = <HubConnectionPhase>[];
      client.state.addListener(() => phases.add(client.state.value.phase));
      // Far longer than deadAfter: the heartbeat must not judge.
      await Future<void>.delayed(const Duration(milliseconds: 900));
      expect(client.state.value.phase, HubConnectionPhase.connected);
      expect(phases, isEmpty);
      expect(client.inBackground, isTrue);
    },
  );

  test('back to the front with the link alive: nothing changes', () async {
    await connect();
    client.appPaused();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final before = tv.pings;
    final phases = <HubConnectionPhase>[];
    client.state.addListener(() => phases.add(client.state.value.phase));
    client.appResumed();
    // It pings at once, the TV answers, and the grace passes quietly.
    await until(() => tv.pings > before);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(client.state.value.phase, HubConnectionPhase.connected);
    expect(phases, isEmpty);
    expect(
      client.lastAway,
      greaterThanOrEqualTo(const Duration(milliseconds: 400)),
    );
  });

  test('back to the front with a dead link: reconnects at once', () async {
    await connect();
    client.appPaused();
    tv.answerPings = false;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final hellosBefore = tv.hellos;
    final phases = <HubConnectionPhase>[];
    client.state.addListener(() => phases.add(client.state.value.phase));
    client.appResumed();
    // The probe gets resumeGrace to answer; silence means reconnect.
    await until(() => phases.contains(HubConnectionPhase.reconnecting));
    tv.answerPings = true;
    await until(() => client.state.value.phase == HubConnectionPhase.connected);
    expect(tv.hellos, greaterThan(hellosBefore));
  });

  test('away longer than the session window is reported', () async {
    var now = DateTime(2026, 12, 2, 9);
    tv = await _Tv.start();
    client = HubClient(
      tokenStore: MemoryHubTokenStore(),
      clientName: 'Phone',
      scanner: EmptyScanner(),
      now: () => now,
    );
    addTearDown(() async {
      await client.dispose();
      await tv.close();
    });
    await client.connectEndpoint(tv.endpoint);
    client.appPaused();
    now = now.add(const Duration(minutes: 3));
    client.appResumed();
    expect(client.lastAway, greaterThan(HubClient.sessionWindow));
  });

  test(
    'returning while offline retries without waiting for the backoff',
    () async {
      await connect();
      // Drop the connection from the TV side and let the client notice.
      for (final s in tv.sockets) {
        await s.close();
      }
      await until(
        () => client.state.value.phase != HubConnectionPhase.connected,
      );
      client.appPaused();
      client.appResumed();
      await until(
        () => client.state.value.phase == HubConnectionPhase.connected,
      );
    },
  );
}
