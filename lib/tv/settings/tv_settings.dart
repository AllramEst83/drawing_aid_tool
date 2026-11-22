import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../tv_store.dart';

/// Default for the profiling overlay setting (build flag).
const bool kProfileOverlay = bool.fromEnvironment('PROFILE_OVERLAY');

enum TvLanguage { system, en }

enum StatusStripMode { always, auto, off }

enum TvBackground {
  black('#000000'),
  grey18('#2E2E2E'),
  white('#FFFFFF');

  const TvBackground(this.hex);

  /// The scene background colour (`#RRGGBB`).
  final String hex;
}

enum EndOfPose { flash, sound, none }

/// Overscan insets in percent of the screen size, per edge (0 to 10, steps
/// of 0.5).
@immutable
class OverscanInsets {
  const OverscanInsets({
    this.left = 0,
    this.top = 0,
    this.right = 0,
    this.bottom = 0,
  });

  static const zero = OverscanInsets();
  static const double max = 10;
  static const double step = 0.5;

  final double left;
  final double top;
  final double right;
  final double bottom;

  bool get isZero => left == 0 && top == 0 && right == 0 && bottom == 0;

  static bool validValue(Object? v) =>
      v is num && v >= 0 && v <= max && (v * 2) == (v * 2).roundToDouble();

  OverscanInsets copyWith({
    double? left,
    double? top,
    double? right,
    double? bottom,
  }) => OverscanInsets(
    left: left ?? this.left,
    top: top ?? this.top,
    right: right ?? this.right,
    bottom: bottom ?? this.bottom,
  );

  Map<String, Object?> toJson() => {
    'left': left,
    'top': top,
    'right': right,
    'bottom': bottom,
  };

  @override
  bool operator ==(Object other) =>
      other is OverscanInsets &&
      other.left == left &&
      other.top == top &&
      other.right == right &&
      other.bottom == bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);
}

final _hexRe = RegExp(r'^#[0-9A-Fa-f]{6}$');

/// Every TV setting (settings.md, TV). Immutable; validated per key.
@immutable
class TvSettings {
  const TvSettings({
    this.tvName = defaultName,
    this.language = TvLanguage.system,
    this.overscan = OverscanInsets.zero,
    this.statusStrip = StatusStripMode.auto,
    this.pictureTipShown = false,
    this.background = TvBackground.grey18,
    this.overlayColor = '#FFFFFF',
    this.overlayOpacity = 60,
    this.keepScreenOn = true,
    this.dimMinutes = 10,
    this.endOfPose = EndOfPose.flash,
    this.restoreLastScene = true,
    this.maxImages = 500,
    this.maxGb = 1.5,
    this.allowPairing = true,
    this.checkUpdatesAtStart = true,
    this.profilingOverlay = kProfileOverlay,
    this.showIpPort = false,
  });

  static const defaultName = 'Drawing Aid TV';
  static const maxNameLength = 40;
  static const dimChoices = [0, 5, 10, 30];

  final String tvName;
  final TvLanguage language;
  final OverscanInsets overscan;
  final StatusStripMode statusStrip;
  final bool pictureTipShown;
  final TvBackground background;
  final String overlayColor;

  /// 10 to 100 percent.
  final int overlayOpacity;
  final bool keepScreenOn;

  /// Minutes of idle before dimming: 0 (off), 5, 10 or 30.
  final int dimMinutes;
  final EndOfPose endOfPose;
  final bool restoreLastScene;
  final int maxImages;
  final double maxGb;
  final bool allowPairing;
  final bool checkUpdatesAtStart;
  final bool profilingOverlay;
  final bool showIpPort;

  int get maxBytes => (maxGb * 1000 * 1000 * 1000).round();

