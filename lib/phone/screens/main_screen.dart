import 'dart:async';

import 'package:flutter/material.dart';

import '../../lan/hub_client.dart';
import '../images/share_intake.dart';
import '../images/uploader.dart';
import '../library/library_sheet.dart';
import '../onboarding/coach_mark.dart';
import '../phone_controller.dart';
import '../picker/picker_panel.dart';
import '../scene/scene_preview.dart';
import '../settings/phone_settings.dart';
import '../theme/phone_theme.dart';
import '../tools/active_tool_chips.dart';
import '../tools/register_tools.dart';
import '../tools/tool_panel_registry.dart';
import 'docked_sheet.dart';
import 'lock_screen.dart';
import 'phone_settings_sheet.dart';
import 'recent_strip.dart';

/// The one screen of a paired phone: status and top bar, the live preview with
/// its chips and coach mark, quick actions and the five-tab toolbar. Tool
/// panels come from the [ToolPanelRegistry]; this screen has no tool logic.
class MainScreen extends StatefulWidget {
  const MainScreen({
    super.key,
    required this.controller,
    this.settings,
    this.registry,
    this.shareIntake,
    this.pairAnotherTv,
  });

  final PhoneAppController controller;

  /// Phone settings; defaults apply when null (tests).
  final PhoneSettingsController? settings;

  /// Tool panels; the app's own set when null.
  final ToolPanelRegistry? registry;

  /// Replaces the Android share-to-app source (tests).
  final ShareIntake? shareIntake;

  /// Replaces the "Pair another TV" action (defaults to disconnecting so the
  /// Connect screen shows).
  final VoidCallback? pairAnotherTv;

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  late final ShareIntake _share = widget.shareIntake ?? ShareIntake();
  late final ToolPanelRegistry _registry =
      widget.registry ?? buildToolRegistry();
  late final PhoneSettingsController _settings =
      widget.settings ?? PhoneSettingsController();
  StreamSubscription<String>? _toastSub;
  bool _locked = false;
  bool _coachVisible = false;
  ToolTab? _openTab;
  double _snap = SheetSnap.half;
  String? _label;
  String? _labelHub;

  PhoneAppController get _c => widget.controller;
  HubClient get _client => _c.client;

