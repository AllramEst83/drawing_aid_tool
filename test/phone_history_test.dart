import 'dart:async';

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/images/share_intake.dart';
import 'package:drawing_aid_tool/phone/images/uploader.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/phone/scenes/scenes_sheet.dart';
import 'package:drawing_aid_tool/phone/screens/main_screen.dart';
import 'package:drawing_aid_tool/phone/theme/phone_theme.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/portrait.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

class _NoShare extends ShareIntake {
  @override
  void listen() {}

  @override
  void stop() {}

  @override
  Future<List<UploadSource>> takePending() async => [];
}

/// A scripted TV answering the scene requests.
class _Tv {
  final calls = <Map<String, Object?>>[];
  List<Map<String, Object?>> scenes = [];
  String? saveError;

  Future<Map<String, dynamic>> call(
    String type,
    Map<String, Object?> args,
  ) async {
    calls.add({'t': type, ...args});
    switch (type) {
      case 'scene.undo':
        return {'label': 'View changed'};
      case 'scene.redo':
        return {'label': 'Image changed'};
      case 'scene.list':
        return {'scenes': scenes};
      case 'scene.save':
        if (saveError != null) {
          throw HubError(saveError!, 'nope');
        }
        final name = args['name'] as String;
        final i = scenes.indexWhere((s) => s['name'] == name);
        if (i >= 0 && args['overwrite'] != true) {
          throw const HubError(HubErrorCode.conflict, 'exists');
        }
        if (i < 0) {
          scenes.add({
            'id': 's${scenes.length}',
            'name': name,
            'imageId': 'img_1',
            'updatedAt': 1,
            'missing': false,
          });
        }
        return {'id': 'x'};
    }
    return {};
  }
}

PhoneAppController _controller(_Tv tv, {bool owner = true}) {
  final client = HubClient(
    tokenStore: MemoryHubTokenStore(),
    clientName: 'UI',
    scanner: _NoScan(),
  );
  client.state.value = HubClientState(
    phase: HubConnectionPhase.connected,
    hubName: 'TV',
    device: DeviceInfo(
      id: 'me',
      name: 'Me',
      role: owner ? DeviceRole.owner : DeviceRole.controller,
      online: true,
    ),
  );
  final c = PhoneAppController(client: client, sendRequest: tv.call);
  c.scene = const Scene(imageId: 'img_1', rev: 1);
  addTearDown(() async {
    c.dispose();
    await client.dispose();
  });
  return c;
}

Map<String, dynamic> _event(String kind, Map<String, Object?> data) => {
  't': 'event',
  'module': 'scene',
  'kind': kind,
  'data': data,
};

bool _enabled(WidgetTester t, String key) =>
    t
        .widget<InkWell>(
          find.descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(InkWell),
          ),
        )
        .onTap !=
    null;

