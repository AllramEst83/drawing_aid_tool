import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' show Rect;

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
/// - `layer.add {imageId}` -> `{id}`, `layer.set {id, x?, y?, scale?, rot?,
///   flipH?, flipV?, crop?, visible?}`, `layer.remove {id}`, `layer.reorder
///   {id, to}` (any role): the composite of up to [kMaxLayers] images, one
///   undoable step each; event `scene.layers {layers, by, rev, history}`.
///   `layer.live {id, seq, x?, y?, scale?, rot?, flipH?, flipV?}` (hot, no
///   reply): relayed to the other phones and applied to [layersLive] only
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

  /// The layers as drawn: `scene.layers`, replaced live while one is dragged.
  /// Only the composite listens.
  late final ValueNotifier<List<Layer>> layersLive = ValueNotifier(
    _scene.layers,
  );
  final Map<String, ({String device, DateTime at})> _layerClaims = {};
  final Map<String, (String, int)> _layerSeq = {};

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
    'layer.add': HubHandlerSpec(handler: _layerAdd),
    'layer.set': HubHandlerSpec(handler: _layerSet),
    'layer.remove': HubHandlerSpec(handler: _layerRemove),
    'layer.reorder': HubHandlerSpec(handler: _layerReorder),
    'stack.set': HubHandlerSpec(handler: _stackSet),
    'layer.live': HubHandlerSpec(hot: true, handler: _layerLive),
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
    'overlay.place': HubHandlerSpec(handler: _overlayPlace),
    'overlay.reorder': HubHandlerSpec(handler: _overlayReorder),
    'overlay.xlive': HubHandlerSpec(hot: true, handler: _overlayPlaceLive),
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
    _layerSeq.removeWhere((deviceId, _) => !onlineDeviceIds.contains(deviceId));
    _releaseLayers(
      _layerClaims.entries
          .where((e) => !onlineDeviceIds.contains(e.value.device))
          .map((e) => e.key)
          .toList(),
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
    await _loadSetups();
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
        final sized = await _sizedLayers(scene.layers);
        var anyImage = false;
        for (final l in sized) {
          if (await images.fileFor(l.imageId, 'full').exists()) {
            anyImage = true;
            break;
          }
        }
        if (sized.isNotEmpty && anyImage) {
          restored = scene.copyWith(layers: sized);
          if (restored.canvas == null &&
              sized.where((l) => l.sized).length > 1) {
            // A composite saved before the fixed canvas: its board is the
            // 16:9 area around the images, and the view starts from fit.
            final board = canvasAround(compositeFrame(sized)!);
            restored = restored.copyWith(
              layers: clampLayers(sized, board),
              canvas: board,
              view: ViewState.fit,
              crop: Crop.full,
            );
          }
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
    layersLive.value = restored.layers;
    sceneState.value = restored;
  }

  /// [list] without the guides that are invalid (known kind, bad params) or
  /// over the limit; kinds this build does not know are kept untouched.
  static List<OverlaySpec> cleanOverlays(List<OverlaySpec> list) {
    final out = <OverlaySpec>[];
    final ids = <String>{};
    final perImage = <String, int>{};
    for (final o in list) {
      // The limit is per image (the owner's layer); guides with no owner count
      // together. Six images can carry six times as many in all.
      final owner = o.layerId ?? '';
      if (out.length >= kMaxGuides * kMaxLayers || !ids.add(o.id)) continue;
      if ((perImage[owner] ?? 0) >= kMaxGuides) continue;
      perImage[owner] = (perImage[owner] ?? 0) + 1;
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

  /// What each image looks like when shown: its guides, values, view, crop and
  /// (for a composite) its layers, keyed by the image the composition started
  /// from. Autosaved with the scene; an image with no entry opens clean.
  final Map<String, SceneSnapshot> _setups = {};
  bool _setupsDirty = false;

  /// Whether [snap] is what a freshly shown [imageId] looks like: nothing to
  /// remember.
  static bool _isClean(SceneSnapshot snap) =>
      snap.layers.length == 1 &&
      snap.layers.single.isIdentity &&
      snap.view == ViewState.fit &&
      snap.crop == Crop.full &&
      snap.canvas == null &&
      snap.overlays.isEmpty &&
      snap.filters == Filters.off;

  /// Keeps the image on screen's setup, so showing it again brings it back.
  void _rememberCurrent() {
    final id = _scene.imageId;
    if (id == null) return;
    final snap = SceneSnapshot.of(_scene);
    if (_isClean(snap)) {
      if (_setups.remove(id) != null) _setupsDirty = true;
    } else if (_setups[id] != snap) {
      _setups[id] = snap;
      _setupsDirty = true;
    }
  }

  /// The setups on disk; damaged entries are skipped.
  Future<void> _loadSetups() async {
    _setups.clear();
    try {
      final raw = await db.loadSetupsJson();
      if (raw == null) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      for (final e in decoded.entries) {
        try {
          _setups[e.key as String] = SceneSnapshot.fromJson(e.value);
        } catch (_) {
          // One damaged entry must not lose the others.
        }
      }
    } catch (_) {
      // Unreadable: every image opens clean.
    }
  }

  Future<void> _saveOnce() async {
    if (!_dirty) return;
    _dirty = false;
    try {
      await db.saveSceneJson(
        jsonEncode(_scene.copyWith(timer: TimerState.off).toJson()),
        now().millisecondsSinceEpoch,
      );
      if (_setupsDirty) {
        _setupsDirty = false;
        await db.saveSetupsJson(
          jsonEncode({
            for (final e in _setups.entries) e.key: e.value.toJson(),
          }),
          now().millisecondsSinceEpoch,
        );
      }
    } catch (_) {
      // Keep the change and try again, unless the app is shutting down.
      _dirty = true;
      _setupsDirty = true;
      if (!_disposed) {
        _saveTimer?.cancel();
        _saveTimer = Timer(saveDebounce, () => unawaited(flush()));
      }
    }
  }

  void _scheduleSave() {
    _rememberCurrent();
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
    // Leaving an image keeps how it was set up; arriving brings its own
    // setup back, or opens it clean (no guides, default values).
    _rememberCurrent();
    final saved = _setups[image.id];
    final Scene next;
    if (saved != null && saved.imageId == image.id) {
      next = saved
          .applyTo(_scene, rev: _scene.rev)
          .copyWith(
            background: _scene.background,
            crop: _safeCrop(saved.crop),
            overlays: cleanOverlays(saved.overlays),
          );
    } else {
      next = _scene.copyWith(
        layers: [Layer.fit('L1', image.id, image.w, image.h)],
        view: ViewState.fit,
        crop: Crop.full,
        clearCanvas: true,
        overlays: const [],
        filters: Filters.off,
      );
    }
    final data = <String, Object?>{
      'imageId': image.id,
      'layers': [for (final l in next.layers) l.toJson()],
      'w': image.w,
      'h': image.h,
      'v': next.view.toJson(),
      'crop': next.crop.toJson(),
      // The whole setup, so phones show the same guides and values.
      'scene': next.toJson(),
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
    if (_setups.remove(imageId) != null) _setupsDirty = true;
    final purged = _history.purgeImage(imageId);
    final shown = _scene.layers.any((l) => l.imageId == imageId);
    final remaining = [
      for (final l in _scene.layers)
        if (l.imageId != imageId) l,
    ];
    if (shown && remaining.isNotEmpty) {
      // Other images stay: only this layer goes.
      final stay = _guidesStaying(remaining);
      _scene = _scene.copyWith(
        layers: remaining,
        crop: Crop.full,
        overlays: stay,
        rev: _scene.rev + 1,
      );
      _committed = SceneSnapshot.of(_scene);
      _imageRev = _scene.rev;
      _publishScene();
      _emit(
        HubOutboundEvent.broadcast(
          module: id,
          kind: 'scene.layers',
          data: {
            'layers': [for (final l in remaining) l.toJson()],
            'crop': Crop.full.toJson(),
            'overlays': [for (final o in stay) o.toJson()],
            'rev': _scene.rev,
            'by': DeviceInfo.tv.id,
            'history': _counts,
          },
        ),
      );
      _scheduleSave();
      return;
    }
    if (!shown) {
      if (_setupsDirty) _scheduleSave();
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
    // A guide belongs to one image: the one named, else the first.
    final ownerArg = call.args['layerId'];
    String? owner;
    if (ownerArg != null) {
      if (ownerArg is! String || !_scene.layers.any((l) => l.id == ownerArg)) {
        throw const HubError(HubErrorCode.invalid, 'Unknown image');
      }
      owner = ownerArg;
    } else if (_scene.layers.isNotEmpty) {
      owner = _scene.layers.first.id;
    }
    final mine = owner == null
        ? _scene.overlays.length
        : guidesOf(_scene.layers, _scene.overlays, owner).length;
    if (mine >= kMaxGuides) {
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
      layerId: owner,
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

  /// Reads `tx`, `ty`, `s`, `r` from [args] onto [from]; null when one is not
  /// a finite number.
  static GuidePlacement? _placementArgs(
    GuidePlacement from,
    Map<String, Object?> args,
  ) {
    double? pick(String key, double current) {
      if (!args.containsKey(key)) return current;
      final v = args[key];
      return v is num && v.isFinite ? v.toDouble() : null;
    }

    final tx = pick('tx', from.tx);
    final ty = pick('ty', from.ty);
    final ts = pick('s', from.ts);
    final tr = pick('r', from.tr);
    if (tx == null || ty == null || ts == null || tr == null) return null;
    return GuidePlacement(tx: tx, ty: ty, ts: ts, tr: tr).clamped;
  }

  /// Moves, scales or turns a guide on its image, locks or hides it: one
  /// undoable step. Measuring tools carry the move into their points.
  Future<Object?> _overlayPlace(HubCall call) async {
    final old = _findOverlay(call.args['id']);
    final placement = _placementArgs(old.placement, call.args);
    if (placement == null) {
      throw const HubError(HubErrorCode.invalid, 'Invalid placement');
    }
    final lockedArg = call.args['locked'];
    final visibleArg = call.args['visible'];
    if ((lockedArg != null && lockedArg is! bool) ||
        (visibleArg != null && visibleArg is! bool)) {
      throw const HubError(
        HubErrorCode.invalid,
        'locked and visible are bools',
      );
    }
    var next = old.copyWith(
      placement: placement,
      locked: lockedArg as bool?,
      visible: visibleArg as bool?,
    );
    final baked = bakedParams(next, guideLocalSize(_scene, next));
    if (baked != null && !placement.isIdentity) {
      next = next.copyWith(params: baked, placement: GuidePlacement.identity);
    }
    _releaseGuides([old.id]);
    if (next == old) return {'rev': _scene.rev};
    commit(
      _scene.copyWith(
        overlays: [for (final o in _scene.overlays) o.id == old.id ? next : o],
      ),
      by: call.device.id,
      label: 'Guide placed',
      kind: 'overlay.placed',
      data: {'overlay': next.toJson()},
    );
    return {'rev': _scene.rev};
  }

  /// Hot path for a guide being moved: the placement only, relayed first, no
  /// database. The closing `overlay.place` records the one history step.
  Future<Object?> _overlayPlaceLive(HubCall call) async {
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
    if (index < 0 || shown[index].locked) return null;
    final placement = _placementArgs(shown[index].placement, call.args);
    if (placement == null) return null;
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
        rawFrameType: 'overlay.xlive',
        data: {
          'by': deviceId,
          'id': overlayId,
          'seq': seq,
          'xf': placement.toJson(),
        },
        excludeConnectionId: call.connectionId,
      ),
    );
    overlays.value = [
      for (var i = 0; i < shown.length; i++)
        i == index ? shown[i].copyWith(placement: placement) : shown[i],
    ];
    return null;
  }

  /// Moves a guide to position `to` among its image's guides (0 is the back).
  /// The other images' guides keep their places.
  Future<Object?> _overlayReorder(HubCall call) async {
    final old = _findOverlay(call.args['id']);
    final to = call.args['to'];
    final owner = overlayOwner(_scene.layers, old)?.id;
    final mine = [
      for (final o in _scene.overlays)
        if (overlayOwner(_scene.layers, o)?.id == owner) o,
    ];
    if (to is! int || to < 0 || to >= mine.length) {
      throw const HubError(HubErrorCode.invalid, 'Invalid position');
    }
    final order = [
      for (final o in mine)
        if (o.id != old.id) o,
    ]..insert(to, old);
    var k = 0;
    final list = [
      for (final o in _scene.overlays)
        if (overlayOwner(_scene.layers, o)?.id == owner) order[k++] else o,
    ];
    if (listEquals(list, _scene.overlays)) return {'rev': _scene.rev};
    commit(
      _scene.copyWith(overlays: list),
      by: call.device.id,
      label: 'Guide order changed',
      kind: 'overlay.reordered',
      data: {
        'overlays': [for (final o in list) o.toJson()],
      },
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

  // ---- Layers ----

  /// [layers] with the stored size filled in for layers that do not know it
  /// yet (a scene saved before layers existed).
  Future<List<Layer>> _sizedLayers(List<Layer> layers) async {
    final out = <Layer>[];
    for (final l in layers) {
      if (l.sized) {
        out.add(l);
        continue;
      }
      final info = await images.byId(l.imageId);
      out.add(
        info == null
            ? l
            : Layer.fit(
                l.id,
                l.imageId,
                info.w,
                info.h,
              ).copyWith(crop: l.crop, visible: l.visible),
      );
    }
    return out;
  }

  static double? _finite(Object? v, double min, double max) {
    if (v is! num) return null;
    final d = v.toDouble();
    return d.isFinite && d >= min && d <= max ? d : null;
  }

  /// [l] with the fields in [args] applied; null when one is invalid.
  /// [live] frames carry only the geometry.
  static Layer? _withFields(Layer l, Map<String, Object?> args, bool live) {
    var next = l;
    if (args.containsKey('x')) {
      final v = _finite(args['x'], -1e6, 1e6);
      if (v == null) return null;
      next = next.copyWith(x: v);
    }
    if (args.containsKey('y')) {
      final v = _finite(args['y'], -1e6, 1e6);
      if (v == null) return null;
      next = next.copyWith(y: v);
    }
    if (args.containsKey('scale')) {
      final v = _finite(args['scale'], 0.01, 100);
      if (v == null) return null;
      next = next.copyWith(scale: v);
    }
    if (args.containsKey('rot')) {
      final v = _finite(args['rot'], -10000, 10000);
      if (v == null) return null;
      next = next.copyWith(rot: v);
    }
    for (final key in ['flipH', 'flipV']) {
      if (!args.containsKey(key)) continue;
      final v = args[key];
      if (v is! bool) return null;
      next = key == 'flipH' ? next.copyWith(flipH: v) : next.copyWith(flipV: v);
    }
    if (!live) {
      if (args.containsKey('visible')) {
        final v = args['visible'];
        if (v is! bool) return null;
        next = next.copyWith(visible: v);
      }
      if (args.containsKey('crop')) {
        final raw = args['crop'];
        if (raw is! Map) return null;
        double n(String k) {
          final v = raw[k];
          return v is num ? v.toDouble() : double.nan;
        }

        final c = clampCrop(n('x'), n('y'), n('w'), n('h'));
        if (c == null) return null;
        next = next.copyWith(crop: c);
      }
    }
    return next;
  }

  /// Applies a changed layer list as one undoable step. A crop of the whole
  /// composite no longer fits when the frame changed, so it resets. With a
  /// canvas, every layer keeps its centre on it, and a [newCanvas] (the first
  /// time a second image joins) starts the view again from fit.
  Object? _commitLayers(
    List<Layer> next, {
    required String by,
    required String label,
    Map<String, Object?> extra = const {},
    Rect? newCanvas,
    bool dropCanvas = false,
    List<OverlaySpec>? stacked,
  }) {
    final canvas = dropCanvas ? null : (newCanvas ?? _scene.canvas);
    final before = sceneFrame(_scene.layers, _scene.canvas);
    final after = sceneFrame(next, canvas);
    final frameChanged = before != after;
    final crop = frameChanged ? Crop.full : _scene.crop;
    final placed = canvas == null ? next : clampLayers(next, canvas);
    final guides = stacked ?? _guidesStaying(placed);
    final startsOver = newCanvas != null || dropCanvas;
    final nextView = startsOver ? ViewState.fit : _scene.view;
    _layerClaims.clear();
    commit(
      _scene.copyWith(
        layers: placed,
        crop: crop,
        canvas: canvas,
        clearCanvas: canvas == null,
        view: nextView,
        overlays: guides,
      ),
      by: by,
      label: label,
      kind: 'scene.layers',
      data: {
        'layers': [for (final l in placed) l.toJson()],
        'crop': crop.toJson(),
        if (!listEquals(guides, _scene.overlays))
          'overlays': [for (final o in guides) o.toJson()],
        // A key with null says the board is gone.
        if (canvas != null || dropCanvas)
          'canvas': canvas == null ? null : rectToJson(canvas),
        if (startsOver) 'v': ViewState.fit.toJson(),
        ...extra,
      },
    );
    return {'rev': _scene.rev, ...extra};
  }

  /// The guides that stay when the layers become [next]: those whose image is
  /// still there. A guide goes with its image.
  List<OverlaySpec> _guidesStaying(List<Layer> next) {
    final ids = {for (final l in next) l.id};
    return [
      for (final o in _scene.overlays)
        if (overlayOwner(_scene.layers, o) case final owner?
            when ids.contains(owner.id))
          // A guide that sat under an image that is gone goes back on top.
          o.under != null && !ids.contains(o.under)
              ? o.copyWith(clearUnder: true)
              : o,
    ];
  }

  Layer _layerById(String id) {
    final i = _scene.layers.indexWhere((l) => l.id == id);
    if (i < 0) throw const HubError(HubErrorCode.notFound, 'Unknown layer');
    return _scene.layers[i];
  }

  String _layerIdArg(HubCall call) {
    final raw = call.args['id'];
    if (raw is! String || raw.isEmpty) {
      throw const HubError(HubErrorCode.invalid, 'id is missing');
    }
    return raw;
  }

  Future<Object?> _layerAdd(HubCall call) async {
    final raw = call.args['imageId'];
    if (raw is! String || raw.isEmpty) {
      throw const HubError(HubErrorCode.invalid, 'imageId is missing');
    }
    if (_scene.layers.isEmpty) {
      // Nothing on the canvas yet: the image becomes the base layer.
      await _selectId(raw, call.device.id);
      return {'id': 'L1', 'rev': _scene.rev};
    }
    if (_scene.layers.length >= kMaxLayers) {
      throw const HubError(
        HubErrorCode.conflict,
        'A composite holds up to 6 images',
      );
    }
    final image = await images.byId(raw);
    if (image == null || !await images.fileFor(image.id, 'full').exists()) {
      throw const HubError(HubErrorCode.notFound, 'Unknown image');
    }
    final base = await _sizedLayers(_scene.layers);
    // Look again with no await before the update.
    if (_deletedIds.contains(image.id) ||
        !images.fileFor(image.id, 'full').existsSync()) {
      throw const HubError(HubErrorCode.notFound, 'Image was deleted');
    }
    if (_scene.layers.length >= kMaxLayers) {
      throw const HubError(
        HubErrorCode.conflict,
        'A composite holds up to 6 images',
      );
    }
    final baseFrame =
        compositeFrame(base) ??
        Rect.fromLTWH(0, 0, image.w.toDouble(), image.h.toDouble());
    // The first time a second image joins, the board is fixed: the 16:9 area
    // around what is there. From then on it never moves or resizes.
    final board = _scene.canvas ?? canvasAround(baseFrame);
    final (x, y, scale) = placeNewLayer(board, image.w, image.h, base.length);
    final layer = Layer(
      id: nextLayerId(base),
      imageId: image.id,
      iw: image.w,
      ih: image.h,
      x: x,
      y: y,
      scale: scale,
    );
    final result = _commitLayers(
      [...base, layer],
      by: call.device.id,
      label: 'Image added',
      extra: {'id': layer.id},
      newCanvas: _scene.canvas == null ? board : null,
    );
    try {
      await db.touchImage(image.id, now().millisecondsSinceEpoch);
    } catch (_) {}
    return result;
  }

  Future<Object?> _layerSet(HubCall call) async {
    final id = _layerIdArg(call);
    final old = _layerById(id);
    var next = _withFields(old, call.args, false);
    if (next == null) {
      throw const HubError(HubErrorCode.invalid, 'Invalid layer');
    }
    final board = _scene.canvas;
    if (board != null) next = clampLayer(next, board);
    if (next == old) {
      _layerClaims.remove(id);
      layersLive.value = _scene.layers;
      return {'rev': _scene.rev};
    }
    return _commitLayers(
      [
        for (final l in _scene.layers)
          if (l.id == id) next else l,
      ],
      by: call.device.id,
      label: 'Layer changed',
    );
  }

  Future<Object?> _layerRemove(HubCall call) async {
    final id = _layerIdArg(call);
    _layerById(id);
    final next = [
      for (final l in _scene.layers)
        if (l.id != id) l,
    ];
    if (next.isEmpty) {
      throw const HubError(
        HubErrorCode.invalid,
        'The last image cannot be removed',
      );
    }
    return _commitLayers(
      next,
      by: call.device.id,
      label: 'Image removed',
      // One image left is a plain image again: no board, the view refits.
      dropCanvas: next.length == 1 && _scene.canvas != null,
    );
  }

  Future<Object?> _layerReorder(HubCall call) async {
    final id = _layerIdArg(call);
    final layer = _layerById(id);
    final to = call.args['to'];
    if (to is! int || to < 0 || to >= _scene.layers.length) {
      throw const HubError(HubErrorCode.invalid, 'Invalid position');
    }
    final list = [
      for (final l in _scene.layers)
        if (l.id != id) l,
    ]..insert(to, layer);
    if (listEquals(list, _scene.layers)) return {'rev': _scene.rev};
    return _commitLayers(list, by: call.device.id, label: 'Order changed');
  }

  /// Puts images and guides in one order, back to front: `order` names every
  /// layer and guide once. Images take the order they appear in; each guide
  /// sits just beneath the next image above it (or on top of all).
  Future<Object?> _stackSet(HubCall call) async {
    final raw = call.args['order'];
    if (raw is! List || raw.any((e) => e is! String)) {
      throw const HubError(HubErrorCode.invalid, 'Invalid order');
    }
    final next = restack(_scene.layers, _scene.overlays, [
      for (final e in raw) e as String,
    ]);
    if (next == null) {
      throw const HubError(HubErrorCode.invalid, 'Invalid order');
    }
    if (listEquals(next.layers, _scene.layers) &&
        listEquals(next.overlays, _scene.overlays)) {
      return {'rev': _scene.rev};
    }
    return _commitLayers(
      next.layers,
      by: call.device.id,
      label: 'Order changed',
      stacked: next.overlays,
    );
  }

  /// Hot path for a dragged layer: no `await`, no database, relay first. The
  /// closing `layer.set` records the one history step.
  Future<Object?> _layerLive(HubCall call) async {
    if (_disposed) return null;
    final deviceId = call.device.id;
    final seq = call.args['seq'];
    if (seq is! int || seq < 0 || seq > _maxSeq) return null;
    final known = _layerSeq[deviceId];
    final last = known != null && known.$1 == call.connectionId
        ? known.$2
        : null;
    if (last != null && seq <= last) return null;
    final layerId = call.args['id'];
    if (layerId is! String) return null;
    final shown = layersLive.value;
    final index = shown.indexWhere((l) => l.id == layerId);
    if (index < 0) return null;
    var next = _withFields(shown[index], call.args, true);
    if (next == null) return null;
    final board = _scene.canvas;
    if (board != null) next = clampLayer(next, board);
    _layerSeq[deviceId] = (call.connectionId, seq);

    final at = now();
    final claim = _layerClaims[layerId];
    if (claim != null && claim.device != deviceId) {
      final age = at.difference(claim.at);
      if (!age.isNegative && age < claimWindow) return null;
    }
    _layerClaims[layerId] = (device: deviceId, at: at);
    _armLiveTimer();

    _events.add(
      HubOutboundEvent.unrevisioned(
        module: id,
        rawFrameType: 'layer.live',
        data: {
          'by': deviceId,
          'id': layerId,
          'seq': seq,
          'x': next.x,
          'y': next.y,
          'scale': next.scale,
          'rot': next.rot,
          'flipH': next.flipH,
          'flipV': next.flipV,
        },
        excludeConnectionId: call.connectionId,
      ),
    );
    layersLive.value = [
      for (var i = 0; i < shown.length; i++) i == index ? next : shown[i],
    ];
    return null;
  }

  /// Snaps the dragged layers [ids] back to their committed geometry.
  void _releaseLayers(List<String> ids) {
    if (ids.isEmpty || _disposed) return;
    for (final id in ids) {
      _layerClaims.remove(id);
    }
    layersLive.value = _scene.layers;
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
    _layerClaims.clear();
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

  /// Which images the scene shows now and how many named scenes use each
  /// (the manage view).
  Future<Map<String, ({bool onScreen, int scenes})>> imageUsage() async {
    final onScreen = {for (final l in _scene.layers) l.imageId};
    final scenes = <String, int>{};
    for (final row in await db.allSavedScenes()) {
      try {
        final ids = {
          for (final l in SceneSnapshot.fromJson(jsonDecode(row.json)).layers)
            l.imageId,
        };
        for (final id in ids) {
          scenes[id] = (scenes[id] ?? 0) + 1;
        }
      } catch (_) {
        // A damaged saved scene uses nothing.
      }
    }
    return {
      for (final id in {...onScreen, ...scenes.keys})
        id: (onScreen: onScreen.contains(id), scenes: scenes[id] ?? 0),
    };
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
      var layerCount = 0;
      var missing = true;
      try {
        final snap = SceneSnapshot.fromJson(jsonDecode(row.json));
        imageId = snap.imageId;
        layerCount = snap.layers.length;
        missing =
            snap.layers.isEmpty ||
            snap.layers.any((l) => !_imageExists(l.imageId));
      } catch (_) {}
      out.add({
        'id': row.id,
        'name': row.name,
        'imageId': imageId,
        'layers': layerCount,
        'updatedAt': row.updatedAt,
        'missing': missing,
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
    if (imageId == null) {
      throw const HubError(HubErrorCode.notFound, 'The image is missing');
    }
    // A layer whose image is gone stays as a placeholder; at least one image
    // must still exist.
    final sizedLayers = await _sizedLayers(snap.layers);
    snap = SceneSnapshot(
      layers: sizedLayers,
      view: snap.view,
      crop: snap.crop,
      canvas: snap.canvas,
      overlays: snap.overlays,
      filters: snap.filters,
      background: snap.background,
    );
    // Look again with no await before the update.
    if (!snap.layers.any((l) => _imageExists(l.imageId))) {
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
    if ((_overlayClaims.isEmpty && _layerClaims.isEmpty) || _disposed) return;
    _liveTimer = Timer(liveGuideTimeout, () {
      final at = now();
      _releaseGuides([
        for (final e in _overlayClaims.entries)
          if (at.difference(e.value.at) >= liveGuideTimeout) e.key,
      ]);
      _releaseLayers([
        for (final e in _layerClaims.entries)
          if (at.difference(e.value.at) >= liveGuideTimeout) e.key,
      ]);
      _armLiveTimer();
    });
  }

  void _publishScene() {
    view.value = _scene.view;
    overlays.value = _paintedOverlays();
    layersLive.value = _scene.layers;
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
    layersLive.dispose();
    peeking.dispose();
    sceneState.dispose();
    liveGapMs.dispose();
    poseEnded.dispose();
    reminderFired.dispose();
  }
}