  @override
  void initState() {
    super.initState();
    _share.onShared = () => unawaited(_checkShared());
    _share.listen();
    _c.uploader.addListener(_onUploads);
    _toastSub = _c.toasts.listen(_toast);
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkShared());
  }

  @override
  void dispose() {
    _toastSub?.cancel();
    _c.uploader.removeListener(_onUploads);
    _share.onShared = null;
    _share.stop();
    super.dispose();
  }

  bool _fullDialogOpen = false;
  bool _fullShownForBatch = false;

  /// The "Library full" dialog is for the phone whose own upload was refused,
  /// once per batch (not for every refused image, not for other phones).
  void _onUploads() {
    final refused = _c.uploader.items.any(
      (i) => i.status == UploadStatus.failed && i.libraryFull,
    );
    if (!refused) {
      _fullShownForBatch = false;
      return;
    }
    if (_fullShownForBatch || _fullDialogOpen || !mounted) return;
    _fullShownForBatch = true;
    _fullDialogOpen = true;
    unawaited(
      showLibraryFullDialog(
        context,
        _c,
      ).whenComplete(() => _fullDialogOpen = false),
    );
  }

  /// Images shared from another app wait for the user's confirmation.
  Future<void> _checkShared() async {
    final shared = await _share.takePending();
    if (shared.isEmpty) return;
    if (!mounted) {
      for (final s in shared) {
        await s.release();
      }
      return;
    }
    final tv = _label ?? _client.state.value.hubName ?? 'the TV';
    final n = shared.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Send $n ${n == 1 ? 'image' : 'images'} to $tv?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Send'),
          ),
        ],
      ),
    );
    if (ok == true) {
      _c.uploader.add(shared);
    } else {
      // Cancelled or dismissed: drop the private cache copies.
      for (final s in shared) {
        await s.release();
      }
    }
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// The local label of the active TV, if the user gave it one.
  Future<void> _refreshLabel() async {
    final id = _client.state.value.hubId;
    _labelHub = id;
    await Future<void>.value(); // Never setState inside a build.
    String? label;
    if (id != null) {
      try {
        final p = await _client.tokenStore.getPairing(id);
        label = p?.displayName;
      } catch (_) {}
    }
    if (!mounted || _labelHub != id) return;
    if (label != _label) setState(() => _label = label);
  }

  void _dismissCoach() {
    if (!_coachVisible) return;
    setState(() => _coachVisible = false);
    _settings.markCoachSeen();
  }

  bool _online(HubClientState st) => st.phase == HubConnectionPhase.connected;

  /// Tapping a tab opens its docked sheet; tapping the open tab closes it.
  void _toggleTab(ToolTab tab) =>
      setState(() => _openTab = _openTab == tab ? null : tab);

  void _closePanel() {
    if (_openTab != null) setState(() => _openTab = null);
  }

  Future<void> _openSettings() async {
    await showPhoneSettingsSheet(
      context,
      controller: _c,
      settings: _settings,
      pairAnotherTv: widget.pairAnotherTv,
    );
    unawaited(_refreshLabel());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_c, _settings, _c.picker, _c.selectedLayer]),
    builder: (context, _) {
      final st = _client.state.value;
      if (st.hubId != _labelHub) {
        _label = null; // Never show the previous TV's name.
        unawaited(_refreshLabel());
      }
      final online = _online(st);
      if (_locked) {
        return LockScreen(
          controller: _c,
          online: online,
          onUnlock: () => setState(() => _locked = false),
        );
      }
      final s = _settings.value;
      if (!s.coachSeen && s.guideSeen && !_coachVisible) {
        // Shown once: recorded as seen the moment it first appears.
        _coachVisible = true;
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _settings.markCoachSeen(),
        );
      }
      final picking = _c.picker.mode;
      return PopScope(
        canPop: !picking && _openTab == null,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          if (picking) {
            _c.picker.exit();
          } else {
            _closePanel();
          }
        },
        child: Scaffold(
          body: SafeArea(
            child: Column(
              children: [
                DimLayer(
                  percent: s.interfaceDimming,
                  child: _TopBar(
                    controller: _c,
                    state: st,
                    label: _label,
                    leftHanded: s.leftHanded,
                    online: online,
                    onStatus: () =>
                        online ? _openSettings() : _client.retryNow(),
                    onLock: () => setState(() => _locked = true),
                    onSettings: _openSettings,
                  ),
                ),
                if (!online)
                  DimLayer(
                    percent: s.interfaceDimming,
                    child: _OfflineBanner(client: _client),
                  ),
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: _content(context, s, online, picking),
                      ),
                      if (_openTab != null && !picking)
                        Align(
                          alignment: Alignment.bottomCenter,
                          child: DimLayer(
                            percent: s.interfaceDimming,
                            child: DockedSheet(
                              key: const ValueKey('docked-sheet'),
                              fraction: _snap,
                              onFraction: (f) => setState(() => _snap = f),
                              onClose: _closePanel,
                              child: _PanelSheet(
                                tab: _openTab!,
                                registry: _registry,
                                controller: _c,
                                settings: _settings,
                                close: _closePanel,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (!picking)
                  DimLayer(
                    percent: s.interfaceDimming,
                    child: _Toolbar(onTab: _toggleTab, open: _openTab),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );

  /// The picture alone, then the active-tool strip, the quick row and the
  /// Recent strip. Nothing is drawn over the preview but the coach mark.
  Widget _content(
    BuildContext context,
    PhoneSettings s,
    bool online,
    bool picking,
  ) => LayoutBuilder(
    builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(1);
      final roomy = box.maxHeight >= 520 * scale && scale <= 1.3;
      return Column(
        children: [
          Flexible(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Gap.m),
              child: Align(
                alignment: Alignment.topCenter,
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ScenePreview(
                        controller: _c,
                        enabled: online,
                        haptics: s.haptics,
                        maxEdge: s.previewMaxEdge,
                        onTouch: _coachVisible ? _dismissCoach : null,
                      ),
                      if (_client.state.value.phase ==
                          HubConnectionPhase.appNotOpen)
                        _PreviewUnavailable(onRetry: _client.retryNow),
                      if (_coachVisible && s.guideSeen)
                        CoachMark(onDismiss: _dismissCoach),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (picking)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: box.maxHeight * 0.5),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(Gap.s),
                child: PickerReadout(
                  controller: _c,
                  online: online,
                  onDone: _c.picker.exit,
                ),
              ),
            )
          else ...[
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: box.maxHeight * 0.55),
              child: SingleChildScrollView(
                child: DimLayer(
                  percent: s.interfaceDimming,
                  child: Column(
                    children: [
                      ListenableBuilder(
                        listenable: Listenable.merge([
                          _c,
                          _c.view,
                          _c.timerTick,
                        ]),
                        builder: (context, _) => ActiveToolChips(
                          chips: _registry.chips(_c),
                          enabled: online,
                        ),
                      ),
                      _QuickActions(
                        controller: _c,
                        online: online,
                        leftHanded: s.leftHanded,
                      ),
                      if (roomy) RecentStrip(controller: _c, online: online),
                    ],
                  ),
                ),
              ),
            ),
            const Spacer(),
          ],
        ],
      );
    },
  );
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.controller,
    required this.state,
    required this.label,
    required this.leftHanded,
    required this.online,
    required this.onStatus,
    required this.onLock,
    required this.onSettings,
  });

  final PhoneAppController controller;
  final HubClientState state;
  final String? label;
  final bool leftHanded;
  final bool online;
  final VoidCallback onStatus;
  final VoidCallback onLock;
  final VoidCallback onSettings;

  static String _phase(HubConnectionPhase p) => switch (p) {
    HubConnectionPhase.connected => 'Connected',
    HubConnectionPhase.appNotOpen => 'App closed',
    HubConnectionPhase.offline => 'Offline',
    _ => 'Reconnecting',
  };

  @override
  Widget build(BuildContext context) {
    final name = label ?? state.hubName ?? 'Drawing Aid TV';
    final status = Expanded(
      child: Semantics(
        button: true,
        label:
            '$name, ${_phase(state.phase)}. '
            '${online ? 'Open settings' : 'Try to reconnect'}',
        excludeSemantics: true,
        child: InkWell(
          key: const ValueKey('status-chip'),
          onTap: onStatus,
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: kTapTarget),
            child: Row(
              children: [
                const SizedBox(width: Gap.s),
                ConnectionIcon(phase: state.phase, size: 20),
                const SizedBox(width: Gap.s),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      Text(
                        _phase(state.phase),
                        key: const ValueKey('status-state'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final items = <Widget>[
      LabeledIconButton(
        key: const ValueKey('lock'),
        icon: Icons.lock_outline,
        label: 'Lock',
        tooltip: 'Lock mode: big buttons, no preview',
        onPressed: online ? onLock : null,
      ),
      LabeledIconButton(
        key: const ValueKey('settings'),
        icon: Icons.settings,
        label: 'Settings',
        onPressed: onSettings,
      ),
    ];
    final row = leftHanded ? [...items.reversed, status] : [status, ...items];
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 64),
      child: Row(children: row),
    );
  }
}

/// Undo and Redo in thumb reach, next to Mirror and Fit. While a layer is
/// selected, Done replaces Mirror and Fit.
class _QuickActions extends StatelessWidget {
  const _QuickActions({
    required this.controller,
    required this.online,
    required this.leftHanded,
  });

  final PhoneAppController controller;
  final bool online;
  final bool leftHanded;

  @override
  Widget build(BuildContext context) {
    final on = online && controller.scene.imageId != null;
    final layers = controller.scene.layers;
    final sel = controller.selectedLayer.value;
    final at = sel == null ? -1 : layers.indexWhere((l) => l.id == sel);
    return ValueListenableBuilder<HistoryActions?>(
      valueListenable: controller.history,
      builder: (context, h, _) {
        final history = <Widget>[
          LabeledIconButton(
            key: const ValueKey('undo'),
            width: 48,
            icon: Icons.undo,
            label: 'Undo',
            tooltip: h == null ? 'Undo arrives in a later update' : null,
            onPressed: h != null && h.canUndo ? () => h.undo() : null,
          ),
          LabeledIconButton(
            key: const ValueKey('redo'),
            width: 48,
            icon: Icons.redo,
            label: 'Redo',
            tooltip: h == null ? 'Redo arrives in a later update' : null,
            onPressed: h != null && h.canRedo ? () => h.redo() : null,
          ),
        ];
        final view = <Widget>[
          if (at >= 0) ...[
            Text(
              'Layer ${at + 1} of ${layers.length}',
              key: const ValueKey('layer-caption'),
              style: DarkroomText.label,
            ),
            const SizedBox(width: Gap.s),
            FilledButton.tonal(
              key: const ValueKey('layer-done'),
              onPressed: () => controller.selectedLayer.value = null,
              child: const Text('Done'),
            ),
          ] else ...[
            OutlinedButton.icon(
              key: const ValueKey('mirror-h'),
              onPressed: on ? () => controller.mirror() : null,
              icon: const Icon(Icons.flip),
              label: const Text('Mirror'),
            ),
            const SizedBox(width: Gap.s),
            OutlinedButton.icon(
              key: const ValueKey('fit'),
              onPressed: on ? controller.fitView : null,
              icon: const Icon(Icons.fit_screen),
              label: const Text('Fit'),
            ),
          ],
        ];
        return Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Gap.m,
            vertical: Gap.xs,
          ),
          child: SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: leftHanded
                  ? [
                      Row(mainAxisSize: MainAxisSize.min, children: view),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: history.reversed.toList(),
                      ),
                    ]
                  : [
                      Row(mainAxisSize: MainAxisSize.min, children: history),
                      Row(mainAxisSize: MainAxisSize.min, children: view),
                    ],
            ),
          ),
        );
      },
    );
  }
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.onTab, required this.open});

  final void Function(ToolTab) onTab;
  final ToolTab? open;

  @override
  Widget build(BuildContext context) => Material(
    color: Neutral.i050,
    child: Row(
      children: [
        for (final tab in ToolTab.values)
          Expanded(
            child: LabeledIconButton(
              key: ValueKey('tab-${tab.label.toLowerCase()}'),
              icon: tab.icon,
              label: tab.label,
              width: 48,
              selected: open == tab,
              onPressed: () => onTab(tab),
            ),
          ),
      ],
    ),
  );
}

