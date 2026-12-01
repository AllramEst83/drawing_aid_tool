import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum PreviewQuality { high, dataSaver }

enum LengthUnits { cm, inch }

enum PaperSize {
  a5('A5'),
  a4('A4'),
  a3('A3'),
  a2('A2'),
  letter('Letter');

  const PaperSize(this.label);
  final String label;
}

/// Longest phone name or TV label.
const kMaxNameLength = 40;

/// The most the interface can be dimmed (percent).
const kMaxInterfaceDimming = 60;

int _dimming(Object? v) =>
    v is num ? v.round().clamp(0, kMaxInterfaceDimming) : 0;

/// True when [name] has a control character (newline, tab, escape, ...).
bool hasControlChars(String name) => name.runes.any((r) => r < 32 || r == 127);

/// Units from the country: inches in the US, Liberia and Myanmar.
LengthUnits unitsForLocale(ui.Locale locale) {
  const inchCountries = {'US', 'LR', 'MM'};
  return inchCountries.contains(locale.countryCode?.toUpperCase())
      ? LengthUnits.inch
      : LengthUnits.cm;
}

T _enum<T extends Enum>(List<T> values, Object? raw, T fallback) {
  if (raw is String) {
    for (final v in values) {
      if (v.name == raw) return v;
    }
  }
  return fallback;
}

/// The saved presets in [raw]: damaged entries and extras are dropped, names
/// stay unique.
List<FilterPreset> _presets(Object? raw) {
  if (raw is! List) return const [];
  final out = <FilterPreset>[];
  for (final item in raw) {
    final p = FilterPreset.tryParse(item);
    if (p == null ||
        out.any((o) => _sameName(o.name, p.name)) ||
        presetNameProblem(p.name) != null) {
      continue;
    }
    out.add(p);
    if (out.length >= kMaxFilterPresets) break;
  }
  return out;
}

bool _bool(Object? raw, bool fallback) => raw is bool ? raw : fallback;

/// Most value presets a phone keeps.
const kMaxFilterPresets = 10;

/// Names the built-in presets use; a saved preset cannot take them.
const kReservedPresetNames = [
  'Original',
  'Greyscale',
  'Values (notan 3)',
  'Squint',
];

bool _sameName(String a, String b) => a.toLowerCase() == b.toLowerCase();

/// Why [name] cannot be a saved preset's name, or null when it can.
String? presetNameProblem(String name) {
  if (kReservedPresetNames.any((r) => _sameName(r, name.trim()))) {
    return 'That name is used by a built-in preset';
  }
  return null;
}

/// Longest preset name.
const kMaxPresetName = 24;

/// A named set of value filters the user saved on this phone.
@immutable
class FilterPreset {
  const FilterPreset(this.name, this.filters);

  final String name;
  final Filters filters;

  /// Null for anything that is not a preset (a stored list may be damaged).
  static FilterPreset? tryParse(Object? json) {
    if (json is! Map) return null;
    final name = json['name'];
    if (name is! String) return null;
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed.runes.length > kMaxPresetName) return null;
    if (hasControlChars(trimmed)) return null;
    final raw = json['filters'];
    if (raw is! Map) return null;
    try {
      // Strict: a damaged preset is dropped, not turned into "off".
      final known = {
        for (final e in raw.entries)
          if (Filters.keys.contains(e.key.toString()))
            e.key.toString(): e.value,
      };
      final f = Filters.off.merged(known);
      if (f.copyWith(split: false).isOff) return null;
      return FilterPreset(trimmed, f.copyWith(split: false));
    } on FormatException {
      return null;
    }
  }

  Map<String, Object?> toJson() => {'name': name, 'filters': filters.toJson()};

  @override
  bool operator ==(Object other) =>
      other is FilterPreset && other.name == name && other.filters == filters;

  @override
  int get hashCode => Object.hash(name, filters);
}

/// Phone-local settings (`settings.md` Phone). Immutable; edited through
/// [PhoneSettingsController].
class PhoneSettings {
  const PhoneSettings({
    this.leftHanded = false,
    this.interfaceDimming = 0,
    this.englishOnly = false,
    this.haptics = true,
    this.keepScreenOn = false,
    this.previewQuality = PreviewQuality.high,
    this.units = LengthUnits.cm,
    this.paperSize = PaperSize.a4,
    this.paperLandscape = false,
    this.guideSeen = false,
    this.coachSeen = false,
    this.filterPresets = const [],
  });

  /// Reads a stored map; anything missing or of the wrong type falls back to
  /// the default, unknown keys are ignored.
  factory PhoneSettings.fromJson(Object? json, {required LengthUnits units}) {
    final m = json is Map ? json : const {};
    return PhoneSettings(
      leftHanded: _bool(m['leftHanded'], false),
      interfaceDimming: _dimming(m['interfaceDimming']),
      englishOnly: m['language'] == 'en',
      haptics: _bool(m['haptics'], true),
      keepScreenOn: _bool(m['keepScreenOn'], false),
      previewQuality: _enum(
        PreviewQuality.values,
        m['previewQuality'],
        PreviewQuality.high,
      ),
      units: _enum(LengthUnits.values, m['units'], units),
      paperSize: _enum(PaperSize.values, m['paperSize'], PaperSize.a4),
      paperLandscape: _bool(m['paperLandscape'], false),
      guideSeen: _bool(m['guideSeen'], false),
      coachSeen: _bool(m['coachSeen'], false),
      filterPresets: _presets(m['filterPresets']),
    );
  }

  final bool leftHanded;

  /// How much the controls are dimmed, 0 to 60 percent. The picture never is.
  final int interfaceDimming;

  /// Language: false = follow the system, true = English.
  final bool englishOnly;
  final bool haptics;
  final bool keepScreenOn;
  final PreviewQuality previewQuality;
  final LengthUnits units;
  final PaperSize paperSize;

