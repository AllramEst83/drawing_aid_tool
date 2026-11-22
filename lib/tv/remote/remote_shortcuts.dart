import 'dart:async';

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show KeyEventResult;

import '../scene/scene_module.dart';
import '../server/hub_module.dart';
import '../server/hub_server.dart';

/// A short confirmation shown on the TV. [serial] makes a repeated text a
/// new label.
class ShortcutLabel {
  const ShortcutLabel(this.text, this.serial);
  final String text;
  final int serial;
}

/// The viewer's remote actions.
enum RemoteAction { next, previous, grid, greyscale, ok, okHold, drawer }

/// One row of the key map: the controller dispatches from it and the drawer's
/// "Remote shortcuts" panel lists it, so the two cannot drift.
class RemoteShortcut {
  const RemoteShortcut(this.action, this.keys, this.text, {this.label});
  final RemoteAction action;
  final List<LogicalKeyboardKey> keys;
  final String text;

  /// Shown instead of the key names when set.
  final String? label;

  String get keyText => label ?? keys.map((k) => k.keyLabel).join(' / ');

  /// Rows the controller reacts to (the others only describe).
  bool get active =>
      action != RemoteAction.okHold && action != RemoteAction.drawer;
}

final List<RemoteShortcut> kRemoteShortcuts = [
  RemoteShortcut(RemoteAction.next, [
    LogicalKeyboardKey.arrowRight,
  ], 'Next image. In a gesture session: skip to the next pose.'),
  RemoteShortcut(RemoteAction.previous, [
    LogicalKeyboardKey.arrowLeft,
  ], 'Previous image. In a gesture session: "No previous pose".'),
  RemoteShortcut(RemoteAction.grid, [
    LogicalKeyboardKey.arrowUp,
  ], 'Grid on or off (shows hidden guides again).'),
  RemoteShortcut(RemoteAction.greyscale, [
    LogicalKeyboardKey.arrowDown,
  ], 'Greyscale on or off.'),
  RemoteShortcut(
    RemoteAction.ok,
    [
      LogicalKeyboardKey.select,
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.numpadEnter,
    ],
    'Pause or resume a running timer. With no timer, or a finished one, '
    'hide or show all guides.',
  ),
  RemoteShortcut(
    RemoteAction.okHold,
    [LogicalKeyboardKey.select, LogicalKeyboardKey.enter],
    'Hold 600 ms: reset the view.',
    label: 'OK (hold)',
  ),
  RemoteShortcut(
    RemoteAction.drawer,
    [LogicalKeyboardKey.goBack, LogicalKeyboardKey.contextMenu],
    'Open this drawer.',
    label: 'Back / Menu',
  ),
];

/// The TV remote's shortcuts on the viewer (tv-ui.md, CAP-15). Every action
/// goes through `HubServer.invokeLocal` as the TV owner, exactly like a
/// phone's request, so history, saving and events are the same.
class TvRemoteShortcuts {
  TvRemoteShortcuts({
    required this.server,
    required this.scene,
    this.longPress = const Duration(milliseconds: 600),
    this.labelDuration = const Duration(milliseconds: 1200),
    this.isActive = _always,
  });

  static bool _always() => true;

  final HubServer server;
  final SceneModule scene;
  final Duration longPress;
  final Duration labelDuration;

  /// False while the drawer, a dialog or the dim overlay has the keys.
  final bool Function() isActive;

  /// The confirmation to show now (null when none).
  final ValueNotifier<ShortcutLabel?> label = ValueNotifier(null);

  Timer? _longTimer;
  Timer? _labelTimer;
  bool _okDown = false;
  bool _okFired = false;
  bool _busy = false;
  int _serial = 0;
  bool _disposed = false;

  /// Last grid taken off with the up key (kept in memory only).
  ({OverlaySpace space, Map<String, dynamic> params})? _lastGrid;

  RemoteAction? _actionFor(LogicalKeyboardKey key) {
    for (final r in kRemoteShortcuts) {
      if (r.active && r.keys.contains(key)) return r.action;
    }
    return null;
  }

  /// Forget a half-finished OK press (the viewer lost the keys).
  void cancelPending() {
    _longTimer?.cancel();
    _longTimer = null;
    _okDown = false;
    _okFired = false;
  }

  /// Handles a key on the active viewer; reports whether it was used.
  KeyEventResult handleKey(KeyEvent event) {
    final action = _actionFor(event.logicalKey);
    if (action == null) return KeyEventResult.ignored;
    if (action == RemoteAction.ok) {
      if (event is KeyDownEvent) {
        // A new press always starts clean (a lost key-up must not stick).
        cancelPending();
        _okDown = true;
        _longTimer = Timer(longPress, _onLong);
        return KeyEventResult.handled;
      }
      if (event is KeyUpEvent) {
        if (!_okDown) return KeyEventResult.ignored;
        final fired = _okFired;
        cancelPending();
        if (!fired) unawaited(_exclusive(_okShort));
        return KeyEventResult.handled;
      }
      return KeyEventResult.handled; // repeat
    }
    if (event is KeyDownEvent) unawaited(_arrow(action));
    return KeyEventResult.handled; // repeats and releases do nothing
  }

