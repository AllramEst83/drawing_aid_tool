import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

/// Stores lightweight TV metadata (stable hub ID, OTA update URL, TV name).
/// Domain data (devices, pairings) lives in Drift SQLite.
abstract class TvStore {
  Future<String> hubId();
  Future<String?> updateSource();
  Future<void> setUpdateSource(String? url);
  Future<String?> tvName();
  Future<void> setTvName(String? name);
  Future<String?> settingsJson();
  Future<void> setSettingsJson(String? json);
}

class PrefsTvStore implements TvStore {
  static const _hubIdKey = 'drawaid.tv_id';
  static const _updateSourceKey = 'drawaid.update_source';
  static const _tvNameKey = 'drawaid.tv_name';
  static const _settingsKey = 'drawing_aid_tv_settings';

  @override
  Future<String> hubId() async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString(_hubIdKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final rand = Random.secure();
    final bytes = List<int>.generate(8, (_) => rand.nextInt(256));
    final generated = bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    await prefs.setString(_hubIdKey, generated);
    return generated;
  }

  @override
  Future<String?> updateSource() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_updateSourceKey);
  }

  @override
  Future<void> setUpdateSource(String? url) async {
    final prefs = await SharedPreferences.getInstance();
    if (url == null || url.isEmpty) {
      await prefs.remove(_updateSourceKey);
    } else {
      await prefs.setString(_updateSourceKey, url);
    }
  }

  @override
  Future<String?> tvName() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_tvNameKey);
  }

  @override
  Future<void> setTvName(String? name) async {
    final prefs = await SharedPreferences.getInstance();
    if (name == null) {
      await prefs.remove(_tvNameKey);
    } else {
      await prefs.setString(_tvNameKey, name);
    }
  }

  @override
  Future<String?> settingsJson() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_settingsKey);
  }

  @override
  Future<void> setSettingsJson(String? json) async {
    final prefs = await SharedPreferences.getInstance();
    if (json == null) {
      await prefs.remove(_settingsKey);
    } else {
      await prefs.setString(_settingsKey, json);
    }
  }
}

class MemoryTvStore implements TvStore {
  MemoryTvStore([this._id = 'hub-test-01']);
  final String _id;
  String? _updateSource;
  String? _tvName;

  @override
  Future<String> hubId() async => _id;

  @override
  Future<String?> updateSource() async => _updateSource;

  @override
  Future<void> setUpdateSource(String? url) async => _updateSource = url;

  @override
  Future<String?> tvName() async => _tvName;

  @override
  Future<void> setTvName(String? name) async => _tvName = name;

  String? _settings;

  @override
  Future<String?> settingsJson() async => _settings;

  @override
  Future<void> setSettingsJson(String? json) async => _settings = json;
}
