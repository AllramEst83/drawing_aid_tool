import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/foundation.dart';

import '../../lan/protocol.dart';
import '../db/hub_database.dart';
import '../library/image_store.dart';
import '../server/hub_module.dart';
import '../settings/tv_settings.dart';
import 'timer_engine.dart';

/// The view in [raw], or null when it is malformed or absurd.
ViewState? validView(Object? raw) {
  final ViewState v;
  try {
    v = ViewState.fromJson(raw);
  } on FormatException {
    return null;
  }
  if (!(v.scale >= kMinViewScale && v.scale <= kMaxViewScale)) return null;
  if (!(v.cx.abs() <= 10 && v.cy.abs() <= 10)) return null;
  if (!(v.rot.isFinite && v.rot.abs() <= 10000)) return null;
  return v;
}

/// Owns what the TV shows: the current image and view (connection spec 6, 8).
///
/// - snapshot: `{scene: Scene.toJson(), history: {undo, redo}}`
/// - `image.select {imageId}`: sets the image, resets the view to fit, event
///   `scene.image {imageId, v, rev, by}`
/// - `scene.step {delta: 1|-1}`: selects the next or previous image in library
///   order (`createdAt` ascending, wrapping), same event as `image.select`,
///   reply `{imageId, rev, position, count}` (1-based place in that order);
///   `invalid` when the library is empty
/// - `view.live {seq, sceneRev, v}` (hot, no reply): relayed to every other
///   phone as `view.live {by, seq, v}` and applied to the TV, no DB access
/// - `view.set {v}` / `view.reset`: event `view.changed {v, by, rev}`
///
/// - `crop.set {x, y, w, h}` / `crop.reset`: crop of the image in normalized
///   coordinates (w, h >= 0.05, inside 0..1); keeps flips and rotation, resets
///   position and scale to fit; event `crop.changed {crop, view, by, rev}`
/// - `background.set {color: black|grey18|white}`: event `background.changed`
///
/// - `scene.undo` / `scene.redo` (any role): restore the previous or next
///   undoable state, reply `{label}`, event `scene.restored {scene, by,
///   history}`; `invalid` when there is nothing to undo or redo
/// - `scene.save {name, overwrite?}` / `scene.list` / `scene.load {id}` /
///   `scene.delete {id}` (owner): named scenes, events `scene.saved`,
///   `scene.deleted`; a load is one undoable step
///
/// - `overlay.add {kind, space, params}` -> `{id}`, `overlay.update {id,
///   params}` (merged and validated), `overlay.remove {id}`, `overlay.clear`:
///   undoable guides, at most 12; events `overlay.added {overlay}`,
///   `overlay.updated {id, params}`, `overlay.removed {id}`,
///   `overlay.cleared`
/// - `overlay.live {id, seq, params}` (hot, no reply): relayed to the other
///   phones and applied to [overlays] only; no DB access, no history
/// - `guides.set {hidden}`: persisted, not in history; event `guides.changed`
///
/// - `filters.set {...partial}` (any role): merged into the scene's
///   [Filters] and validated (`invalid`, nothing changed, for a bad value);
///   one undoable step "Filters changed", and consecutive sets from the same
///   device within [filtersCoalesce] share that step; event
///   `filters.changed {filters, by, rev}`
/// - `filters.peek {on}` (hot, any role): while any phone holds it the TV
///   shows the unfiltered image ([peeking]); relayed to the other phones as
///   `filters.peek {by, on}`; never persisted or in history; released when
///   that phone disconnects or after [peekTimeout] without a refresh
///
/// - `timer.start {mode, seconds?, breakSeconds?, shuffle?, playlist?,
///   remindEveryMin?}`, `timer.pause`, `timer.resume`, `timer.skip`,
///   `timer.stop`, `timer.reminder {minutes}` (any role): the TV's session
///   timer ([TimerEngine], `Scene.timer`). Session only: never in history,
///   never saved, off after a restart. Event `timer.changed {timer, by, now,
///   rev}`; the TV advances poses by itself with no phone connected
///
/// Every discrete change goes through [commit], which records one history
/// step (session only, 50 deep), bumps `rev`, emits the event with the
/// `history` counts and schedules the save. Live frames never create steps.
///
/// The scene is saved debounced after discrete changes and by [flush], never
/// per live frame.
class SceneModule implements HubModule {
  SceneModule({
    required this.db,
    required this.images,
    required this.now,
    this.saveDebounce = const Duration(seconds: 1),
    this.trackLiveStats = false,
    this.settings,
    this.liveGuideTimeout = const Duration(seconds: 3),
    this.peekTimeout = const Duration(seconds: 8),
    this.filtersCoalesce = const Duration(milliseconds: 1500),
    TimerScheduler? timerScheduler,
    Random? timerRandom,
    this.doneHold = const Duration(seconds: 6),
  }) {
    _scene = _emptyScene();
    _committed = SceneSnapshot.of(_scene);
    _timer = TimerEngine(
      nowMs: () => now().millisecondsSinceEpoch,
      imageExists: _imageExists,
      onChanged: _onTimerChanged,
      onShowImage: _showPoseImage,
      onPoseEnd: () => poseEnded.value++,
      onReminder: () => reminderFired.value++,
      schedule: timerScheduler,
      random: timerRandom,
      doneHold: doneHold,
    );
  }

  /// How long "Session complete" stays up.
  final Duration doneHold;
  late final TimerEngine _timer;

  /// Bumped each time a pose ran out: the viewer gives the end-of-pose
  /// signal (flash or sound, per the TV setting).
  final ValueNotifier<int> poseEnded = ValueNotifier(0);

  /// Bumped each time the eye-rest reminder is due: the viewer shows its
  /// banner for a while.
  final ValueNotifier<int> reminderFired = ValueNotifier(0);

  /// The TV's epoch milliseconds (the injectable clock).
  int get nowMs => now().millisecondsSinceEpoch;

  static const maxSavedScenes = 50;
  static const maxSceneName = 40;

  final HubDatabase db;
  final ImageStore images;
  final DateTime Function() now;

  /// A dragged guide with no live frame or update for this long snaps back
  /// to its committed geometry.
  final Duration liveGuideTimeout;
  Timer? _liveTimer;

  /// A held `filters.peek` with no refresh for this long is released.
  final Duration peekTimeout;
  Timer? _peekTimer;

  /// Consecutive `filters.set` from one device within this window are one
  /// undo step.
  final Duration filtersCoalesce;
  final Duration saveDebounce;

  /// Measure the gap between live frames into [liveGapMs] (profiling overlay).
  bool trackLiveStats;

  /// Source of the default background and of "restore last scene".
  final TvSettingsController? settings;

