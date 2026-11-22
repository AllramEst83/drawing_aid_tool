import 'dart:async';
import 'dart:typed_data';

import 'package:drawing_aid_tool/lan/hub_client.dart';
import 'package:drawing_aid_tool/lan/hub_scanner.dart';
import 'package:drawing_aid_tool/lan/protocol.dart';
import 'package:drawing_aid_tool/lan/token_store.dart';
import 'package:drawing_aid_tool/phone/phone_controller.dart';
import 'package:drawing_aid_tool/phone/screens/lock_screen.dart';
import 'package:drawing_aid_tool/phone/theme/phone_theme.dart';
import 'package:drawing_aid_tool/phone/tools/active_tool_chips.dart';
import 'package:drawing_aid_tool/phone/tools/timer_panel.dart';
import 'package:drawing_aid_tool/phone/tools/tool_panel_registry.dart';
import 'package:drawing_aid_tool/tv/server/hub_module.dart';
import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoScan extends HubScanner {
  @override
  Stream<HubEndpoint> scan() => const Stream.empty();
}

const _me = DeviceInfo(
  id: 'me',
  name: 'My phone',
  role: DeviceRole.owner,
  online: true,
);

/// 1x1 transparent PNG.
final _png = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

void main() {
  late List<Map<String, Object?>> requests;
  late List<Map<String, Object?>> frames;
  late int tvNow;
  late PhoneAppController c;
  var failing = false;

  final albums = [
    {'id': 'alb_1', 'name': 'Faces', 'count': 2},
  ];
  final images = [
    for (final n in ['a', 'b', 'c'])
      {'id': 'img_$n', 'name': n, 'w': 10, 'h': 10, 'favourite': false},
  ];

  setUp(() {
    requests = [];
    frames = [];
    tvNow = 1000000;
    failing = false;
    final client = HubClient(
      tokenStore: MemoryHubTokenStore(),
      clientName: 'UI',
      scanner: _NoScan(),
    );
    client.state.value = const HubClientState(
      phase: HubConnectionPhase.connected,
      hubId: 'h1',
      hubName: 'TV',
      knownPairing: true,
      device: _me,
    );
    c = PhoneAppController(
      client: client,
      tvNowMs: () => tvNow,
      sendFrame: (type, fields) => frames.add({'t': type, ...fields}),
      fetchThumb: (_) async => _png,
      sendRequest: (type, args) async {
        requests.add({'t': type, ...args});
        if (failing && type.startsWith('timer.')) {
          throw const HubError(HubErrorCode.invalid, 'nope');
        }
        switch (type) {
          case 'library.list':
            return {
              'items': args['view'] == 'album'
                  ? images.take(2).toList()
                  : images,
            };
          case 'library.albums':
            return {'albums': albums};
        }
        return {};
      },
    );
    addTearDown(() async {
      c.dispose();
      await client.dispose();
    });
  });

  void timerEvent(TimerState t, {int rev = 5}) => c.debugHandleEvent({
    't': 'event',
    'module': 'scene',
    'kind': 'timer.changed',
    'data': {'timer': t.toJson(), 'by': '__tv__', 'now': tvNow, 'rev': rev},
  });

  TimerState gesture({
    int endsAt = 1042000,
    int index = 1,
    String phase = 'pose',
    int? pausedAt,
    int remind = 0,
  }) => TimerState(
    mode: 'gesture',
    phase: phase,
    startedAt: 900000,
    endsAt: endsAt,
    pausedAt: pausedAt,
    poseSeconds: 60,
    breakSeconds: 10,
    playlist: const ['a', 'b', 'c'],
    order: const [0, 1, 2],
    index: index,
    remindEveryMin: remind,
  );

  Future<void> pumpPanel(WidgetTester t, {bool online = true}) async {
    t.view.physicalSize = const Size(800, 1800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: PhoneTheme.light(),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: c,
            builder: (context, _) => SingleChildScrollView(
              child: TimerPanel(
                tools: ToolPanelContext(
                  controller: c,
                  online: online,
                  close: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pump();
  }

  Future<void> tapKey(WidgetTester t, String key) async {
    final f = find.byKey(ValueKey(key));
    await t.ensureVisible(f);
    await t.tap(f);
    await t.pumpAndSettle();
  }

  String textOf(WidgetTester t, String key) =>
      t.widget<Text>(find.byKey(ValueKey(key))).data!;

  VoidCallback? onPressed(WidgetTester t, String key) =>
      t.widget<ButtonStyleButton>(find.byKey(ValueKey(key))).onPressed;

  group('idle panel', () {
    testWidgets('gesture session: Start needs images; recent, chips, shuffle, '
        'break', (t) async {
      await pumpPanel(t);
      expect(onPressed(t, 'timer-start-session'), isNull);
      expect(find.text('No images chosen yet'), findsOneWidget);

      await tapKey(t, 'timer-src-recent');
      expect(textOf(t, 'timer-source-summary'), '3 images: 3 recent images');
      expect(onPressed(t, 'timer-start-session'), isNotNull);

      await tapKey(t, 'pose-chip-30');
      await tapKey(t, 'timer-shuffle');
      await tapKey(t, 'break-chip-10');
      await tapKey(t, 'timer-start-session');
      expect(requests.last, {
        't': 'timer.start',
        'mode': 'gesture',
        'seconds': 30,
        'breakSeconds': 10,
        'shuffle': true,
        'playlist': ['img_a', 'img_b', 'img_c'],
      });
    });

    testWidgets('all pose and break chips exist', (t) async {
      await pumpPanel(t);
      for (final s in [30, 60, 120, 300, 600]) {
        expect(find.byKey(ValueKey('pose-chip-$s')), findsOneWidget);
      }
      for (final s in [0, 10, 30, 60]) {
        expect(find.byKey(ValueKey('break-chip-$s')), findsOneWidget);
      }
      expect(find.text('30 s'), findsWidgets);
      expect(find.text('10 min'), findsWidgets);
      expect(find.text('Off'), findsWidgets);
    });

    testWidgets('custom pose length accepts 5 to 3600 seconds only', (t) async {
      await pumpPanel(t);
      await tapKey(t, 'timer-src-recent');
      await tapKey(t, 'pose-chip-custom');
      await t.enterText(find.byKey(const ValueKey('pose-custom-field')), '4');
      await t.tap(find.byKey(const ValueKey('pose-custom-ok')));
      await t.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('pose-custom-field')),
        findsOneWidget,
        reason: 'too short: the dialog stays',
      );
      await t.enterText(find.byKey(const ValueKey('pose-custom-field')), '45');
      await t.tap(find.byKey(const ValueKey('pose-custom-ok')));
      await t.pumpAndSettle();
      expect(find.text('45 s'), findsOneWidget);
      await tapKey(t, 'timer-start-session');
      expect(requests.last['seconds'], 45);
      expect(requests.last['breakSeconds'], 0);
      expect(requests.last['shuffle'], false);
    });

    testWidgets('an album gives its images', (t) async {
      await pumpPanel(t);
      await tapKey(t, 'timer-src-album');
      await t.tap(find.byKey(const ValueKey('timer-album-alb_1')));
      await t.pumpAndSettle();
      expect(requests.last['view'], 'album');
      expect(requests.last['albumId'], 'alb_1');
      expect(textOf(t, 'timer-source-summary'), '2 images: Album "Faces"');
      await tapKey(t, 'timer-start-session');
      expect(requests.last['playlist'], ['img_a', 'img_b']);
    });

    testWidgets('the library sheet in selection mode returns the chosen ids '
        'in order', (t) async {
      await pumpPanel(t);
      await tapKey(t, 'timer-src-library');
      expect(find.text('Choose images'), findsOneWidget);
      expect(onPressed(t, 'library-pick-use'), isNull);
      await t.tap(find.byKey(const ValueKey('tile-img_c')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('tile-img_a')));
      await t.pump();
      expect(find.text('2 selected'), findsOneWidget);
      // Nothing was sent to the TV by choosing.
      expect(requests.where((r) => r['t'] == 'image.select'), isEmpty);
      await t.tap(find.byKey(const ValueKey('library-pick-use')));
      await t.pumpAndSettle();
      expect(textOf(t, 'timer-source-summary'), '2 images: 2 selected');
      await tapKey(t, 'timer-start-session');
      expect(requests.last['playlist'], ['img_c', 'img_a']);
    });

    testWidgets('select all in the picker', (t) async {
      await pumpPanel(t);
      await tapKey(t, 'timer-src-library');
      await t.tap(find.byKey(const ValueKey('library-select-all')));
      await t.pump();
      expect(find.text('3 selected'), findsOneWidget);
    });

    testWidgets('stopwatch: Start sends timer.start', (t) async {
      await pumpPanel(t);
      await t.tap(find.text('Stopwatch'));
      await t.pumpAndSettle();
      await tapKey(t, 'timer-start-stopwatch');
      expect(requests.last, {'t': 'timer.start', 'mode': 'stopwatch'});
    });

    testWidgets('offline: nothing can start', (t) async {
      await pumpPanel(t, online: false);
      expect(onPressed(t, 'timer-start-session'), isNull);
      expect(
        t
            .widget<OutlinedButton>(
              find.byKey(const ValueKey('timer-src-recent')),
            )
            .onPressed,
        isNull,
      );
    });

    testWidgets('a refused start says so', (t) async {
      await pumpPanel(t);
      await tapKey(t, 'timer-src-recent');
      failing = true;
      await tapKey(t, 'timer-start-session');
      expect(
        find.text("Couldn't start the session. Try again."),
        findsOneWidget,
      );
    });
  });

  group('running session', () {
    testWidgets('shows pose, countdown from the absolute time, and the '
        'controls', (t) async {
      timerEvent(gesture());
      await pumpPanel(t);
      expect(textOf(t, 'timer-pose-label'), 'Pose 2 of 3');
      expect(textOf(t, 'timer-remaining'), '0:42');
      expect(find.byKey(const ValueKey('timer-modes')), findsNothing);

      tvNow += 2000;
      await t.pump(const Duration(seconds: 2));
      expect(textOf(t, 'timer-remaining'), '0:40');
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('pause and resume follow the TV state; skip and stop '
        '(confirm)', (t) async {
      timerEvent(gesture());
      await pumpPanel(t);
      await tapKey(t, 'timer-toggle-pause');
      expect(requests.last['t'], 'timer.pause');
      // The TV answers with the paused state: frozen display.
      timerEvent(gesture(pausedAt: tvNow), rev: 6);
      await t.pumpAndSettle();
      expect(find.text('Resume'), findsOneWidget);
      expect(find.byKey(const ValueKey('timer-paused-label')), findsOneWidget);
      expect(textOf(t, 'timer-remaining'), '0:42');
      tvNow += 30000;
      await t.pump(const Duration(seconds: 3));
      expect(textOf(t, 'timer-remaining'), '0:42');
      await tapKey(t, 'timer-toggle-pause');
      expect(requests.last['t'], 'timer.resume');

      await tapKey(t, 'timer-skip');
      expect(requests.last['t'], 'timer.skip');

      requests.clear();
      await tapKey(t, 'timer-stop');
      expect(find.text('Stop the timer?'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('timer-stop-cancel')));
      await t.pumpAndSettle();
      expect(requests, isEmpty);
      await tapKey(t, 'timer-stop');
      await t.tap(find.byKey(const ValueKey('timer-stop-confirm')));
      await t.pumpAndSettle();
      expect(requests.single['t'], 'timer.stop');
    });

    testWidgets('break and completion are named', (t) async {
      timerEvent(gesture(phase: 'break', endsAt: 1010000));
      await pumpPanel(t);
      expect(textOf(t, 'timer-pose-label'), 'Break, next: pose 2 of 3');
      expect(textOf(t, 'timer-remaining'), '0:10');
      timerEvent(gesture(phase: 'done', endsAt: 1006000), rev: 6);
      await t.pump();
      expect(textOf(t, 'timer-pose-label'), 'Session complete');
    });

    testWidgets('stopwatch: elapsed time, Pause, Reset without a dialog', (
      t,
    ) async {
      timerEvent(const TimerState(mode: 'stopwatch', startedAt: 940000));
      await pumpPanel(t);
      expect(textOf(t, 'timer-remaining'), '1:00');
      tvNow += 5000;
      await t.pump(const Duration(seconds: 5));
      expect(textOf(t, 'timer-remaining'), '1:05');
      expect(find.byKey(const ValueKey('timer-skip')), findsNothing);
      await tapKey(t, 'timer-reset');
      expect(requests.last['t'], 'timer.stop');
      expect(find.text('Stop the timer?'), findsNothing);
    });
  });

  group('eye-rest reminder', () {
    testWidgets('switch on sends the chosen interval, off sends 0', (t) async {
      await pumpPanel(t);
      await tapKey(t, 'reminder-chip-30');
      expect(requests.where((r) => r['t'] == 'timer.reminder'), isEmpty);
      await tapKey(t, 'timer-reminder-switch');
      expect(requests.last, {'t': 'timer.reminder', 'minutes': 30});
      timerEvent(const TimerState(remindEveryMin: 30));
      await t.pumpAndSettle();
      expect(find.textContaining('Every 30 min'), findsOneWidget);
      await tapKey(t, 'reminder-chip-10');
      expect(requests.last, {'t': 'timer.reminder', 'minutes': 10});
      await tapKey(t, 'timer-reminder-switch');
      expect(requests.last, {'t': 'timer.reminder', 'minutes': 0});
    });
  });

  group('chips', () {
    Future<void> pumpChips(WidgetTester t) => t.pumpWidget(
      MaterialApp(
        theme: PhoneTheme.light(),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: Listenable.merge([c, c.timerTick]),
            builder: (context, _) => ActiveToolChips(chips: timerChips(c)),
          ),
        ),
      ),
    );

    testWidgets('no chip without a timer or after completion', (t) async {
      await pumpChips(t);
      expect(find.byKey(const ValueKey('chip-timer')), findsNothing);
      timerEvent(gesture(phase: 'done'));
      await t.pump();
      expect(find.byKey(const ValueKey('chip-timer')), findsNothing);
    });

    testWidgets('"Timer 0:42" counts down; x stops after a confirm', (t) async {
      timerEvent(gesture());
      await pumpChips(t);
      expect(find.text('Timer 0:42'), findsOneWidget);
      tvNow += 2000;
      await t.pump(const Duration(seconds: 2));
      expect(find.text('Timer 0:40'), findsOneWidget);

      await t.tap(find.byKey(const ValueKey('chip-timer')));
      await t.pumpAndSettle();
      expect(find.text('Stop the timer?'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('timer-stop-cancel')));
      await t.pumpAndSettle();
      expect(requests.where((r) => r['t'] == 'timer.stop'), isEmpty);

      await t.tap(find.byKey(const ValueKey('chip-timer')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('timer-stop-confirm')));
      await t.pumpAndSettle();
      expect(requests.last['t'], 'timer.stop');
    });

    testWidgets('a stale confirm does not stop a newer session', (t) async {
      timerEvent(gesture());
      await pumpChips(t);
      await t.tap(find.byKey(const ValueKey('chip-timer')));
      await t.pumpAndSettle();
      expect(find.text('Stop the timer?'), findsOneWidget);
      // Meanwhile another phone started a new session.
      timerEvent(
        gesture().copyWith(startedAt: 1000000, endsAt: 1090000),
        rev: 6,
      );
      await t.pump();
      await t.tap(find.byKey(const ValueKey('timer-stop-confirm')));
      await t.pumpAndSettle();
      expect(requests.where((r) => r['t'] == 'timer.stop'), isEmpty);
      expect(c.timer.mode, 'gesture');
    });

    testWidgets('a stopwatch chip counts up and shows paused', (t) async {
      timerEvent(const TimerState(mode: 'stopwatch', startedAt: 990000));
      await pumpChips(t);
      expect(find.text('Timer 0:10'), findsOneWidget);
      timerEvent(
        const TimerState(
          mode: 'stopwatch',
          startedAt: 990000,
          pausedAt: 995000,
        ),
        rev: 6,
      );
      await t.pump();
      expect(find.text('Timer 0:05 paused'), findsOneWidget);
    });
  });

  group('lock mode', () {
    Future<void> pumpLock(WidgetTester t, {bool online = true}) => t.pumpWidget(
      MaterialApp(
        theme: PhoneTheme.light(),
        // No wrapper: the lock screen has to follow the controller itself.
        home: LockScreen(controller: c, online: online, onUnlock: () {}),
      ),
    );

    testWidgets('follows a pause made on another phone', (t) async {
      timerEvent(gesture());
      await pumpLock(t);
      expect(find.text('Pause timer'), findsOneWidget);
      timerEvent(gesture(pausedAt: tvNow), rev: 6);
      await t.pump();
      expect(find.text('Resume timer'), findsOneWidget);
      timerEvent(gesture(), rev: 7);
      await t.pump();
      expect(find.text('Pause timer'), findsOneWidget);
      timerEvent(TimerState.off, rev: 8);
      await t.pump();
      expect(onPressed(t, 'lock-pause'), isNull);
    });

    testWidgets('disabled with no timer', (t) async {
      await pumpLock(t);
      expect(onPressed(t, 'lock-pause'), isNull);
      expect(find.text('Pause timer'), findsOneWidget);
    });

    testWidgets('pauses and resumes the TV timer', (t) async {
      timerEvent(gesture());
      await pumpLock(t);
      expect(onPressed(t, 'lock-pause'), isNotNull);
      await t.tap(find.byKey(const ValueKey('lock-pause')));
      await t.pump();
      expect(requests.last['t'], 'timer.pause');
      timerEvent(gesture(pausedAt: tvNow), rev: 6);
      await t.pump();
      expect(find.text('Resume timer'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('lock-pause')));
      await t.pump();
      expect(requests.last['t'], 'timer.resume');
    });

    testWidgets('disabled offline and during "Session complete"', (t) async {
      timerEvent(gesture());
      await pumpLock(t, online: false);
      expect(onPressed(t, 'lock-pause'), isNull);
      await pumpLock(t);
      timerEvent(gesture(phase: 'done'), rev: 6);
      await t.pump();
      expect(onPressed(t, 'lock-pause'), isNull);
    });
  });

  test('a malformed timer.changed asks for a resync; old events are '
      'ignored', () {
    timerEvent(gesture(), rev: 8);
    expect(frames, isEmpty);
    c.debugHandleEvent({
      't': 'event',
      'module': 'scene',
      'kind': 'timer.changed',
      'data': {'timer': 'junk', 'rev': 9},
    });
    expect(frames.single['t'], 'sync');
    expect(c.timer.index, 1);
    timerEvent(gesture(index: 2), rev: 7); // older than what we show
    expect(c.timer.index, 1);
    timerEvent(gesture(index: 2), rev: 9);
    expect(c.timer.index, 2);
  });

  testWidgets('custom pose dialog explains a bad value', (t) async {
    await pumpPanel(t);
    await tapKey(t, 'pose-chip-custom');
    await t.enterText(find.byKey(const ValueKey('pose-custom-field')), '');
    await t.tap(find.byKey(const ValueKey('pose-custom-ok')));
    await t.pump();
    expect(find.text('Enter 5 to 3600 seconds'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('pose-custom-field')), '4000');
    await t.pump();
    expect(find.text('Enter 5 to 3600 seconds'), findsNothing);
    await t.tap(find.byKey(const ValueKey('pose-custom-ok')));
    await t.pump();
    expect(find.text('Enter 5 to 3600 seconds'), findsOneWidget);
  });

  test('timer.changed and the snapshot both reach the controller', () {
    expect(c.timer.isOff, isTrue);
    timerEvent(gesture());
    expect(c.timer.mode, 'gesture');
    expect(c.scene.rev, 5);
    c.debugHandleSnapshot({
      'modules': {
        'scene': {
          'scene': Scene(timer: gesture(index: 2)).toJson(),
          'history': {'undo': 0, 'redo': 0},
        },
      },
    });
    expect(c.timer.index, 2);
    // A malformed timer leaves the state alone.
    c.debugHandleEvent({
      't': 'event',
      'module': 'scene',
      'kind': 'timer.changed',
      'data': {'timer': 'junk', 'rev': 9},
    });
    expect(c.timer.index, 2);
  });
}