/// A half-height sheet with the panel of [tab], or a note when nothing is
/// registered for it.
class _PanelSheet extends StatelessWidget {
  const _PanelSheet({
    required this.tab,
    required this.registry,
    required this.controller,
    required this.settings,
    required this.close,
  });

  final ToolTab tab;
  final ToolPanelRegistry registry;
  final PhoneAppController controller;
  final PhoneSettingsController settings;
  final VoidCallback close;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        // A short sheet (big text, a state banner) lets the footer scroll.
        final pinFooter = box.maxHeight >= 360;
        return _body(context, pinFooter);
      },
    );
  }

  Widget _body(BuildContext context, bool pinFooter) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final online =
            controller.client.state.value.phase == HubConnectionPhase.connected;
        final tools = ToolPanelContext(
          controller: controller,
          settings: settings,
          online: online,
          close: close,
        );
        final panel = registry.panelFor(tab);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Gap.l),
              child: Row(
                children: [
                  Icon(tab.icon),
                  const SizedBox(width: Gap.s),
                  Expanded(
                    child: Text(
                      panel?.title ?? tab.label,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  if (panel != null)
                    TextButton.icon(
                      key: const ValueKey('panel-reset'),
                      onPressed: panel.onReset == null || !online
                          ? null
                          : () async {
                              try {
                                await panel.onReset!(tools);
                              } catch (_) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        "Couldn't reset. Try again.",
                                      ),
                                    ),
                                  );
                                }
                              }
                            },
                      icon: const Icon(Icons.restart_alt),
                      label: const Text('Reset'),
                    ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(Gap.l),
                children: [
                  if (panel == null)
                    const Text(
                      'This tool arrives in a later update',
                      key: ValueKey('panel-empty'),
                    )
                  else
                    panel.builder(context, tools),
                  if (panel?.footer != null && !pinFooter)
                    panel!.footer!(context, tools),
                ],
              ),
            ),
            if (panel?.footer != null && pinFooter)
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.l, Gap.xs, Gap.l, Gap.m),
                child: panel!.footer!(context, tools),
              ),
          ],
        );
      },
    );
  }
}