  /// Largest accepted live frame `seq` (2^40); anything above is dropped.
  static const _maxSeq = 1 << 40;

  /// A device that sent live frames this recently owns the live view.
  static const claimWindow = Duration(milliseconds: 300);

  final _events = StreamController<HubOutboundEvent>.broadcast();
  Scene _scene = const Scene();

  /// Undoable state as of the last discrete change; live frames move
  /// [_scene] but not this.
  late SceneSnapshot _committed;
  final SceneHistory _history = SceneHistory();
  final Random _random = Random.secure();

  /// Images the library deleted: a select still in flight must not show them.
  final Set<String> _deletedIds = {};
  int _imageRev = 0;
  Timer? _saveTimer;
  bool _dirty = false;
  bool _disposed = false;

  final Map<String, int> _lastSeq = {};

  /// Per device: the connection and last `overlay.live` seq.
  final Map<String, (String, int)> _overlaySeq = {};

  /// Per overlay id: who is dragging it and since when.
  final Map<String, ({String device, DateTime at})> _overlayClaims = {};
  final Map<String, String> _seqConnection = {};
  Future<void> _saveChain = Future.value();
  String? _claimDevice;
  DateTime _claimAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// The live view. Only the image transform and overlay painter listen.
  late final ValueNotifier<ViewState> view = ValueNotifier(_scene.view);

  /// Notifies on discrete changes only (image picked, view set, restored).
  late final ValueNotifier<Scene> sceneState = ValueNotifier(_scene);

  /// The overlays as painted: `scene.overlays`, replaced live while a guide is
  /// dragged. Only the overlay painter listens.
  late final ValueNotifier<List<OverlaySpec>> overlays = ValueNotifier(
    _scene.overlays,
  );

  /// True while any phone holds hold-to-compare: the image is shown
  /// unfiltered. TV-local, never saved.
  final ValueNotifier<bool> peeking = ValueNotifier(false);
  final Map<String, DateTime> _peekers = {};

  /// The last `filters.set` step that may still take more: who, when, and
  /// the scene revision it produced.
  ({String device, DateTime at, int rev, Set<String> keys})? _filtersStep;

  /// Milliseconds between the last two live frames (when [trackLiveStats]).
  final ValueNotifier<double> liveGapMs = ValueNotifier(0);
  final Stopwatch _clock = Stopwatch()..start();
  int _lastLiveMicros = -1;

  Scene get current => _scene;

  @override
  String get id => 'scene';

  @override
  Stream<HubOutboundEvent> get events => _events.stream;

  @override
  Map<String, HubHandlerSpec> get handlers => {
    'image.select': HubHandlerSpec(handler: _select),
    'scene.step': HubHandlerSpec(handler: _step),
    'view.live': HubHandlerSpec(hot: true, handler: _live),
    'view.set': HubHandlerSpec(handler: _set),
    'view.reset': HubHandlerSpec(handler: _reset),
    'crop.set': HubHandlerSpec(handler: _cropSet),
    'crop.reset': HubHandlerSpec(handler: _cropReset),
    'background.set': HubHandlerSpec(handler: _backgroundSet),
    'overlay.add': HubHandlerSpec(handler: _overlayAdd),
    'overlay.update': HubHandlerSpec(handler: _overlayUpdate),
    'overlay.remove': HubHandlerSpec(handler: _overlayRemove),
    'overlay.clear': HubHandlerSpec(handler: _overlayClear),
    'overlay.live': HubHandlerSpec(hot: true, handler: _overlayLive),
    'guides.set': HubHandlerSpec(handler: _guidesSet),
    'filters.set': HubHandlerSpec(handler: _filtersSet),
    'filters.peek': HubHandlerSpec(hot: true, handler: _peekHandler),
    'scene.undo': HubHandlerSpec(handler: (c) => _travel(c, undo: true)),
    'scene.redo': HubHandlerSpec(handler: (c) => _travel(c, undo: false)),
    'scene.save': HubHandlerSpec(handler: _save),
    'scene.list': HubHandlerSpec(handler: _list),
    'scene.load': HubHandlerSpec(handler: _load),
    'scene.delete': HubHandlerSpec(requireOwner: true, handler: _delete),
    'timer.start': HubHandlerSpec(handler: _timerStart),
    'timer.pause': HubHandlerSpec(handler: _timerPause),
    'timer.resume': HubHandlerSpec(handler: _timerResume),
    'timer.skip': HubHandlerSpec(handler: _timerSkip),
    'timer.stop': HubHandlerSpec(handler: _timerStop),
    'timer.reminder': HubHandlerSpec(handler: _timerReminder),
  };

  @override
  Future<Map<String, Object?>> snapshotFor(DeviceInfo device) async => {
    'scene': _scene.toJson(),
    'history': _counts,
    'peeking': peeking.value,
  };

  Map<String, Object?> get _counts => {
    'undo': _history.undoCount,
    'redo': _history.redoCount,
  };

  @override
  Future<void> onPresenceChanged(Set<String> onlineDeviceIds) async {
    // A phone that went away starts a fresh sequence when it comes back.
    _lastSeq.removeWhere((deviceId, _) => !onlineDeviceIds.contains(deviceId));
    _seqConnection.removeWhere(
      (deviceId, _) => !onlineDeviceIds.contains(deviceId),
    );
    _overlaySeq.removeWhere(
      (deviceId, _) => !onlineDeviceIds.contains(deviceId),
    );
    _releaseGuides(
      _overlayClaims.entries
          .where((e) => !onlineDeviceIds.contains(e.value.device))
          .map((e) => e.key)
          .toList(),
    );
    if (_claimDevice != null && !onlineDeviceIds.contains(_claimDevice)) {
      _claimDevice = null;
    }
    _releasePeekers(
      _peekers.keys.where((id) => !onlineDeviceIds.contains(id)).toList(),
    );
  }

  // ---- Persistence ----

  /// An empty scene on the default background colour.
  Scene _emptyScene() => Scene(
    background: Background(
      color: (settings?.value.background ?? TvBackground.black).hex,
    ),
  );

  /// Loads the saved scene. A missing image file or unreadable data gives an
  /// empty scene, and so does "restore last scene" being off.
  Future<void> restore() async {
    var restored = _emptyScene();
    _imageRev = 0;
    try {
      final raw = settings?.value.restoreLastScene == false
          ? null
          : await db.loadSceneJson();
      if (raw != null) {
        final loaded = Scene.fromJson(jsonDecode(raw));
        final scene = loaded.copyWith(
          crop: _safeCrop(loaded.crop),
          overlays: cleanOverlays(loaded.overlays),
        );
        final imageId = scene.imageId;
        if (imageId != null &&
            await images.byId(imageId) != null &&
            await images.fileFor(imageId, 'full').exists()) {
          restored = scene;
          _imageRev = scene.rev;
        }
      }
    } catch (_) {
      restored = _emptyScene();
    }
    // The timer is session only: always off after a start.
    _timer.reset();
    restored = restored.copyWith(timer: TimerState.off);
    _scene = restored;
    _committed = SceneSnapshot.of(restored);
    _history.clear();
    view.value = restored.view;
    overlays.value = restored.overlays;
    sceneState.value = restored;
  }

