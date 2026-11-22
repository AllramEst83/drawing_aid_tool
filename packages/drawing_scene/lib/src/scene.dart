import 'package:flutter/foundation.dart';

/// Scene model, serialized as in connection spec section 8.
///
/// Classes have value equality and are meant to be immutable; collections
/// (overlays, playlist, params) must be treated as read-only after
/// construction. `fromJson` ignores unknown
/// keys, tolerates missing optional keys and throws a [FormatException] naming
/// the field when a value has the wrong type.

// ---------------------------------------------------------------- helpers --

Never _bad(String field, String expected, Object? got) => throw FormatException(
  'Field "$field" must be $expected, got '
  '${got.runtimeType}: $got',
);

Map<String, dynamic> _map(Object? v, String field) {
  if (v is Map) {
    return v.map((k, val) => MapEntry(k.toString(), val));
  }
  _bad(field, 'an object', v);
}

double _num(Map<String, dynamic> m, String key, double def, String path) {
  final v = m[key];
  if (v == null) return def;
  if (v is num) {
    final d = v.toDouble();
    if (d.isFinite) return d;
  }
  _bad('$path$key', 'a finite number', v);
}

int _int(Map<String, dynamic> m, String key, int def, String path) {
  final v = m[key];
  if (v == null) return def;
  if (v is int) return v;
  if (v is double && v.isFinite && v == v.roundToDouble()) return v.toInt();
  _bad('$path$key', 'an integer', v);
}

bool _bool(Map<String, dynamic> m, String key, bool def, String path) {
  final v = m[key];
  if (v == null) return def;
  if (v is bool) return v;
  _bad('$path$key', 'a boolean', v);
}

String _str(Map<String, dynamic> m, String key, String def, String path) {
  final v = m[key];
  if (v == null) return def;
  if (v is String) return v;
  _bad('$path$key', 'a string', v);
}

String? _strOrNull(Map<String, dynamic> m, String key, String path) {
  final v = m[key];
  if (v == null) return null;
  if (v is String) return v;
  _bad('$path$key', 'a string', v);
}

