import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../lan/hub_client.dart';
import '../../lan/token_store.dart';
import '../settings/phone_settings.dart';
import '../theme/phone_theme.dart';

/// Every stored pairing: switch the active TV, give it a local label, forget
/// it, or pair another one.
class SavedTvs extends StatefulWidget {
  const SavedTvs({
    super.key,
    required this.client,
    required this.onClose,
    this.pairAnotherTv,
  });

  final HubClient client;

  /// Closes the settings sheet (after switching, forgetting, pairing).
  final VoidCallback onClose;

  /// Defaults to disconnecting, which shows the Connect screen; the stored
  /// pairings stay.
  final VoidCallback? pairAnotherTv;

  @override
  State<SavedTvs> createState() => _SavedTvsState();
}

class _SavedTvsState extends State<SavedTvs> {
  List<SavedHubPairing>? _tvs;

  HubClient get _client => widget.client;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    List<SavedHubPairing> tvs;
    try {
      tvs = await _client.tokenStore.allPairings();
    } catch (_) {
      tvs = const [];
    }
    if (mounted) setState(() => _tvs = tvs);
  }

  Future<void> _switch(SavedHubPairing tv) async {
    widget.onClose();
    unawaited(_client.switchToSaved(tv.hubId));
  }

  Future<void> _rename(SavedHubPairing tv) async {
    final label = await showDialog<String>(
      context: context,
      builder: (ctx) => _RenameDialog(tv: tv),
    );
    if (label == null || !mounted) return;
    final clean = label.trim();
    if (clean.length > kMaxNameLength || hasControlChars(clean)) return;
    try {
      await _client.tokenStore.setLabel(tv.hubId, clean);
    } catch (_) {}
    await _load();
  }

  Future<void> _forget(SavedHubPairing tv) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Forget ${tv.displayName}?'),
        content: const Text('This phone will need to pair with this TV again.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('tv-forget-confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Forget'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final active = _client.state.value.hubId == tv.hubId;
    try {
      await _client.tokenStore.removePairing(tv.hubId);
    } catch (_) {}
    if (active) {
      if (mounted) widget.onClose();
      await _client.disconnect();
      return;
    }
    await _load();
  }

  void _pairAnother() {
    widget.onClose();
    (widget.pairAnotherTv ?? () => unawaited(_client.disconnect()))();
  }

  @override
  Widget build(BuildContext context) {
    final tvs = _tvs;
    final activeId = _client.state.value.hubId;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (tvs == null)
          const Padding(
            padding: EdgeInsets.all(Gap.m),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (tvs.isEmpty)
          const ListTile(title: Text('No saved TVs yet'))
        else
          for (final tv in tvs)
            Card(
              key: ValueKey('tv-${tv.hubId}'),
              margin: const EdgeInsets.symmetric(vertical: Gap.xs),
              child: Padding(
                padding: const EdgeInsets.all(Gap.m),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            tv.displayName,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        if (tv.hubId == activeId)
                          const Chip(label: Text('Active')),
                      ],
                    ),
                    Text(
                      [
                        if (tv.displayName != tv.hubName) tv.hubName,
                        if (tv.lastHost.isNotEmpty)
                          '${tv.lastHost}:${tv.lastPort}'
                        else
                          'Address not known yet',
                      ].join(' - '),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    Wrap(
                      spacing: Gap.s,
                      children: [
                        if (tv.hubId != activeId)
                          TextButton.icon(
                            key: ValueKey('tv-switch-${tv.hubId}'),
                            onPressed: () => _switch(tv),
                            icon: const Icon(Icons.swap_horiz),
                            label: const Text('Switch to this TV'),
                          ),
                        TextButton.icon(
                          key: ValueKey('tv-rename-${tv.hubId}'),
                          onPressed: () => _rename(tv),
                          icon: const Icon(Icons.edit),
                          label: const Text('Rename'),
                        ),
                        TextButton.icon(
                          key: ValueKey('tv-forget-${tv.hubId}'),
                          onPressed: () => _forget(tv),
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('Forget'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        const SizedBox(height: Gap.s),
        OutlinedButton.icon(
          key: const ValueKey('pair-another-tv'),
          onPressed: _pairAnother,
          icon: const Icon(Icons.add),
          label: const Text('Pair another TV'),
        ),
      ],
    );
  }
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.tv});

  final SavedHubPairing tv;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _field = TextEditingController(
    text: widget.tv.label ?? '',
  );

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Rename TV'),
    content: TextField(
      key: const ValueKey('tv-label-field'),
      controller: _field,
      autofocus: true,
      inputFormatters: [LengthLimitingTextInputFormatter(kMaxNameLength)],
      decoration: InputDecoration(
        labelText: 'Name on this phone',
        hintText: widget.tv.hubName,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('tv-label-save'),
        onPressed: () => Navigator.pop(context, _field.text),
        child: const Text('Save'),
      ),
    ],
  );
}