  /// [list] without the guides that are invalid (known kind, bad params) or
  /// over the limit; kinds this build does not know are kept untouched.
  static List<OverlaySpec> cleanOverlays(List<OverlaySpec> list) {
    final out = <OverlaySpec>[];
    final ids = <String>{};
    for (final o in list) {
      if (out.length >= kMaxGuides || !ids.add(o.id)) continue;
      if (!kGuideKinds.contains(o.kind)) {
        out.add(o);
        continue;
      }
      try {
        out.add(o.copyWith(params: OverlayGeometry.validate(o.kind, o.params)));
      } on FormatException {
        // Dropped.
      }
    }
    return out;
  }

  /// Writes the scene now when something changed since the last save.
  Future<void> flush() {
    _saveTimer?.cancel();
    _saveTimer = null;
    final run = _saveChain.then((_) => _saveOnce());
    _saveChain = run;
    return run;
  }

  Future<void> _saveOnce() async {
    if (!_dirty) return;
    _dirty = false;
    try {
      await db.saveSceneJson(
        jsonEncode(_scene.copyWith(timer: TimerState.off).toJson()),
        now().millisecondsSinceEpoch,
      );
    } catch (_) {
      // Keep the change and try again, unless the app is shutting down.
      _dirty = true;
      if (!_disposed) {
        _saveTimer?.cancel();
        _saveTimer = Timer(saveDebounce, () => unawaited(flush()));
      }
    }
  }

  void _scheduleSave() {
    _dirty = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(saveDebounce, () => unawaited(flush()));
  }

  // ---- Handlers ----

  ViewState _parseView(Object? raw) =>
      validView(raw) ??
      (throw const HubError(HubErrorCode.invalid, 'Invalid view'));

  /// Checks a view request against the current scene.
  void _checkViewRequest(HubCall call) {
    if (_scene.imageId == null) {
      throw const HubError(HubErrorCode.invalid, 'No image is shown');
    }
    final sceneRev = call.args['sceneRev'];
    if (sceneRev is num && sceneRev < _imageRev) {
      throw const HubError(HubErrorCode.conflict, 'A new image was selected');
    }
  }

  Future<Object?> _select(HubCall call) async {
    final raw = call.args['imageId'];
    if (raw is! String || raw.isEmpty) {
      throw const HubError(HubErrorCode.invalid, 'imageId is missing');
    }
    return _selectId(raw, call.device.id);
  }