  TvSettings copyWith({
    String? tvName,
    TvLanguage? language,
    OverscanInsets? overscan,
    StatusStripMode? statusStrip,
    bool? pictureTipShown,
    TvBackground? background,
    String? overlayColor,
    int? overlayOpacity,
    bool? keepScreenOn,
    int? dimMinutes,
    EndOfPose? endOfPose,
    bool? restoreLastScene,
    int? maxImages,
    double? maxGb,
    bool? allowPairing,
    bool? checkUpdatesAtStart,
    bool? profilingOverlay,
    bool? showIpPort,
  }) => TvSettings(
    tvName: tvName ?? this.tvName,
    language: language ?? this.language,
    overscan: overscan ?? this.overscan,
    statusStrip: statusStrip ?? this.statusStrip,
    pictureTipShown: pictureTipShown ?? this.pictureTipShown,
    background: background ?? this.background,
    overlayColor: overlayColor ?? this.overlayColor,
    overlayOpacity: overlayOpacity ?? this.overlayOpacity,
    keepScreenOn: keepScreenOn ?? this.keepScreenOn,
    dimMinutes: dimMinutes ?? this.dimMinutes,
    endOfPose: endOfPose ?? this.endOfPose,
    restoreLastScene: restoreLastScene ?? this.restoreLastScene,
    maxImages: maxImages ?? this.maxImages,
    maxGb: maxGb ?? this.maxGb,
    allowPairing: allowPairing ?? this.allowPairing,
    checkUpdatesAtStart: checkUpdatesAtStart ?? this.checkUpdatesAtStart,
    profilingOverlay: profilingOverlay ?? this.profilingOverlay,
    showIpPort: showIpPort ?? this.showIpPort,
  );

  Map<String, Object?> toJson() => {
    'tvName': tvName,
    'language': language.name,
    'overscan': overscan.toJson(),
    'statusStrip': statusStrip.name,
    'pictureTipShown': pictureTipShown,
    'background': background.name,
    'overlayColor': overlayColor,
    'overlayOpacity': overlayOpacity,
    'keepScreenOn': keepScreenOn,
    'dimMinutes': dimMinutes,
    'endOfPose': endOfPose.name,
    'restoreLastScene': restoreLastScene,
    'maxImages': maxImages,
    'maxGb': maxGb,
    'allowPairing': allowPairing,
    'checkUpdatesAtStart': checkUpdatesAtStart,
    'profilingOverlay': profilingOverlay,
    'showIpPort': showIpPort,
  };

  /// Tolerant: not a map gives defaults; unknown keys are ignored and a bad
  /// value falls back to its default. Never throws.
  factory TvSettings.fromJson(Object? raw) {
    if (raw is! Map) return const TvSettings();
    final map = <String, Object?>{
      for (final e in raw.entries)
        if (e.key is String) e.key as String: e.value,
    };
    return const TvSettings().merge(map);
  }

  /// Applies [partial] on top of this value. With [strict], an unknown key or
  /// a bad value throws a [FormatException] and nothing is applied; otherwise
  /// such entries are skipped.
  TvSettings merge(Map<String, Object?> partial, {bool strict = false}) {
    var s = this;
    for (final e in partial.entries) {
      try {
        s = s._applyKey(e.key, e.value, strict);
      } on FormatException {
        if (strict) rethrow;
      }
    }
    return s;
  }

  static T _enum<T extends Enum>(List<T> values, Object? v, String key) {
    if (v is String) {
      for (final c in values) {
        if (c.name == v) return c;
      }
    }
    throw FormatException(
      '$key must be one of ${values.map((e) => e.name).join(', ')}',
    );
  }

  static bool _bool(Object? v, String key) =>
      v is bool ? v : throw FormatException('$key must be true or false');

  static int _int(Object? v, String key, int min, int max) {
    if (v is num && v == v.roundToDouble() && v >= min && v <= max) {
      return v.toInt();
    }
    throw FormatException('$key must be a whole number from $min to $max');
  }