/// The icon of a connection state: its own shape and colour, never colour
/// alone. Reconnecting spins; that is information, so it ignores reduce motion.
class ConnectionIcon extends StatelessWidget {
  const ConnectionIcon({super.key, required this.phase, this.size = 24});

  final HubConnectionPhase phase;
  final double size;

  static Color colorOf(BuildContext context, HubConnectionPhase phase) {
    final d = context.darkroom;
    return switch (phase) {
      HubConnectionPhase.connected => d.ok,
      HubConnectionPhase.offline => Theme.of(context).colorScheme.error,
      HubConnectionPhase.appNotOpen => Neutral.i600,
      _ => d.warn,
    };
  }

  @override
  Widget build(BuildContext context) {
    final color = colorOf(context, phase);
    return switch (phase) {
      HubConnectionPhase.connected => Icon(Icons.tv, size: size, color: color),
      HubConnectionPhase.offline => Icon(
        Icons.wifi_off,
        size: size,
        color: color,
      ),
      HubConnectionPhase.appNotOpen => Icon(
        Icons.tv_off,
        size: size,
        color: color,
      ),
      HubConnectionPhase.reconnecting => _Spinner(size: size, color: color),
      _ => Icon(Icons.sync, size: size, color: color),
    };
  }
}

class _Spinner extends StatefulWidget {
  const _Spinner({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  State<_Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<_Spinner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctl = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  )..repeat();

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RotationTransition(
    turns: _ctl,
    child: Icon(Icons.sync, size: widget.size, color: widget.color),
  );
}

class _PreviewUnavailable extends StatelessWidget {
  const _PreviewUnavailable({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Material(
    color: Neutral.i150,
    child: InkWell(
      key: const ValueKey('preview-unavailable'),
      onTap: onRetry,
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Preview unavailable', style: DarkroomText.heading),
              const SizedBox(height: Gap.xs),
              Text('Tap to retry', style: DarkroomText.caption),
            ],
          ),
        ),
      ),
    ),
  );
}

