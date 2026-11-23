import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../library/image_store.dart';
import '../server/hub_server.dart';
import '../settings/storage_actions.dart';
import '../settings/tv_settings.dart';
import '../tv_theme.dart';
import 'overscan_calibration.dart';
import 'tv_widgets.dart';

const _overlayColours = [
  ('#FFFFFF', 'White'),
  ('#000000', 'Black'),
  ('#FF0000', 'Red'),
  ('#FFD166', 'Yellow'),
  ('#4CC9F0', 'Blue'),
];

/// The TV settings (settings.md, TV). Every row is a [TvFocusable]: toggles
/// flip on OK, option rows cycle with OK or Left/Right, steppers use
/// Left/Right.
class SettingsPanel extends StatefulWidget {
  const SettingsPanel({
    super.key,
    required this.settings,
    required this.server,
    required this.images,
    required this.storage,
    required this.onOpenUpdates,
  });

  final TvSettingsController settings;
  final HubServer server;
  final ImageStore images;
  final StorageActions storage;

  /// Opens the "Check for updates" panel (update source address).
  final VoidCallback onOpenUpdates;

  @override
  State<SettingsPanel> createState() => _SettingsPanelState();
}

class _SettingsPanelState extends State<SettingsPanel> {
  LibraryStats? _stats;
  String? _message;
  bool _disposed = false;

  TvSettingsController get _c => widget.settings;

