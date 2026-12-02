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

/// The drawer keeps three things: Settings, About and Exit. Everything else
/// lives on the Settings screen, in these groups.
enum _Panel { settings, about }

/// What the Settings screen shows on its right.
enum _Cat { phones, images, settings, shortcuts, updates }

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
  _Cat _cat = _Cat.settings;
  final _railFocus = FocusNode(debugLabel: 'settings-rail');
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
    _railFocus.dispose();
    super.dispose();
  }

  /// Back on the Settings screen returns to the drawer (focus returns to the
  /// "Settings" item). Returns false when there is nothing to leave.
  bool handleBack() {
    if (_panel != _Panel.settings) return false;
    setState(() => _panel = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _settingsItemFocus.requestFocus();
    });
    return true;
  }

  void _openSettings() {
    setState(() => _panel = _Panel.settings);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _railFocus.requestFocus();
    });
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

  Widget _catWidget(_Cat c) => switch (c) {
    _Cat.phones => ConnectedPhonesPanel(server: widget.server),
    _Cat.images => ImagesPanel(images: widget.images, storage: widget.storage),
    _Cat.settings => SettingsPanel(
      settings: widget.settings,
      server: widget.server,
      images: widget.images,
      storage: widget.storage,
      onOpenUpdates: () => setState(() => _cat = _Cat.updates),
    ),
    _Cat.shortcuts => const RemoteShortcutsPanel(),
    _Cat.updates => CheckUpdatesPanel(
      updater: widget.updater,
      version: widget.version,
    ),
  };

  Widget _aboutWidget() => AboutPanel(
    server: widget.server,
    images: widget.images,
    version: widget.version,
    lanResolver: widget.lanResolver,
  );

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
      height: 56,
      padding: const EdgeInsets.only(right: 12),
      decoration: BoxDecoration(
        color: selected ? TvColors.rowActive : null,
        borderRadius: BorderRadius.circular(TvGap.rowRadius),
      ),
      child: Row(
        children: [
          Container(
            width: 5,
            height: 28,
            margin: const EdgeInsets.only(right: 10),
            decoration: BoxDecoration(
              color: selected ? TvColors.accent : Colors.transparent,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          Icon(icon, size: 24, color: danger ? TvColors.danger : null),
          const SizedBox(width: 12),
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
              width: 12,
              height: 12,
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
    if (panel == _Panel.settings) return _settingsScreen();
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
                      width: 280,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Center(
                          child: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ValueListenableBuilder<UpdateState>(
                                  valueListenable: widget.updater.state,
                                  builder: (context, s, _) => _item(
                                    'Settings',
                                    Icons.settings,
                                    _openSettings,
                                    autofocus: true,
                                    focusNode: _firstItemFocus,
                                    // An update waiting is told here too.
                                    badge: s.phase == UpdatePhase.available,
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
                        width: 600,
                        height: double.infinity,
                        padding: const EdgeInsets.all(24),
                        decoration: const BoxDecoration(
                          border: Border(
                            left: BorderSide(color: TvColors.hairline),
                          ),
                        ),
                        child: _aboutWidget(),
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

  Widget _railItem(
    String label,
    IconData icon,
    VoidCallback onTap, {
    bool selected = false,
    bool badge = false,
    FocusNode? focusNode,
  }) => TvFocusable(
    focusNode: focusNode,
    onTap: onTap,
    focusedColor: TvColors.focusFill,
    child: Container(
      height: 40,
      padding: const EdgeInsets.only(right: 10),
      decoration: BoxDecoration(
        color: selected ? TvColors.rowActive : null,
        borderRadius: BorderRadius.circular(TvGap.rowRadius),
      ),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 24,
            margin: const EdgeInsets.only(right: 10),
            decoration: BoxDecoration(
              color: selected ? TvColors.accent : Colors.transparent,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Icon(icon, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TvText.body.copyWith(color: TvColors.text),
            ),
          ),
          if (badge)
            Container(
              key: const ValueKey('update-badge'),
              width: 12,
              height: 12,
              decoration: const BoxDecoration(
                color: TvColors.warn,
                shape: BoxShape.circle,
              ),
            ),
        ],
      ),
    ),
  );

  Widget _railGroup(String title) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 8, 0, 2),
    child: Text(
      title.toUpperCase(),
      style: TvText.caption.copyWith(
        color: TvColors.textMid,
        letterSpacing: 1,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  /// The Settings screen: its groups on the left, the chosen one on the right.
  /// It fills the screen, so nothing is cut off at the bottom.
  Widget _settingsScreen() {
    Widget cat(String label, IconData icon, _Cat c, {bool badge = false}) =>
        _railItem(
          label,
          icon,
          () => setState(() => _cat = c),
          selected: _cat == c,
          badge: badge,
          focusNode: c == _Cat.settings ? _railFocus : null,
        );
    return Stack(
      key: const ValueKey('tv-drawer'),
      children: [
        Positioned.fill(
          child: Material(
            key: const ValueKey('settings-screen'),
            color: TvColors.drawer,
            child: FocusTraversalGroup(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  TvGap.m,
                  TvGap.s,
                  TvGap.m,
                  TvGap.s,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 280,
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(14, 4, 0, 4),
                              child: Text(
                                'Settings',
                                key: const ValueKey('settings-title'),
                                style: TvText.title,
                              ),
                            ),
                            _railGroup('Phones'),
                            _railItem(
                              'Pair a phone',
                              Icons.qr_code_2,
                              widget.onPair,
                            ),
                            cat('Connected phones', Icons.devices, _Cat.phones),
                            _railGroup('Library'),
                            cat(
                              'Images',
                              Icons.photo_library_outlined,
                              _Cat.images,
                            ),
                            _railGroup('This TV'),
                            cat('Preferences', Icons.tune, _Cat.settings),
                            cat(
                              'Remote shortcuts',
                              Icons.settings_remote,
                              _Cat.shortcuts,
                            ),
                            _railGroup('System'),
                            ValueListenableBuilder<UpdateState>(
                              valueListenable: widget.updater.state,
                              builder: (context, s, _) => cat(
                                'Check for updates',
                                Icons.system_update,
                                _Cat.updates,
                                badge: s.phase == UpdatePhase.available,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Expanded(
                      child: Container(
                        key: ValueKey('panel-${_cat.name}'),
                        height: double.infinity,
                        padding: const EdgeInsets.only(left: TvGap.m),
                        decoration: const BoxDecoration(
                          border: Border(
                            left: BorderSide(color: TvColors.hairline),
                          ),
                        ),
                        child: _catWidget(_cat),
                      ),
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
