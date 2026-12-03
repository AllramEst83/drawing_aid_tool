import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../lan/hub_client.dart';
import '../lan/protocol.dart';
import '../timer_display.dart';
import '../tv/server/hub_module.dart';
import 'images/uploader.dart';
import 'library/thumb_cache.dart';
import 'picker/picker_state.dart';

/// Sends a hot frame (no reply expected).
typedef FrameSender = void Function(String type, Map<String, Object?> fields);

/// Phone-side reactive state on top of [HubClient]: the paired devices list
/// (`devices` module), this phone's own device and role, and the scene the TV
/// shows (`scene` module).
class PhoneAppController extends ChangeNotifier {
  PhoneAppController({
    required this.client,
    FrameSender? sendFrame,
    Future<Map<String, dynamic>> Function(String, Map<String, Object?>)?
    sendRequest,
    ThumbFetcher? fetchThumb,
    DateTime Function()? now,
    int Function()? tvNowMs,
  }) : _fetchThumbOverride = fetchThumb,
       _tvNowOverride = tvNowMs,
       _now = now ?? DateTime.now,
       _sendFrame = sendFrame ?? client.sendFireAndForget,
       _request = sendRequest ?? ((t, a) => client.request(t, a)),
       _requestLong =
           sendRequest ??
           ((t, a) => client.request(t, a, const Duration(seconds: 30))) {
    client.state.addListener(_onClientState);
    // A picked image and a picked guide exclude each other.
    selectedLayer.addListener(() {
      if (selectedLayer.value != null && selectedGuide.value != null) {
        selectedGuide.value = null;
      }
    });
    selectedGuide.addListener(() {
      if (selectedGuide.value != null && selectedLayer.value != null) {
        selectedLayer.value = null;
      }
    });
    _setCounts(const {'undo': 0, 'redo': 0});
    _snapSub = client.snapshots.listen(_onSnapshot);
    _evSub = client.events.listen(_onEvent);
    uploader.addListener(_onUploads);
    final snap = client.lastSnapshot;
    if (snap != null) _onSnapshot(snap);
  }

  final HubClient client;
  final DateTime Function() _now;
  final int Function()? _tvNowOverride;

  /// The TV's epoch milliseconds now (phone clock plus the clock offset);
  /// every countdown is `endsAt - tvNowMs()`.
  int tvNowMs() => _tvNowOverride?.call() ?? client.tvNowMs();

  /// Bumped when the displayed second of the session timer changes (and when
  /// the timer changes): countdown widgets listen to it.
  ///
  /// The one-shot display timer only runs while something listens, so a
  /// screen without a countdown costs nothing.
  late final _TickNotifier _tick = _TickNotifier(_syncTimer);
  ValueListenable<int> get timerTick => _tick;
  late final SecondTicker _timerTicker = SecondTicker(
    delay: () => msUntilNextSecond(scene.timer, tvNowMs()),
    onTick: () {
      if (!_disposed) _tick.value++;
    },
  );

  void _syncTimer() {
    if (_disposed) return;
    if (_tick.listened) {
      _timerTicker.rearm();
    } else {
      _timerTicker.dispose();
    }
  }

  /// A timer change: the displayed value is new, and the ticker follows it.
  void _timerChanged() {
    if (_disposed) return;
    _tick.value++;
    _syncTimer();
  }

  final FrameSender _sendFrame;
  final Future<Map<String, dynamic>> Function(String, Map<String, Object?>)
  _request;

  /// Same, with a 30 s timeout for requests that can run long (cleanup).
  final Future<Map<String, dynamic>> Function(String, Map<String, Object?>)
  _requestLong;

  /// Uploads from this phone to the TV library.
  late final ImageUploader uploader = ImageUploader(client: client);

  /// Library thumbnails fetched with the token header, 200 kept in memory.
  late final ThumbCache thumbs = ThumbCache(
    fetch: _fetchThumbOverride ?? _fetchThumb,
  );
  final ThumbFetcher? _fetchThumbOverride;

  /// Bumped when the library changed on the TV (added, updated, deleted,
  /// albums): open lists reload.
  final ValueNotifier<int> libraryRevision = ValueNotifier(0);

  /// Bumped when the TV broadcast `library.full`.
  final ValueNotifier<int> libraryFullSignal = ValueNotifier(0);
  StreamSubscription<Map<String, dynamic>>? _snapSub;
  StreamSubscription<Map<String, dynamic>>? _evSub;

  List<DeviceInfo> devices = const [];

  /// Short messages for the screen ("Anna's phone changed the image"): one
  /// per other phone at most every [toastGap].
  Stream<String> get toasts => _toasts.stream;
  final _toasts = StreamController<String>.broadcast();
  static const toastGap = Duration(seconds: 5);
  final Map<String, DateTime> _lastToast = {};

  /// Undo and redo for the top bar, enabled from the TV's history counts.
  final ValueNotifier<HistoryActions?> history = ValueNotifier(null);

  /// Bumped when a named scene was saved or deleted (open lists reload).
  final ValueNotifier<int> scenesRevision = ValueNotifier(0);

  int _undoCount = 0;
  int _redoCount = 0;

  /// The scene the TV shows, from the snapshot and events. Its `view` is kept
  /// current too, but listen to [view] for per-frame changes.
  Scene get scene => _scene;
  set scene(Scene next) {
    final layersChanged = !listEquals(_scene.layers, next.layers);
    _scene = next;
    // A picked guide that is gone is no longer picked.
    final pickedGuide = selectedGuide.value;
    if (pickedGuide != null && !next.overlays.any((o) => o.id == pickedGuide)) {
      selectedGuide.value = null;
    }
    // New layers from the TV replace whatever was being dragged.
    if (layersChanged) {
      liveLayers.value = next.layers;
      final sel = selectedLayer.value;
      if (sel != null &&
          (next.layers.length < 2 || !next.layers.any((l) => l.id == sel))) {
        selectedLayer.value = null;
      }
    }
  }

  Scene _scene = const Scene();

  /// The live view of the preview. Local gestures write it directly; remote
  /// changes are applied unless [gestureActive].
  final ValueNotifier<ViewState> view = ValueNotifier(ViewState.fit);

  /// The overlays as painted: `scene.overlays`, replaced live while a guide
  /// is dragged here or on another phone. Only the overlay painter listens.
  final ValueNotifier<List<OverlaySpec>> liveOverlays = ValueNotifier(const []);

  /// The layers as drawn on the phone: the scene's, with another phone's
  /// live drag applied. Only the composite listens.
  final ValueNotifier<List<Layer>> liveLayers = ValueNotifier(const []);

  /// The layer the gestures move (phone only; the TV never sees it), or null
  /// when gestures move the whole view.
  final ValueNotifier<String?> selectedLayer = ValueNotifier(null);

  /// The guide picked on the canvas or in the layers drawer, if any. Picking a
  /// guide leaves no image picked, and the other way round.
  final ValueNotifier<String?> selectedGuide = ValueNotifier(null);
  int _layerSeq = 0;

  /// The guide whose editor is open (null when none). A custom-lines guide
  /// being edited shows endpoint handles on the preview.
  final ValueNotifier<String?> editingGuide = ValueNotifier(null);

  /// True while taps on the preview place the next point of the guide being
  /// edited (angle, ruler, pins).
  final ValueNotifier<bool> placing = ValueNotifier(false);

  /// Points tapped so far for a tool that needs several before it changes
  /// (normalized image coordinates).
  final ValueNotifier<List<ui.Offset>> pendingPoints = ValueNotifier(const []);

  /// The handle (pin, segment end, ...) last grabbed on the preview.
  final ValueNotifier<int?> selectedHandle = ValueNotifier(null);

  /// True while a finger is down on the preview: remote views are ignored so
  /// the image stays under the fingers.
  bool gestureActive = false;

  /// The colour picker and palette: phone-local, nothing here is sent.
  late final PickerController picker = PickerController(crop: () => scene.crop);

  /// Drops a pin at the last picked point on a `pins` guide (created when
  /// there is none). The only TV request the picker makes.
  bool _marking = false;

