import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'uploader.dart';

/// Images other apps share to Drawing Aid (Android `ACTION_SEND` /
/// `ACTION_SEND_MULTIPLE`). `MainActivity` copies each shared URI into the
/// app cache and hands the file paths over a method channel.
class ShareIntake {
  ShareIntake({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('drawing_aid_tool/share');

  final MethodChannel _channel;

  /// Called when a share arrives while the app is already running.
  void Function()? onShared;

  void listen() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'shared') onShared?.call();
      return null;
    });
  }

  void stop() => _channel.setMethodCallHandler(null);

  /// Takes (and clears) the images shared so far.
  Future<List<UploadSource>> takePending() async {
    try {
      final raw = await _channel.invokeMethod<List<Object?>>('takePending');
      return [
        for (final p in raw ?? const <Object?>[])
          if (p is String) FileUploadSource(File(p), deleteWhenDone: true),
      ];
    } on MissingPluginException {
      return const [];
    } on PlatformException {
      return const [];
    }
  }
}