  /// Library image ids in `scene.step` order (`createdAt`, then id).
  Future<List<String>> _orderedIds() async {
    final rows = await db.allImages();
    rows.sort((a, b) {
      final c = a.createdAt.compareTo(b.createdAt);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
    return [
      for (final r in rows)
        if (!_deletedIds.contains(r.id)) r.id,
    ];
  }

  /// Next (`delta` 1) or previous (-1) image in library order, wrapping.
  Future<Object?> _step(HubCall call) async {
    final delta = call.args['delta'];
    if (delta is! int || (delta != 1 && delta != -1)) {
      throw const HubError(HubErrorCode.invalid, 'delta must be 1 or -1');
    }
    final ids = await _orderedIds();
    if (ids.isEmpty) {
      throw const HubError(HubErrorCode.invalid, 'The library is empty');
    }
    final step = delta;
    final at = ids.indexOf(_scene.imageId ?? '');
    var next = at < 0 ? (step > 0 ? 0 : ids.length - 1) : at + step;
    // Walk in order; only the candidate's file is checked, and a missing one
    // is skipped for the following candidate.
    for (var tried = 0; tried < ids.length; tried++) {
      final id = ids[(next % ids.length + ids.length) % ids.length];
      if (images.fileFor(id, 'full').existsSync()) {
        final shown = await _selectId(id, call.device.id);
        // The reply carries the place in this order for the caller's label.
        return {
          if (shown is Map) ...shown,
          'position': ids.indexOf(id) + 1,
          'count': ids.length,
        };
      }
      next += step;
    }
    throw const HubError(HubErrorCode.invalid, 'The library is empty');
  }

  /// Shows [raw]. With [history] false (a timer pose) the change is not an
  /// undo step.
  Future<Object?> _selectId(
    String raw,
    String by, {
    bool history = true,
    bool Function()? stillWanted,
  }) async {
    final image = await images.byId(raw);
    if (image == null) {
      throw const HubError(HubErrorCode.notFound, 'Unknown image');
    }
    if (!await images.fileFor(image.id, 'full').exists()) {
      throw const HubError(HubErrorCode.notFound, 'Image file is missing');
    }
    // A delete may have finished while we were checking: look again, with no
    // await between this check and the update.
    if (_deletedIds.contains(image.id) ||
        !images.fileFor(image.id, 'full').existsSync()) {
      throw const HubError(HubErrorCode.notFound, 'Image was deleted');
    }
    // A timer pose that is no longer the current one must not show.
    if (stillWanted != null && !stillWanted()) return {'skipped': true};
    final next = _scene.copyWith(
      imageId: image.id,
      view: ViewState.fit,
      crop: Crop.full,
    );
    final data = <String, Object?>{
      'imageId': image.id,
      'w': image.w,
      'h': image.h,
      'v': ViewState.fit.toJson(),
      'crop': Crop.full.toJson(),
    };
    if (history) {
      commit(
        next,
        by: by,
        label: 'Image changed',
        kind: 'scene.image',
        newImage: true,
        data: data,
      );
    } else {
      _publishChange(
        next,
        by: by,
        kind: 'scene.image',
        data: data,
        newImage: true,
      );
    }
    try {
      await db.touchImage(image.id, now().millisecondsSinceEpoch);
    } catch (_) {}
    return {'imageId': image.id, 'rev': _scene.rev};
  }

  /// Library hook: [imageId] was deleted. When it is the scene's image, the
  /// scene shows nothing and `scene.image {imageId: null}` goes to the phones.
  Future<void> clearImage(String imageId) async {
    if (_disposed) return;
    _deletedIds.add(imageId);
    // A pose whose image is gone is skipped at once.
    _timer.imageUnavailable(imageId);
    final purged = _history.purgeImage(imageId);
    if (_scene.imageId != imageId) {
      if (purged) {
        _emit(
          HubOutboundEvent.broadcast(
            module: id,
            kind: 'scene.history',
            data: {'history': _counts},
          ),
        );
      }
      return;
    }
    _scene = _scene.copyWith(
      clearImage: true,
      view: ViewState.fit,
      crop: Crop.full,
      rev: _scene.rev + 1,
    );
    _committed = SceneSnapshot.of(_scene);
    _imageRev = _scene.rev;
    _publishScene();
    _emit(
      HubOutboundEvent.broadcast(
        module: id,
        kind: 'scene.image',
        data: {
          'imageId': null,
          'v': ViewState.fit.toJson(),
          'rev': _scene.rev,
          'by': DeviceInfo.tv.id,
          'history': _counts,
        },
      ),
    );
    _scheduleSave();
  }

  /// Factory reset: the scene shows nothing, on the default background, and
  /// phones are told as for a deleted image.
  Future<void> resetScene() async {
    if (_disposed) return;
    await _serial(db.deleteAllSavedScenes);
    if (_disposed) return;
    final hadTimer = !_scene.timer.isOff || _scene.timer.remindEveryMin > 0;
    _timer.reset();
    _scene = _emptyScene().copyWith(rev: _scene.rev + 1);
    _committed = SceneSnapshot.of(_scene);
    _history.clear();
    _imageRev = _scene.rev;
    _publishScene();
    _emit(
      HubOutboundEvent.broadcast(
        module: id,
        kind: 'scene.image',
        data: {
          'imageId': null,
          'v': ViewState.fit.toJson(),
          'rev': _scene.rev,
          'by': DeviceInfo.tv.id,
          'history': _counts,
        },
      ),
    );
    // Phones drop their timer chip and panel.
    if (hadTimer) _onTimerChanged(TimerState.off, DeviceInfo.tv.id);
    _scheduleSave();
  }

  /// Hot path: no `await`, no database, relay first.
  Future<Object?> _live(HubCall call) async {
    if (_disposed) return null;
    final deviceId = call.device.id;
    final seq = call.args['seq'];
    if (seq is! int || seq < 0 || seq > _maxSeq) return null;
    // A new connection of the same device starts a fresh sequence.
    if (_seqConnection[deviceId] != call.connectionId) {
      _seqConnection[deviceId] = call.connectionId;
      _lastSeq.remove(deviceId);
    }
    final last = _lastSeq[deviceId];
    if (last != null && seq <= last) return null;

    final v = validView(call.args['v']);
    if (v == null) return null;
    _lastSeq[deviceId] = seq;

    final sceneRev = call.args['sceneRev'];
    if (sceneRev is num && sceneRev < _imageRev) return null;
    if (_scene.imageId == null) return null;

    final at = now();
    final age = at.difference(_claimAt);
    if (_claimDevice != null &&
        _claimDevice != deviceId &&
        !age.isNegative &&
        age < claimWindow) {
      return null;
    }
    _claimDevice = deviceId;
    _claimAt = at;

    _events.add(
      HubOutboundEvent.unrevisioned(
        module: id,
        rawFrameType: 'view.live',
        data: {'by': deviceId, 'seq': seq, 'v': v.toJson()},
        excludeConnectionId: call.connectionId,
      ),
    );
    _scene = _scene.copyWith(view: v);
    view.value = v;
    _dirty = true; // A lost closing view.set is still saved at the next flush.
    if (trackLiveStats) {
      final t = _clock.elapsedMicroseconds;
      if (_lastLiveMicros >= 0) liveGapMs.value = (t - _lastLiveMicros) / 1000;
      _lastLiveMicros = t;
    }
    return null;
  }

  Future<Object?> _set(HubCall call) async {
    final v = _parseView(call.args['v']);
    _checkViewRequest(call);
    _applyView(v, call.device.id);
    return {'rev': _scene.rev};
  }

  Future<Object?> _reset(HubCall call) async {
    _checkViewRequest(call);
    _applyView(ViewState.fit, call.device.id);
    return {'rev': _scene.rev};
  }

  static const _backgrounds = {
    'black': '#000000',
    'grey18': '#2E2E2E',
    'white': '#FFFFFF',
  };

  /// [c] when it is a valid crop, else the full image.
  static Crop _safeCrop(Crop c) => clampCrop(c.x, c.y, c.w, c.h) ?? Crop.full;

  /// The request must be for the image on the TV.
  void _checkCropImage(HubCall call) {
    if (_scene.imageId == null) {
      throw const HubError(HubErrorCode.invalid, 'No image is shown');
    }
    final id = call.args['imageId'];
    if (id != null && id != _scene.imageId) {
      throw const HubError(HubErrorCode.conflict, 'A new image was selected');
    }
  }

  Future<Object?> _cropSet(HubCall call) async {
    _checkCropImage(call);
    double n(String k) {
      final v = call.args[k];
      return v is num ? v.toDouble() : double.nan;
    }

    final crop = clampCrop(n('x'), n('y'), n('w'), n('h'));
    if (crop == null) {
      throw const HubError(HubErrorCode.invalid, 'Invalid crop');
    }
    _applyCrop(crop, call.device.id);
    return {'rev': _scene.rev};
  }

  Future<Object?> _cropReset(HubCall call) async {
    _checkCropImage(call);
    _applyCrop(Crop.full, call.device.id);
    return {'rev': _scene.rev};
  }

  void _applyCrop(Crop crop, String by) {
    if (crop == _scene.crop) return;
    // Flips and rotation stay; position and scale go back to fit.
    final v = ViewState(
      rot: _scene.view.rot,
      flipH: _scene.view.flipH,
      flipV: _scene.view.flipV,
    );
    commit(
      _scene.copyWith(crop: crop, view: v),
      by: by,
      label: 'Crop changed',
      kind: 'crop.changed',
      data: {'crop': crop.toJson(), 'view': v.toJson()},
    );
  }

  Future<Object?> _backgroundSet(HubCall call) async {
    final raw = call.args['color'];
    final hex = raw is String ? _backgrounds[raw] : null;
    if (hex == null) {
      throw const HubError(HubErrorCode.invalid, 'Unknown background colour');
    }
    commit(
      _scene.copyWith(background: Background(color: hex)),
      by: call.device.id,
      label: 'Background changed',
      kind: 'background.changed',
      data: {'color': hex},
    );
    return {'rev': _scene.rev};
  }

  // ---- Guides ----

  OverlaySpec _findOverlay(Object? id) {
    if (id is! String || id.isEmpty) {
      throw const HubError(HubErrorCode.invalid, 'id is missing');
    }
    for (final o in _scene.overlays) {
      if (o.id == id) return o;
    }
    throw const HubError(HubErrorCode.notFound, 'Unknown guide');
  }

  Map<String, dynamic> _paramsArg(Object? raw) {
    if (raw == null) return {};
    if (raw is! Map) {
      throw const HubError(HubErrorCode.invalid, 'params must be an object');
    }
    return raw.map((k, v) => MapEntry(k.toString(), v));
  }

  Map<String, dynamic> _validParams(String kind, Map<String, dynamic> params) {
    try {
      return OverlayGeometry.validate(kind, params);
    } on FormatException catch (e) {
      throw HubError(HubErrorCode.invalid, e.message);
    }
  }

  Future<Object?> _overlayAdd(HubCall call) async {
    final kind = call.args['kind'];
    if (kind is! String || !kGuideKinds.contains(kind)) {
      throw const HubError(HubErrorCode.invalid, 'Unknown guide kind');
    }
    final spaceRaw = call.args['space'] ?? 'image';
    final OverlaySpace space;
    if (spaceRaw == 'image') {
      space = OverlaySpace.image;
    } else if (spaceRaw == 'screen') {
      space = OverlaySpace.screen;
    } else {
      throw const HubError(
        HubErrorCode.invalid,
        'space must be image or screen',
      );
    }
    if (_scene.overlays.length >= kMaxGuides) {
      throw const HubError(HubErrorCode.invalid, 'Too many guides');
    }
    final given = OverlayGeometry.normalize(
      kind,
      _paramsArg(call.args['params']),
    );
    final tv = settings?.value;
    String color = '#FFFFFF';
    double opacity = 0.6;
    if (tv != null) {
      try {
        color =
            OverlayGeometry.validate(kind, {'color': tv.overlayColor})['color']
                as String;
      } on FormatException {
        // Keep white.
      }
      try {
        opacity =
            OverlayGeometry.validate(kind, {
                  'opacity': tv.overlayOpacity / 100,
                })['opacity']
                as double;
      } on FormatException {
        // Keep 0.6.
      }
    }
    final params = <String, dynamic>{
      'color': color,
      'opacity': opacity,
      ...OverlayGeometry.defaults(kind, given),
      ...given,
    };
    final id = _newOverlayId();
    final spec = OverlaySpec(
      id: id,
      kind: kind,
      space: space,
      params: _validParams(kind, params),
    );
    commit(
      _scene.copyWith(overlays: [..._scene.overlays, spec]),
      by: call.device.id,
      label: 'Guide added',
      kind: 'overlay.added',
      data: {'overlay': spec.toJson()},
    );
    return {'id': id, 'rev': _scene.rev};
  }

  String _newOverlayId() {
    while (true) {
      final id = 'ov_${_random.nextInt(1 << 32).toRadixString(36)}';
      if (!_scene.overlays.any((o) => o.id == id)) return id;
    }
  }

  Future<Object?> _overlayUpdate(HubCall call) async {
    final old = _findOverlay(call.args['id']);
    final given = _paramsArg(call.args['params']);
    if (old.kind == 'angle' &&
        given['mode'] is String &&
        given['mode'] != (old.params['mode'] ?? 'three') &&
        !given.containsKey('points')) {
      // A new mode needs its own point count: start from its defaults.
      given['points'] = OverlayGeometry.defaults('angle', {
        'mode': given['mode'],
      })['points'];
    }
    final merged = _validParams(old.kind, {
      ...old.params,
      ...OverlayGeometry.normalize(old.kind, given),
    });
    _releaseGuides([old.id]);
    if (deepEquals(merged, old.params)) return {'rev': _scene.rev};
    final next = old.copyWith(params: merged);
    commit(
      _scene.copyWith(
        overlays: [for (final o in _scene.overlays) o.id == old.id ? next : o],
      ),
      by: call.device.id,
      label: 'Guide changed',
      kind: 'overlay.updated',
      data: {'id': old.id, 'params': merged},
    );
    return {'rev': _scene.rev};
  }

  Future<Object?> _overlayRemove(HubCall call) async {
    final old = _findOverlay(call.args['id']);
    _overlayClaims.remove(old.id);
    commit(
      _scene.copyWith(
        overlays: [
          for (final o in _scene.overlays)
            if (o.id != old.id) o,
        ],
      ),
      by: call.device.id,
      label: 'Guide removed',
      kind: 'overlay.removed',
      data: {'id': old.id},
    );
    return {'rev': _scene.rev};
  }

  Future<Object?> _overlayClear(HubCall call) async {
    _overlayClaims.clear();
    commit(
      _scene.copyWith(overlays: const []),
      by: call.device.id,
      label: 'Guides cleared',
      kind: 'overlay.cleared',
    );
    return {'rev': _scene.rev};
  }

  Future<Object?> _guidesSet(HubCall call) async {
    final hidden = call.args['hidden'];
    if (hidden is! bool) {
      throw const HubError(
        HubErrorCode.invalid,
        'hidden must be true or false',
      );
    }
    // Not an undo step: the history is untouched.
    _publishChange(
      _scene.copyWith(guidesHidden: hidden),
      by: call.device.id,
      kind: 'guides.changed',
      data: {'hidden': hidden},
    );
    return {'rev': _scene.rev};
  }

  /// Request keys that are not filters (the frame envelope).
  static const _envelopeKeys = {'t', 'rid', 'op', 'ts'};

  Future<Object?> _filtersSet(HubCall call) async {
    final given = [
      for (final k in call.args.keys)
        if (!_envelopeKeys.contains(k)) k,
    ];
    final unknown = given.where((k) => !Filters.keys.contains(k)).toList();
    if (unknown.isNotEmpty) {
      throw HubError(
        HubErrorCode.invalid,
        'Unknown filter: ${unknown.join(', ')}',
      );
    }
    if (given.isEmpty) {
      throw const HubError(HubErrorCode.invalid, 'No filter was given');
    }
    final Filters next;
    try {
      next = _scene.filters.merged(call.args);
    } on FormatException catch (e) {
      throw HubError(HubErrorCode.invalid, e.message);
    }
    if (next == _scene.filters) return {'rev': _scene.rev};
    // Live view drift is a history step of its own: never folded into the
    // filters step.
    final drifted = _absorbDrift();
    final at = now();
    final step = _filtersStep;
    final keys = given.toSet();
    final coalesce =
        !drifted &&
        step != null &&
        step.device == call.device.id &&
        step.rev == _scene.rev &&
        step.keys.containsAll(keys) &&
        !at.difference(step.at).isNegative &&
        at.difference(step.at) <= filtersCoalesce &&
        _history.undoCount > 0;
    commit(
      _scene.copyWith(filters: next),
      by: call.device.id,
      label: 'Filters changed',
      kind: 'filters.changed',
      data: {'filters': next.toJson()},
      coalesce: coalesce,
    );
    _filtersStep = (
      device: call.device.id,
      at: at,
      rev: _scene.rev,
      keys: coalesce ? step.keys : keys,
    );
    return {'rev': _scene.rev};
  }

  /// Hot path for hold-to-compare: no `await`, no database. The phone repeats
  /// `on: true` while it holds the button; every repeat is relayed so the
  /// other phones can expire a holder whose release was lost.
  Future<Object?> _peekHandler(HubCall call) async {
    if (_disposed) return null;
    final on = call.args['on'];
    if (on is! bool) return null;
    final device = call.device.id;
    if (on) {
      _peekers[device] = now();
    } else if (_peekers.remove(device) == null) {
      return null;
    }
    peeking.value = _peekers.isNotEmpty;
    _armPeekTimer();
    _events.add(
      HubOutboundEvent.unrevisioned(
        module: id,
        rawFrameType: 'filters.peek',
        data: {'by': device, 'on': on, 'peeking': _peekers.isNotEmpty},
        excludeConnectionId: call.connectionId,
      ),
    );
    return null;
  }

  /// Ends the peek of [ids] and tells the phones.
  void _releasePeekers(List<String> ids) {
    if (_disposed) return;
    final gone = [
      for (final device in ids)
        if (_peekers.remove(device) != null) device,
    ];
    if (gone.isEmpty) return;
    peeking.value = _peekers.isNotEmpty;
    for (final device in gone) {
      _emit(
        HubOutboundEvent.unrevisioned(
          module: id,
          rawFrameType: 'filters.peek',
          data: {'by': device, 'on': false, 'peeking': _peekers.isNotEmpty},
        ),
      );
    }
    _armPeekTimer();
  }

  /// One timer, set to the earliest expiry: each peeker lapses
  /// [peekTimeout] after its own last refresh.
  void _armPeekTimer() {
    _peekTimer?.cancel();
    _peekTimer = null;
    if (_peekers.isEmpty || _disposed) return;
    final earliest = _peekers.values.reduce((a, b) => a.isBefore(b) ? a : b);
    var wait = earliest.add(peekTimeout).difference(now());
    if (wait < const Duration(milliseconds: 1)) {
      wait = const Duration(milliseconds: 1);
    }
    _peekTimer = Timer(wait, () {
      if (_disposed) return;
      final at = now();
      _releasePeekers([
        for (final e in _peekers.entries)
          if (at.difference(e.value) >= peekTimeout) e.key,
      ]);
      _armPeekTimer();
    });
  }

  /// Hot path for a dragged guide: no `await`, no database, relay first. The
  /// closing `overlay.update` records the one history step.
  Future<Object?> _overlayLive(HubCall call) async {
    if (_disposed) return null;
    final deviceId = call.device.id;
    final seq = call.args['seq'];
    if (seq is! int || seq < 0 || seq > _maxSeq) return null;
    final known = _overlaySeq[deviceId];
    final last = known != null && known.$1 == call.connectionId
        ? known.$2
        : null;
    if (last != null && seq <= last) return null;
    final overlayId = call.args['id'];
    if (overlayId is! String) return null;
    final shown = overlays.value;
    final index = shown.indexWhere((o) => o.id == overlayId);
    if (index < 0) return null;
    final raw = call.args['params'];
    if (raw is! Map) return null;
    final Map<String, dynamic> merged;
    try {
      merged = OverlayGeometry.validate(shown[index].kind, {
        ...shown[index].params,
        ...OverlayGeometry.normalize(
          shown[index].kind,
          raw.map((k, v) => MapEntry(k.toString(), v)),
        ),
      });
    } on FormatException {
      return null;
    }
    _overlaySeq[deviceId] = (call.connectionId, seq);

    final at = now();
    final claim = _overlayClaims[overlayId];
    if (claim != null && claim.device != deviceId) {
      final age = at.difference(claim.at);
      if (!age.isNegative && age < claimWindow) return null;
    }
    _overlayClaims[overlayId] = (device: deviceId, at: at);
    _armLiveTimer();

    _events.add(
      HubOutboundEvent.unrevisioned(
        module: id,
        rawFrameType: 'overlay.live',
        data: {'by': deviceId, 'id': overlayId, 'seq': seq, 'params': merged},
        excludeConnectionId: call.connectionId,
      ),
    );
    overlays.value = [
      for (var i = 0; i < shown.length; i++)
        i == index ? shown[i].copyWith(params: merged) : shown[i],
    ];
    return null;
  }

  void _applyView(ViewState v, String by) {
    commit(
      _scene.copyWith(view: v),
      by: by,
      label: 'View changed',
      kind: 'view.changed',
      data: {'v': v.toJson()},
    );
  }

  /// The one path for every discrete scene change: records an undo step when
  /// the undoable state differs from the last committed one (none for a
  /// no-op, and none when [coalesce] joins the previous step), clears redo,
  /// bumps `rev`, emits [kind] with `rev`, `by` and the
  /// `history` counts, and schedules the save. Later tools build the next
  /// [Scene] and call this. Returns whether a history step was recorded.
  bool commit(
    Scene next, {
    required String by,
    required String label,
    String kind = 'scene.restored',
    Map<String, Object?> data = const {},
    bool newImage = false,
    bool coalesce = false,
  }) {
    final changed = SceneSnapshot.of(next) != _committed;
    // A coalesced change updates the step the previous one recorded.
    if (changed && !coalesce) _history.push(_committed, label);
    _publishChange(next, by: by, kind: kind, data: data, newImage: newImage);
    return changed;
  }

  /// Shows [next] as the new committed scene without touching the history.
  void _publishChange(
    Scene next, {
    required String by,
    required String kind,
    Map<String, Object?> data = const {},
    bool newImage = false,
  }) {
    final imageChanged = newImage || next.imageId != _scene.imageId;
    _scene = next.copyWith(rev: _scene.rev + 1);
    _committed = SceneSnapshot.of(_scene);
    if (imageChanged) _imageRev = _scene.rev;
    _publishScene();
    _emit(
      HubOutboundEvent.broadcast(
        module: id,
        kind: kind,
        data: {
          ...data,
          'rev': _scene.rev,
          'by': by,
          'history': _counts,
          if (kind == 'scene.restored') 'scene': _scene.toJson(),
        },
      ),
    );
    _scheduleSave();
  }

  // ---- Timer ----

  void _onTimerChanged(TimerState t, String by) {
    if (_disposed) return;
    _scene = _scene.copyWith(timer: t, rev: _scene.rev + 1);
    sceneState.value = _scene;
    _emit(
      HubOutboundEvent.broadcast(
        module: id,
        kind: 'timer.changed',
        data: {
          'timer': t.toJson(),
          'by': by,
          'now': nowMs,
          'rev': _scene.rev,
          'history': _counts,
        },
      ),
    );
  }

  /// A pose started: show its image like `image.select`, without a history
  /// step.
  void _showPoseImage(String imageId) {
    bool current() =>
        _timer.state.currentImageId == imageId &&
        _timer.state.phase == TimerState.phasePose;
    unawaited(
      _selectId(
        imageId,
        DeviceInfo.tv.id,
        history: false,
        stillWanted: current,
      ).then<void>(
        (_) {},
        // Missing record or file: the pose is skipped.
        onError: (Object _) => _timer.imageUnavailable(imageId),
      ),
    );
  }

  static int? _optInt(Object? v, {required String name}) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is double && v.isFinite && v == v.roundToDouble()) return v.toInt();
    throw HubError(HubErrorCode.invalid, '$name must be a whole number');
  }