  Future<bool> markPickOnTv() async {
    final at = picker.reading?.point;
    if (at == null || _marking) return false;
    _marking = true;
    try {
      final point = {'x': at.dx, 'y': at.dy};
      OverlaySpec? room;
      var anyPins = false;
      for (final o in scene.overlays) {
        if (o.kind != 'pins') continue;
        anyPins = true;
        final n = o.params['pins'] is List
            ? (o.params['pins'] as List).length
            : 0;
        if (n < kMaxPins) {
          room = o;
          break;
        }
      }
      bool ok;
      if (room == null) {
        if (anyPins) {
          _say('Pin limit reached ($kMaxPins)');
          return false;
        }
        if (scene.overlays.length >= kMaxGuides) {
          _say('Guide limit reached ($kMaxGuides)');
          return false;
        }
        final id = await addGuide(
          'pins',
          params: {
            'pins': [point],
          },
        );
        ok = id != null;
      } else {
        final list = [
          if (room.params['pins'] is List) ...(room.params['pins'] as List),
        ];
        ok = await updateGuide(room.id, {
          'pins': [...list, point],
        });
      }
      // A refused or unreachable request already said why.
      if (ok) _say('Pin added');
      return ok;
    } finally {
      _marking = false;
    }
  }

  int _seq = 0;
  bool _selecting = false;
  bool _disposed = false;
  final Set<UploadItem> _seenUploads = {};

  DeviceInfo? get me => client.state.value.device;
  bool get isOwner => me?.isOwner ?? false;

  void _onSnapshot(Map<String, dynamic> snap) {
    final modules = snap['modules'];
    final devs = modules is Map ? modules['devices'] : null;
    if (devs is Map) _applyDevices(devs['devices']);
    final st = modules is Map ? modules['settings'] : null;
    if (st is Map) _applyTvSettings(st['settings']);
    final sc = modules is Map ? modules['scene'] : null;
    if (sc is Map) {
      _applyScene(sc['scene']);
      _setCounts(sc['history']);
      _clearRemotePeekers();
      _unknownHolder = sc['peeking'] == true;
      _updatePeek();
    }
    notifyListeners();
  }

  /// Feeds one snapshot as if it had arrived (tests).
  @visibleForTesting
  void debugHandleSnapshot(Map<String, dynamic> snap) => _onSnapshot(snap);

  /// Feeds one TV frame as if it had arrived (tests).
  @visibleForTesting
  void debugHandleEvent(Map<String, dynamic> frame) => _onEvent(frame);

  void _onEvent(Map<String, dynamic> frame) {
    final type = frame['t'];
    if (type == 'view.live') {
      _applyRemoteView(frame['v']);
      return;
    }
    if (type == 'filters.peek') {
      _applyRemotePeek(frame['by'], frame['on'], frame['peeking']);
      return;
    }
    if (type == 'overlay.live') {
      _applyRemoteGuide(frame['id'], frame['params']);
      return;
    }
    if (type == 'overlay.xlive') {
      _applyRemotePlacement(frame['id'], frame['xf']);
      return;
    }
    if (type == 'layer.live') {
      _applyRemoteLayer(frame);
      return;
    }
    if (type != 'event') return;
    final data = frame['data'];
    if (frame['module'] == 'scene' && data is Map) {
      _setCounts(data['history']);
    }
    switch ((frame['module'], frame['kind'])) {
      case ('scene', 'overlay.added') when data is Map:
        _toastFor(data['by'], 'the guides');
        try {
          final spec = OverlaySpec.fromJson(data['overlay']);
          _setOverlays([
            for (final o in scene.overlays)
              if (o.id != spec.id) o,
            spec,
          ], rev: data['rev']);
        } on FormatException {
          return;
        }
        notifyListeners();
      case ('scene', 'overlay.placed') when data is Map:
        _toastFor(data['by'], 'the guides');
        try {
          final spec = OverlaySpec.fromJson(data['overlay']);
          _draggingGuides.remove(spec.id);
          _setOverlays([
            for (final o in scene.overlays)
              if (o.id == spec.id) spec else o,
          ], rev: data['rev']);
        } on FormatException {
          return;
        }
        notifyListeners();
      case ('scene', 'overlay.reordered') when data is Map:
        _toastFor(data['by'], 'the guides');
        final raw = data['overlays'];
        if (raw is! List) return;
        try {
          _setOverlays([
            for (var i = 0; i < raw.length; i++)
              OverlaySpec.fromJson(raw[i], i),
          ], rev: data['rev']);
        } on FormatException {
          return;
        }
        notifyListeners();
      case ('scene', 'overlay.updated') when data is Map:
        _toastFor(data['by'], 'the guides');
        final id = data['id'];
        final params = data['params'];
        if (id == editingGuide.value && pendingPoints.value.isNotEmpty) {
          pendingPoints.value = const [];
        }
        if (id is String && params is Map) {
          _setOverlays([
            for (final o in scene.overlays)
              if (o.id == id)
                o.copyWith(params: Map<String, dynamic>.from(params))
              else
                o,
          ], rev: data['rev']);
          notifyListeners();
        }
      case ('scene', 'overlay.removed') when data is Map:
        _toastFor(data['by'], 'the guides');
        _draggingGuides.remove(data['id']);
        _pendingGuideLive.remove(data['id']);
        _setOverlays([
          for (final o in scene.overlays)
            if (o.id != data['id']) o,
        ], rev: data['rev']);
        if (editingGuide.value == data['id']) _endEditing();
        notifyListeners();
      case ('scene', 'overlay.cleared') when data is Map:
        _toastFor(data['by'], 'the guides');
        _clearDrags();
        _setOverlays(const [], rev: data['rev']);
        _endEditing();
        notifyListeners();
      case ('scene', 'filters.changed') when data is Map:
        _toastFor(data['by'], 'the filters');
        final tv = Filters.fromJson(data['filters']);
        _tvFilters = tv;
        // Our own change is already shown; a newer local drag must not jump.
        final mine = data['by'] == me?.id;
        scene = scene.copyWith(
          filters: mine ? scene.filters : tv,
          rev: _rev(data['rev']),
        );
        notifyListeners();
      case ('scene', 'guides.changed') when data is Map:
        _toastFor(data['by'], 'the guides');
        scene = scene.copyWith(
          guidesHidden: data['hidden'] == true,
          rev: _rev(data['rev']),
        );
        notifyListeners();
      case ('settings', 'settings.changed') when data is Map:
        _applyTvSettings(data['settings']);
        notifyListeners();
      case ('devices', 'devices.changed') when data is Map:
        _applyDevices(data['devices']);
        notifyListeners();
      case ('library', 'library.deleted') when data is Map:
        final id = data['id'];
        if (id is String) thumbs.evict(id);
        libraryRevision.value++;
      case ('library', 'library.added') ||
          ('library', 'library.updated') ||
          ('library', 'library.albums.changed'):
        libraryRevision.value++;
      case ('library', 'library.full'):
        libraryFullSignal.value++;
      case ('scene', 'scene.layers') when data is Map:
        _toastFor(data['by'], 'the images');
        final layers = _parseLayers(data['layers']);
        if (layers == null) {
          // Malformed: ask the TV for the whole state again.
          _sendFrame('sync', {'sinceRev': client.lastRev});
          return;
        }
        var crop = scene.crop;
        final rawCrop = data['crop'];
        if (rawCrop is Map) {
          try {
            crop = Crop.fromJson(rawCrop);
          } on FormatException {
            // Keep the crop we have.
          }
        }
        // `canvas` present and null: the board is gone (one image left).
        final board = data.containsKey('canvas')
            ? rectFromJson(data['canvas'])
            : scene.canvas;
        scene = scene.copyWith(
          layers: layers,
          crop: crop,
          canvas: board,
          clearCanvas: board == null,
          rev: _rev(data['rev']),
        );
        liveLayers.value = layers;
        // Guides go with their image: the TV says which stay.
        final stay = data['overlays'];
        if (stay is List) {
          try {
            _setOverlays([
              for (var i = 0; i < stay.length; i++)
                OverlaySpec.fromJson(stay[i], i),
            ], rev: data['rev']);
          } on FormatException {
            // Keep what we have; the next snapshot corrects it.
          }
        }
        // The first time a second image joins, the TV starts the view again.
        if (data.containsKey('v')) _applyRemoteView(data['v'], force: true);
        scenesRevision.value++;
        notifyListeners();
      case ('scene', 'scene.image') when data is Map:
        _toastFor(data['by'], 'the image');
        final id = data['imageId'];
        if (id == null) {
          // The shown image was deleted on the TV.
          scenesRevision.value++;
          _cancelGesture();
          scene = scene.copyWith(
            clearImage: true,
            crop: Crop.full,
            view: ViewState.fit,
            rev: _rev(data['rev']),
          );
          liveLayers.value = const [];
          view.value = ViewState.fit;
          _selecting = false;
          notifyListeners();
          return;
        }
        if (id is! String) return;
        _cancelGesture();
        scene = scene.copyWith(
          layers: _parseLayers(data['layers']) ?? [Layer.base(id)],
          crop: Crop.full,
          clearCanvas: true,
          rev: _rev(data['rev']),
        );
        liveLayers.value = scene.layers;
        _selecting = false;
        // The image brings its own setup: its guides, values and canvas.
        final full = data['scene'];
        if (full is Map) {
          _applyScene(full);
          scene = scene.copyWith(rev: _rev(data['rev']));
        }
        _applyRemoteView(data['v'], force: true);
        notifyListeners();
      case ('scene', 'timer.changed') when data is Map:
        final evRev = data['rev'];
        // An event older than what we already show changes nothing.
        if (evRev is num && evRev < scene.rev) return;
        final raw = data['timer'];
        if (raw is! Map) {
          // Malformed: ask the TV for the whole state again.
          _sendFrame('sync', {'sinceRev': client.lastRev});
          return;
        }
        _toastFor(data['by'], 'the timer');
        client.noteTvNow(data['now']);
        scene = scene.copyWith(
          timer: TimerState.fromJson(raw),
          rev: _rev(evRev),
        );
        _timerChanged();
        notifyListeners();
      case ('scene', 'scene.restored') when data is Map:
        _toastFor(data['by'], 'the scene');
        _cancelGesture();
        _applyRestored(data['scene']);
        notifyListeners();
      case ('scene', 'scene.saved') || ('scene', 'scene.deleted'):
        scenesRevision.value++;
      case ('scene', 'crop.changed') when data is Map:
        _toastFor(data['by'], 'the crop');
        _cancelGesture();
        try {
          _applyCropLocal(
            Crop.fromJson(data['crop']),
            ViewState.fromJson(data['view']),
            rev: _rev(data['rev']),
          );
        } on FormatException {
          return;
        }
        notifyListeners();
      case ('scene', 'background.changed') when data is Map:
        _toastFor(data['by'], 'the background');
        final color = data['color'];
        if (color is String) {
          scene = scene.copyWith(
            background: Background(color: color),
            rev: _rev(data['rev']),
          );
          notifyListeners();
        }
      case ('scene', 'view.changed') when data is Map:
        scene = scene.copyWith(rev: _rev(data['rev']));
        _toastFor(data['by'], 'the view');
        // Our own release already shows this view.
        if (data['by'] != me?.id) _applyRemoteView(data['v']);
    }
  }

