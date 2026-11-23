import 'package:flutter/material.dart';

import '../library/image_store.dart';
import '../server/hub_server.dart';
import '../settings/storage_actions.dart';
import '../settings/tv_settings.dart';
import '../tv_theme.dart';
import '../update/updater.dart';
import 'about.dart';
import 'check_updates.dart';
import 'connected_phones.dart';
import 'images_panel.dart';
import 'remote_shortcuts_panel.dart';
import 'settings_panel.dart';
import 'tv_widgets.dart';

enum _Panel { phones, images, settings, shortcuts, updates, about }

/// Left-side drawer over the dimmed viewer. Opening and closing (Back, Menu)
/// is owned by the caller; focus starts on the first item.
class TvDrawer extends StatefulWidget {
  const TvDrawer({
    super.key,
    required this.server,
    required this.images,
    required this.settings,
    required this.storage,
    required this.updater,
    required this.version,
    required this.lanResolver,
    required this.onClose,
    required this.onPair,
    required this.onExit,
  });

  final HubServer server;
  final ImageStore images;
  final TvSettingsController settings;
  final StorageActions storage;
  final TvUpdater updater;
  final Future<AppVersion> Function() version;
  final Future<String?> Function() lanResolver;
  final VoidCallback onClose;

  /// Closes the drawer's job and shows the pairing dialog.
  final VoidCallback onPair;

  /// Runs the graceful shutdown once the user confirmed.
  final Future<void> Function() onExit;

  @override
  State<TvDrawer> createState() => TvDrawerState();
}

class TvDrawerState extends State<TvDrawer> {
  _Panel? _panel;
  final _settingsItemFocus = FocusNode(debugLabel: 'drawer-settings');
  final _firstItemFocus = FocusNode(debugLabel: 'drawer-first');

  @override
  void initState() {
    super.initState();
    // `autofocus` is ignored when the viewer behind the drawer already holds
    // focus in the same scope, which left the drawer with no selector on the
    // TV. Ask for focus explicitly once the first item is mounted.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _firstItemFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _settingsItemFocus.dispose();
    _firstItemFocus.dispose();
    super.dispose();
  }

  /// Back inside the Settings panel leaves the panel (focus returns to the
  /// "Settings" item). Returns false when there is nothing to leave.
  bool handleBack() {
    if (_panel != _Panel.settings) return false;
    setState(() => _panel = null);
    _settingsItemFocus.requestFocus();
    return true;
  }

  Future<void> _exit() async {
    final ok = await showTvConfirm(
      context,
      message: 'Close Drawing Aid? Connected phones will go offline.',
      confirmLabel: 'Exit',
      cancelLabel: 'Stay',
    );
    if (ok) await widget.onExit();
  }

  Widget _panelWidget(_Panel p) => switch (p) {
    _Panel.phones => ConnectedPhonesPanel(server: widget.server),
    _Panel.images => ImagesPanel(
      images: widget.images,
      storage: widget.storage,
    ),
    _Panel.settings => SettingsPanel(
      settings: widget.settings,
      server: widget.server,
      images: widget.images,
      storage: widget.storage,
      onOpenUpdates: () => setState(() => _panel = _Panel.updates),
    ),
    _Panel.shortcuts => const RemoteShortcutsPanel(),
    _Panel.updates => CheckUpdatesPanel(
      updater: widget.updater,
      version: widget.version,
    ),
    _Panel.about => AboutPanel(
      server: widget.server,
      images: widget.images,
      version: widget.version,
      lanResolver: widget.lanResolver,
    ),
  };

  Widget _item(
    String label,
    IconData icon,
    VoidCallback onTap, {
    bool autofocus = false,
    bool badge = false,
    bool selected = false,
    bool danger = false,
    FocusNode? focusNode,
  }) => TvFocusable(
    autofocus: autofocus,
    focusNode: focusNode,
    onTap: onTap,
    focusedColor: TvColors.focusFill,
    child: Container(
      height: 72,
      padding: const EdgeInsets.only(right: 16),
      decoration: BoxDecoration(
        color: selected ? TvColors.rowActive : null,
        borderRadius: BorderRadius.circular(TvGap.rowRadius),
      ),
      child: Row(
        children: [
          Container(
            width: 6,
            height: 40,
            margin: const EdgeInsets.only(right: 10),
            decoration: BoxDecoration(
              color: selected ? TvColors.accent : Colors.transparent,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          Icon(icon, size: 32, color: danger ? TvColors.danger : null),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              label,
              style: TvText.item.copyWith(
                color: danger ? TvColors.danger : TvColors.text,
              ),
            ),
          ),
          if (badge)
            Container(
              key: const ValueKey('update-badge'),
              width: 14,
              height: 14,
              decoration: const BoxDecoration(
                color: TvColors.warn,
                shape: BoxShape.circle,
              ),
            ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final panel = _panel;
    return Stack(
      key: const ValueKey('tv-drawer'),
      children: [
        Positioned.fill(
          child: GestureDetector(
            onTap: widget.onClose,
            child: const ColoredBox(color: TvColors.scrim),
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: Material(
            color: TvColors.drawer,
            child: SizedBox(
              height: double.infinity,
              child: FocusTraversalGroup(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 320,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Center(
                          child: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _item(
                                  'Pair a phone',
                                  Icons.qr_code_2,
                                  widget.onPair,
                                  autofocus: true,
                                  focusNode: _firstItemFocus,
                                ),
                                _item(
                                  'Connected phones',
                                  Icons.devices,
                                  () => setState(() => _panel = _Panel.phones),
                                  selected: panel == _Panel.phones,
                                ),
                                _item(
                                  'Images',
                                  Icons.photo_library_outlined,
                                  () => setState(() => _panel = _Panel.images),
                                  selected: panel == _Panel.images,
                                ),
                                _item(
                                  'Settings',
                                  Icons.settings,
                                  () =>
                                      setState(() => _panel = _Panel.settings),
                                  selected: panel == _Panel.settings,
                                  focusNode: _settingsItemFocus,
                                ),
                                _item(
                                  'Remote shortcuts',
                                  Icons.settings_remote,
                                  () =>
                                      setState(() => _panel = _Panel.shortcuts),
                                  selected: panel == _Panel.shortcuts,
                                ),
                                ValueListenableBuilder<UpdateState>(
                                  valueListenable: widget.updater.state,
                                  builder: (context, s, _) => _item(
                                    'Check for updates',
                                    Icons.system_update,
                                    () =>
                                        setState(() => _panel = _Panel.updates),
                                    badge: s.phase == UpdatePhase.available,
                                    selected: panel == _Panel.updates,
                                  ),
                                ),
                                _item(
                                  'About',
                                  Icons.info_outline,
                                  () => setState(() => _panel = _Panel.about),
                                  selected: panel == _Panel.about,
                                ),
                                _item(
                                  'Exit app',
                                  Icons.power_settings_new,
                                  _exit,
                                  danger: true,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (panel != null)
                      Container(
                        key: ValueKey('panel-${panel.name}'),
                        width: panel == _Panel.images
                            ? (MediaQuery.sizeOf(context).width - 320).clamp(
                                600.0,
                                1100.0,
                              )
                            : 600,
                        height: double.infinity,
                        padding: const EdgeInsets.all(24),
                        decoration: const BoxDecoration(
                          border: Border(
                            left: BorderSide(color: TvColors.hairline),
                          ),
                        ),
                        child: _panelWidget(panel),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