  Future<Object?> _timerStart(HubCall call) async {
    final a = call.args;
    final mode = a['mode'];
    if (mode != TimerState.modeStopwatch && mode != TimerState.modeGesture) {
      throw const HubError(
        HubErrorCode.invalid,
        'mode must be stopwatch or gesture',
      );
    }
    final remind = _optInt(a['remindEveryMin'], name: 'remindEveryMin');
    if (remind != null && !TimerState.validRemindMinutes(remind)) {
      throw const HubError(
        HubErrorCode.invalid,
        'remindEveryMin must be 0 or 10 to 120',
      );
    }
    if (mode == TimerState.modeStopwatch) {
      _timer.start(
        TimerStartRequest(
          mode: TimerState.modeStopwatch,
          remindEveryMin: remind,
        ),
        by: call.device.id,
      );
      return {'rev': _scene.rev};
    }
    final seconds = _optInt(a['seconds'], name: 'seconds');
    if (seconds == null || !TimerState.validPoseSeconds(seconds)) {
      throw const HubError(HubErrorCode.invalid, 'seconds must be 5 to 3600');
    }
    final breakSeconds = _optInt(a['breakSeconds'], name: 'breakSeconds') ?? 0;
    if (!TimerState.validBreakSeconds(breakSeconds)) {
      throw const HubError(
        HubErrorCode.invalid,
        'breakSeconds must be 0 to 300',
      );
    }
    final shuffle = a['shuffle'];
    if (shuffle != null && shuffle is! bool) {
      throw const HubError(
        HubErrorCode.invalid,
        'shuffle must be true or false',
      );
    }
    final raw = a['playlist'];
    if (raw is! List || raw.any((e) => e is! String || e.isEmpty)) {
      throw const HubError(HubErrorCode.invalid, 'playlist must be image ids');
    }
    final playlist = <String>[];
    for (final id in raw.cast<String>()) {
      if (!playlist.contains(id)) playlist.add(id);
    }
    if (!TimerState.validPlaylistSize(playlist.length)) {
      throw const HubError(
        HubErrorCode.invalid,
        'playlist needs 1 to 100 images',
      );
    }
    for (final id in playlist) {
      if (!_imageExists(id) || await images.byId(id) == null) {
        throw const HubError(
          HubErrorCode.invalid,
          'A playlist image is missing',
        );
      }
    }
    final started = _timer.start(
      TimerStartRequest(
        mode: TimerState.modeGesture,
        seconds: seconds,
        breakSeconds: breakSeconds,
        shuffle: shuffle == true,
        playlist: playlist,
        remindEveryMin: remind,
      ),
      by: call.device.id,
    );
    if (!started) {
      throw const HubError(HubErrorCode.invalid, 'No playlist image is left');
    }
    return {'rev': _scene.rev};
  }

