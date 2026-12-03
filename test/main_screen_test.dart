import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/images/share_intake.dart';
import 'package:drawing_aid_tool/phone/images/uploader.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/phone/tools/register_tools.dart';
import 'package:drawing_aid_tool/phone/screens/main_screen.dart';
import 'package:drawing_aid_tool/phone/theme/phone_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

import 'support/portrait.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

class _FakeShare extends ShareIntake {
  _FakeShare(this.pending);
  List<UploadSource> pending;

  @override
  void listen() {}

  @override
  void stop() {}

  @override
  Future<List<UploadSource>> takePending() async {
    final out = pending;
    pending = [];
    return out;
  }
}

class _FakePicker extends ImagePicker {
  int multi = 0;
  int single = 0;

  @override
  Future<List<XFile>> pickMultiImage({
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    int? limit,
    bool requestFullMetadata = true,
  }) async {
    multi++;
    expect(maxWidth, isNull);
    expect(maxHeight, isNull);
    expect(imageQuality, isNull);
    return [];
  }

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async {
    single++;
    expect(maxWidth, isNull);
    expect(imageQuality, isNull);
    return null;
  }
}

class _ReleaseSpy extends UploadSource {
  _ReleaseSpy(this.name);

  @override
  final String name;
  bool released = false;

  @override
  Future<Uint8List> read() async => Uint8List(0);

  @override
  Future<void> release() async => released = true;
}

void main() {
  startInPortrait();
  // The widget binding blocks real HTTP and WebSocket traffic by default.
  setUpAll(() => HttpOverrides.global = null);

  group('MainScreen', () {
    /// A controller whose client is marked connected (no network involved).
    PhoneAppController connected(WidgetTester t) {
      final client = HubClient(
        tokenStore: MemoryHubTokenStore(),
        clientName: 'UI',
        scanner: _NoScan(),
      );
      client.state.value = const HubClientState(
        phase: HubConnectionPhase.connected,
        hubName: 'Living room TV',
      );
      final controller = PhoneAppController(client: client);
      addTearDown(() async {
        controller.dispose();
        await client.dispose();
      });
      return controller;
    }

    testWidgets('Send uploads, Cancel does not and releases the copy', (
      t,
    ) async {
      final controller = connected(t);
      final first = _ReleaseSpy('one.jpg');
      final share = _FakeShare([first]);
      await t.pumpWidget(
        MaterialApp(
          home: MainScreen(
            controller: controller,
            registry: buildToolRegistry(picker: _FakePicker()),
            shareIntake: share,
          ),
        ),
      );
      await t.pump();
      await t.pump();
      expect(find.textContaining('Send 1 image to'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(controller.uploader.items, isEmpty);
      expect(first.released, isTrue);

      share.pending = [_ReleaseSpy('two.jpg'), _ReleaseSpy('three.jpg')];
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(
        MaterialApp(
          home: MainScreen(
            controller: controller,
            registry: buildToolRegistry(picker: _FakePicker()),
            shareIntake: share,
          ),
        ),
      );
      await t.pump();
      await t.pump();
      expect(find.textContaining('Send 2 images to'), findsOneWidget);
      await t.tap(find.text('Send'));
      await t.pump();
      expect(controller.uploader.items.length, 2);
    });

    testWidgets('gallery and camera buttons are disabled while offline', (
      t,
    ) async {
      final client = HubClient(
        tokenStore: MemoryHubTokenStore(),
        clientName: 'UI',
        scanner: _NoScan(),
      );
      final controller = PhoneAppController(client: client);
      addTearDown(() async {
        controller.dispose();
        await client.dispose();
      });
      await t.pumpWidget(
        MaterialApp(
          home: MainScreen(
            controller: controller,
            registry: buildToolRegistry(picker: _FakePicker()),
            shareIntake: _FakeShare([]),
          ),
        ),
      );
      await t.pump();
      await t.tap(find.byKey(const ValueKey('tab-image')));
      await t.pumpAndSettle();
      final gallery = t.widget<ButtonStyleButton>(
        find.byKey(const ValueKey('add-gallery')),
      );
      final camera = t.widget<ButtonStyleButton>(
        find.byKey(const ValueKey('add-camera')),
      );
      expect(gallery.onPressed, isNull);
      expect(camera.onPressed, isNull);
    });

    testWidgets('shows the scene preview; Fit is disabled while offline', (
      t,
    ) async {
      final client = HubClient(
        tokenStore: MemoryHubTokenStore(),
        clientName: 'UI',
        scanner: _NoScan(),
      );
      final controller = PhoneAppController(client: client);
      addTearDown(() async {
        controller.dispose();
        await client.dispose();
      });
      await t.pumpWidget(
        MaterialApp(
          home: MainScreen(
            controller: controller,
            registry: buildToolRegistry(picker: _FakePicker()),
            shareIntake: _FakeShare([]),
          ),
        ),
      );
      await t.pump();
      expect(find.byKey(const ValueKey('scene-preview')), findsOneWidget);
      expect(
        t
            .widget<LabeledIconButton>(find.byKey(const ValueKey('fit')))
            .onPressed,
        isNull,
      );
    });

    testWidgets('buttons are enabled when connected and ask for the original', (
      t,
    ) async {
      final controller = connected(t);
      final picker = _FakePicker();
      await t.pumpWidget(
        MaterialApp(
          home: MainScreen(
            controller: controller,
            registry: buildToolRegistry(picker: picker),
            shareIntake: _FakeShare([]),
          ),
        ),
      );
      await t.pump();
      await t.tap(find.byKey(const ValueKey('tab-image')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('add-gallery')));
      await t.tap(find.byKey(const ValueKey('add-camera')));
      await t.pump();
      expect(picker.multi, 1);
      expect(picker.single, 1);
    });
  });
}
