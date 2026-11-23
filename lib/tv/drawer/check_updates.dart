import 'package:flutter/material.dart';

import '../tv_theme.dart';
import '../update/updater.dart';
import 'about.dart';
import 'tv_widgets.dart';

/// "Check for updates": installed version, saved source, Check now and the
/// states of [TvUpdater].
class CheckUpdatesPanel extends StatefulWidget {
  const CheckUpdatesPanel({
    super.key,
    required this.updater,
    required this.version,
  });

  final TvUpdater updater;
  final Future<AppVersion> Function() version;

  @override
  State<CheckUpdatesPanel> createState() => _CheckUpdatesPanelState();
}

class _CheckUpdatesPanelState extends State<CheckUpdatesPanel> {
  final _addressFocus = FocusNode(debugLabel: 'update-address');
  AppVersion? _installed;

  @override
  void initState() {
    super.initState();
    widget.updater.loadSavedSource();
    widget
        .version()
        .then((v) {
          if (mounted) setState(() => _installed = v);
        })
        .catchError((_) {});
  }

  @override
  void dispose() {
    _addressFocus.dispose();
    super.dispose();
  }

  Future<void> _checkNow() async {
    await widget.updater.checkNow();
    if (widget.updater.sourceUrl.value == null && mounted) {
      _addressFocus.requestFocus();
    }
  }

  Future<void> _changeAddress() => showDialog<void>(
    context: context,
    builder: (_) => _AddressDialog(updater: widget.updater),
  );

  @override
  Widget build(BuildContext context) {
    final updater = widget.updater;
    final noSource = updater.sourceUrl.value == null;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const TvPanelTitle('Check for updates'),
          Text(
            'Installed version: ${_installed?.name ?? '...'}',
            style: const TextStyle(fontSize: 22),
          ),
          const SizedBox(height: 8),
          ValueListenableBuilder<String?>(
            valueListenable: updater.sourceUrl,
            builder: (context, source, _) => Text(
              'Update address: ${source ?? 'not set'}',
              key: const ValueKey('update-source'),
              style: const TextStyle(fontSize: 22, color: TvColors.accent),
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            children: [
              TvButton(
                label: 'Check now',
                primary: true,
                autofocus: !noSource,
                onTap: _checkNow,
              ),
              TvButton(
                label: 'Change address',
                autofocus: noSource,
                focusNode: _addressFocus,
                onTap: _changeAddress,
              ),
            ],
          ),
          const SizedBox(height: 20),
          ValueListenableBuilder<UpdateState>(
            valueListenable: updater.state,
            builder: (context, s, _) => _StateView(updater: updater, state: s),
          ),
        ],
      ),
    );
  }
}

class _StateView extends StatelessWidget {
  const _StateView({required this.updater, required this.state});

  final TvUpdater updater;
  final UpdateState state;

  @override
  Widget build(BuildContext context) {
    const big = TextStyle(fontSize: 22);
    switch (state.phase) {
      case UpdatePhase.none:
        return const SizedBox.shrink();
      case UpdatePhase.checking:
        return Row(
          children: [
            const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
            const SizedBox(width: 12),
            Flexible(child: Text(state.message ?? 'Checking...', style: big)),
          ],
        );
      case UpdatePhase.upToDate:
        return Text(state.message ?? 'You have the latest version', style: big);
      case UpdatePhase.available:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Update available: version ${state.versionName}', style: big),
            const SizedBox(height: 12),
            TvButton(label: 'Install', primary: true, onTap: updater.install),
          ],
        );
      case UpdatePhase.downloading:
        final known = state.progress >= 0;
        final pct = (state.progress * 100).round();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              known
                  ? 'Downloading ${state.versionName}... $pct%'
                  : 'Downloading ${state.versionName}...',
              style: big,
            ),
            const SizedBox(height: 10),
            LinearProgressIndicator(
              key: const ValueKey('download-progress'),
              value: known ? state.progress : null,
              minHeight: 10,
            ),
          ],
        );
      case UpdatePhase.installing:
        return const Text(
          'Installing... follow the system installer.',
          style: big,
        );
      case UpdatePhase.needsPermission:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Android blocked the install. In the settings screen that '
              'opened, turn on "Allow Drawing Aid to install apps", go '
              'back, and press Install again.',
              key: ValueKey('needs-permission'),
              style: big,
            ),
            const SizedBox(height: 12),
            TvButton(label: 'Install', primary: true, onTap: updater.install),
          ],
        );
      case UpdatePhase.error:
      case UpdatePhase.checkFailed:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              state.message ?? 'Something went wrong.',
              key: const ValueKey('update-error'),
              style: big.copyWith(color: TvColors.warn),
            ),
            const SizedBox(height: 12),
            TvButton(
              label: 'Try again',
              primary: true,
              onTap:
                  state.phase == UpdatePhase.error && state.versionName != null
                  ? updater.install
                  : updater.checkNow,
            ),
          ],
        );
    }
  }
}

/// Owns its text controller so it is disposed only after the dialog's exit
/// animation is gone.
class _AddressDialog extends StatefulWidget {
  const _AddressDialog({required this.updater});

  final TvUpdater updater;

  @override
  State<_AddressDialog> createState() => _AddressDialogState();
}

class _AddressDialogState extends State<_AddressDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.updater.sourceUrl.value ?? '',
  );
  String? _error;
  bool _done = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_done) return;
    try {
      await widget.updater.setSource(_controller.text);
    } on FormatException catch (e) {
      if (mounted) setState(() => _error = e.message);
      return;
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not save the address');
      return;
    }
    if (_done || !mounted) return;
    _done = true;
    Navigator.of(context).pop();
  }

  void _cancel() {
    if (_done) return;
    _done = true;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: TvColors.surface,
    child: Container(
      width: 760,
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Update address',
            style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('update-address-field'),
            controller: _controller,
            autofocus: true,
            keyboardType: TextInputType.url,
            style: const TextStyle(fontSize: 24),
            decoration: InputDecoration(
              hintText: 'http://192.168.0.10:8099/update.json',
              errorText: _error,
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              TvButton(label: 'Save', primary: true, onTap: _save),
              const SizedBox(width: 12),
              TvButton(label: 'Cancel', onTap: _cancel),
            ],
          ),
        ],
      ),
    ),
  );
}