  Future<Object?> _timerPause(HubCall call) async {
    if (!_timer.pause(by: call.device.id)) {
      throw const HubError(HubErrorCode.invalid, 'Nothing to pause');
    }
    return {'rev': _scene.rev};
  }

  Future<Object?> _timerResume(HubCall call) async {
    if (!_timer.resume(by: call.device.id)) {
      throw const HubError(HubErrorCode.invalid, 'The timer is not paused');
    }
    return {'rev': _scene.rev};
  }

  Future<Object?> _timerSkip(HubCall call) async {
    if (!_timer.skip(by: call.device.id)) {
      throw const HubError(HubErrorCode.invalid, 'Nothing to skip');
    }
    return {'rev': _scene.rev};
  }

  Future<Object?> _timerStop(HubCall call) async {
    // Stopping twice is fine.
    _timer.stop(by: call.device.id);
    return {'rev': _scene.rev};
  }

  Future<Object?> _timerReminder(HubCall call) async {
    final minutes = _optInt(call.args['minutes'], name: 'minutes');
    if (minutes == null || !TimerState.validRemindMinutes(minutes)) {
      throw const HubError(
        HubErrorCode.invalid,
        'minutes must be 0 or 10 to 120',
      );
    }
    _timer.setReminder(minutes, by: call.device.id);
    return {'rev': _scene.rev};
  }

