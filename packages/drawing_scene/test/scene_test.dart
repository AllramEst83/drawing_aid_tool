import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const full = Scene(
    imageId: 'img_42',
    view: ViewState(
      scale: 2.5,
      cx: 0.3,
      cy: 0.7,
      rot: 45,
      flipH: true,
      flipV: false,
    ),
    crop: Crop(x: 0.1, y: 0.2, w: 0.5, h: 0.6),
    overlays: [
      OverlaySpec(
        id: 'ov1',
        kind: 'grid',
        params: {
          'cols': 4,
          'color': '#FFFFFF',
          'nested': {
            'a': [1, 2],
          },
        },
      ),
      OverlaySpec(id: 'ov3', kind: 'thirds', space: OverlaySpace.screen),
    ],
    filters: Filters(greyscale: true, posterize: 3, blur: 2.5, contrast: 1.5),
    timer: TimerState(mode: 'gesture', endsAt: 1234567, playlist: ['a', 'b']),
    background: Background(color: '#112233'),
    rev: 128,
  );

  test('round trip', () {
    final back = Scene.fromJson(full.toJson());
    expect(back, full);
    expect(back.hashCode, full.hashCode);
  });

  test('round trip from hand-written JSON', () {
    final json = <String, dynamic>{
      'imageId': 'img_42',
      'view': {'scale': 1, 'cx': 0.5, 'cy': 0.5, 'rot': 0},
      'overlays': [
        {
          'id': 'ov1',
          'kind': 'grid',
          'space': 'image',
          'params': {'cols': 4},
        },
      ],
    };
    final s = Scene.fromJson(json);
    expect(s.view.scale, 1.0);
    expect(Scene.fromJson(s.toJson()), s);
  });

  test('unknown keys are ignored', () {
    final json = full.toJson()
      ..['future'] = 1
      ..['view'] = {...full.view.toJson(), 'extra': 'x'};
    expect(Scene.fromJson(json), full);
  });

  test('missing optional keys use defaults', () {
    final s = Scene.fromJson({'imageId': 'i', 'rev': 3});
    expect(s.imageId, 'i');
    expect(s.rev, 3);
    expect(s.view, ViewState.fit);
    expect(s.crop, Crop.full);
    expect(s.overlays, isEmpty);
    expect(s.filters.isOff, isTrue);
    expect(s.timer.mode, 'off');
    expect(Scene.fromJson({}), const Scene());
  });

  test('bad types throw FormatException naming the field', () {
    expect(
      () => Scene.fromJson({
        'view': {'scale': 'big'},
      }),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('view.scale'),
        ),
      ),
    );
    expect(
      () => Scene.fromJson({'overlays': 'x'}),
      throwsA(isA<FormatException>()),
    );
    expect(() => Scene.fromJson('nope'), throwsA(isA<FormatException>()));
    expect(
      () => Scene.fromJson({
        'overlays': [
          {'id': 'a', 'kind': 'grid', 'space': 'bogus'},
        ],
      }),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('space'),
        ),
      ),
    );
    expect(() => Scene.fromJson({'rev': 1.5}), throwsA(isA<FormatException>()));
  });

  test('non-positive view scale is rejected', () {
    for (final bad in [0, -1]) {
      expect(
        () => Scene.fromJson({
          'view': {'scale': bad},
        }),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('view.scale'),
          ),
        ),
      );
    }
  });

  test('value equality and copyWith', () {
    expect(full.copyWith(), full);
    expect(full.copyWith(rev: 129), isNot(full));
    expect(full.copyWith(clearImage: true).imageId, isNull);
    expect(
      full.overlays.first.copyWith(params: {'cols': 5}),
      isNot(full.overlays.first),
    );
  });

  group('TimerState', () {
    const t = TimerState(
      mode: 'gesture',
      phase: 'break',
      startedAt: 1000,
      pausedAt: 4000,
      endsAt: 9000,
      elapsedMs: 250,
      poseSeconds: 30,
      breakSeconds: 10,
      shuffle: true,
      playlist: ['a', 'b', 'c'],
      order: [2, 0, 1],
      index: 1,
      remindEveryMin: 20,
      nextReminderAt: 99000,
    );

    test('round trip and old three-field JSON', () {
      expect(TimerState.fromJson(t.toJson()), t);
      final old = TimerState.fromJson({
        'mode': 'gesture',
        'endsAt': 5,
        'playlist': ['a'],
        'index': 0,
        'future': 1,
      });
      expect(old.mode, 'gesture');
      expect(old.phase, 'pose');
      expect(old.order, isEmpty);
      expect(old.currentImageId, 'a');
      expect(TimerState.fromJson({}), TimerState.off);
    });

    test('fromJson never throws and coerces nonsense', () {
      expect(TimerState.fromJson('junk'), TimerState.off);
      expect(TimerState.fromJson(null), TimerState.off);
      expect(TimerState.fromJson({'mode': 'warp'}).mode, 'off');
      expect(TimerState.fromJson({'mode': 7}).mode, 'off');
      final s = TimerState.fromJson({
        'mode': 'gesture',
        'phase': 'sideways',
        'playlist': ['a', 3, 'b'],
        'order': [1, 'x', 5, -1, 0],
        'index': 99,
        'poseSeconds': -4,
        'breakSeconds': 99999,
        'remindEveryMin': 5,
        'elapsedMs': -1,
        'endsAt': 'soon',
        'shuffle': 'yes',
      });
      expect(s.phase, 'pose');
      expect(s.playlist, ['a', 'b']);
      expect(s.order, [1, 0]);
      expect(s.index, 1);
      expect(s.poseSeconds, 0);
      expect(s.breakSeconds, 0);
      expect(s.remindEveryMin, 0);
      expect(s.elapsedMs, 0);
      expect(s.endsAt, isNull);
      expect(s.shuffle, isFalse);
      expect(TimerState.fromJson({'index': -3, 'mode': 'stopwatch'}).index, 0);
      // A reminder alone (mode off) survives a round trip.
      const rem = TimerState(remindEveryMin: 20, nextReminderAt: 5);
      expect(TimerState.fromJson(rem.toJson()), rem);
      // And a Scene with a junk timer still parses.
      expect(Scene.fromJson({'timer': 'junk'}).timer, TimerState.off);
    });

    test('current image follows the order', () {
      expect(t.currentImageId, 'a'); // order[1] == 0
      expect(t.copyWith(index: 0).currentImageId, 'c');
      expect(t.copyWith(index: 3).currentImageId, isNull);
      expect(t.copyWith(mode: 'stopwatch').currentImageId, isNull);
      expect(t.poseCount, 3);
    });

    test('remaining and elapsed freeze while paused', () {
      expect(t.remainingMs(5000), 5000); // endsAt - pausedAt
      expect(t.remainingMs(8000), 5000);
      final running = t.copyWith(clearPausedAt: true);
      expect(running.remainingMs(8000), 1000);
      expect(running.remainingMs(20000), 0);
      expect(running.elapsedAt(2000), 250 + 1000);
      expect(t.elapsedAt(20000), 250 + 3000);
      expect(TimerState.off.remainingMs(1), isNull);
    });

    test('validation helpers', () {
      expect(TimerState.validPoseSeconds(4), isFalse);
      expect(TimerState.validPoseSeconds(5), isTrue);
      expect(TimerState.validPoseSeconds(3600), isTrue);
      expect(TimerState.validPoseSeconds(3601), isFalse);
      expect(TimerState.validBreakSeconds(300), isTrue);
      expect(TimerState.validBreakSeconds(301), isFalse);
      expect(TimerState.validRemindMinutes(0), isTrue);
      expect(TimerState.validRemindMinutes(5), isFalse);
      expect(TimerState.validRemindMinutes(10), isTrue);
      expect(TimerState.validRemindMinutes(121), isFalse);
      expect(TimerState.validPlaylistSize(0), isFalse);
      expect(TimerState.validPlaylistSize(100), isTrue);
      expect(TimerState.validPlaylistSize(101), isFalse);
    });

    test('copyWith clears and equality', () {
      expect(t.copyWith(), t);
      expect(t.copyWith(clearEndsAt: true).endsAt, isNull);
      expect(t.copyWith(clearNextReminderAt: true).nextReminderAt, isNull);
      expect(t.copyWith(index: 2), isNot(t));
    });
  });
}