  /// Names the phone that changed something, at most once per [toastGap].
  void _toastFor(Object? by, String what) {
    if (by is! String || by == me?.id || by == DeviceInfo.tv.id) return;
    String? name;
    for (final d in devices) {
      if (d.id == by) name = d.name;
    }
    if (name == null || name.trim().isEmpty || _toasts.isClosed) return;
    final at = _now();
    final last = _lastToast[by];
    if (last != null && at.difference(last) < toastGap) return;
    _lastToast[by] = at;
    _toasts.add("$name's phone changed $what");
  }

  int _rev(Object? raw) =>
      raw is num && raw.isFinite ? raw.toInt() : scene.rev + 1;

  void _setCounts(Object? raw) {
    if (raw is! Map) return;
    final undo = raw['undo'];
    final redo = raw['redo'];
    if (undo is num) _undoCount = undo.toInt();
    if (redo is num) _redoCount = redo.toInt();
    final next = HistoryActions(
      canUndo: _undoCount > 0,
      canRedo: _redoCount > 0,
      undo: _undo,
      redo: _redo,
    );
    if (history.value != next) history.value = next;
  }

  /// Asks the TV to undo; a snackbar says what was undone.
  Future<void> _undo() => _travel('scene.undo', 'Undid');

  /// Asks the TV to redo; a snackbar says what was redone.
  Future<void> _redo() => _travel('scene.redo', 'Redid');

  void _say(String text) {
    if (!_disposed && !_toasts.isClosed) _toasts.add(text);
  }

  Future<void> _travel(String type, String verb) async {
    try {
      final r = await _request(type, const {});
      final label = r['label'];
      _say(label is String && label.isNotEmpty ? '$verb: $label' : verb);
    } on HubError catch (e) {
      _say(e.message ?? "Couldn't do that");
    } catch (_) {
      _say("Couldn't reach the TV");
    }
  }

  void _applyRestored(Object? raw) {
    final Scene restored;
    try {
      restored = Scene.fromJson(raw);
    } on FormatException {
      return;
    }
    scene = restored;
    _timerChanged();
    _tvFilters = restored.filters;
    _pendingFilters.clear();
    liveLayers.value = restored.layers;
    liveOverlays.value = restored.overlays;
    _clearDrags();
    _selecting = false;
    if (!gestureActive) view.value = restored.view;
  }

  // ---- Saved scenes ----

  /// The named scenes on the TV, most recently saved first.
  Future<List<SavedSceneInfo>> listScenes() async {
    final r = await _request('scene.list', const {});
    final raw = r['scenes'];
    return [
      if (raw is List)
        for (final i in raw)
          if (i is Map<String, dynamic>) SavedSceneInfo.fromJson(i),
    ];
  }

  /// Saves the current scene as [name]. Throws [HubError] with `conflict`
  /// when the name exists and [overwrite] is false.
  Future<void> saveScene(String name, {bool overwrite = false}) async {
    await _request('scene.save', {
      'name': name,
      'overwrite': ?(overwrite ? true : null),
    });
  }

  /// Shows a saved scene on the TV (one undoable step).
  /// Returns true when the TV was already showing that scene.
  Future<bool> loadScene(String id) async {
    final r = await _request('scene.load', {'id': id});
    return r['unchanged'] == true;
  }

  /// Owner only.
  Future<void> deleteScene(String id) async {
    await _request('scene.delete', {'id': id});
  }

  void _applyScene(Object? raw) {
    try {
      scene = Scene.fromJson(raw);
    } on FormatException {
      return;
    }
    _timerChanged();
    _tvFilters = scene.filters;
    // A fresh snapshot (a reconnect) replaces anything still waiting to go.
    _pendingFilters.clear();
    _filtersTimer?.cancel();
    _filtersTimer = null;
    liveLayers.value = scene.layers;
    liveOverlays.value = scene.overlays;
    _clearDrags();
    _selecting = false;
    if (!gestureActive) view.value = scene.view;
  }

  /// The layers in [raw], or null when it is not a valid layer list.
  static List<Layer>? _parseLayers(Object? raw) {
    if (raw is! List || raw.length > kMaxLayers) return null;
    try {
      return [for (var i = 0; i < raw.length; i++) Layer.fromJson(raw[i], i)];
    } on FormatException {
      return null;
    }
  }

  /// Another phone is dragging a layer: show it moving.
  void _applyRemoteLayer(Map<String, dynamic> frame) {
    final id = frame['id'];
    final list = liveLayers.value;
    final i = list.indexWhere((l) => l.id == id);
    if (i < 0) return;
    double? n(String k) {
      final v = frame[k];
      return v is num && v.isFinite ? v.toDouble() : null;
    }

    final next = list[i].copyWith(
      x: n('x'),
      y: n('y'),
      scale: n('scale'),
      rot: n('rot'),
      flipH: frame['flipH'] is bool ? frame['flipH'] as bool : null,
      flipV: frame['flipV'] is bool ? frame['flipV'] as bool : null,
    );
    liveLayers.value = [
      for (var k = 0; k < list.length; k++) k == i ? next : list[k],
    ];
  }

  void _applyRemoteView(Object? raw, {bool force = false}) {
    final ViewState v;
    try {
      v = ViewState.fromJson(raw);
    } on FormatException {
      return;
    }
    scene = scene.copyWith(view: v);
    if (!gestureActive || force) view.value = v;
  }

  // ---- Scene actions ----