  // ---- History ----

  /// Live frames moved the view without a closing `view.set`: that drift is
  /// a change of its own, so undo returns to the committed state first.
  /// Returns whether a step was recorded.
  bool _absorbDrift() {
    final current = SceneSnapshot.of(_scene);
    if (current == _committed) return false;
    _history.push(_committed, 'View changed');
    _committed = current;
    return true;
  }

  Future<Object?> _travel(HubCall call, {required bool undo}) async {
    _absorbDrift();
    final step = undo ? _history.undo(_committed) : _history.redo(_committed);
    if (step == null) {
      // Nothing happens, but a dragged guide must not stay painted live.
      _releaseGuides(_overlayClaims.keys.toList());
      throw HubError(
        HubErrorCode.invalid,
        undo ? 'Nothing to undo' : 'Nothing to redo',
      );
    }
    _overlayClaims.clear();
    _publishChange(
      step.snapshot.applyTo(_scene, rev: 0),
      by: call.device.id,
      kind: 'scene.restored',
    );
    return {'label': step.label, 'rev': _scene.rev};
  }

  // ---- Named scenes ----

  static final _controlChars = RegExp(r'[\u0000-\u001F\u007F-\u009F]');

  String _parseName(Object? raw) {
    if (raw is! String) {
      throw const HubError(HubErrorCode.invalid, 'name is missing');
    }
    final name = raw.trim();
    if (name.isEmpty || name.runes.length > maxSceneName) {
      throw const HubError(
        HubErrorCode.invalid,
        'The name must be 1 to 40 characters',
      );
    }
    if (_controlChars.hasMatch(name)) {
      throw const HubError(HubErrorCode.invalid, 'The name has bad characters');
    }
    return name;
  }

  bool _imageExists(String? imageId) =>
      imageId != null &&
      !_deletedIds.contains(imageId) &&
      images.fileFor(imageId, 'full').existsSync();

