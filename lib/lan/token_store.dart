import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Saved pairing record for a Drawing Aid TV, keyed by [hubId].
class SavedHubPairing {
  const SavedHubPairing({
    required this.hubId,
    required this.token,
    required this.lastHost,
    required this.lastPort,
    required this.hubName,
    this.label,
  });

  final String hubId;
  final String token;
  final String lastHost;
  final int lastPort;
  final String hubName;

  /// Local label chosen on this phone; the TV's own name is [hubName].
  final String? label;

  /// What the phone shows for this TV.
  String get displayName =>
      (label != null && label!.trim().isNotEmpty) ? label!.trim() : hubName;

  SavedHubPairing copyWith({
    String? token,
    String? lastHost,
    int? lastPort,
    String? hubName,
    String? label,
    bool clearLabel = false,
  }) => SavedHubPairing(
    hubId: hubId,
    token: token ?? this.token,
    lastHost: lastHost ?? this.lastHost,
    lastPort: lastPort ?? this.lastPort,
    hubName: hubName ?? this.hubName,
    label: clearLabel ? null : (label ?? this.label),
  );
}

abstract class HubTokenStore {
  Future<SavedHubPairing?> getPairing(String hubId);
  Future<SavedHubPairing?> getLastPairing();
  Future<void> savePairing(SavedHubPairing pairing);
  Future<void> removePairing(String hubId);

  /// Every stored pairing, oldest id first.
  Future<List<SavedHubPairing>> allPairings();

  /// Makes [hubId] the TV [getLastPairing] returns.
  Future<void> setActive(String hubId);

  /// Sets or clears (null or blank) the local label of a stored pairing.
  Future<void> setLabel(String hubId, String? label);
}

/// Stores secret pairing tokens in `flutter_secure_storage` and non-secret
/// connection hints (`lastHost`, `lastPort`, `hubName`) in `SharedPreferences`.
class SecureHubTokenStore implements HubTokenStore {
  SecureHubTokenStore({FlutterSecureStorage? secureStorage})
    : _secure = secureStorage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _secure;
  static const _tokenPrefix = 'drawaid.token_';
  static const _metaPrefix = 'drawaid.meta_';
  static const _lastHubKey = 'drawaid.last_id';

  @override
  Future<SavedHubPairing?> getPairing(String hubId) async {
    final token = await _secure.read(key: '$_tokenPrefix$hubId');
    if (token == null || token.isEmpty) return null;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('$_metaPrefix$hubId');
    if (raw == null) return null;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return SavedHubPairing(
        hubId: hubId,
        token: token,
        lastHost: map['host'] as String? ?? '',
        lastPort: (map['port'] as num?)?.toInt() ?? 8771,
        hubName: map['name'] as String? ?? 'Drawing Aid TV',
        label: map['label'] as String?,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<SavedHubPairing?> getLastPairing() async {
    final prefs = await SharedPreferences.getInstance();
    final lastId = prefs.getString(_lastHubKey);
    if (lastId == null || lastId.isEmpty) return null;
    return getPairing(lastId);
  }

  @override
  Future<void> savePairing(SavedHubPairing pairing) async {
    await _secure.write(
      key: '$_tokenPrefix${pairing.hubId}',
      value: pairing.token,
    );
    final prefs = await SharedPreferences.getInstance();
    var label = pairing.label;
    if (label == null) {
      // Re-pairing keeps the label chosen on this phone.
      try {
        final old = prefs.getString('$_metaPrefix${pairing.hubId}');
        if (old != null) {
          label = (jsonDecode(old) as Map<String, dynamic>)['label'] as String?;
        }
      } catch (_) {}
    }
    await prefs.setString(
      '$_metaPrefix${pairing.hubId}',
      jsonEncode({
        'host': pairing.lastHost,
        'port': pairing.lastPort,
        'name': pairing.hubName,
        'label': ?label,
      }),
    );
    await prefs.setString(_lastHubKey, pairing.hubId);
  }

  @override
  Future<List<SavedHubPairing>> allPairings() async {
    final prefs = await SharedPreferences.getInstance();
    final ids = [
      for (final k in prefs.getKeys())
        if (k.startsWith(_metaPrefix)) k.substring(_metaPrefix.length),
    ]..sort();
    final out = <SavedHubPairing>[];
    for (final id in ids) {
      final p = await getPairing(id);
      if (p != null) out.add(p);
    }
    return out;
  }

  @override
  Future<void> setActive(String hubId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastHubKey, hubId);
  }

  @override
  Future<void> setLabel(String hubId, String? label) async {
    final p = await getPairing(hubId);
    if (p == null) return;
    final prefs = await SharedPreferences.getInstance();
    final blank = label == null || label.trim().isEmpty;
    await prefs.setString(
      '$_metaPrefix$hubId',
      jsonEncode({
        'host': p.lastHost,
        'port': p.lastPort,
        'name': p.hubName,
        'label': ?(blank ? null : label.trim()),
      }),
    );
  }

  @override
  Future<void> removePairing(String hubId) async {
    await _secure.delete(key: '$_tokenPrefix$hubId');
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('$_metaPrefix$hubId');
    if (prefs.getString(_lastHubKey) == hubId) {
      // Like the memory store: fall back to a remaining pairing, if any.
      await prefs.remove(_lastHubKey);
      final rest = [
        for (final k in prefs.getKeys())
          if (k.startsWith(_metaPrefix)) k.substring(_metaPrefix.length),
      ]..sort();
      if (rest.isNotEmpty) {
        await prefs.setString(_lastHubKey, rest.first);
      }
    }
  }
}

/// In-memory token store for unit and integration tests.
class MemoryHubTokenStore implements HubTokenStore {
  final Map<String, SavedHubPairing> _pairings = {};
  String? _lastId;

  @override
  Future<SavedHubPairing?> getPairing(String hubId) async => _pairings[hubId];

  @override
  Future<SavedHubPairing?> getLastPairing() async =>
      _lastId == null ? null : _pairings[_lastId];

  @override
  Future<void> savePairing(SavedHubPairing pairing) async {
    final old = _pairings[pairing.hubId];
    _pairings[pairing.hubId] = pairing.label == null && old?.label != null
        ? pairing.copyWith(label: old!.label)
        : pairing;
    _lastId = pairing.hubId;
  }

  @override
  Future<List<SavedHubPairing>> allPairings() async => [
    for (final k in _pairings.keys.toList()..sort()) _pairings[k]!,
  ];

  @override
  Future<void> setActive(String hubId) async {
    if (_pairings.containsKey(hubId)) _lastId = hubId;
  }

  @override
  Future<void> setLabel(String hubId, String? label) async {
    final p = _pairings[hubId];
    if (p == null) return;
    final blank = label == null || label.trim().isEmpty;
    _pairings[hubId] = blank
        ? p.copyWith(clearLabel: true)
        : p.copyWith(label: label.trim());
  }

  @override
  Future<void> removePairing(String hubId) async {
    _pairings.remove(hubId);
    if (_lastId == hubId) {
      _lastId = (_pairings.keys.toList()..sort()).firstOrNull;
    }
  }
}
