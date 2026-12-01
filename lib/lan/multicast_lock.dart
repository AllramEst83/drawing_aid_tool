import 'package:flutter/services.dart';

/// Acquires Android's `WifiManager.MulticastLock` so mDNS discovery receives
/// multicast packets on Android phones.
///
/// The native lock is shared, so calls are reference counted here: the
/// platform is called only on 0 to 1 and 1 to 0.
class MulticastLock {
  static const _channel = MethodChannel('drawing_aid_tool/multicast');
  static int _holders = 0;

  static Future<void> acquire() async {
    if (_holders++ > 0) return;
    await _invoke('acquire');
  }

  static Future<void> release() async {
    if (_holders == 0) return;
    if (--_holders > 0) return;
    await _invoke('release');
  }

  static Future<void> _invoke(String method) async {
    try {
      await _channel.invokeMethod<void>(method);
    } on MissingPluginException {
      // Non-Android / unit tests.
    } on PlatformException {
      // Ignore if unavailable.
    }
  }
}
