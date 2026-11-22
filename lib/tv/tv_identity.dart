import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';

/// Picks the LAN IPv4 address reachable by phones on the same Wi-Fi,
/// prioritizing RFC1918 private ranges.
String? pickLanAddress(Iterable<String> addresses) {
  bool isPrivate(String a) {
    if (a.startsWith('10.') || a.startsWith('192.168.')) return true;
    final m = RegExp(r'^172\.(\d+)\.').firstMatch(a);
    final second = m == null ? null : int.tryParse(m.group(1)!);
    return second != null && second >= 16 && second <= 31;
  }

  final list = addresses.toList();
  for (final a in list) {
    if (isPrivate(a)) return a;
  }
  return list.isEmpty ? null : list.first;
}

/// Returns the TV's current IPv4 LAN address, or `null` when offline.
Future<String?> currentLanAddress() async {
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    return pickLanAddress(
      interfaces.expand((i) => i.addresses).map((a) => a.address),
    );
  } catch (_) {
    return null;
  }
}

/// Returns the Android device model name, falling back to `'Drawing Aid TV'`.
Future<String> deviceModelName() async {
  try {
    final info = await DeviceInfoPlugin().androidInfo;
    final model = info.model.trim();
    return model.isEmpty ? 'Drawing Aid TV' : model;
  } catch (_) {
    return 'Drawing Aid TV';
  }
}
