import 'package:flutter/services.dart';

import '../lan/advertiser.dart';
import 'scene/scene_module.dart';
import 'server/hub_server.dart';

/// Graceful shutdown behind "Exit app": saves the scene, stops the mDNS
/// advertiser and the server, closes the database, then asks the platform to
/// finish the Activity.
class AppShutdown {
  AppShutdown({
    required this.scene,
    required this.server,
    this.advertiser,
    Future<void> Function()? exit,
  }) : _exit = exit ?? _finishActivity;

  final SceneModule scene;
  final HubServer server;
  final TvAdvertiser? advertiser;
  final Future<void> Function() _exit;

  bool _running = false;

  /// Runs once; a second call while shutting down does nothing. If the exit
  /// hook itself fails, Exit works again.
  Future<void> run() async {
    if (_running) return;
    _running = true;
    // Every step is best effort: the Activity must always finish.
    try {
      await scene.flush();
    } catch (_) {}
    try {
      await advertiser?.stop();
    } catch (_) {}
    try {
      await server.stop();
    } catch (_) {}
    try {
      await server.db.close();
    } catch (_) {}
    try {
      await _exit();
    } catch (_) {
      _running = false;
    }
  }
}

Future<void> _finishActivity() => SystemNavigator.pop();