  /// Stored for the paper grid (story 11).
  final bool paperLandscape;
  final bool guideSeen;
  final bool coachSeen;

  /// The value presets saved here (at most [kMaxFilterPresets]).
  final List<FilterPreset> filterPresets;

  bool get dataSaver => previewQuality == PreviewQuality.dataSaver;

  /// Decode edge of the preview in pixels; null keeps the full 1280 px.
  int? get previewMaxEdge => dataSaver ? 640 : null;

  PhoneSettings copyWith({
    bool? leftHanded,
    int? interfaceDimming,
    bool? englishOnly,
    bool? haptics,
    bool? keepScreenOn,
    PreviewQuality? previewQuality,
    LengthUnits? units,
    PaperSize? paperSize,
    bool? paperLandscape,
    bool? guideSeen,
    bool? coachSeen,
    List<FilterPreset>? filterPresets,
  }) => PhoneSettings(
    leftHanded: leftHanded ?? this.leftHanded,
    interfaceDimming: (interfaceDimming ?? this.interfaceDimming).clamp(
      0,
      kMaxInterfaceDimming,
    ),
    englishOnly: englishOnly ?? this.englishOnly,
    haptics: haptics ?? this.haptics,
    keepScreenOn: keepScreenOn ?? this.keepScreenOn,
    previewQuality: previewQuality ?? this.previewQuality,
    units: units ?? this.units,
    paperSize: paperSize ?? this.paperSize,
    paperLandscape: paperLandscape ?? this.paperLandscape,
    guideSeen: guideSeen ?? this.guideSeen,
    coachSeen: coachSeen ?? this.coachSeen,
    filterPresets: filterPresets ?? this.filterPresets,
  );

  Map<String, Object?> toJson() => {
    'leftHanded': leftHanded,
    'interfaceDimming': interfaceDimming,
    'language': englishOnly ? 'en' : 'system',
    'haptics': haptics,
    'keepScreenOn': keepScreenOn,
    'previewQuality': previewQuality.name,
    'units': units.name,
    'paperSize': paperSize.name,
    'paperLandscape': paperLandscape,
    'guideSeen': guideSeen,
    'coachSeen': coachSeen,
    'filterPresets': [for (final p in filterPresets) p.toJson()],
  };

  @override
  bool operator ==(Object other) =>
      other is PhoneSettings &&
      jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// Holds the [PhoneSettings] and saves every change to `SharedPreferences`.
class PhoneSettingsController extends ChangeNotifier {
  PhoneSettingsController([this._value = const PhoneSettings(), this._prefs]);

  static const prefsKey = 'drawaid.phone_settings';

  /// Loads the saved settings; a missing or unreadable store gives defaults
  /// (units from [locale]).
  static Future<PhoneSettingsController> load({
    SharedPreferences? prefs,
    ui.Locale? locale,
  }) async {
    final defaultUnits = unitsForLocale(
      locale ?? ui.PlatformDispatcher.instance.locale,
    );
    SharedPreferences? p = prefs;
    try {
      p ??= await SharedPreferences.getInstance();
    } catch (_) {}
    Object? raw;
    try {
      final text = p?.getString(prefsKey);
      if (text != null) raw = jsonDecode(text);
    } catch (_) {}
    return PhoneSettingsController(
      PhoneSettings.fromJson(raw, units: defaultUnits),
      p,
    );
  }

  PhoneSettings _value;
  SharedPreferences? _prefs;

  PhoneSettings get value => _value;

  void update(PhoneSettings Function(PhoneSettings) change) {
    final next = change(_value);
    if (next == _value) return;
    _value = next;
    notifyListeners();
    unawaited(_save(next));
  }

  /// A failed write keeps the in-memory value; without a store, the next
  /// update tries to open one again.
  Future<void> _save(PhoneSettings next) async {
    try {
      _prefs ??= await SharedPreferences.getInstance();
      await _prefs!
          .setString(prefsKey, jsonEncode(next.toJson()))
          .catchError((Object _) => false);
    } catch (_) {}
  }

  /// Saves [filters] as [name] (replacing a preset of that name, whatever its
  /// letter case). False when the name is empty, too long, built in, when
  /// every filter is off, or when there are already [kMaxFilterPresets] other
  /// presets.
  bool savePreset(String name, Filters filters) {
    final trimmed = name.trim();
    if (trimmed.isEmpty ||
        trimmed.runes.length > kMaxPresetName ||
        hasControlChars(trimmed) ||
        presetNameProblem(trimmed) != null ||
        filters.copyWith(split: false).isOff) {
      return false;
    }
    final list = _value.filterPresets;
    final others = [
      for (final p in list)
        if (!_sameName(p.name, trimmed)) p,
    ];
    if (others.length >= kMaxFilterPresets) return false;
    final saved = FilterPreset(trimmed, filters.copyWith(split: false));
    final at = list.indexWhere((p) => _sameName(p.name, trimmed));
    update(
      (s) => s.copyWith(
        filterPresets: at >= 0
            ? [for (var i = 0; i < list.length; i++) i == at ? saved : list[i]]
            : [...list, saved],
      ),
    );
    return true;
  }

  void deletePreset(String name) => update(
    (s) => s.copyWith(
      filterPresets: [
        for (final p in s.filterPresets)
          if (p.name != name) p,
      ],
    ),
  );

  void markGuideSeen() => update((s) => s.copyWith(guideSeen: true));
  void markCoachSeen() => update((s) => s.copyWith(coachSeen: true));

  /// The guide was replayed from Help: the coach mark shows again too.
  void resetOnboarding() =>
      update((s) => s.copyWith(guideSeen: true, coachSeen: false));
}