/// Structural equality for JSON-like values (maps, lists, scalars).
bool deepEquals(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final k in a.keys) {
      if (!b.containsKey(k) || !deepEquals(a[k], b[k])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!deepEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

int _deepHash(Object? v) {
  if (v is Map) {
    // Order independent.
    var h = 0;
    for (final e in v.entries) {
      h ^= Object.hash(e.key, _deepHash(e.value));
    }
    return h;
  }
  if (v is List) return Object.hashAll(v.map(_deepHash));
  return v.hashCode;
}

// -------------------------------------------------------------- ViewState --

/// How the image is placed on screen. `scale` 1.0 means the whole image fits
/// the screen; `cx, cy` is the image point (0..1) at the screen centre; `rot`
/// is in degrees (clockwise on screen), applied around the screen centre,
/// then the flips.
@immutable
class ViewState {
  const ViewState({
    this.scale = 1.0,
    this.cx = 0.5,
    this.cy = 0.5,
    this.rot = 0.0,
    this.flipH = false,
    this.flipV = false,
  });

  /// "Fit" view: whole image visible, centred, unrotated.
  static const ViewState fit = ViewState();

  final double scale;
  final double cx;
  final double cy;
  final double rot;
  final bool flipH;
  final bool flipV;

  factory ViewState.fromJson(Object? json) {
    final m = _map(json, 'view');
    final scale = _num(m, 'scale', 1.0, 'view.');
    if (scale <= 0) _bad('view.scale', 'a positive number', scale);
    return ViewState(
      scale: scale,
      cx: _num(m, 'cx', 0.5, 'view.'),
      cy: _num(m, 'cy', 0.5, 'view.'),
      rot: _num(m, 'rot', 0.0, 'view.'),
      flipH: _bool(m, 'flipH', false, 'view.'),
      flipV: _bool(m, 'flipV', false, 'view.'),
    );
  }

  Map<String, dynamic> toJson() => {
    'scale': scale,
    'cx': cx,
    'cy': cy,
    'rot': rot,
    'flipH': flipH,
    'flipV': flipV,
  };

  ViewState copyWith({
    double? scale,
    double? cx,
    double? cy,
    double? rot,
    bool? flipH,
    bool? flipV,
  }) => ViewState(
    scale: scale ?? this.scale,
    cx: cx ?? this.cx,
    cy: cy ?? this.cy,
    rot: rot ?? this.rot,
    flipH: flipH ?? this.flipH,
    flipV: flipV ?? this.flipV,
  );

  @override
  bool operator ==(Object other) =>
      other is ViewState &&
      other.scale == scale &&
      other.cx == cx &&
      other.cy == cy &&
      other.rot == rot &&
      other.flipH == flipH &&
      other.flipV == flipV;

  @override
  int get hashCode => Object.hash(scale, cx, cy, rot, flipH, flipV);

  @override
  String toString() => 'ViewState(${toJson()})';
}

// ------------------------------------------------------------------- Crop --

/// Crop rectangle in normalized image coordinates.
@immutable
class Crop {
  const Crop({this.x = 0.0, this.y = 0.0, this.w = 1.0, this.h = 1.0});

  static const Crop full = Crop();

  final double x;
  final double y;
  final double w;
  final double h;

  factory Crop.fromJson(Object? json) {
    final m = _map(json, 'crop');
    return Crop(
      x: _num(m, 'x', 0.0, 'crop.'),
      y: _num(m, 'y', 0.0, 'crop.'),
      w: _num(m, 'w', 1.0, 'crop.'),
      h: _num(m, 'h', 1.0, 'crop.'),
    );
  }

  Map<String, dynamic> toJson() => {'x': x, 'y': y, 'w': w, 'h': h};

  Crop copyWith({double? x, double? y, double? w, double? h}) =>
      Crop(x: x ?? this.x, y: y ?? this.y, w: w ?? this.w, h: h ?? this.h);

  @override
  bool operator ==(Object other) =>
      other is Crop &&
      other.x == x &&
      other.y == y &&
      other.w == w &&
      other.h == h;

  @override
  int get hashCode => Object.hash(x, y, w, h);

  @override
  String toString() => 'Crop(${toJson()})';
}

// ------------------------------------------------------------ OverlaySpec --

/// Which coordinate space an overlay lives in.
enum OverlaySpace {
  /// Moves and zooms with the image.
  image,

  /// Stays put on the screen.
  screen;

  static OverlaySpace parse(Object? v, String field) {
    if (v is String) {
      for (final s in values) {
        if (s.name == v) return s;
      }
    }
    _bad(field, 'one of "image" or "screen"', v);
  }
}

/// One overlay. `kind` selects a renderer from the registry; `params` are
/// kind-specific and kept as JSON-like data.
@immutable
class OverlaySpec {
  const OverlaySpec({
    required this.id,
    required this.kind,
    this.space = OverlaySpace.image,
    this.params = const {},
  });

  final String id;
  final String kind;
  final OverlaySpace space;
  final Map<String, dynamic> params;

  factory OverlaySpec.fromJson(Object? json, [int? index]) {
    final path = index == null ? 'overlays.' : 'overlays[$index].';
    final m = _map(json, path.substring(0, path.length - 1));
    final id = m['id'];
    final kind = m['kind'];
    if (id is! String) _bad('${path}id', 'a string', id);
    if (kind is! String) _bad('${path}kind', 'a string', kind);
    final rawParams = m['params'];
    return OverlaySpec(
      id: id,
      kind: kind,
      space: m['space'] == null
          ? OverlaySpace.image
          : OverlaySpace.parse(m['space'], '${path}space'),
      params: rawParams == null ? const {} : _map(rawParams, '${path}params'),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind,
    'space': space.name,
    'params': params,
  };

  OverlaySpec copyWith({
    String? id,
    String? kind,
    OverlaySpace? space,
    Map<String, dynamic>? params,
  }) => OverlaySpec(
    id: id ?? this.id,
    kind: kind ?? this.kind,
    space: space ?? this.space,
    params: params ?? this.params,
  );

  @override
  bool operator ==(Object other) =>
      other is OverlaySpec &&
      other.id == id &&
      other.kind == kind &&
      other.space == space &&
      deepEquals(other.params, params);

  @override
  int get hashCode => Object.hash(id, kind, space, _deepHash(params));

  @override
  String toString() => 'OverlaySpec(${toJson()})';
}

// ---------------------------------------------------------------- Filters --

/// Non-destructive value/colour filters. All off by default.
///
/// Parsing is tolerant: [Filters.fromJson] never throws, unknown keys are
/// ignored and a bad value falls back to its default. [Filters.validate] and
/// [Filters.merged] are the strict counterparts used for requests.
@immutable
class Filters {
  const Filters({
    this.greyscale = false,
    this.posterize = 0,
    this.thresholds,
    this.blur = 0.0,
    this.brightness = 0.0,
    this.contrast = 1.0,
    this.saturation = 1.0,
    this.invert = false,
    this.edge = 0.0,
    this.split = false,
  });

  /// Everything off.
  static const Filters off = Filters();

  static const int minBands = 2;
  static const int maxBands = 5;
  static const double maxBlur = 20;

  final bool greyscale;

  /// Number of value bands (2-5); 0 means off.
  final int posterize;

  /// Ascending band edges (`posterize - 1` values in 0..1), or null for
  /// evenly spaced edges.
  final List<double>? thresholds;

  /// Gaussian blur sigma in px at 1080p (0-20); 0 means off. Scaled by the
  /// screen height / 1080.
  final double blur;

  /// -1..1, 0 means unchanged.
  final double brightness;

  /// 0.5..2, 1.0 means unchanged.
  final double contrast;

  /// 0..2, 1.0 means unchanged.
  final double saturation;
  final bool invert;

  /// Outline strength 0..1; 0 means off.
  final double edge;

  /// Original on the left half, filtered on the right.
  final bool split;

  /// Distance from the neutral value inside which brightness, contrast and
  /// saturation count as unchanged (a slider rarely lands exactly on it).
  static const double neutralTolerance = 0.02;
  static const double _tol = neutralTolerance + 1e-9;

  /// [neutralTolerance] with room for float rounding.
  static const double tol = _tol;

  /// True when no filter changes the picture. Brightness, contrast and
  /// saturation within [neutralTolerance] of neutral count as neutral; the
  /// split view alone is not "off".
  bool get isOff =>
      !greyscale &&
      posterize < minBands &&
      blur <= 0 &&
      brightness.abs() <= _tol &&
      (contrast - 1).abs() <= _tol &&
      (saturation - 1).abs() <= _tol &&
      !invert &&
      edge <= 0 &&
      !split;

  /// The filter keys, in the order they are applied when parsing.
  static const List<String> keys = _keys;

  static double _snap(double v, double neutral) =>
      (v - neutral).abs() <= _tol ? neutral : v;

  /// Evenly spaced band edges for [bands] bands: i / bands.
  static List<double> defaultThresholds(int bands) => [
    for (var i = 1; i < bands; i++) i / bands,
  ];

  /// The band edges in effect: [thresholds] or the even default.
  List<double> get effectiveThresholds => posterize >= minBands
      ? (thresholds ?? defaultThresholds(posterize))
      : const [];

  static const _keys = [
    'greyscale',
    'posterize',
    'thresholds',
    'blur',
    'brightness',
    'contrast',
    'saturation',
    'invert',
    'edge',
    'split',
  ];

  static Never _invalid(String key, String expected, Object? got) =>
      throw FormatException('filters.$key must be $expected, got $got');

  static bool _isDefaultThresholds(int bands, List<double> t) {
    final d = defaultThresholds(bands);
    if (d.length != t.length) return false;
    for (var i = 0; i < d.length; i++) {
      if ((d[i] - t[i]).abs() > 1e-9) return false;
    }
    return true;
  }

  static double _range(String key, Object? v, double lo, double hi) {
    if (v is num && v.isFinite) {
      final d = v.toDouble();
      if (d >= lo && d <= hi) return d;
    }
    _invalid(key, 'a number from $lo to $hi', v);
  }

  static bool _flag(String key, Object? v) {
    if (v is bool) return v;
    _invalid(key, 'true or false', v);
  }

  static int _bands(Object? v) {
    final n = v is int
        ? v
        : (v is double && v.isFinite && v == v.roundToDouble()
              ? v.toInt()
              : null);
    if (n != null && (n == 0 || (n >= minBands && n <= maxBands))) return n;
    _invalid('posterize', '0 or 2 to 5', v);
  }

  /// Checks the keys of a partial filter set and returns them typed; unknown
  /// keys are dropped. `thresholds` may be null (back to evenly spaced); its
  /// length is checked against `posterize` in [merged]. Throws
  /// [FormatException] naming the key for a bad value.
  static Map<String, Object?> validate(Map<String, dynamic> partial) {
    final out = <String, Object?>{};
    for (final e in partial.entries) {
      final v = e.value;
      switch (e.key) {
        case 'greyscale' || 'invert' || 'split':
          out[e.key] = _flag(e.key, v);
        case 'posterize':
          out[e.key] = _bands(v);
        case 'thresholds':
          if (v == null) {
            out[e.key] = null;
          } else if (v is List) {
            out[e.key] = <double>[
              for (final x in v) _range('thresholds', x, 0, 1),
            ];
          } else {
            _invalid('thresholds', 'a list', v);
          }
        case 'blur':
          out[e.key] = _range('blur', v, 0, maxBlur);
        case 'brightness':
          out[e.key] = _range('brightness', v, -1, 1);
        case 'contrast':
          out[e.key] = _range('contrast', v, 0.5, 2);
        case 'saturation':
          out[e.key] = _range('saturation', v, 0, 2);
        case 'edge':
          out[e.key] = _range('edge', v, 0, 1);
      }
    }
    return out;
  }

  /// These filters with [partial] applied (see [validate]). Changing
  /// `posterize` without `thresholds` resets the edges to even. Throws
  /// [FormatException] on a bad value, a wrong threshold count or unsorted
  /// thresholds; nothing is changed then.
  Filters merged(Map<String, dynamic> partial) {
    final p = validate(partial);
    final bands = p.containsKey('posterize')
        ? p['posterize']! as int
        : posterize;
    List<double>? t;
    if (p.containsKey('thresholds')) {
      t = p['thresholds'] as List<double>?;
    } else if (bands == posterize) {
      t = thresholds;
    }
    if (t != null) {
      if (bands < minBands || t.length != bands - 1) {
        _invalid('thresholds', '${bands < minBands ? 0 : bands - 1} values', t);
      }
      for (var i = 1; i < t.length; i++) {
        if (t[i] < t[i - 1]) _invalid('thresholds', 'ascending', t);
      }
      if (_isDefaultThresholds(bands, t)) t = null;
    }
    return Filters(
      greyscale: p['greyscale'] as bool? ?? greyscale,
      posterize: bands,
      thresholds: t,
      blur: p['blur'] as double? ?? blur,
      brightness: _snap(p['brightness'] as double? ?? brightness, 0),
      contrast: _snap(p['contrast'] as double? ?? contrast, 1),
      saturation: _snap(p['saturation'] as double? ?? saturation, 1),
      invert: p['invert'] as bool? ?? invert,
      edge: p['edge'] as double? ?? edge,
      split: p['split'] as bool? ?? split,
    );
  }

  /// Never throws: a non-object gives [off], a bad key keeps its default and
  /// a bad `thresholds` list is dropped.
  factory Filters.fromJson(Object? json) {
    if (json is! Map) return off;
    final m = {for (final e in json.entries) e.key.toString(): e.value};
    var f = off;
    // One key at a time, posterize before thresholds, so a bad key does not
    // take the good ones with it.
    for (final k in _keys) {
      if (!m.containsKey(k)) continue;
      try {
        f = f.merged({k: m[k]});
      } on FormatException {
        // Keep the default for this key.
      }
    }
    return f;
  }

  Map<String, dynamic> toJson() => {
    'greyscale': greyscale,
    'posterize': posterize,
    if (thresholds != null) 'thresholds': thresholds,
    'blur': blur,
    'brightness': brightness,
    'contrast': contrast,
    'saturation': saturation,
    'invert': invert,
    'edge': edge,
    'split': split,
  };

  Filters copyWith({
    bool? greyscale,
    int? posterize,
    List<double>? thresholds,
    bool clearThresholds = false,
    double? blur,
    double? brightness,
    double? contrast,
    double? saturation,
    bool? invert,
    double? edge,
    bool? split,
  }) {
    final bands = posterize ?? this.posterize;
    var t = clearThresholds ? null : (thresholds ?? this.thresholds);
    // Edges of the wrong count would draw the wrong bands.
    if (t != null && (bands < minBands || t.length != bands - 1)) t = null;
    return Filters(
      greyscale: greyscale ?? this.greyscale,
      posterize: bands,
      thresholds: t,
      blur: blur ?? this.blur,
      brightness: brightness ?? this.brightness,
      contrast: contrast ?? this.contrast,
      saturation: saturation ?? this.saturation,
      invert: invert ?? this.invert,
      edge: edge ?? this.edge,
      split: split ?? this.split,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Filters &&
      other.greyscale == greyscale &&
      other.posterize == posterize &&
      listEquals(other.thresholds, thresholds) &&
      other.blur == blur &&
      other.brightness == brightness &&
      other.contrast == contrast &&
      other.saturation == saturation &&
      other.invert == invert &&
      other.edge == edge &&
      other.split == split;

  @override
  int get hashCode => Object.hash(
    greyscale,
    posterize,
    thresholds == null ? null : Object.hashAll(thresholds!),
    blur,
    brightness,
    contrast,
    saturation,
    invert,
    edge,
    split,
  );

  @override
  String toString() => 'Filters(${toJson()})';
}

// ------------------------------------------------------------- TimerState --

/// Limits for timer requests (connection spec section 9, story 15).
const int kTimerMinPoseSeconds = 5;
const int kTimerMaxPoseSeconds = 3600;
const int kTimerMaxBreakSeconds = 300;
const int kTimerMaxPlaylist = 100;
const int kTimerMinRemindMin = 10;
const int kTimerMaxRemindMin = 120;

/// The session timer. Session only: it is not saved with scenes and not part
/// of the undo history.
///
/// `mode` is `off`, `stopwatch` or `gesture`; `phase` is `pose`, `break` or
/// `done`. All times are absolute TV epoch milliseconds, never "seconds
/// left" (connection spec 5.3): `endsAt` ends the current pose or break;
/// `pausedAt` is set while paused (the remaining time is then
/// `endsAt - pausedAt`); `elapsedMs` is the stopwatch time accumulated before
/// the current run, which began at `startedAt`.
@immutable
class TimerState {
  const TimerState({
    this.mode = 'off',
    this.phase = 'pose',
    this.startedAt,
    this.pausedAt,
    this.endsAt,
    this.elapsedMs = 0,
    this.poseSeconds = 0,
    this.breakSeconds = 0,
    this.shuffle = false,
    this.playlist = const [],
    this.order = const [],
    this.index = 0,
    this.remindEveryMin = 0,
    this.nextReminderAt,
  });

  static const TimerState off = TimerState();

  static const String modeOff = 'off';
  static const String modeStopwatch = 'stopwatch';
  static const String modeGesture = 'gesture';
  static const String phasePose = 'pose';
  static const String phaseBreak = 'break';
  static const String phaseDone = 'done';

  final String mode;
  final String phase;
  final int? startedAt;
  final int? pausedAt;
  final int? endsAt;
  final int elapsedMs;
  final int poseSeconds;
  final int breakSeconds;
  final bool shuffle;

  /// Image ids of a gesture session, in the order they were chosen.
  final List<String> playlist;

  /// Indices into [playlist] in the order the poses are shown (shuffled when
  /// [shuffle]); empty means playlist order.
  final List<int> order;

  /// Position in [order] (0-based) of the current pose.
  final int index;

  /// Eye-rest reminder interval in minutes, 0 for off.
  final int remindEveryMin;
  final int? nextReminderAt;

  bool get isOff => mode == modeOff;
  bool get isStopwatch => mode == modeStopwatch;
  bool get isGesture => mode == modeGesture;
  bool get isPaused => pausedAt != null;

  /// A stopwatch or gesture session exists (including its done message).
  bool get isRunning => !isOff;

  /// Number of poses in this session.
  int get poseCount => order.isNotEmpty ? order.length : playlist.length;

  /// The image id of the pose at [index], or null.
  String? get currentImageId {
    if (!isGesture || index < 0 || index >= poseCount) return null;
    final at = order.isNotEmpty ? order[index] : index;
    return at >= 0 && at < playlist.length ? playlist[at] : null;
  }

  /// Milliseconds left of the current pose or break at [tvNowMs] (frozen while
  /// paused), never negative; null when nothing counts down.
  int? remainingMs(int tvNowMs) {
    final end = endsAt;
    if (end == null || !isGesture) return null;
    final left = end - (pausedAt ?? tvNowMs);
    return left < 0 ? 0 : left;
  }

  /// Stopwatch time in milliseconds at [tvNowMs] (frozen while paused).
  int elapsedAt(int tvNowMs) {
    final start = startedAt;
    if (start == null) return elapsedMs;
    final run = (pausedAt ?? tvNowMs) - start;
    return elapsedMs + (run < 0 ? 0 : run);
  }

  /// Whether [minutes] is a valid reminder interval (0 or 10-120).
  static bool validRemindMinutes(int minutes) =>
      minutes == 0 ||
      (minutes >= kTimerMinRemindMin && minutes <= kTimerMaxRemindMin);

  /// Whether [seconds] is a valid pose length (5-3600).
  static bool validPoseSeconds(int seconds) =>
      seconds >= kTimerMinPoseSeconds && seconds <= kTimerMaxPoseSeconds;

  /// Whether [seconds] is a valid break length (0-300).
  static bool validBreakSeconds(int seconds) =>
      seconds >= 0 && seconds <= kTimerMaxBreakSeconds;

  /// Whether [count] is a valid playlist size (1-100).
  static bool validPlaylistSize(int count) =>
      count >= 1 && count <= kTimerMaxPlaylist;

  /// Parses a timer. Never throws: anything unusable falls back to a safe
  /// value (an unknown mode is off, bad numbers become defaults, `order`
  /// entries outside the playlist are dropped, `index` is clamped).
  factory TimerState.fromJson(Object? json) {
    if (json is! Map) return TimerState.off;
    final m = json;
    int? num_(String k, {int min = 0, int max = 1 << 50}) {
      final v = m[k];
      if (v is! num || !v.isFinite) return null;
      final i = v.toInt();
      return i < min || i > max ? null : i;
    }

    final modeRaw = m['mode'];
    final mode = modeRaw == modeStopwatch || modeRaw == modeGesture
        ? modeRaw as String
        : modeOff;
    final phaseRaw = m['phase'];
    final phase = phaseRaw == phaseBreak || phaseRaw == phaseDone
        ? phaseRaw as String
        : phasePose;
    final rawList = m['playlist'];
    final playlist = [
      if (rawList is List)
        for (final e in rawList)
          if (e is String) e,
    ];
    final rawOrder = m['order'];
    final order = [
      if (rawOrder is List)
        for (final e in rawOrder)
          if (e is int && e >= 0 && e < playlist.length) e,
    ];
    final count = order.isNotEmpty ? order.length : playlist.length;
    final index = (num_('index') ?? 0).clamp(0, count == 0 ? 0 : count - 1);
    final pose = num_('poseSeconds');
    final brk = num_('breakSeconds');
    final remind = num_('remindEveryMin');
    return TimerState(
      mode: mode,
      phase: phase,
      startedAt: num_('startedAt'),
      pausedAt: num_('pausedAt'),
      endsAt: num_('endsAt'),
      elapsedMs: num_('elapsedMs') ?? 0,
      poseSeconds: pose != null && validPoseSeconds(pose) ? pose : 0,
      breakSeconds: brk != null && validBreakSeconds(brk) ? brk : 0,
      shuffle: m['shuffle'] == true,
      playlist: playlist,
      order: order,
      index: index,
      remindEveryMin: remind != null && validRemindMinutes(remind) ? remind : 0,
      nextReminderAt: num_('nextReminderAt'),
    );
  }

  Map<String, dynamic> toJson() => {
    'mode': mode,
    'phase': phase,
    if (startedAt != null) 'startedAt': startedAt,
    if (pausedAt != null) 'pausedAt': pausedAt,
    if (endsAt != null) 'endsAt': endsAt,
    'elapsedMs': elapsedMs,
    'poseSeconds': poseSeconds,
    'breakSeconds': breakSeconds,
    'shuffle': shuffle,
    'playlist': playlist,
    'order': order,
    'index': index,
    'remindEveryMin': remindEveryMin,
    if (nextReminderAt != null) 'nextReminderAt': nextReminderAt,
  };

  /// A copy with the given fields; the `clear*` flags put a nullable field
  /// back to null.
  TimerState copyWith({
    String? mode,
    String? phase,
    int? startedAt,
    bool clearStartedAt = false,
    int? pausedAt,
    bool clearPausedAt = false,
    int? endsAt,
    bool clearEndsAt = false,
    int? elapsedMs,
    int? poseSeconds,
    int? breakSeconds,
    bool? shuffle,
    List<String>? playlist,
    List<int>? order,
    int? index,
    int? remindEveryMin,
    int? nextReminderAt,
    bool clearNextReminderAt = false,
  }) => TimerState(
    mode: mode ?? this.mode,
    phase: phase ?? this.phase,
    startedAt: clearStartedAt ? null : (startedAt ?? this.startedAt),
    pausedAt: clearPausedAt ? null : (pausedAt ?? this.pausedAt),
    endsAt: clearEndsAt ? null : (endsAt ?? this.endsAt),
    elapsedMs: elapsedMs ?? this.elapsedMs,
    poseSeconds: poseSeconds ?? this.poseSeconds,
    breakSeconds: breakSeconds ?? this.breakSeconds,
    shuffle: shuffle ?? this.shuffle,
    playlist: playlist ?? this.playlist,
    order: order ?? this.order,
    index: index ?? this.index,
    remindEveryMin: remindEveryMin ?? this.remindEveryMin,
    nextReminderAt: clearNextReminderAt
        ? null
        : (nextReminderAt ?? this.nextReminderAt),
  );

  @override
  bool operator ==(Object other) =>
      other is TimerState &&
      other.mode == mode &&
      other.phase == phase &&
      other.startedAt == startedAt &&
      other.pausedAt == pausedAt &&
      other.endsAt == endsAt &&
      other.elapsedMs == elapsedMs &&
      other.poseSeconds == poseSeconds &&
      other.breakSeconds == breakSeconds &&
      other.shuffle == shuffle &&
      listEquals(other.playlist, playlist) &&
      listEquals(other.order, order) &&
      other.index == index &&
      other.remindEveryMin == remindEveryMin &&
      other.nextReminderAt == nextReminderAt;

  @override
  int get hashCode => Object.hash(
    mode,
    phase,
    startedAt,
    pausedAt,
    endsAt,
    elapsedMs,
    poseSeconds,
    breakSeconds,
    shuffle,
    Object.hashAll(playlist),
    Object.hashAll(order),
    index,
    remindEveryMin,
    nextReminderAt,
  );

  @override
  String toString() => 'TimerState(${toJson()})';
}

// ------------------------------------------------------------- Background --

/// Colour shown behind (and around) the image, as `#RRGGBB`.
@immutable
class Background {
  const Background({this.color = '#000000'});

  final String color;

  factory Background.fromJson(Object? json) {
    final m = _map(json, 'background');
    return Background(color: _str(m, 'color', '#000000', 'background.'));
  }

  Map<String, dynamic> toJson() => {'color': color};

  Background copyWith({String? color}) =>
      Background(color: color ?? this.color);

  @override
  bool operator ==(Object other) => other is Background && other.color == color;

  @override
  int get hashCode => color.hashCode;

  @override
  String toString() => 'Background(${toJson()})';
}

// ------------------------------------------------------------------ Scene --

/// Everything the TV is showing. The TV owns it; phones keep a copy.
@immutable
class Scene {
  const Scene({
    this.imageId,
    this.view = ViewState.fit,
    this.crop = Crop.full,
    this.overlays = const [],
    this.filters = Filters.off,
    this.timer = TimerState.off,
    this.background = const Background(),
    this.guidesHidden = false,
    this.rev = 0,
  });

  final String? imageId;
  final ViewState view;
  final Crop crop;
  final List<OverlaySpec> overlays;
  final Filters filters;
  final TimerState timer;
  final Background background;

  /// "Hide all guides": overlays are kept but not drawn. Persisted with the
  /// scene, but not part of the undo history.
  final bool guidesHidden;
  final int rev;

  /// Parses a scene. Throws [FormatException] on a wrong type or a non-object.
  factory Scene.fromJson(Object? json) {
    final m = _map(json, 'scene');
    final rawOverlays = m['overlays'];
    final List<OverlaySpec> overlays;
    if (rawOverlays == null) {
      overlays = const [];
    } else if (rawOverlays is List) {
      overlays = [
        for (var i = 0; i < rawOverlays.length; i++)
          OverlaySpec.fromJson(rawOverlays[i], i),
      ];
    } else {
      _bad('overlays', 'a list', rawOverlays);
    }
    return Scene(
      imageId: _strOrNull(m, 'imageId', ''),
      view: m['view'] == null ? ViewState.fit : ViewState.fromJson(m['view']),
      crop: m['crop'] == null ? Crop.full : Crop.fromJson(m['crop']),
      overlays: overlays,
      filters: m['filters'] == null
          ? Filters.off
          : Filters.fromJson(m['filters']),
      timer: m['timer'] == null
          ? TimerState.off
          : TimerState.fromJson(m['timer']),
      background: m['background'] == null
          ? const Background()
          : Background.fromJson(m['background']),
      guidesHidden: _bool(m, 'guidesHidden', false, ''),
      rev: _int(m, 'rev', 0, ''),
    );
  }

  Map<String, dynamic> toJson() => {
    if (imageId != null) 'imageId': imageId,
    'view': view.toJson(),
    'crop': crop.toJson(),
    'overlays': [for (final o in overlays) o.toJson()],
    'filters': filters.toJson(),
    'timer': timer.toJson(),
    'background': background.toJson(),
    'guidesHidden': guidesHidden,
    'rev': rev,
  };

  Scene copyWith({
    String? imageId,
    bool clearImage = false,
    ViewState? view,
    Crop? crop,
    List<OverlaySpec>? overlays,
    Filters? filters,
    TimerState? timer,
    Background? background,
    bool? guidesHidden,
    int? rev,
  }) => Scene(
    imageId: clearImage ? null : (imageId ?? this.imageId),
    view: view ?? this.view,
    crop: crop ?? this.crop,
    overlays: overlays ?? this.overlays,
    filters: filters ?? this.filters,
    timer: timer ?? this.timer,
    background: background ?? this.background,
    guidesHidden: guidesHidden ?? this.guidesHidden,
    rev: rev ?? this.rev,
  );

  @override
  bool operator ==(Object other) =>
      other is Scene &&
      other.imageId == imageId &&
      other.view == view &&
      other.crop == crop &&
      listEquals(other.overlays, overlays) &&
      other.filters == filters &&
      other.timer == timer &&
      other.background == background &&
      other.guidesHidden == guidesHidden &&
      other.rev == rev;

  @override
  int get hashCode => Object.hash(
    imageId,
    view,
    crop,
    Object.hashAll(overlays),
    filters,
    timer,
    background,
    guidesHidden,
    rev,
  );

  @override
  String toString() => 'Scene(${toJson()})';
}