  /// Sends one live frame: the latest full view. Fire and forget.
  void sendLive(ViewState v) {
    _sendFrame('view.live', {
      'seq': ++_seq,
      'sceneRev': scene.rev,
      'v': v.toJson(),
    });
  }

  // ---- Filters ----

  /// True while the preview should show the unfiltered image: this phone
  /// holds hold-to-compare or another phone does (relayed by the TV).
  final ValueNotifier<bool> peek = ValueNotifier(false);
  bool _localPeek = false;

  /// Other phones holding it, each with the timer that lets it lapse when
  /// its release was lost.
  final Map<String, Timer> _remotePeekers = {};

  /// A holder a snapshot told us about without a name.
  bool _unknownHolder = false;
  Timer? _peekRefresh;

  /// How often a held peek is repeated; the TV releases it after 8 s.
  static const peekRefresh = Duration(seconds: 2);

  /// At most one `filters.set` per this while a slider moves.
  static const filtersGap = Duration(milliseconds: 100);

  /// Changes from sliders waiting for the next send.
  final Map<String, dynamic> _pendingFilters = {};
  Timer? _filtersTimer;

  /// The filters as the TV last said they are.
  Filters _tvFilters = Filters.off;
  int _filterSends = 0;

  void _updatePeek() {
    final next = _localPeek || _unknownHolder || _remotePeekers.isNotEmpty;
    if (peek.value != next) peek.value = next;
  }

  /// Hold-to-compare: shows the original here and on the TV while [on].
  /// Repeats `on: true` every [peekRefresh] until released.
  void holdPeek(bool on) {
    if (_disposed || _localPeek == on) return;
    _localPeek = on;
    _updatePeek();
    _peekRefresh?.cancel();
    _peekRefresh = null;
    _sendFrame('filters.peek', {'on': on});
    if (on) {
      _peekRefresh = Timer.periodic(peekRefresh, (_) {
        if (_disposed || !_localPeek) return;
        _sendFrame('filters.peek', {'on': true});
      });
    }
  }

  /// How long a remote holder counts after its last `on: true` (the TV
  /// relays every refresh).
  static const remotePeekTimeout = Duration(seconds: 8);

  void _clearRemotePeekers() {
    for (final t in _remotePeekers.values) {
      t.cancel();
    }
    _remotePeekers.clear();
    _unknownHolder = false;
  }

  void _applyRemotePeek(Object? by, Object? on, Object? peeking) {
    if (by is! String || on is! bool) return;
    _remotePeekers.remove(by)?.cancel();
    if (on) {
      _remotePeekers[by] = Timer(remotePeekTimeout, () {
        _remotePeekers.remove(by);
        if (!_disposed) _updatePeek();
      });
    }
    // The TV says nobody is peeking any more: that ends a holder we only
    // know from a snapshot.
    if (peeking == false) _clearRemotePeekers();
    _updatePeek();
  }

  /// Shows [partial] on the filters here at once. False when it is not valid.
  bool _applyFiltersLocal(Map<String, dynamic> partial) {
    try {
      final next = scene.filters.merged(partial);
      if (next == scene.filters) return true;
      scene = scene.copyWith(filters: next);
      notifyListeners();
      return true;
    } on FormatException {
      return false;
    }
  }

  /// A slider is moving: shows [partial] now and sends at most one
  /// `filters.set` per [filtersGap]. End the drag with [filtersEnd].
  void filtersLive(Map<String, dynamic> partial) {
    if (_disposed) return;
    final bands = _bandsChange(partial);
    if (!_applyFiltersLocal(partial)) return;
    _queueFilters(partial, dropThresholds: bands);
    if (_filtersTimer != null) return; // The next tick sends the latest.
    _sendPendingFilters();
    _filtersTimer = Timer(filtersGap, _onFiltersTick);
  }

  /// True when [partial] changes the band count without new thresholds: the
  /// TV resets the edges then, so waiting ones must not be sent.
  bool _bandsChange(Map<String, dynamic> partial) =>
      partial.containsKey('posterize') &&
      !partial.containsKey('thresholds') &&
      partial['posterize'] != scene.filters.posterize;

  /// Adds [partial] to what waits.
  void _queueFilters(
    Map<String, dynamic> partial, {
    required bool dropThresholds,
  }) {
    if (dropThresholds) _pendingFilters.remove('thresholds');
    _pendingFilters.addAll(partial);
  }

  void _onFiltersTick() {
    _filtersTimer = null;
    if (_disposed || _pendingFilters.isEmpty) return;
    _sendPendingFilters();
    _filtersTimer = Timer(filtersGap, _onFiltersTick);
  }

  /// The slider was released: sends what is waiting now.
  Future<bool> filtersEnd() {
    _filtersTimer?.cancel();
    _filtersTimer = null;
    return _sendPendingFilters();
  }

  /// A one-shot change (switch, preset, chip): shows it and sends it now,
  /// together with anything a slider still has waiting.
  Future<bool> setFilters(Map<String, dynamic> partial) {
    if (_disposed) return Future.value(false);
    final bands = _bandsChange(partial);
    if (!_applyFiltersLocal(partial)) return Future.value(false);
    _queueFilters(partial, dropThresholds: bands);
    _filtersTimer?.cancel();
    _filtersTimer = null;
    return _sendPendingFilters();
  }

  /// Everything off, including side by side.
  Future<bool> resetFilters() =>
      setFilters({...Filters.off.toJson(), 'thresholds': null});

  Future<bool> _sendPendingFilters() async {
    if (_pendingFilters.isEmpty) return true;
    final partial = Map<String, dynamic>.of(_pendingFilters);
    _pendingFilters.clear();
    _filterSends++;
    try {
      await _request('filters.set', partial);
      return true;
    } on HubError catch (e) {
      _say(e.message ?? "Couldn't change the filters");
    } catch (_) {
      _say("Couldn't reach the TV");
    } finally {
      _filterSends--;
    }
    // Refused or lost: show what the TV has, unless more is on its way.
    if (!_disposed && _filterSends == 0 && _pendingFilters.isEmpty) {
      scene = scene.copyWith(filters: _tvFilters);
      notifyListeners();
    }
    return false;
  }

  // ---- Guides ----

  /// Replaces the scene's overlays and repaints the overlay layer.
  void _setOverlays(List<OverlaySpec> list, {Object? rev}) {
    scene = scene.copyWith(overlays: list, rev: _rev(rev));
    liveOverlays.value = list;
  }

  void _onClientState() {
    if (client.state.value.phase != HubConnectionPhase.connected) {
      _clearDrags();
      _clearRemotePeekers();
      if (_localPeek) holdPeek(false);
      _updatePeek();
    }
    notifyListeners();
  }

  /// Forgets local drags: remote frames for those guides apply again.
  void _clearDrags() {
    _draggingGuides.clear();
    _pendingGuideLive.clear();
  }

  /// Guides this phone is dragging: remote frames for them are ignored.
  final Set<String> _draggingGuides = {};
  final Map<String, Map<String, dynamic>> _pendingGuideLive = {};
  bool _guideFramePending = false;
  int _overlaySeq = 0;

  OverlaySpec? guideById(String id) {
    for (final o in scene.overlays) {
      if (o.id == id) return o;
    }
    return null;
  }

  void _applyRemoteGuide(Object? id, Object? params) {
    if (id is! String || params is! Map || _draggingGuides.contains(id)) return;
    final list = liveOverlays.value;
    liveOverlays.value = [
      for (final o in list)
        if (o.id == id)
          o.copyWith(params: Map<String, dynamic>.from(params))
        else
          o,
    ];
  }