  void _onLong() {
    _longTimer = null;
    if (!isActive()) {
      cancelPending();
      return;
    }
    _okFired = true;
    unawaited(_safe(_resetView));
  }

  Future<void> _resetView() async {
    await server.invokeLocal('view.reset');
    _show('View reset');
  }

  /// Runs [f]: an empty-state refusal stays quiet, anything unexpected shows
  /// "Not available".
  Future<void> _safe(Future<void> Function() f) async {
    try {
      await f();
    } on HubError {
      // Nothing to do (no image, empty library, nothing to skip).
    } catch (_) {
      _show('Not available');
    }
  }

  /// Toggles are dropped while the previous one is still running, so a fast
  /// double press cannot act on stale state.
  Future<void> _exclusive(Future<void> Function() f) async {
    if (_busy) return;
    _busy = true;
    try {
      await _safe(f);
    } finally {
      _busy = false;
    }
  }

  bool get _hasImage => scene.current.imageId != null;

  bool get _timerRunning {
    final t = scene.current.timer;
    return !t.isOff && t.phase != TimerState.phaseDone;
  }

  bool get _gestureRunning => _timerRunning && scene.current.timer.isGesture;

  Future<void> _arrow(RemoteAction action) async {
    if (!_hasImage) return;
    switch (action) {
      case RemoteAction.next:
        await _safe(() async {
          if (_gestureRunning) {
            await server.invokeLocal('timer.skip');
            _show('Next pose');
          } else {
            await _step(1);
          }
        });
      case RemoteAction.previous:
        await _safe(() async {
          if (_gestureRunning) {
            _show('No previous pose');
          } else {
            await _step(-1);
          }
        });
      case RemoteAction.grid:
        await _exclusive(_toggleGrid);
      case RemoteAction.greyscale:
        await _exclusive(_toggleGreyscale);
      default:
        break;
    }
  }

  Future<void> _step(int delta) async {
    final r = await server.invokeLocal('scene.step', {'delta': delta});
    final p = r is Map ? r['position'] : null;
    final n = r is Map ? r['count'] : null;
    _show(p is int && n is int ? 'Image $p of $n' : 'Image changed');
  }

  Future<void> _toggleGrid() async {
    final grids = [
      for (final o in scene.current.overlays)
        if (o.kind == 'grid') o,
    ];
    if (grids.isNotEmpty) {
      _lastGrid = (
        space: grids.first.space,
        params: Map<String, dynamic>.from(grids.first.params),
      );
      for (final g in grids) {
        try {
          await server.invokeLocal('overlay.remove', {'id': g.id});
        } on HubError {
          // Already gone: carry on with the rest.
        }
      }
      _show('Grid off');
      return;
    }
    if (scene.current.overlays.length >= kMaxGuides) {
      _show('Guide limit reached');
      return;
    }
    Future<void> add(OverlaySpace space, Map<String, dynamic> params) async {
      await server.invokeLocal('overlay.add', {
        'kind': 'grid',
        'space': space.name,
        'params': params,
      });
    }

    final last = _lastGrid;
    if (last == null) {
      await add(OverlaySpace.image, {'cols': 3, 'rows': 3});
    } else {
      try {
        await add(last.space, Map<String, dynamic>.from(last.params));
      } on HubError {
        // The remembered grid no longer validates: back to the defaults.
        _lastGrid = null;
        await add(OverlaySpace.image, {'cols': 3, 'rows': 3});
      }
    }
    // A grid added under hidden guides would show nothing.
    if (scene.current.guidesHidden) {
      await server.invokeLocal('guides.set', {'hidden': false});
    }
    _show('Grid on');
  }

  Future<void> _toggleGreyscale() async {
    final on = !scene.current.filters.greyscale;
    await server.invokeLocal('filters.set', {'greyscale': on});
    _show(on ? 'Greyscale on' : 'Greyscale off');
  }

  Future<void> _okShort() async {
    if (_timerRunning) {
      if (scene.current.timer.isPaused) {
        await server.invokeLocal('timer.resume');
        _show('Timer resumed');
      } else {
        await server.invokeLocal('timer.pause');
        _show('Timer paused');
      }
      return;
    }
    if (!_hasImage) return;
    final hide = !scene.current.guidesHidden;
    await server.invokeLocal('guides.set', {'hidden': hide});
    _show(hide ? 'Guides hidden' : 'Guides shown');
  }

  void _show(String text) {
    if (_disposed) return;
    label.value = ShortcutLabel(text, ++_serial);
    _labelTimer?.cancel();
    _labelTimer = Timer(labelDuration, () {
      if (!_disposed) label.value = null;
    });
  }

  void dispose() {
    _disposed = true;
    _longTimer?.cancel();
    _labelTimer?.cancel();
    label.dispose();
  }
}