/// What the phone says when the TV is not connected: its icon, colour and
/// copy, and the next step when there is one. A reconnect needs no decision.
class _OfflineBanner extends StatelessWidget {
  const _OfflineBanner({required this.client});

  final HubClient client;

  @override
  Widget build(BuildContext context) {
    final st = client.state.value;
    final String text;
    var showActions = true;
    switch (st.phase) {
      case HubConnectionPhase.appNotOpen:
        text = HubMessages.appNotOpen;
      case HubConnectionPhase.offline:
        text = HubMessages.tvNotFound;
      default:
        text = 'Reconnecting to ${st.hubName ?? 'the TV'}...';
        showActions = false;
    }
    final color = ConnectionIcon.colorOf(context, st.phase);
    return Container(
      key: const ValueKey('connection-state'),
      margin: const EdgeInsets.fromLTRB(Gap.m, 0, Gap.m, Gap.s),
      padding: const EdgeInsets.all(Gap.m),
      decoration: BoxDecoration(
        color: Neutral.i150,
        border: Border.all(color: color.withValues(alpha: 0.6)),
        borderRadius: BorderRadius.circular(Radii.m),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ConnectionIcon(phase: st.phase),
              const SizedBox(width: Gap.s),
              Expanded(child: Text(text, style: DarkroomText.body)),
            ],
          ),
          if (showActions)
            Wrap(
              spacing: Gap.s,
              children: [
                FilledButton.tonal(
                  onPressed: client.retryNow,
                  child: const Text('Try again'),
                ),
                TextButton(
                  onPressed: client.disconnect,
                  child: const Text('Scan QR code'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
