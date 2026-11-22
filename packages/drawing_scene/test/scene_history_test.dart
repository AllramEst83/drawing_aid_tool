import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter_test/flutter_test.dart';

SceneSnapshot snap(double scale, {String? image}) => SceneSnapshot(
  imageId: image,
  view: ViewState(scale: scale),
);

void main() {
  test('snapshot ignores rev and timer, compares by value, round-trips', () {
    final a = Scene(
      imageId: 'x',
      rev: 3,
      timer: const TimerState(mode: 'stopwatch'),
    );
    final b = a.copyWith(rev: 9, timer: TimerState.off);
    expect(SceneSnapshot.of(a), SceneSnapshot.of(b));
    expect(SceneSnapshot.of(a).hashCode, SceneSnapshot.of(b).hashCode);
    expect(
      SceneSnapshot.of(a),
      isNot(SceneSnapshot.of(a.copyWith(imageId: 'y'))),
    );
    final s = SceneSnapshot.fromJson(SceneSnapshot.of(a).toJson());
    expect(s, SceneSnapshot.of(a));
    final applied = s.applyTo(a, rev: 7);
    expect(applied.rev, 7);
    expect(applied.timer, a.timer);
  });

  test('push, undo, redo, and a new change clears redo', () {
    final h = SceneHistory();
    h.push(snap(1), 'one');
    h.push(snap(2), 'two');
    expect((h.undoCount, h.redoCount), (2, 0));
    final u = h.undo(snap(3))!;
    expect(u.snapshot, snap(2));
    expect(u.label, 'two');
    expect((h.undoCount, h.redoCount), (1, 1));
    final r = h.redo(snap(2))!;
    expect(r.snapshot, snap(3));
    expect(r.label, 'two');
    expect((h.undoCount, h.redoCount), (2, 0));
    h.undo(snap(3));
    h.push(snap(9), 'new');
    expect(h.redoCount, 0);
    expect(h.redo(snap(1)), isNull);
  });

  test('depth drops the oldest', () {
    final h = SceneHistory(depth: 50);
    for (var i = 0; i < 60; i++) {
      h.push(snap(i + 1.0), 'c$i');
    }
    expect(h.undoCount, 50);
    SceneSnapshot? last;
    var n = 0;
    var cur = snap(100);
    while (true) {
      final s = h.undo(cur);
      if (s == null) break;
      last = s.snapshot;
      cur = s.snapshot;
      n++;
    }
    expect(n, 50);
    expect(last, snap(11));
  });

  test('purge removes entries of an image from both stacks', () {
    final h = SceneHistory();
    h.push(snap(1, image: 'a'), 'x');
    h.push(snap(2, image: 'b'), 'x');
    h.push(snap(3, image: 'a'), 'x');
    h.undo(snap(4, image: 'b'));
    expect(h.purgeImage('a'), isTrue);
    expect((h.undoCount, h.redoCount), (1, 1));
    expect(h.purgeImage('zzz'), isFalse);
  });
}