  /// Shows [params] on the guide [id] now (merged into what is painted) and
  /// sends at most one `overlay.live` per display frame with the latest.
  void liveGuide(String id, Map<String, dynamic> params) {
    _draggingGuides.add(id);
    liveOverlays.value = [
      for (final o in liveOverlays.value)
        if (o.id == id) o.copyWith(params: {...o.params, ...params}) else o,
    ];
    _pendingGuideLive[id] = {...?_pendingGuideLive[id], ...params};
    if (_guideFramePending) return;
    _guideFramePending = true;
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _guideFramePending = false;
      if (_disposed) return;
      final pending = Map.of(_pendingGuideLive);
      _pendingGuideLive.clear();
      pending.forEach((gid, p) {
        _sendFrame('overlay.live', {
          'id': gid,
          'seq': ++_overlaySeq,
          'params': p,
        });
      });
    });
  }

  /// Shows (or, with null, hides) the handles of a guide on the preview.
  /// With [place] taps on the preview place its next point.
  void startEditingGuide(String? id, {bool place = false}) {
    if (editingGuide.value == id && placing.value == place) return;
    final same = editingGuide.value == id;
    editingGuide.value = id;
    placing.value = id != null && place;
    pendingPoints.value = const [];
    if (!same) selectedHandle.value = null;
    notifyListeners();
  }

  void _endEditing() {
    editingGuide.value = null;
    placing.value = false;
    pendingPoints.value = const [];
    selectedHandle.value = null;
  }

  /// The size of the cropped image in pixels (what measurements are taken
  /// in); null until the preview has loaded.
  ui.Size? get frameSize {
    final full = imageSize;
    return full == null ? null : croppedSize(full, scene.crop);
  }

  /// The size, in pixels, guide [o]'s readings (ruler lengths, paper grids) are
  /// taken in: its own image on a canvas, else the cropped picture.
  ui.Size? guideFrameSize(OverlaySpec o) {
    if (scene.canvas != null) {
      final size = guideLocalSize(scene, o);
      return size.width > 1 ? size : frameSize;
    }
    return frameSize;
  }

  /// A tap at normalized image point [p] while placing: angle (3 taps, or 2
  /// in horizontal mode), ruler (2 taps per segment) and pins (1 tap each).
  Future<void> placePoint(ui.Offset p) async {
    final id = editingGuide.value;
    final o = id == null ? null : guideById(id);
    if (o == null || !placing.value) return;
    if (p.dx < 0 || p.dx > 1 || p.dy < 0 || p.dy > 1) return;
    final point = {'x': p.dx, 'y': p.dy};
    switch (o.kind) {
      case 'pins':
        final pins = [
          if (o.params['pins'] is List) ...(o.params['pins'] as List),
        ];
        if (pins.length >= kMaxPins) {
          _say('Pin limit reached ($kMaxPins)');
          placing.value = false;
          pendingPoints.value = const [];
          notifyListeners();
          return;
        }
        await updateGuide(o.id, {
          'pins': [...pins, point],
        });
      case 'angle':
        final need = o.params['mode'] == 'horizontal' ? 2 : 3;
        final next = [...pendingPoints.value, p];
        if (next.length < need) {
          pendingPoints.value = next;
          return;
        }
        pendingPoints.value = const [];
        placing.value = false;
        notifyListeners();
        final ok = await updateGuide(o.id, {
          'points': [
            for (final q in next) {'x': q.dx, 'y': q.dy},
          ],
        });
        if (!ok) _restorePlacing(o.id, next);
      case 'ruler':
        final segs = [
          if (o.params['segments'] is List) ...(o.params['segments'] as List),
        ];
        if (segs.length >= kMaxRulerSegments) {
          _say('Segment limit reached ($kMaxRulerSegments)');
          pendingPoints.value = const [];
          placing.value = false;
          return;
        }
        final next = [...pendingPoints.value, p];
        if (next.length < 2) {
          pendingPoints.value = next;
          return;
        }
        pendingPoints.value = const [];
        placing.value = false;
        notifyListeners();
        final ok = await updateGuide(o.id, {
          'segments': [
            ...segs,
            {
              'x1': next[0].dx,
              'y1': next[0].dy,
              'x2': next[1].dx,
              'y2': next[1].dy,
            },
          ],
        });
        if (!ok) _restorePlacing(o.id, next);
    }
  }

  /// A failed final tap: the taps come back so the user can retry.
  void _restorePlacing(String id, List<ui.Offset> points) {
    if (_disposed || editingGuide.value != id) return;
    pendingPoints.value = [...points.take(points.length - 1)];
    placing.value = true;
    notifyListeners();
  }

  /// Deletes the selected pin, or the ruler segment the selected end is on.
  Future<bool> deleteSelectedPoint() async {
    final id = editingGuide.value;
    final i = selectedHandle.value;
    final o = id == null ? null : guideById(id);
    if (o == null || i == null) return false;
    final change = OverlayGeometry.deleteHandle(o.kind, o.params, i);
    if (change == null) return false;
    selectedHandle.value = null;
    return updateGuide(o.id, change);
  }

  /// Adds a guide; returns its id, or null when the TV refused.
  Future<String?> addGuide(
    String kind, {
    Map<String, dynamic> params = const {},
    String space = 'image',
    String? layerId,
  }) async {
    // A new guide goes on the picked image, else the first.
    final owner = layerId ?? selectedLayer.value;
    try {
      final r = await _request('overlay.add', {
        'kind': kind,
        'space': space,
        'params': params,
        if (owner != null && scene.layers.any((l) => l.id == owner))
          'layerId': owner,
      });
      final id = r['id'];
      return id is String ? id : null;
    } on HubError catch (e) {
      _say(e.message ?? "Couldn't add the guide");
      return null;
    } catch (_) {
      _say("Couldn't reach the TV");
      return null;
    }
  }

  /// Commits [params] on guide [id] (one undo step); shown at once.
  Future<bool> updateGuide(String id, Map<String, dynamic> params) async {
    if (params.containsKey('mode') && id == editingGuide.value) {
      pendingPoints.value = const [];
    }
    final old = guideById(id);
    if (old != null) {
      _setOverlays([
        for (final o in scene.overlays)
          if (o.id == id) o.copyWith(params: {...o.params, ...params}) else o,
      ], rev: scene.rev);
      notifyListeners();
    }
    _draggingGuides.remove(id);
    _pendingGuideLive.remove(id);
    try {
      await _request('overlay.update', {'id': id, 'params': params});
      return true;
    } on HubError catch (e) {
      _say(e.message ?? "Couldn't change the guide");
    } catch (_) {
      _say("Couldn't reach the TV");
    }
    final now = guideById(id);
    // Only undo our own optimistic change, never a newer remote update.
    if (old != null &&
        !_disposed &&
        now != null &&
        deepEquals(now.params, {...old.params, ...params})) {
      _setOverlays([
        for (final o in scene.overlays)
          if (o.id == id) old else o,
      ], rev: scene.rev);
      notifyListeners();
    }
    return false;
  }

  /// Another phone is moving guide [id]: show its placement now.
  void _applyRemotePlacement(Object? id, Object? xf) {
    if (id is! String || _draggingGuides.contains(id)) return;
    final placement = GuidePlacement.tryParse(xf);
    if (placement == null) return;
    liveOverlays.value = [
      for (final o in liveOverlays.value)
        if (o.id == id) o.copyWith(placement: placement) else o,
    ];
  }

  /// Shows [placement] on guide [id] now and sends at most one `overlay.xlive`
  /// per display frame with the latest. Never a history step.
  void liveGuidePlacement(String id, GuidePlacement placement) {
    final p = placement.clamped;
    _draggingGuides.add(id);
    liveOverlays.value = [
      for (final o in liveOverlays.value)
        if (o.id == id) o.copyWith(placement: p) else o,
    ];
    _pendingPlacement[id] = p;
    if (_placementFramePending) return;
    _placementFramePending = true;
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _placementFramePending = false;
      if (_disposed) return;
      final pending = Map.of(_pendingPlacement);
      _pendingPlacement.clear();
      pending.forEach((gid, pl) {
        _sendFrame('overlay.xlive', {
          'id': gid,
          'seq': ++_overlaySeq,
          ...pl.toJson(),
        });
      });
    });
  }

  final Map<String, GuidePlacement> _pendingPlacement = {};
  bool _placementFramePending = false;

  /// Commits a placement, lock or visibility change on guide [id] (one undo
  /// step); shown at once. Measuring tools carry a move into their points, so
  /// the TV's answer may differ from what was shown: it wins.
  Future<bool> placeGuide(
    String id, {
    GuidePlacement? placement,
    bool? locked,
    bool? visible,
  }) async {
    final old = guideById(id);
    if (old == null) return false;
    final next = old.copyWith(
      placement: placement?.clamped,
      locked: locked,
      visible: visible,
    );
    _setOverlays([
      for (final o in scene.overlays)
        if (o.id == id) next else o,
    ], rev: scene.rev);
    notifyListeners();
    _draggingGuides.remove(id);
    _pendingPlacement.remove(id);
    try {
      await _request('overlay.place', {
        'id': id,
        if (placement != null) ...placement.clamped.toJson(),
        'locked': ?locked,
        'visible': ?visible,
      });
      return true;
    } on HubError catch (e) {
      _say(e.message ?? "Couldn't move the guide");
    } catch (_) {
      _say("Couldn't reach the TV");
    }
    if (!_disposed && guideById(id) == next) {
      _setOverlays([
        for (final o in scene.overlays)
          if (o.id == id) old else o,
      ], rev: scene.rev);
      notifyListeners();
    }
    return false;
  }

  /// Moves guide [id] to position [to] among its image's guides.
  Future<bool> reorderGuide(String id, int to) async {
    try {
      await _request('overlay.reorder', {'id': id, 'to': to});
      return true;
    } on HubError catch (e) {
      _say(e.message ?? "Couldn't change the order");
    } catch (_) {
      _say("Couldn't reach the TV");
    }
    return false;
  }

  /// Puts images and guides in [order] (ids, back to front) as one stack.
  Future<bool> reorderStack(List<String> order) async {
    try {
      await _request('stack.set', {'order': order});
      return true;
    } on HubError catch (e) {
      _say(e.message ?? "Couldn't change the order");
    } catch (_) {
      _say("Couldn't reach the TV");
    }
    return false;
  }

  Future<bool> removeGuide(String id) async {
    _draggingGuides.remove(id);
    _pendingGuideLive.remove(id);
    try {
      await _request('overlay.remove', {'id': id});
      return true;
    } catch (_) {
      _say("Couldn't remove the guide");
      return false;
    }
  }

  Future<bool> clearGuides() async {
    try {
      await _request('overlay.clear', const {});
      return true;
    } catch (_) {
      _say("Couldn't remove the guides");
      return false;
    }
  }

  Future<bool> setGuidesHidden(bool hidden) async {
    final before = scene.guidesHidden;
    scene = scene.copyWith(guidesHidden: hidden);
    notifyListeners();
    try {
      await _request('guides.set', {'hidden': hidden});
      return true;
    } on HubError catch (e) {
      _say(e.message ?? "Couldn't change the guides");
    } catch (_) {
      _say("Couldn't reach the TV");
    }
    if (!_disposed && scene.guidesHidden == hidden) {
      scene = scene.copyWith(guidesHidden: before);
      notifyListeners();
    }
    return false;
  }

  /// Shows [v] now and tells the TV (gesture end, mirror, fit).
  Future<bool> setView(ViewState v) async {
    final previous = scene.view;
    final revAtCall = scene.rev;
    view.value = v;
    scene = scene.copyWith(view: v);
    try {
      await _request('view.set', {'sceneRev': scene.rev, 'v': v.toJson()});
      return true;
    } catch (_) {
      if (_disposed) return false;
      // Offline or refused: show the last view the TV is known to have, unless
      // something newer (another phone, a new image) changed the scene since.
      if (scene.rev == revAtCall && scene.view == v) {
        scene = scene.copyWith(view: previous);
        if (!gestureActive) view.value = previous;
      }
      return false;
    }
  }

  bool get _canEditView => scene.imageId != null && !gestureActive;

  /// Mirrors left-right (or top-bottom when [horizontal] is false).
  Future<bool> mirror({bool horizontal = true}) async {
    if (!_canEditView) return false;
    final v = view.value;
    return setView(
      horizontal ? v.copyWith(flipH: !v.flipH) : v.copyWith(flipV: !v.flipV),
    );
  }

  /// Whole image visible and centred; mirroring stays.
  Future<bool> fitView() async {
    if (!_canEditView) return false;
    final v = view.value;
    return setView(ViewState(flipH: v.flipH, flipV: v.flipV));
  }

  /// Turns the image by [degrees] (a multiple of 90).
  Future<bool> rotateBy(double degrees) async {
    if (!_canEditView) return false;
    final v = view.value;
    return setView(v.copyWith(rot: ((v.rot + degrees) % 360 + 360) % 360));
  }

  /// Back to the plain fit view, no mirroring (`view.reset`).
  Future<bool> resetView() async {
    if (!_canEditView) return false;
    final previous = scene.view;
    view.value = ViewState.fit;
    scene = scene.copyWith(view: ViewState.fit);
    try {
      await _request('view.reset', const {});
      return true;
    } catch (_) {
      if (_disposed) return false;
      if (scene.view == ViewState.fit) {
        scene = scene.copyWith(view: previous);
        if (!gestureActive) view.value = previous;
      }
      return false;
    }
  }

  /// Pixel size of the preview image (full image aspect); set by the preview.
  ui.Size? imageSize;

  /// The TV screen is 16:9.
  static const tvAspect = 16 / 9;

  /// Bumped when a remote change cancels a finger gesture in progress.
  int gestureEpoch = 0;

  void _cancelGesture() {
    if (!gestureActive) return;
    gestureActive = false;
    gestureEpoch++;
  }

  Map<String, dynamic> _tvSettings = const {};

  void _applyTvSettings(Object? raw) {
    if (raw is Map) _tvSettings = Map<String, dynamic>.from(raw);
  }

  /// Shape of the TV's visible area (after overscan), as a size with a 16:9
  /// base; plain 16:9 until the TV's settings are known.
  ui.Size get visibleScreen {
    var w = 1600.0;
    var h = 900.0;
    final o = _tvSettings['overscan'];
    if (o is Map) {
      double pct(String k) {
        final v = o[k];
        return v is num && v.isFinite ? v.toDouble().clamp(0, 10) : 0;
      }

      w *= 1 - (pct('left') + pct('right')) / 100;
      h *= 1 - (pct('top') + pct('bottom')) / 100;
    }
    return ui.Size(w, h);
  }

  /// The TV's default background name (`black`, `grey18`, `white`); black
  /// until the TV's settings are known.
  String get defaultBackground {
    final v = _tvSettings['background'] ?? _tvSettings['defaultBackground'];
    return v is String && backgroundHex.containsKey(v) ? v : 'black';
  }

  String get defaultBackgroundHex => backgroundHex[defaultBackground]!;

  void _applyCropLocal(Crop crop, ViewState v, {int? rev}) {
    scene = scene.copyWith(crop: crop, view: v, rev: rev);
    if (!gestureActive) view.value = v;
  }

  Future<bool> _sendCrop(String type, Crop crop) async {
    final id = scene.imageId;
    if (id == null) return false;
    final v = view.value;
    final Map<String, dynamic> r;
    try {
      r = await _request(type, {
        'imageId': id,
        if (type == 'crop.set') ...crop.toJson(),
      });
    } catch (_) {
      return false;
    }
    if (_disposed) return false;
    if (scene.imageId != id) return false;
    _applyCropLocal(
      crop,
      ViewState(rot: v.rot, flipH: v.flipH, flipV: v.flipV),
      rev: r['rev'] is num ? _rev(r['rev']) : null,
    );
    notifyListeners();
    return true;
  }

  /// Shows only [crop] of the image (`crop.set`); the view goes back to fit
  /// but keeps rotation and mirroring. False when it could not be done.
  Future<bool> setCrop(Crop crop) => _sendCrop('crop.set', crop);

  /// Back to the whole image (`crop.reset`).
  Future<bool> resetCrop() => _sendCrop('crop.reset', Crop.full);

  /// Sets the surround: `black`, `grey18` or `white` (`background.set`).
  Future<bool> setBackground(String name) async {
    try {
      await _request('background.set', {'color': name});
    } catch (_) {
      return false;
    }
    if (_disposed) return false;
    final hex = backgroundHex[name];
    if (hex != null) {
      scene = scene.copyWith(background: Background(color: hex));
      notifyListeners();
    }
    return true;
  }

  static const backgroundHex = {
    'black': '#000000',
    'grey18': '#2E2E2E',
    'white': '#FFFFFF',
  };

  /// The cropped image covers the visible screen, centred; rotation and
  /// mirroring stay.
  Future<bool> fill() async {
    final full = imageSize;
    if (!_canEditView || full == null) return false;
    final v = view.value;
    final scale = fillScale(
      croppedSize(full, scene.crop),
      visibleScreen,
      rot: v.rot,
    );
    return setView(
      ViewState(scale: scale, rot: v.rot, flipH: v.flipH, flipV: v.flipV),
    );
  }

  // ---- Layers ----

  /// Runs a layer request; null on success, else a message for the user.
  Future<String?> _layerRequest(String type, Map<String, Object?> args) async {
    try {
      await _request(type, args);
      return null;
    } on HubError catch (e) {
      return e.message ?? "Couldn't change the image. Try again.";
    } catch (_) {
      return "Couldn't change the image. Try again.";
    }
  }

  /// Adds [imageId] to the composite. The TV places it; a second image is
  /// selected so the next gesture moves it. Null on success, else why not.
  Future<String?> addToCanvas(String imageId) async {
    final before = {for (final l in scene.layers) l.id};
    final error = await _layerRequest('layer.add', {'imageId': imageId});
    if (error != null) return error;
    final added = [
      for (final l in scene.layers)
        if (!before.contains(l.id)) l,
    ];
    if (before.isNotEmpty && added.isNotEmpty && scene.layers.length > 1) {
      selectedLayer.value = added.last.id;
    }
    return null;
  }

  /// Moves layer [id] fully onto the canvas (shrinking it when it is bigger
  /// than the canvas): one undoable step. Null on success, else why not.
  Future<String?> bringLayerInside(String id) {
    final board = scene.canvas;
    final i = scene.layers.indexWhere((l) => l.id == id);
    if (board == null || i < 0) return Future.value(null);
    final inside = bringInside(scene.layers[i], board);
    return setLayer(id, {'x': inside.x, 'y': inside.y, 'scale': inside.scale});
  }

  /// Whether layer [id] hangs over the canvas edge (offers Bring inside).
  bool layerHangsOver(String id) {
    final board = scene.canvas;
    final i = scene.layers.indexWhere((l) => l.id == id);
    if (board == null || i < 0) return false;
    final b = layerBounds(scene.layers[i]);
    return b.left < board.left - 0.5 ||
        b.top < board.top - 0.5 ||
        b.right > board.right + 0.5 ||
        b.bottom > board.bottom + 0.5;
  }

  /// Sets fields of layer [id] on the TV (one undoable step).
  Future<String?> setLayer(String id, Map<String, Object?> fields) async {
    final error = await _layerRequest('layer.set', {'id': id, ...fields});
    // A failed change must not leave the dragged picture behind.
    if (error != null) liveLayers.value = scene.layers;
    return error;
  }

  Future<String?> removeLayer(String id) =>
      _layerRequest('layer.remove', {'id': id});

  /// Moves layer [id] to position [to] (0 is the back).
  Future<String?> reorderLayer(String id, int to) =>
      _layerRequest('layer.reorder', {'id': id, 'to': to});

  /// Shows [layer] moving here and on the TV: at most one per display frame
  /// (the preview coalesces); never a history step.
  void sendLayerLive(Layer layer) {
    final list = liveLayers.value;
    final i = list.indexWhere((l) => l.id == layer.id);
    if (i >= 0) {
      liveLayers.value = [
        for (var k = 0; k < list.length; k++) k == i ? layer : list[k],
      ];
    }
    _sendFrame('layer.live', {
      'id': layer.id,
      'seq': ++_layerSeq,
      'x': layer.x,
      'y': layer.y,
      'scale': layer.scale,
      'rot': layer.rot,
      'flipH': layer.flipH,
      'flipV': layer.flipV,
    });
  }

  // ---- Timer ----

  /// The TV's session timer.
  TimerState get timer => scene.timer;

  Future<bool> _timerRequest(String type, [Map<String, Object?>? args]) async {
    try {
      await _request(type, args ?? const {});
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Starts the stopwatch on the TV (restarting it when one runs).
  Future<bool> startStopwatch() =>
      _timerRequest('timer.start', {'mode': TimerState.modeStopwatch});

  /// Starts a gesture session of [playlist] (image ids) on the TV.
  Future<bool> startGesture({
    required List<String> playlist,
    required int seconds,
    int breakSeconds = 0,
    bool shuffle = false,
  }) => _timerRequest('timer.start', {
    'mode': TimerState.modeGesture,
    'seconds': seconds,
    'breakSeconds': breakSeconds,
    'shuffle': shuffle,
    'playlist': playlist,
  });

  Future<bool> pauseTimer() => _timerRequest('timer.pause');

  Future<bool> resumeTimer() => _timerRequest('timer.resume');

  /// Pauses a running timer, resumes a paused one.
  Future<bool> togglePauseTimer() =>
      timer.isPaused ? resumeTimer() : pauseTimer();

  /// Gesture: the next pose now.
  Future<bool> skipPose() => _timerRequest('timer.skip');

  Future<bool> stopTimer() => _timerRequest('timer.stop');

  /// Stops the timer and says so when that did not work (no screen of its
  /// own to show it, as the preview chip).
  Future<void> stopTimerOrTell() async {
    if (!await stopTimer()) _say("Couldn't stop the timer. Try again.");
  }

  /// Sets the eye-rest reminder (0 for off, else 10 to 120 minutes).
  Future<bool> setReminder(int minutes) =>
      _timerRequest('timer.reminder', {'minutes': minutes});

  /// Whether pause or resume makes sense now (a stopwatch or a pose or
  /// break of a gesture session).
  bool get canPauseTimer => timer.isRunning && timer.phase != 'done';

  /// Shows the next (1) or previous (-1) library image on the TV.
  Future<bool> stepImage(int delta) async {
    try {
      await _request('scene.step', {'delta': delta});
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Asks the TV to show [imageId].
  /// Returns false when the TV refused or could not be reached.
  Future<bool> selectImage(String imageId) async {
    try {
      await _request('image.select', {'imageId': imageId});
      return true;
    } catch (_) {
      _selecting = false;
      return false;
    }
  }

  /// When the TV shows nothing, the first finished upload is shown.
  void _onUploads() {
    for (final item in uploader.items) {
      if (item.status != UploadStatus.done || !_seenUploads.add(item)) continue;
      final id = item.imageId;
      if (id != null && scene.imageId == null && !_selecting) {
        _selecting = true;
        unawaited(selectImage(id));
      }
    }
  }

  /// Downloads and decodes the 1280 px preview of [imageId], or at most
  /// [maxEdge] px on its long edge; null on failure.
  Future<ui.Image?> loadPreview(String imageId, {int? maxEdge}) async {
    HttpClientRequest? req;
    ui.Codec? codec;
    try {
      req = await client.openAuthorized('GET', '/images/$imageId/preview.jpg');
      final res = await req.close().timeout(const Duration(seconds: 20));
      if (res.statusCode != HttpStatus.ok) {
        await res.drain<void>();
        return null;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in res.timeout(const Duration(seconds: 20))) {
        bytes.add(chunk);
      }
      final data = bytes.takeBytes();
      if (maxEdge == null) {
        codec = await ui.instantiateImageCodec(data);
        return (await codec.getNextFrame()).image;
      }
      // Downscaled decode: the descriptor and buffer live until the frame is
      // out.
      ui.ImmutableBuffer? buffer;
      ui.ImageDescriptor? desc;
      try {
        buffer = await ui.ImmutableBuffer.fromUint8List(data);
        desc = await ui.ImageDescriptor.encoded(buffer);
        final wide = desc.width >= desc.height;
        final long = wide ? desc.width : desc.height;
        codec = await desc.instantiateCodec(
          targetWidth: wide && long > maxEdge ? maxEdge : null,
          targetHeight: !wide && long > maxEdge ? maxEdge : null,
        );
        return (await codec.getNextFrame()).image;
      } finally {
        desc?.dispose();
        buffer?.dispose();
      }
    } catch (_) {
      req?.abort();
      return null;
    } finally {
      codec?.dispose();
    }
  }

  // ---- Library ----

  Future<Uint8List?> _fetchThumb(String imageId) async {
    HttpClientRequest? req;
    try {
      req = await client.openAuthorized('GET', '/images/$imageId/thumb.jpg');
      final res = await req.close().timeout(const Duration(seconds: 20));
      if (res.statusCode != HttpStatus.ok) {
        await res.drain<void>();
        return null;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in res.timeout(const Duration(seconds: 20))) {
        bytes.add(chunk);
      }
      return bytes.takeBytes();
    } catch (_) {
      req?.abort();
      return null;
    }
  }

  /// One page of a library view; `next` is the cursor for the following page.
  Future<LibraryPage> libraryList({
    String view = 'recent',
    String? albumId,
    String? q,
    String? cursor,
    String? sort,
  }) async {
    final r = await _request('library.list', {
      'view': view,
      'albumId': ?albumId,
      if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
      'cursor': ?cursor,
      'sort': ?sort,
    });
    final raw = r['items'];
    final next = r['next'];
    return LibraryPage(
      items: [
        if (raw is List)
          for (final i in raw)
            if (i is Map<String, dynamic>) LibraryItem.fromJson(i),
      ],
      next: next is String ? next : null,
    );
  }

  Future<List<LibraryAlbum>> libraryAlbums() async {
    final r = await _request('library.albums', const {});
    final raw = r['albums'];
    return [
      if (raw is List)
        for (final a in raw)
          if (a is Map<String, dynamic>) LibraryAlbum.fromJson(a),
    ];
  }

  Future<void> renameImage(String id, String name) async {
    await _request('library.rename', {'id': id, 'name': name});
  }

  Future<void> setFavourite(String id, bool on) async {
    await _request('library.favourite', {'id': id, 'on': on});
  }

  /// Owner only.
  Future<void> deleteImage(String id) async {
    await _request('library.delete', {'id': id});
  }

  /// Deletes many images at once (owner). Returns the ids that were removed;
  /// ones already gone are skipped.
  Future<List<String>> deleteImages(List<String> ids) async {
    final r = await _request('library.delete', {'ids': ids});
    final deleted = r['deleted'];
    return [
      if (deleted is List)
        for (final id in deleted)
          if (id is String) id,
    ];
  }

  /// How full the TV's library is.
  Future<LibraryStats> libraryStats() async =>
      LibraryStats.fromJson(await _request('library.stats', const {}));

  /// Creates an album and returns its id.
  Future<String> createAlbum(String name) async {
    final r = await _request('album.create', {'name': name});
    final id = r['id'];
    if (id is! String || id.isEmpty) {
      throw const HubError(HubErrorCode.invalid, 'The TV sent no album id');
    }
    return id;
  }

  Future<void> renameAlbum(String albumId, String name) async {
    await _request('album.rename', {'albumId': albumId, 'name': name});
  }

  Future<void> deleteAlbum(String albumId) async {
    await _request('album.delete', {'albumId': albumId});
  }

  /// Returns the ids the TV skipped because they no longer exist.
  Future<List<String>> addToAlbum(String albumId, List<String> imageIds) async {
    final r = await _request('album.add', {
      'albumId': albumId,
      'imageIds': imageIds,
    });
    final raw = r['skipped'];
    return [
      if (raw is List)
        for (final id in raw)
          if (id is String) id,
    ];
  }

  Future<void> removeFromAlbum(String albumId, List<String> imageIds) async {
    await _request('album.remove', {'albumId': albumId, 'imageIds': imageIds});
  }

  /// Owner only: the explicit "Remove oldest unused" action. Returns the ids
  /// that were deleted.
  Future<List<String>> cleanupLibrary() async {
    final r = await _requestLong('library.cleanup', const {});
    final raw = r['deleted'];
    return [
      if (raw is List)
        for (final id in raw)
          if (id is String) id,
    ];
  }

  void _applyDevices(Object? raw) {
    if (raw is! List) return;
    devices = [
      for (final item in raw)
        if (item is Map<String, dynamic>) DeviceInfo.fromJson(item),
    ];
  }

  /// Renames this phone on the TV.
  Future<void> rename(String name) async {
    await client.request('device.rename', {'name': name});
  }

  /// Owner only: forgets another phone.
  Future<void> forget(String deviceId) async {
    await client.request('device.forget', {'deviceId': deviceId});
  }

  @override
  void dispose() {
    _disposed = true;
    _peekRefresh?.cancel();
    _timerTicker.dispose();
    _tick.dispose();
    _clearRemotePeekers();
    _filtersTimer?.cancel();
    client.state.removeListener(_onClientState);
    _snapSub?.cancel();
    _evSub?.cancel();
    uploader.removeListener(_onUploads);
    uploader.dispose();
    unawaited(_toasts.close());
    history.dispose();
    scenesRevision.dispose();
    view.dispose();
    liveOverlays.dispose();
    liveLayers.dispose();
    selectedLayer.dispose();
    selectedGuide.dispose();
    editingGuide.dispose();
    placing.dispose();
    pendingPoints.dispose();
    selectedHandle.dispose();
    picker.dispose();
    peek.dispose();
    libraryRevision.dispose();
    libraryFullSignal.dispose();
    super.dispose();
  }
}

/// A counter whose owner is told when it gains its first or loses its last
/// listener.
class _TickNotifier extends ValueNotifier<int> {
  _TickNotifier(this._onChange) : super(0);

  final void Function() _onChange;

  bool get listened => hasListeners;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _onChange();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    _onChange();
  }
}

/// Undo and redo for the main screen's top bar.
class HistoryActions {
  const HistoryActions({
    required this.canUndo,
    required this.canRedo,
    required this.undo,
    required this.redo,
  });

  final bool canUndo;
  final bool canRedo;
  final Future<void> Function() undo;
  final Future<void> Function() redo;

  @override
  bool operator ==(Object other) =>
      other is HistoryActions &&
      other.canUndo == canUndo &&
      other.canRedo == canRedo;

  @override
  int get hashCode => Object.hash(canUndo, canRedo);
}

/// One named scene in the TV's list.
class SavedSceneInfo {
  const SavedSceneInfo({
    required this.id,
    required this.name,
    required this.imageId,
    required this.updatedAt,
    required this.missing,
  });

  factory SavedSceneInfo.fromJson(Map<String, dynamic> j) => SavedSceneInfo(
    id: j['id'] as String? ?? '',
    name: j['name'] as String? ?? '',
    imageId: j['imageId'] as String?,
    updatedAt: (j['updatedAt'] as num?)?.toInt() ?? 0,
    missing: j['missing'] == true,
  );

  final String id;
  final String name;
  final String? imageId;
  final int updatedAt;

  /// The scene's image is no longer in the library.
  final bool missing;
}

/// One image in a library list.
class LibraryItem {
  const LibraryItem({
    required this.id,
    required this.name,
    required this.w,
    required this.h,
    this.favourite = false,
    this.bytes = 0,
    this.onScreen = false,
    this.scenes = 0,
  });

  factory LibraryItem.fromJson(Map<String, dynamic> j) => LibraryItem(
    id: j['id'] as String? ?? '',
    name: j['name'] as String? ?? '',
    w: (j['w'] as num?)?.toInt() ?? 0,
    h: (j['h'] as num?)?.toInt() ?? 0,
    favourite: j['favourite'] == true,
    bytes: (j['bytes'] as num?)?.toInt() ?? 0,
    onScreen: j['onScreen'] == true,
    scenes: (j['scenes'] as num?)?.toInt() ?? 0,
  );

  final String id;
  final String name;
  final int w;
  final int h;
  final bool favourite;

  /// Size on disk of the stored image (and its thumbnail and preview).
  final int bytes;

  /// The TV shows this image right now.
  final bool onScreen;

  /// How many named scenes use this image.
  final int scenes;
}

/// What the TV's library holds and may hold.
class LibraryStats {
  const LibraryStats({
    required this.count,
    required this.bytes,
    required this.maxCount,
    required this.maxBytes,
  });

  factory LibraryStats.fromJson(Map<String, dynamic> j) => LibraryStats(
    count: (j['count'] as num?)?.toInt() ?? 0,
    bytes: (j['bytes'] as num?)?.toInt() ?? 0,
    maxCount: (j['maxCount'] as num?)?.toInt() ?? 0,
    maxBytes: (j['maxBytes'] as num?)?.toInt() ?? 0,
  );

  final int count;
  final int bytes;
  final int maxCount;
  final int maxBytes;
}

class LibraryPage {
  const LibraryPage({required this.items, this.next});
  final List<LibraryItem> items;
  final String? next;
}

class LibraryAlbum {
  const LibraryAlbum({
    required this.id,
    required this.name,
    required this.count,
  });

  factory LibraryAlbum.fromJson(Map<String, dynamic> j) => LibraryAlbum(
    id: j['id'] as String? ?? '',
    name: j['name'] as String? ?? '',
    count: (j['count'] as num?)?.toInt() ?? 0,
  );

  final String id;
  final String name;
  final int count;
}
