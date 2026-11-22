import 'dart:convert';
import 'dart:typed_data';

import 'package:nsd/nsd.dart' as nsd;

import 'protocol.dart';

/// Announces the Drawing Aid TV server on the LAN via mDNS.
abstract class TvAdvertiser {
  Future<void> start({
    required String name,
    required String id,
    required int port,
  });
  Future<void> stop();
}

/// Registers `_drawaid._tcp` through Android's NsdManager (no multicast lock
/// needed on the TV). TXT records: `v`, `name`, `id`.
class NsdAdvertiser implements TvAdvertiser {
  nsd.Registration? _registration;

  @override
  Future<void> start({
    required String name,
    required String id,
    required int port,
  }) async {
    await stop();
    Uint8List txt(String v) => Uint8List.fromList(utf8.encode(v));
    _registration = await nsd.register(
      nsd.Service(
        name: name,
        type: kHubService,
        port: port,
        txt: {'v': txt('$kProtocolVersion'), 'name': txt(name), 'id': txt(id)},
      ),
    );
  }

  @override
  Future<void> stop() async {
    final r = _registration;
    _registration = null;
    if (r != null) {
      try {
        await nsd.unregister(r);
      } catch (_) {}
    }
  }
}

/// No-op advertiser for tests and non-mDNS environments.
class NoopAdvertiser implements TvAdvertiser {
  bool running = false;
  @override
  Future<void> start({
    required String name,
    required String id,
    required int port,
  }) async {
    running = true;
  }

  @override
  Future<void> stop() async {
    running = false;
  }
}