  Future<void> _sceneQueue = Future.value();

  /// Runs [job] after every earlier saved-scene job, so each is atomic.
  Future<T> _serial<T>(Future<T> Function() job) {
    final run = _sceneQueue.then((_) => job());
    _sceneQueue = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  Future<Object?> _save(HubCall call) async {
    final name = _parseName(call.args['name']);
    return _serial(() => _saveNow(call, name));
  }

  Future<Object?> _saveNow(HubCall call, String name) async {
    final overwrite = call.args['overwrite'] == true;
    if (_scene.imageId == null) {
      throw const HubError(HubErrorCode.invalid, 'No image is shown');
    }
    final json = jsonEncode(SceneSnapshot.of(_scene).toJson());
    final nowMs = now().millisecondsSinceEpoch;
    final existing = await db.savedSceneByName(name);
    final String sceneId;
    if (existing != null) {
      if (!overwrite) {
        throw const HubError(
          HubErrorCode.conflict,
          'A scene with this name exists',
        );
      }
      sceneId = existing.id;
      await db.updateSavedSceneJson(sceneId, json, nowMs);
    } else {
      if (await db.savedSceneCount() >= maxSavedScenes) {
        throw const HubError(HubErrorCode.invalid, 'Too many saved scenes');
      }
      sceneId =
          'scn_${nowMs.toRadixString(36)}'
          '${_random.nextInt(1 << 30).toRadixString(36)}';
      await db.insertSavedScene(
        id: sceneId,
        name: name,
        json: json,
        nowMs: nowMs,
      );
    }
    _emit(
      HubOutboundEvent.broadcast(
        module: id,
        kind: 'scene.saved',
        data: {'id': sceneId, 'name': name, 'history': _counts},
      ),
    );
    return {'id': sceneId};
  }

  Future<Object?> _list(HubCall call) async {
    final out = <Map<String, Object?>>[];
    for (final row in await db.allSavedScenes()) {
      String? imageId;
      try {
        imageId = SceneSnapshot.fromJson(jsonDecode(row.json)).imageId;
      } catch (_) {}
      out.add({
        'id': row.id,
        'name': row.name,
        'imageId': imageId,
        'updatedAt': row.updatedAt,
        'missing': !_imageExists(imageId),
      });
    }
    return {'scenes': out};
  }

  Future<Object?> _load(HubCall call) => _serial(() => _loadNow(call));

  Future<Object?> _loadNow(HubCall call) async {
    final raw = call.args['id'];
    if (raw is! String || raw.isEmpty) {
      throw const HubError(HubErrorCode.invalid, 'id is missing');
    }
    final row = await db.savedSceneById(raw);
    if (row == null) {
      throw const HubError(HubErrorCode.notFound, 'Unknown scene');
    }
    SceneSnapshot snap;
    try {
      snap = SceneSnapshot.fromJson(jsonDecode(row.json));
    } catch (_) {
      throw const HubError(HubErrorCode.notFound, 'The saved scene is damaged');
    }
    final imageId = snap.imageId;
    if (imageId == null || await images.byId(imageId) == null) {
      throw const HubError(HubErrorCode.notFound, 'The image is missing');
    }
    // Look again with no await before the update.
    if (!_imageExists(imageId)) {
      throw const HubError(HubErrorCode.notFound, 'The image is missing');
    }
    if (validView(snap.view.toJson()) == null) {
      throw const HubError(HubErrorCode.notFound, 'The saved scene is damaged');
    }
    final next = snap.applyTo(_scene, rev: 0);
    final safe = _safeCrop(next.crop);
    final loadedScene = next.copyWith(
      crop: safe,
      overlays: cleanOverlays(next.overlays),
    );
    snap = SceneSnapshot.of(loadedScene);
    if (snap == _committed && snap == SceneSnapshot.of(_scene)) {
      return {'unchanged': true};
    }
    commit(loadedScene, by: call.device.id, label: 'Scene loaded');
    try {
      await db.touchImage(imageId, now().millisecondsSinceEpoch);
    } catch (_) {}
    return {'rev': _scene.rev, 'label': 'Scene loaded'};
  }

  Future<Object?> _delete(HubCall call) => _serial(() => _deleteNow(call));

  Future<Object?> _deleteNow(HubCall call) async {
    final raw = call.args['id'];
    if (raw is! String || raw.isEmpty) {
      throw const HubError(HubErrorCode.invalid, 'id is missing');
    }
    if (await db.savedSceneById(raw) == null) {
      throw const HubError(HubErrorCode.notFound, 'Unknown scene');
    }
    await db.deleteSavedScene(raw);
    _emit(
      HubOutboundEvent.broadcast(
        module: id,
        kind: 'scene.deleted',
        data: {'id': raw, 'history': _counts},
      ),
    );
    return const <String, Object?>{};
  }

  /// Overlays as painted: the scene's, except guides someone is dragging
  /// right now (a fresh claim) which keep their live geometry.
  List<OverlaySpec> _paintedOverlays() {
    if (_overlayClaims.isEmpty) return _scene.overlays;
    final at = now();
    _overlayClaims.removeWhere(
      (id, c) =>
          !_scene.overlays.any((o) => o.id == id) ||
          at.difference(c.at) >= liveGuideTimeout,
    );
    final live = {for (final o in overlays.value) o.id: o};
    return [
      for (final o in _scene.overlays)
        _overlayClaims.containsKey(o.id) && live[o.id] != null
            ? live[o.id]!
            : o,
    ];
  }

  /// Ends the drag claims on [ids]; those guides show their committed state.
  void _releaseGuides(List<String> ids) {
    if (ids.isEmpty) return;
    for (final id in ids) {
      _overlayClaims.remove(id);
    }
    overlays.value = _paintedOverlays();
  }

  void _armLiveTimer() {
    _liveTimer?.cancel();
    if (_overlayClaims.isEmpty || _disposed) return;
    _liveTimer = Timer(liveGuideTimeout, () {
      final at = now();
      _releaseGuides([
        for (final e in _overlayClaims.entries)
          if (at.difference(e.value.at) >= liveGuideTimeout) e.key,
      ]);
      _armLiveTimer();
    });
  }

  void _publishScene() {
    view.value = _scene.view;
    overlays.value = _paintedOverlays();
    sceneState.value = _scene;
  }

  void _emit(HubOutboundEvent e) {
    if (!_events.isClosed) _events.add(e);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _saveTimer?.cancel();
    _liveTimer?.cancel();
    _peekTimer?.cancel();
    _timer.dispose();
    await flush();
    await _events.close();
    view.dispose();
    overlays.dispose();
    peeking.dispose();
    sceneState.dispose();
    liveGapMs.dispose();
    poseEnded.dispose();
    reminderFired.dispose();
  }
}