  TvSettings _applyKey(String key, Object? v, bool strict) {
    switch (key) {
      case 'tvName':
        final name = v is String ? v.trim() : '';
        if (name.isEmpty ||
            name.runes.length > maxNameLength ||
            (v as String).runes.any((c) => c < 0x20 || c == 0x7F)) {
          throw const FormatException('tvName must be 1-40 characters');
        }
        return copyWith(tvName: name);
      case 'language':
        return copyWith(language: _enum(TvLanguage.values, v, key));
      case 'overscan':
        return copyWith(overscan: _overscan(v, strict));
      case 'statusStrip':
        return copyWith(statusStrip: _enum(StatusStripMode.values, v, key));
      case 'pictureTipShown':
        return copyWith(pictureTipShown: _bool(v, key));
      case 'background':
        return copyWith(background: _enum(TvBackground.values, v, key));
      case 'overlayColor':
        if (v is! String || !_hexRe.hasMatch(v)) {
          throw const FormatException('overlayColor must be #RRGGBB');
        }
        return copyWith(overlayColor: v.toUpperCase());
      case 'overlayOpacity':
        return copyWith(overlayOpacity: _int(v, key, 10, 100));
      case 'keepScreenOn':
        return copyWith(keepScreenOn: _bool(v, key));
      case 'dimMinutes':
        final m = _int(v, key, 0, 30);
        if (!dimChoices.contains(m)) {
          throw const FormatException('dimMinutes must be 0, 5, 10 or 30');
        }
        return copyWith(dimMinutes: m);
      case 'endOfPose':
        return copyWith(endOfPose: _enum(EndOfPose.values, v, key));
      case 'restoreLastScene':
        return copyWith(restoreLastScene: _bool(v, key));
      case 'maxImages':
        return copyWith(maxImages: _int(v, key, 100, 2000));
      case 'maxGb':
        if (v is! num || !(v >= 0.5 && v <= 4.0)) {
          throw const FormatException('maxGb must be from 0.5 to 4.0');
        }
        return copyWith(maxGb: v.toDouble());
      case 'allowPairing':
        return copyWith(allowPairing: _bool(v, key));
      case 'checkUpdatesAtStart':
        return copyWith(checkUpdatesAtStart: _bool(v, key));
      case 'profilingOverlay':
        return copyWith(profilingOverlay: _bool(v, key));
      case 'showIpPort':
        return copyWith(showIpPort: _bool(v, key));
    }
    throw FormatException('Unknown setting $key');
  }

  /// A number sets all four edges; a map sets the given edges.
  OverscanInsets _overscan(Object? v, bool strict) {
    const msg = 'overscan edges must be 0 to 10 in steps of 0.5';
    if (v is num) {
      if (!OverscanInsets.validValue(v)) throw const FormatException(msg);
      final d = v.toDouble();
      return OverscanInsets(left: d, top: d, right: d, bottom: d);
    }
    if (v is! Map) throw const FormatException(msg);
    var o = overscan;
    for (final e in v.entries) {
      final k = e.key;
      final ok =
          OverscanInsets.validValue(e.value) &&
          (k == 'left' || k == 'top' || k == 'right' || k == 'bottom');
      if (!ok) {
        if (strict) throw const FormatException(msg);
        continue;
      }
      final d = (e.value as num).toDouble();
      o = switch (k) {
        'left' => o.copyWith(left: d),
        'top' => o.copyWith(top: d),
        'right' => o.copyWith(right: d),
        _ => o.copyWith(bottom: d),
      };
    }
    return o;
  }

  @override
  bool operator ==(Object other) =>
      other is TvSettings && jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// Holds the current [TvSettings], applies changes at once and persists them
/// through [TvStore] (when given).
class TvSettingsController extends ValueNotifier<TvSettings> {
  TvSettingsController({this.store, TvSettings initial = const TvSettings()})
    : super(initial);

  final TvStore? store;
  Future<void> _saveChain = Future.value();

  /// Reads the stored settings (corrupt or missing data gives defaults).
  static Future<TvSettingsController> load(TvStore store) async {
    var settings = const TvSettings();
    try {
      final raw = await store.settingsJson();
      if (raw != null) {
        settings = TvSettings.fromJson(jsonDecode(raw));
      } else {
        // First run of this version: keep a name set by an older build.
        final legacy = await store.tvName();
        if (legacy != null) settings = settings.merge({'tvName': legacy});
      }
    } catch (_) {
      settings = const TvSettings();
    }
    return TvSettingsController(store: store, initial: settings);
  }

  /// Applies [next] now; the returned future completes when it is saved.
  Future<void> update(TvSettings next) {
    if (next == value) return Future.value();
    value = next;
    return _persist();
  }

  /// Applies a change computed from the current value.
  Future<void> change(TvSettings Function(TvSettings s) f) => update(f(value));

  /// Validated partial update (phones). Throws [FormatException] and changes
  /// nothing when any entry is bad.
  Future<TvSettings> setPartial(Map<String, Object?> partial) async {
    final next = value.merge(partial, strict: true);
    await update(next);
    return next;
  }

  Future<void> reset() => update(const TvSettings());

  Future<void> _persist() {
    final s = store;
    if (s == null) return Future.value();
    final json = jsonEncode(value.toJson());
    _saveChain = _saveChain.then((_) async {
      try {
        await s.setSettingsJson(json);
      } catch (_) {}
    });
    return _saveChain;
  }
}