void main() {
  startInPortrait();
  group('top bar undo and redo', () {
    Future<void> pumpMain(WidgetTester t, PhoneAppController c) async {
      await t.pumpWidget(
        MaterialApp(
          theme: PhoneTheme.dark(),
          home: MainScreen(controller: c, shareIntake: _NoShare()),
        ),
      );
      await t.pump();
    }

    testWidgets('enabled from the history counts, calling the requests', (
      t,
    ) async {
      final tv = _Tv();
      final c = _controller(tv);
      await pumpMain(t, c);
      expect(_enabled(t, 'undo'), isFalse);
      expect(_enabled(t, 'redo'), isFalse);

      c.debugHandleEvent(
        _event('view.changed', {
          'v': const ViewState(scale: 2).toJson(),
          'by': 'me',
          'rev': 2,
          'history': {'undo': 1, 'redo': 0},
        }),
      );
      await t.pump();
      expect(_enabled(t, 'undo'), isTrue);
      expect(_enabled(t, 'redo'), isFalse);

      await t.tap(find.byKey(const ValueKey('undo')));
      await t.pump();
      expect(tv.calls.last['t'], 'scene.undo');
      await t.pump();
      expect(find.text('Undid: View changed'), findsOneWidget);

      c.debugHandleEvent(
        _event('scene.restored', {
          'scene': const Scene(imageId: 'img_1', rev: 3).toJson(),
          'by': 'me',
          'rev': 3,
          'history': {'undo': 0, 'redo': 1},
        }),
      );
      await t.pump();
      expect(_enabled(t, 'undo'), isFalse);
      expect(_enabled(t, 'redo'), isTrue);
      expect(c.view.value, ViewState.fit);
      await t.tap(find.byKey(const ValueKey('redo')));
      await t.pump();
      await t.pump();
      expect(tv.calls.last['t'], 'scene.redo');
      expect(find.text('Redid: Image changed'), findsOneWidget);
    });

    testWidgets('another phone undoing updates the scene and view', (t) async {
      final c = _controller(_Tv());
      await pumpMain(t, c);
      c.debugHandleEvent(
        _event('scene.restored', {
          'scene': const Scene(
            imageId: 'img_1',
            view: ViewState(scale: 3),
            rev: 5,
          ).toJson(),
          'by': 'other',
          'history': {'undo': 2, 'redo': 1},
        }),
      );
      await t.pump();
      expect(c.scene.rev, 5);
      expect(c.view.value.scale, 3);
      expect(_enabled(t, 'undo'), isTrue);
      expect(_enabled(t, 'redo'), isTrue);
    });
  });

  group('saved scenes sheet', () {
    Future<void> pumpSheet(WidgetTester t, PhoneAppController c) async {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScenesSheet(controller: c, onLoaded: () {}),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    testWidgets('saves under a name and lists it', (t) async {
      final tv = _Tv();
      final c = _controller(tv);
      await pumpSheet(t, c);
      expect(find.text('No saved scenes yet'), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('scene-name')), ' Sunset ');
      await t.pump();
      await t.tap(find.byKey(const ValueKey('scene-save')));
      await t.pumpAndSettle();
      expect(
        tv.calls.any((m) => m['t'] == 'scene.save' && m['name'] == 'Sunset'),
        isTrue,
      );
      expect(find.text('Sunset'), findsOneWidget);
    });

    testWidgets('overwrite asks to confirm', (t) async {
      final tv = _Tv();
      tv.scenes = [
        {
          'id': 's0',
          'name': 'Pose',
          'imageId': 'img_1',
          'updatedAt': 1,
          'missing': false,
        },
      ];
      final c = _controller(tv);
      await pumpSheet(t, c);
      await t.enterText(find.byKey(const ValueKey('scene-name')), 'Pose');
      await t.pump();
      await t.tap(find.byKey(const ValueKey('scene-save')));
      await t.pumpAndSettle();
      expect(find.text('Replace "Pose"?'), findsOneWidget);
      expect(tv.calls.where((m) => m['t'] == 'scene.save'), isEmpty);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(tv.calls.where((m) => m['t'] == 'scene.save'), isEmpty);

      await t.tap(find.byKey(const ValueKey('scene-save')));
      await t.pumpAndSettle();
      await t.tap(find.text('Replace'));
      await t.pumpAndSettle();
      final save = tv.calls.singleWhere((m) => m['t'] == 'scene.save');
      expect(save['overwrite'], true);
    });

    testWidgets('tap loads a scene and closes; a missing image is disabled', (
      t,
    ) async {
      final tv = _Tv();
      tv.scenes = [
        {
          'id': 's0',
          'name': 'Ok',
          'imageId': 'i',
          'updatedAt': 2,
          'missing': false,
        },
        {
          'id': 's1',
          'name': 'Gone',
          'imageId': 'j',
          'updatedAt': 1,
          'missing': true,
        },
      ];
      var closed = false;
      final c = _controller(tv);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScenesSheet(controller: c, onLoaded: () => closed = true),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Gone'));
      await t.pumpAndSettle();
      expect(tv.calls.where((m) => m['t'] == 'scene.load'), isEmpty);
      await t.tap(find.text('Ok'));
      await t.pumpAndSettle();
      expect(tv.calls.last, {'t': 'scene.load', 'id': 's0'});
      expect(closed, isTrue);
    });

    testWidgets('delete is for the owner and asks to confirm', (t) async {
      final tv = _Tv();
      tv.scenes = [
        {
          'id': 's0',
          'name': 'Ok',
          'imageId': 'i',
          'updatedAt': 2,
          'missing': false,
        },
      ];
      final owner = _controller(tv);
      await pumpSheet(t, owner);
      await t.tap(find.byKey(const ValueKey('scene-delete-s0')));
      await t.pumpAndSettle();
      expect(find.text('Delete "Ok"?'), findsOneWidget);
      await t.tap(find.text('Delete'));
      await t.pumpAndSettle();
      expect(tv.calls.where((m) => m['t'] == 'scene.delete').single, {
        't': 'scene.delete',
        'id': 's0',
      });

      final controller = _controller(tv, owner: false);
      await pumpSheet(t, controller);
      expect(find.byKey(const ValueKey('scene-delete-s0')), findsNothing);
    });

    testWidgets('saved and deleted events from another phone update the list', (
      t,
    ) async {
      final tv = _Tv();
      final c = _controller(tv);
      await pumpSheet(t, c);
      expect(find.text('No saved scenes yet'), findsOneWidget);
      tv.scenes = [
        {
          'id': 's0',
          'name': 'Theirs',
          'imageId': 'i',
          'updatedAt': 1,
          'missing': false,
        },
      ];
      c.debugHandleEvent(_event('scene.saved', {'id': 's0', 'name': 'Theirs'}));
      await t.pumpAndSettle();
      expect(find.text('Theirs'), findsOneWidget);
      tv.scenes = [];
      c.debugHandleEvent(_event('scene.deleted', {'id': 's0'}));
      await t.pumpAndSettle();
      expect(find.text('Theirs'), findsNothing);
    });

    testWidgets('conflict with a stale list asks to replace and retries', (
      t,
    ) async {
      final tv = _Tv();
      final c = _controller(tv);
      await pumpSheet(t, c);
      // Another phone saved "Pose" after our list loaded.
      tv.scenes = [
        {
          'id': 's0',
          'name': 'Pose',
          'imageId': 'i',
          'updatedAt': 1,
          'missing': false,
        },
      ];
      await t.enterText(find.byKey(const ValueKey('scene-name')), 'Pose');
      await t.pump();
      await t.tap(find.byKey(const ValueKey('scene-save')));
      await t.pumpAndSettle();
      expect(find.text('Replace "Pose"?'), findsOneWidget);
      await t.tap(find.text('Replace'));
      await t.pumpAndSettle();
      final saves = tv.calls.where((m) => m['t'] == 'scene.save').toList();
      expect(saves.length, 2);
      expect(saves.last['overwrite'], true);
    });

    testWidgets('save is disabled with no image', (t) async {
      final c = _controller(_Tv());
      c.scene = const Scene();
      await pumpSheet(t, c);
      await t.enterText(find.byKey(const ValueKey('scene-name')), 'X');
      await t.pump();
      expect(
        t
            .widget<FilledButton>(find.byKey(const ValueKey('scene-save')))
            .onPressed,
        isNull,
      );
    });
  });
}
