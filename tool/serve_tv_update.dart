// Serves the Drawing Aid TV APK over LAN for one-step OTA self-updates.
//
// 1. Bump `version:` (the number after `+` is the versionCode) in pubspec.yaml
//    for every release, otherwise the TV sees no newer version.
// 2. Build:  flutter build apk --release --target-platform android-arm -t lib/main_tv.dart
// 3. Serve:  dart run tool/serve_tv_update.dart [apk-path] [port] [--tv=<tv-ip>]
// On the TV: drawer -> Check for updates -> enter the printed address.
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drawing_aid_tool/tv/update/update_manifest.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as io;

const defaultApk = 'build/app/outputs/flutter-apk/app-release.apk';
const defaultPort = 8099;
const apkRoute = 'drawing-aid-tv.apk';

/// Serves `update.json` and the APK. The manifest is rebuilt per request but
/// cached by the APK's modified time and length (plus the pubspec text), so
/// rebuilding the APK while the tool runs never serves a stale checksum.
Handler buildHandler({
  required File apk,
  required String Function() readPubspec,
}) {
  ({int ms, int len, String pubspec})? key;
  UpdateManifest? cached;

  Future<UpdateManifest> manifest() async {
    final stat = apk.statSync();
    final pubspec = readPubspec();
    final k = (
      ms: stat.modified.millisecondsSinceEpoch,
      len: stat.size,
      pubspec: pubspec,
    );
    if (cached == null || key != k) {
      cached = await buildManifest(pubspec: pubspec, apk: apk);
      key = k;
    }
    return cached!;
  }

  return (Request request) async {
    if (request.method != 'GET' && request.method != 'HEAD') {
      return Response(405);
    }
    switch (request.url.path) {
      case 'update.json':
        if (!apk.existsSync()) return Response.notFound('APK not found');
        try {
          return Response.ok(
            (await manifest()).encode(),
            headers: {'content-type': 'application/json'},
          );
        } on StateError catch (e) {
          return Response.internalServerError(body: e.message);
        }
      case apkRoute:
        if (!apk.existsSync()) return Response.notFound('APK not found');
        return Response.ok(
          request.method == 'HEAD' ? null : apk.openRead(),
          headers: {
            'content-type': 'application/vnd.android.package-archive',
            'content-length': '${apk.lengthSync()}',
          },
        );
      default:
        return Response.notFound('Not found');
    }
  };
}

Future<UpdateManifest> buildManifest({
  required String pubspec,
  required File apk,
}) async {
  final version = parsePubspecVersion(pubspec);
  if (version == null) throw StateError('No version in pubspec.yaml');
  if (!RegExp(
    r'^version:\s*[^\s+#]+\+\d+',
    multiLine: true,
  ).hasMatch(pubspec)) {
    throw StateError(
      'pubspec.yaml version has no +build number (e.g. 0.1.0+2): '
      'the TV compares the build number, so every release needs one.',
    );
  }
  final digest = await sha256.bind(apk.openRead()).first;
  return UpdateManifest(
    versionCode: version.code,
    versionName: version.name,
    apk: apkRoute,
    sha256: digest.toString(),
  );
}

Future<List<String>> lanAddresses() async {
  final found = <String>[];
  for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
    for (final a in i.addresses) {
      final s = a.address;
      if (s.startsWith('192.168.') ||
          s.startsWith('10.') ||
          RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(s)) {
        found.add(s);
      }
    }
  }
  return found;
}

String? addressOnTvNetwork(List<String> hosts, String tvHost) {
  final prefix = tvHost.substring(0, tvHost.lastIndexOf('.') + 1);
  for (final h in hosts) {
    if (h.startsWith(prefix)) return h;
  }
  return null;
}

Future<String?> findTvHost(List<String> flags) async {
  for (final f in flags) {
    if (f.startsWith('--tv=')) return f.substring(5);
  }
  try {
    final out = await Process.run('adb', ['devices']);
    final m = RegExp(
      r'^(\d+\.\d+\.\d+\.\d+):\d+\s+device\b',
      multiLine: true,
    ).firstMatch('${out.stdout}');
    return m?.group(1);
  } catch (_) {
    return null;
  }
}

Future<void> main(List<String> allArgs) async {
  final flags = allArgs.where((a) => a.startsWith('--')).toList();
  final args = allArgs.where((a) => !a.startsWith('--')).toList();
  final apk = File(args.isNotEmpty ? args[0] : defaultApk);
  final port = args.length > 1 ? int.tryParse(args[1]) : defaultPort;
  if (port == null || port < 1 || port > 65535) {
    stderr.writeln('Invalid port "${args[1]}": use a number from 1 to 65535.');
    exit(64);
  }
  if (!apk.existsSync()) {
    stderr.writeln('No APK at ${apk.path}. Build it first:');
    stderr.writeln(
      '  flutter build apk -t lib/main_tv.dart --target-platform android-arm',
    );
    exit(1);
  }
  final mb = apk.lengthSync() / (1024 * 1024);
  if (mb > 35) {
    stdout.writeln(
      'WARNING: APK is ${mb.toStringAsFixed(1)} MB. Use --target-platform android-arm for the Sony TV.',
    );
  }
  final pubspec = File('pubspec.yaml');
  if (!pubspec.existsSync()) {
    stderr.writeln('Run this from the project root (no pubspec.yaml here).');
    exit(1);
  }
  final UpdateManifest manifest;
  try {
    manifest = await buildManifest(
      pubspec: pubspec.readAsStringSync(),
      apk: apk,
    );
  } on StateError catch (e) {
    stderr.writeln(e.message);
    exit(1);
  }
  var hosts = await lanAddresses();
  if (hosts.length > 1) {
    final tv = await findTvHost(flags);
    final mine = tv == null ? null : addressOnTvNetwork(hosts, tv);
    if (mine != null) hosts = [mine];
  }
  final bindTo = hosts.length == 1
      ? InternetAddress(hosts.single)
      : InternetAddress.anyIPv4;
  final HttpServer server;
  try {
    server = await io.serve(
      buildHandler(apk: apk, readPubspec: pubspec.readAsStringSync),
      bindTo,
      port,
    );
  } on SocketException catch (e) {
    stderr.writeln(
      'Could not listen on ${bindTo.address}:$port (${e.osError?.message ?? e.message}). '
      'Is another serve_tv_update running? Pick another port as the second argument.',
    );
    exit(1);
  }
  stdout.writeln(
    'Serving Drawing Aid TV ${manifest.versionName} (versionCode ${manifest.versionCode})',
  );
  for (final host in hosts.isEmpty ? ['localhost'] : hosts) {
    stdout.writeln('  http://$host:${server.port}/update.json');
  }
  stdout.writeln('Press Ctrl+C to stop.');
  ProcessSignal.sigint.watch().listen((_) async {
    await server.close(force: true);
    exit(0);
  });
}
