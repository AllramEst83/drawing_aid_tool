import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../lan/advertiser.dart';
import '../library/image_store.dart';
import '../scene/scene_module.dart';
import '../server/hub_server.dart';
import 'tv_settings.dart';

/// Puts the loaded settings in force before the server starts: TV name,
/// the pairing switch, the library caps and live-frame profiling.
void applyInitialSettings({
  required TvSettings settings,
  required HubServer server,
  required ImageStore images,
  SceneModule? scene,
}) {
  server.name = settings.tvName;
  server.allowPairing = settings.allowPairing;
  images.limits
    ..maxCount = settings.maxImages
    ..maxBytes = settings.maxBytes;
  scene?.trackLiveStats = settings.profilingOverlay;
}

/// Reacts to settings changes: [applyInitialSettings] again, plus the mDNS
/// re-announce when the name changed (one at a time, the old registration is
/// replaced). Returns a function that stops listening.
VoidCallback bindSettings({
  required TvSettingsController settings,
  required HubServer server,
  required ImageStore images,
  SceneModule? scene,
  TvAdvertiser? advertiser,
}) {
  var announcedName = settings.value.tvName;
  Future<void> pending = Future.value();

  void announce() {
    final ad = advertiser;
    if (ad == null || server.port == 0) return;
    pending = pending.then((_) async {
      final name = settings.value.tvName;
      if (name == announcedName) return;
      try {
        await ad.stop();
        await ad.start(name: name, id: server.hubId, port: server.port);
        announcedName = name;
      } catch (_) {
        // Phones can still pair through the QR code without mDNS.
      }
    });
  }

  void apply() {
    applyInitialSettings(
      settings: settings.value,
      server: server,
      images: images,
      scene: scene,
    );
    if (settings.value.tvName != announcedName) announce();
  }

  settings.addListener(apply);
  return () => settings.removeListener(apply);
}
