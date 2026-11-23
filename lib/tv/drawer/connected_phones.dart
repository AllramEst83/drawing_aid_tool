import 'dart:async';

import 'package:flutter/material.dart';

import '../server/hub_server.dart';
import '../tv_theme.dart';
import 'tv_widgets.dart';

class _PhoneRow {
  const _PhoneRow(this.id, this.name, this.role, this.online, this.lastSeen);
  final String id;
  final String name;
  final String role;
  final bool online;
  final DateTime? lastSeen;
}

/// Lists paired phones with role and last seen; forget one or all. The TV
/// remote counts as owner, so no phone is needed.
class ConnectedPhonesPanel extends StatefulWidget {
  const ConnectedPhonesPanel({super.key, required this.server});

  final HubServer server;

  @override
  State<ConnectedPhonesPanel> createState() => _ConnectedPhonesPanelState();
}

class _ConnectedPhonesPanelState extends State<ConnectedPhonesPanel> {
  List<_PhoneRow>? _rows;
  Timer? _poll;
  bool _disposed = false;
  bool _loading = false;
  final Map<String, FocusNode> _forgetNodes = {};
  final _forgetAllNode = FocusNode(debugLabel: 'forget-all');

  FocusNode _nodeFor(String id) =>
      _forgetNodes.putIfAbsent(id, () => FocusNode(debugLabel: 'forget-$id'));

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _load());
  }

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    for (final n in _forgetNodes.values) {
      n.dispose();
    }
    _forgetAllNode.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    // The 2 s reload never overlaps a load that is still running.
    if (_loading) return;
    _loading = true;
    try {
      final db = widget.server.db;
      final devices = await db.allDevices();
      final seen = await db.lastSeenByDevice();
      final online = widget.server.onlineDeviceIds;
      if (_disposed) return;
      setState(() {
        _rows = [
          for (final d in devices)
            _PhoneRow(
              d.id,
              d.name,
              d.role,
              online.contains(d.id),
              seen[d.id] == null
                  ? null
                  : DateTime.fromMillisecondsSinceEpoch(seen[d.id]!),
            ),
        ];
      });
    } catch (_) {
      // The database may be closing while the app exits.
    } finally {
      _loading = false;
    }
  }

  String _lastSeen(_PhoneRow r) {
    if (r.online) return 'online now';
    final t = r.lastSeen;
    if (t == null) return 'offline';
    final d = widget.server.currentTime.difference(t);
    if (d.inMinutes < 1) return 'last seen just now';
    if (d.inHours < 1) return 'last seen ${d.inMinutes} min ago';
    if (d.inDays < 1) return 'last seen ${d.inHours} h ago';
    return 'last seen ${d.inDays} d ago';
  }

  Future<void> _forgetOne(_PhoneRow r) async {
    final ok = await showTvConfirm(
      context,
      message: 'Forget "${r.name}"? It will need to pair again.',
      confirmLabel: 'Forget',
    );
    if (!ok) return;
    final index = _rows?.indexWhere((x) => x.id == r.id) ?? 0;
    await widget.server.forgetDevice(r.id);
    while (_loading) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await _load();
    if (!mounted) return;
    // The focused row is gone: move focus to the next row, or to "Forget all".
    final rows = _rows ?? const [];
    if (rows.isEmpty) {
      _forgetAllNode.requestFocus();
    } else {
      _nodeFor(rows[index.clamp(0, rows.length - 1)].id).requestFocus();
    }
  }

  Future<void> _forgetAll() async {
    if (_rows == null || _rows!.isEmpty) return;
    final ok = await showTvConfirm(
      context,
      message: 'Forget all phones? Every phone will need to pair again.',
      confirmLabel: 'Forget all',
    );
    if (!ok) return;
    await widget.server.forgetPairings();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const TvPanelTitle('Connected phones'),
        if (rows == null)
          const Text('Loading...', style: TextStyle(fontSize: 22))
        else if (rows.isEmpty)
          const Text(
            'No phones paired yet.',
            style: TextStyle(fontSize: 22, color: TvColors.textMid),
          )
        else
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final r in rows)
                  Padding(
                    key: ValueKey('phone-${r.id}'),
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Icon(
                          Icons.phone_android,
                          color: r.online ? TvColors.accent : TvColors.textMid,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            '${r.name}  -  ${r.role}  -  ${_lastSeen(r)}',
                            style: const TextStyle(fontSize: 22),
                          ),
                        ),
                        TvButton(
                          label: 'Forget',
                          focusNode: _nodeFor(r.id),
                          autofocus: r == rows.first,
                          onTap: () => _forgetOne(r),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 16),
        TvButton(
          label: 'Forget all phones',
          focusNode: _forgetAllNode,
          autofocus: rows != null && rows.isEmpty,
          onTap: _forgetAll,
        ),
      ],
    );
  }
}
