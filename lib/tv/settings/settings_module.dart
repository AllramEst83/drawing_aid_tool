import 'dart:async';

import '../../lan/protocol.dart';
import '../server/hub_module.dart';
import 'tv_settings.dart';

/// Exposes the TV settings to phones (they only receive and, as owner, set).
///
/// - snapshot: `{settings}`
/// - `settings.set {...partial}`: owner only; every key is validated
///   (`invalid` otherwise, nothing changes)
/// - event `settings.changed {settings}`: whenever a setting changes, from a
///   phone or from the TV remote
class SettingsModule implements HubModule {
  SettingsModule(this.controller) {
    controller.addListener(_onChanged);
  }

  final TvSettingsController controller;
  final _events = StreamController<HubOutboundEvent>.broadcast();

  /// Frame fields that are not settings.
  static const _reserved = {'t', 'rid', 'op'};

  @override
  String get id => 'settings';

  @override
  Stream<HubOutboundEvent> get events => _events.stream;

  @override
  Map<String, HubHandlerSpec> get handlers => {
    'settings.set': HubHandlerSpec(handler: _set, requireOwner: true),
  };

  @override
  Future<Map<String, Object?>> snapshotFor(DeviceInfo device) async => {
    'settings': controller.value.toJson(),
  };

  @override
  Future<void> onPresenceChanged(Set<String> onlineDeviceIds) async {}

  void _onChanged() {
    if (_events.isClosed) return;
    _events.add(
      HubOutboundEvent.broadcast(
        module: id,
        kind: 'settings.changed',
        data: {'settings': controller.value.toJson()},
      ),
    );
  }

  Future<Object?> _set(HubCall call) async {
    final partial = <String, Object?>{
      for (final e in call.args.entries)
        if (!_reserved.contains(e.key)) e.key: e.value,
    };
    if (partial.isEmpty) {
      throw const HubError(HubErrorCode.invalid, 'No settings given');
    }
    try {
      final next = await controller.setPartial(partial);
      return {'settings': next.toJson()};
    } on FormatException catch (e) {
      throw HubError(HubErrorCode.invalid, e.message);
    }
  }

  @override
  Future<void> dispose() async {
    controller.removeListener(_onChanged);
    await _events.close();
  }
}