  @override
  void initState() {
    super.initState();
    unawaited(_loadStats());
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> _loadStats() async {
    try {
      final s = await widget.images.stats();
      if (!_disposed) setState(() => _stats = s);
    } catch (_) {
      // The database may be closing while the app exits.
    }
  }

  void _set(TvSettings Function(TvSettings s) f) => unawaited(_c.change(f));

  // ---- Row building ----

  Widget _row(
    String id,
    String label,
    String value, {
    VoidCallback? onOk,
    VoidCallback? onLeft,
    VoidCallback? onRight,
    bool autofocus = false,
    Color? valueColor,
  }) => Focus(
    key: ValueKey('setting-$id'),
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: (_, event) {
      if (event is KeyUpEvent) return KeyEventResult.ignored;
      final key = event.logicalKey;
      if (key == LogicalKeyboardKey.arrowLeft && onLeft != null) {
        onLeft();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight && onRight != null) {
        onRight();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: TvFocusable(
      autofocus: autofocus,
      onTap: onOk ?? () {},
      focusedColor: TvColors.focusFill,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Expanded(child: Text(label, style: const TextStyle(fontSize: 22))),
            Flexible(
              child: Text(
                value,
                key: ValueKey('setting-$id-value'),
                textAlign: TextAlign.end,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 22,
                  color: valueColor ?? TvColors.accent,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _toggle(
    String id,
    String label,
    bool value,
    TvSettings Function(TvSettings s, bool v) apply,
  ) => _row(
    id,
    label,
    value ? 'On' : 'Off',
    onOk: () => _set((s) => apply(s, !value)),
  );

  /// An option row: OK and Right go to the next value, Left to the previous.
  Widget _option<T>(
    String id,
    String label,
    List<T> values,
    T Function(TvSettings s) read,
    String Function(T v) text,
    TvSettings Function(TvSettings s, T v) apply,
  ) {
    // Read the live value: keys can arrive faster than rebuilds.
    void move(int dir) {
      final i = values.indexOf(read(_c.value));
      final next = values[(i + dir + values.length) % values.length];
      _set((s) => apply(s, next));
    }

    return _row(
      id,
      label,
      text(read(_c.value)),
      onOk: () => move(1),
      onLeft: () => move(-1),
      onRight: () => move(1),
    );
  }

  /// A stepper: Left and Right change the value, clamped to the range.
  Widget _stepper(
    String id,
    String label,
    num Function(TvSettings s) read,
    num min,
    num max,
    num step,
    String Function(num v) text,
    TvSettings Function(TvSettings s, num v) apply,
  ) {
    void move(int dir) {
      final next = (read(_c.value) + dir * step).clamp(min, max);
      _set((s) => apply(s, next));
    }

    return _row(
      id,
      label,
      text(read(_c.value)),
      onLeft: () => move(-1),
      onRight: () => move(1),
    );
  }

  Widget _group(String title) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 18, 0, 4),
    child: Text(
      title,
      style: const TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w800,
        color: TvColors.textMid,
      ),
    ),
  );

  // ---- Actions ----

  Future<void> _editName() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(initial: _c.value.tvName),
    );
    if (name != null) _set((s) => s.copyWith(tvName: name));
  }

  Future<void> _calibrate() async {
    final result = await showOverscanCalibration(context, _c.value.overscan);
    if (result != null) _set((s) => s.copyWith(overscan: result));
  }

  void _say(String text) {
    if (!_disposed) setState(() => _message = text);
  }

  Future<void> _removeOldest() async {
    final ok = await showTvConfirm(
      context,
      message:
          'Remove the oldest unused images? Favourites, album images and '
          'the image on screen are kept.',
      confirmLabel: 'Remove',
    );
    if (!ok) return;
    try {
      final n = await widget.storage.removeOldestUnused();
      _say(
        n == 0
            ? 'Nothing to remove: the library is under 90 % of its cap'
            : n == 1
            ? 'Removed 1 image.'
            : 'Removed $n images.',
      );
    } catch (_) {
      _say('Could not remove images.');
    }
    await _loadStats();
  }

  Future<void> _deleteAll() async {
    if (!await showTvConfirm(
      context,
      message: 'Delete all images from this TV?',
      confirmLabel: 'Delete all',
    )) {
      return;
    }
    if (!mounted) return;
    if (!await showTvConfirm(
      context,
      message: 'Really delete every image? This cannot be undone.',
      confirmLabel: 'Yes, delete everything',
    )) {
      return;
    }
    try {
      final n = await widget.storage.deleteAllImages();
      _say(n == 1 ? 'Deleted 1 image.' : 'Deleted $n images.');
    } catch (_) {
      _say('Could not delete images.');
    }
    await _loadStats();
  }

  Future<void> _forgetAll() async {
    final ok = await showTvConfirm(
      context,
      message: 'Forget all phones? Every phone will need to pair again.',
      confirmLabel: 'Forget all',
    );
    if (ok) await widget.server.forgetPairings();
  }

  Future<void> _resetSettings() async {
    final ok = await showTvConfirm(
      context,
      message: 'Reset all settings to their defaults?',
      confirmLabel: 'Reset',
    );
    if (ok) await widget.storage.resetSettings();
  }

  Future<void> _factoryReset() async {
    if (!await showTvConfirm(
      context,
      message:
          'Factory reset? This deletes all images, forgets all phones and '
          'resets all settings.',
      confirmLabel: 'Continue',
    )) {
      return;
    }
    if (!mounted) return;
    if (!await showTvConfirm(
      context,
      message: 'Really erase everything on this TV? This cannot be undone.',
      confirmLabel: 'Yes, factory reset',
    )) {
      return;
    }
    try {
      await widget.storage.factoryReset();
      _say('Factory reset done.');
    } catch (_) {
      _say('Factory reset failed.');
    }
    await _loadStats();
  }

  // ---- Display text ----

  static String _overscanText(OverscanInsets o) {
    String p(double v) =>
        v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
    if (o.isZero) return 'Full screen';
    if (o.left == o.top && o.top == o.right && o.right == o.bottom) {
      return '${p(o.left)} %';
    }
    return 'L ${p(o.left)}  T ${p(o.top)}  R ${p(o.right)}  B ${p(o.bottom)} %';
  }

  Widget _usage(TvSettings s) {
    final stats = _stats;
    if (stats == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Text('Loading usage...', style: TextStyle(fontSize: 20)),
      );
    }
    final byCount = stats.count / s.maxImages;
    final byBytes = stats.bytes / s.maxBytes;
    final used = byCount > byBytes ? byCount : byBytes;
    final over = used > 1;
    final mb = stats.bytes / (1000 * 1000);
    return Padding(
      key: const ValueKey('storage-usage'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${stats.count} of ${s.maxImages} images, '
            '${mb.toStringAsFixed(1)} MB of ${s.maxGb.toStringAsFixed(1)} GB '
            '(${(used * 100).round()} %)',
            key: const ValueKey('storage-usage-text'),
            style: TextStyle(
              fontSize: 20,
              color: over ? TvColors.warn : TvColors.textMid,
            ),
          ),
          const SizedBox(height: 6),
          LinearProgressIndicator(
            key: const ValueKey('storage-usage-bar'),
            value: used.clamp(0.0, 1.0),
            minHeight: 10,
            color: over ? Colors.redAccent : TvColors.accent,
            backgroundColor: TvColors.row,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<TvSettings>(
    valueListenable: _c,
    builder: (context, s, _) {
      // The caps changed: the usage bar is measured against the new ones.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const TvPanelTitle('Settings'),
          Expanded(
            child: SingleChildScrollView(
              key: const ValueKey('settings-scroll'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _group('General'),
                  _row(
                    'name',
                    'TV name',
                    s.tvName,
                    onOk: _editName,
                    autofocus: true,
                  ),
                  _option<TvLanguage>(
                    'language',
                    'Language',
                    TvLanguage.values,
                    (s) => s.language,
                    (v) => v == TvLanguage.system ? 'System' : 'English',
                    (s, v) => s.copyWith(language: v),
                  ),
                  _group('Display'),
                  _row(
                    'overscan',
                    'Screen edges (overscan)',
                    _overscanText(s.overscan),
                    onOk: _calibrate,
                  ),
                  _option<StatusStripMode>(
                    'status-strip',
                    'Status strip',
                    StatusStripMode.values,
                    (s) => s.statusStrip,
                    (v) => switch (v) {
                      StatusStripMode.always => 'Always',
                      StatusStripMode.auto => 'Auto-hide',
                      StatusStripMode.off => 'Off',
                    },
                    (s, v) => s.copyWith(statusStrip: v),
                  ),
                  _row(
                    'picture-tip',
                    'Picture-mode tip',
                    'Show again',
                    onOk: () => _set((s) => s.copyWith(pictureTipShown: false)),
                  ),
                  _option<TvBackground>(
                    'background',
                    'Default background',
                    TvBackground.values,
                    (s) => s.background,
                    (v) => switch (v) {
                      TvBackground.black => 'Black',
                      TvBackground.grey18 => '18 % grey',
                      TvBackground.white => 'White',
                    },
                    (s, v) => s.copyWith(background: v),
                  ),
                  _option<String>(
                    'overlay-colour',
                    'Default overlay colour',
                    [for (final (hex, _) in _overlayColours) hex],
                    (s) => _overlayColours.any((c) => c.$1 == s.overlayColor)
                        ? s.overlayColor
                        : _overlayColours.first.$1,
                    (v) => _overlayColours.firstWhere((c) => c.$1 == v).$2,
                    (s, v) => s.copyWith(overlayColor: v),
                  ),
                  _stepper(
                    'overlay-opacity',
                    'Default overlay opacity',
                    (s) => s.overlayOpacity,
                    10,
                    100,
                    5,
                    (v) => '$v %',
                    (s, v) => s.copyWith(overlayOpacity: v.toInt()),
                  ),
                  _group('Screen'),
                  _toggle(
                    'keep-on',
                    'Keep screen on while an image shows',
                    s.keepScreenOn,
                    (s, v) => s.copyWith(keepScreenOn: v),
                  ),
                  _option<int>(
                    'dim',
                    'Dim when idle',
                    TvSettings.dimChoices,
                    (s) => s.dimMinutes,
                    (v) => v == 0 ? 'Off' : 'After $v min',
                    (s, v) => s.copyWith(dimMinutes: v),
                  ),
                  _option<EndOfPose>(
                    'end-of-pose',
                    'End-of-pose signal',
                    EndOfPose.values,
                    (s) => s.endOfPose,
                    (v) => switch (v) {
                      EndOfPose.flash => 'Screen flash',
                      EndOfPose.sound => 'Sound',
                      EndOfPose.none => 'None',
                    },
                    (s, v) => s.copyWith(endOfPose: v),
                  ),
                  _group('Session'),
                  _toggle(
                    'restore',
                    'Restore last scene on start',
                    s.restoreLastScene,
                    (s, v) => s.copyWith(restoreLastScene: v),
                  ),
                  _group('Storage'),
                  _stepper(
                    'max-images',
                    'Library cap (images)',
                    (s) => s.maxImages,
                    100,
                    2000,
                    50,
                    (v) => '$v',
                    (s, v) => s.copyWith(maxImages: v.toInt()),
                  ),
                  _stepper(
                    'max-gb',
                    'Library cap (GB)',
                    (s) => s.maxGb,
                    0.5,
                    4.0,
                    0.5,
                    (v) => v.toStringAsFixed(1),
                    (s, v) => s.copyWith(maxGb: v.toDouble()),
                  ),
                  _usage(s),
                  _row(
                    'remove-oldest',
                    'Remove oldest unused...',
                    '',
                    onOk: _removeOldest,
                  ),
                  if (_message != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      child: Text(
                        _message!,
                        key: const ValueKey('storage-message'),
                        style: const TextStyle(
                          fontSize: 20,
                          color: TvColors.warn,
                        ),
                      ),
                    ),
                  _row(
                    'delete-all',
                    'Delete all images...',
                    '',
                    onOk: _deleteAll,
                  ),
                  _group('Pairing'),
                  _toggle(
                    'allow-pairing',
                    'Allow new phones to pair',
                    s.allowPairing,
                    (s, v) => s.copyWith(allowPairing: v),
                  ),
                  _row('forget-all', 'Forget all phones', '', onOk: _forgetAll),
                  _group('Updates'),
                  _row(
                    'update-source',
                    'Update source address',
                    'Change...',
                    onOk: widget.onOpenUpdates,
                  ),
                  _toggle(
                    'check-updates',
                    'Check for updates at start',
                    s.checkUpdatesAtStart,
                    (s, v) => s.copyWith(checkUpdatesAtStart: v),
                  ),
                  _group('Diagnostics'),
                  _toggle(
                    'profiling',
                    'Profiling overlay',
                    s.profilingOverlay,
                    (s, v) => s.copyWith(profilingOverlay: v),
                  ),
                  _toggle(
                    'show-ip',
                    'Show IP and port on the viewer',
                    s.showIpPort,
                    (s, v) => s.copyWith(showIpPort: v),
                  ),
                  _group('Reset'),
                  _row(
                    'reset-settings',
                    'Reset settings',
                    '',
                    onOk: _resetSettings,
                  ),
                  _row(
                    'factory-reset',
                    'Factory reset',
                    '',
                    onOk: _factoryReset,
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.initial});

  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _controller = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final name = _controller.text.trim();
    if (name.isEmpty || name.runes.length > TvSettings.maxNameLength) {
      setState(
        () => _error = 'Use 1 to ${TvSettings.maxNameLength} characters',
      );
      return;
    }
    Navigator.of(context).pop(name);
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
            'TV name',
            style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('tv-name-field'),
            controller: _controller,
            autofocus: true,
            style: const TextStyle(fontSize: 24),
            decoration: InputDecoration(errorText: _error),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              TvButton(label: 'Save', primary: true, onTap: _save),
              const SizedBox(width: 12),
              TvButton(
                label: 'Cancel',
                onTap: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}
