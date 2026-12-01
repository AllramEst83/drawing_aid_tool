import 'dart:async';

import 'font_licenses.dart';

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'lan/advertiser.dart';
import 'lan/protocol.dart';
import 'tv/app_shutdown.dart';
import 'tv/db/hub_database.dart';
import 'tv/display_report.dart';
import 'tv/drawer/about.dart';
import 'tv/drawer/tv_drawer.dart';
import 'tv/library/image_store.dart';
import 'tv/library/library_module.dart';
import 'tv/library/wiring.dart';
import 'tv/remote/remote_shortcuts.dart';
import 'tv/remote/shortcut_label.dart';
import 'tv/scene/scene_module.dart';
import 'tv/scene/viewer.dart';
import 'tv/settings/idle_dimmer.dart';
import 'tv/settings/settings_binding.dart';
import 'tv/settings/settings_module.dart';
import 'tv/settings/storage_actions.dart';
import 'tv/settings/tv_settings.dart';
import 'tv/screens/pair_dialog.dart';
import 'tv/server/devices_module.dart';
import 'tv/server/hub_server.dart';
import 'tv/tv_identity.dart';
import 'tv/tv_store.dart';
import 'tv/tv_theme.dart';
import 'tv/update/updater.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  debugPrint('DisplayReport: ${DisplayReport.read()?.summary}');
  final store = PrefsTvStore();
  final db = HubDatabase.open();
  final settings = await TvSettingsController.load(store);
  final tvName = settings.value.tvName;

  final server = HubServer(
    db: db,
    store: store,
    name: tvName,
    preferredPort: kDefaultHubPort,
  );
  late final DevicesModule devices;
  devices = DevicesModule(db: db, onForgetDevice: server.forgetDevice);
  server.registerModule(devices);
  server.registerModule(SettingsModule(settings));

  final docs = await getApplicationSupportDirectory();
  final images = ImageStore(
    db: db,
    dir: Directory('${docs.path}${Platform.pathSeparator}images'),
  );
  await images.init();
  final scene = SceneModule(
    db: db,
    images: images,
    now: () => server.currentTime,
    trackLiveStats: settings.value.profilingOverlay,
    settings: settings,
  );
  applyInitialSettings(
    settings: settings.value,
    server: server,
    images: images,
    scene: scene,
  );
  await scene.restore();
  final library = wireLibraryAndScene(
    server: server,
    db: db,
    images: images,
    scene: scene,
  );

  final boundPort = await server.start();
  final advertiser = NsdAdvertiser();
  try {
    await advertiser.start(name: tvName, id: server.hubId, port: boundPort);
  } catch (_) {
    // Phones can still pair through the QR code without mDNS.
  }
  bindSettings(
    settings: settings,
    server: server,
    images: images,
    scene: scene,
    advertiser: advertiser,
  );

  registerFontLicenses();
  runApp(
    TvApp(
      server: server,
      scene: scene,
      images: images,
      decoder: storeDecoder(images),
      sizedDecoder: storeSizedDecoder(images),
      settings: settings,
      storage: StorageActions(
        library: library,
        scene: scene,
        server: server,
        settings: settings,
      ),
      shutdown: AppShutdown(
        scene: scene,
        server: server,
        advertiser: advertiser,
      ),
    ),
  );
}

/// TV app: the live image viewer. Back or Menu opens the drawer (pairing,
/// phones, settings, updates, about, exit), all reachable by D-pad.
class TvApp extends StatelessWidget {
  const TvApp({
    super.key,
    required this.server,
    required this.scene,
    required this.images,
    required this.decoder,
    this.sizedDecoder,
    this.lanResolver = currentLanAddress,
    this.updater,
    this.shutdown,
    this.settings,
    this.storage,
    this.wakelock,
    this.version = _installedVersion,
  });

  final HubServer server;
  final SceneModule scene;
  final ImageStore images;
  final TvImageDecoder decoder;

  /// Decodes each image at the size it is shown at (the real TV uses it).
  final TvSizedImageDecoder? sizedDecoder;

  /// Looks up the Wi-Fi address; called each time the pair dialog opens.
  final Future<String?> Function() lanResolver;

  /// Defaults to a [TvUpdater] on the server's store.
  final TvUpdater? updater;

  /// Defaults to flush, stop the server and finish the Activity.
  final AppShutdown? shutdown;

  /// TV settings; defaults to unsaved defaults.
  final TvSettingsController? settings;

  /// Storage and reset actions of the settings panel.
  final StorageActions? storage;

  /// Switches the screen wakelock (defaults to the platform wakelock).
  final Future<void> Function(bool on)? wakelock;
  final Future<AppVersion> Function() version;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Drawing Aid',
    theme: buildTvTheme(),
    home: TvHome(
      server: server,
      scene: scene,
      images: images,
      decoder: decoder,
      sizedDecoder: sizedDecoder,
      lanResolver: lanResolver,
      updater: updater,
      shutdown: shutdown,
      settings: settings,
      storage: storage,
      wakelock: wakelock,
      version: version,
    ),
  );
}

Future<AppVersion> _installedVersion() async {
  final info = await PackageInfo.fromPlatform();
  return AppVersion(info.version, int.tryParse(info.buildNumber) ?? 0);
}

class TvHome extends StatefulWidget {
  const TvHome({
    super.key,
    required this.server,
    required this.scene,
    required this.images,
    required this.decoder,
    required this.lanResolver,
    required this.version,
    this.sizedDecoder,
    this.updater,
    this.shutdown,
    this.settings,
    this.storage,
    this.wakelock,
  });

  final HubServer server;
  final SceneModule scene;
  final ImageStore images;
  final TvImageDecoder decoder;
  final TvSizedImageDecoder? sizedDecoder;
  final Future<String?> Function() lanResolver;
  final TvUpdater? updater;
  final AppShutdown? shutdown;
  final TvSettingsController? settings;
  final StorageActions? storage;
  final Future<void> Function(bool on)? wakelock;
  final Future<AppVersion> Function() version;

  @override
  State<TvHome> createState() => _TvHomeState();
}

class _TvHomeState extends State<TvHome> with WidgetsBindingObserver {
  StreamSubscription<ActivePairingCredentials>? _pairSub;
  final _viewerFocus = FocusNode(debugLabel: 'viewer');
  late final TvUpdater _updater =
      widget.updater ?? TvUpdater(store: widget.server.store);
  late final AppShutdown _shutdown =
      widget.shutdown ??
      AppShutdown(scene: widget.scene, server: widget.server);
  final _drawerKey = GlobalKey<TvDrawerState>();
  late final TvRemoteShortcuts _remote = TvRemoteShortcuts(
    server: widget.server,
    scene: widget.scene,
    isActive: () => !_drawerOpen && !_dialogOpen && !_dimmer.dimmed,
  );
  bool _dialogOpen = false;
  bool _drawerOpen = false;
  bool _toasted = false;

  TvSettingsController? _ownSettings;
  late final TvSettingsController _settings =
      widget.settings ??
      (_ownSettings = TvSettingsController(store: widget.server.store));
  LibraryModule? _ownLibrary;
  late final StorageActions _storage =
      widget.storage ??
      StorageActions(
        library: _ownLibrary = LibraryModule(
          db: widget.server.db,
          store: widget.images,
          currentImageId: () => widget.scene.current.imageId,
          onImageDeleted: widget.scene.clearImage,
        ),
        scene: widget.scene,
        server: widget.server,
        settings: _settings,
      );
  late final IdleDimmer _dimmer = IdleDimmer(
    minutes: () => _settings.value.dimMinutes,
    isIdle: () =>
        widget.scene.current.imageId == null &&
        widget.server.connectedPhones.value == 0,
  );
  String? _host;
  bool? _wakelockOn;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // A phone that picked this TV in its list needs the PIN: show it.
    _pairSub = widget.server.onPairRequested.listen((_) {
      if (!mounted) return;
      _dimmer.poke();
      unawaited(_openPairDialog());
    });
    _settings.addListener(_onSettings);
    widget.scene.sceneState.addListener(_onSceneOrPhones);
    widget.server.connectedPhones.addListener(_onSceneOrPhones);
    _dimmer.addListener(() {
      if (mounted) setState(() {});
    });
    FocusManager.instance.addEarlyKeyEventHandler(_onAnyKey);
    _onSceneOrPhones();
    unawaited(_resolveHost());
    unawaited(_quietUpdateCheck());
  }

  /// Any key press wakes a dimmed TV (and is swallowed) and restarts the
  /// idle wait.
  KeyEventResult _onAnyKey(KeyEvent event) {
    final woken = _wakeKey;
    if (event is KeyDownEvent) {
      // Android Back often has no key-up: the next press of any key ends the
      // wake press, and so does a timeout.
      _clearWakeKey();
      final wasDimmed = _dimmer.dimmed;
      _dimmer.poke();
      if (wasDimmed) {
        _wakeKey = event.logicalKey;
        _wakeTimer = Timer(const Duration(seconds: 1), _clearWakeKey);
      }
      return wasDimmed ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    // The rest of the press that woke the TV (repeats, release) is ignored.
    if (woken != null && event.logicalKey == woken) {
      if (event is KeyUpEvent) _clearWakeKey();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  LogicalKeyboardKey? _wakeKey;
  Timer? _wakeTimer;

  void _clearWakeKey() {
    _wakeTimer?.cancel();
    _wakeTimer = null;
    _wakeKey = null;
  }

  void _onSettings() {
    _onSceneOrPhones();
    if (_settings.value.showIpPort) unawaited(_resolveHost());
  }

  /// Screen wakelock and dimming follow the image, the phones and settings.
  void _onSceneOrPhones() {
    final on =
        _settings.value.keepScreenOn && widget.scene.current.imageId != null;
    if (_wakelockOn != on) {
      _wakelockOn = on;
      try {
        final hook = widget.wakelock ?? _platformWakelock;
        unawaited(hook(on).catchError((Object _) {}));
      } catch (_) {}
    }
    _dimmer.evaluate();
  }

  Future<void> _resolveHost() async {
    try {
      final host = await widget.lanResolver();
      if (mounted && host != _host) setState(() => _host = host);
    } catch (_) {
      // No Wi-Fi address: the diagnostics line says so.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeEarlyKeyEventHandler(_onAnyKey);
    _settings.removeListener(_onSettings);
    widget.scene.sceneState.removeListener(_onSceneOrPhones);
    widget.server.connectedPhones.removeListener(_onSceneOrPhones);
    _dimmer.dispose();
    _ownSettings?.dispose();
    _ownLibrary?.dispose();
    _pairSub?.cancel();
    _wakeTimer?.cancel();
    _remote.dispose();
    _viewerFocus.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Save the scene whenever the app leaves the foreground.
    if (state != AppLifecycleState.resumed) {
      unawaited(widget.scene.flush().catchError((_) {}));
    } else {
      // Back from the system installer without an install.
      unawaited(_updater.installerClosed());
    }
  }

  /// Checks at start only when a source is saved; silent unless a newer
  /// version exists, then a badge on the drawer item and one toast.
  Future<void> _quietUpdateCheck() async {
    try {
      await _updater.loadSavedSource();
      if (!_settings.value.checkUpdatesAtStart) return;
      await _updater.check();
    } catch (_) {
      return;
    }
    if (!mounted || _toasted) return;
    final s = _updater.state.value;
    if (s.phase == UpdatePhase.available) {
      _toasted = true;
      _dimmer.poke();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Update ${s.versionName} available. Press Back or Menu and '
            'choose "Check for updates".',
          ),
        ),
      );
    }
  }

  void _setDrawer(bool open) {
    if (_drawerOpen == open) return;
    setState(() => _drawerOpen = open);
    if (!open) _viewerFocus.requestFocus();
  }

  Future<void> _openPairDialog() async {
    if (_dialogOpen) return;
    _dialogOpen = true;
    try {
      String? host;
      try {
        host = await widget.lanResolver();
      } catch (_) {
        // No Wi-Fi address: the dialog says so.
      }
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => TvPairDialog(server: widget.server, lanHost: host),
      );
    } finally {
      _dialogOpen = false;
    }
  }

  void _pairFromDrawer() {
    _setDrawer(false);
    unawaited(_openPairDialog());
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Back never leaves the app: it opens or closes the drawer. Exit app in
    // the drawer is the only way out.
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) return;
      // Back while dimmed only wakes the TV.
      // (A Back key that just woke it counts too.)
      if (_dimmer.dimmed || _wakeKey == LogicalKeyboardKey.goBack) {
        _dimmer.poke();
        return;
      }
      // Back inside the Settings panel leaves the panel first.
      if (_drawerOpen && (_drawerKey.currentState?.handleBack() ?? false)) {
        return;
      }
      _setDrawer(!_drawerOpen);
    },
    child: Scaffold(
      body: Focus(
        focusNode: _viewerFocus,
        autofocus: true,
        // The viewer only catches keys; the D-pad must never land on it.
        skipTraversal: true,
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.contextMenu) {
            _remote.cancelPending();
            _setDrawer(!_drawerOpen);
            return KeyEventResult.handled;
          }
          // Remote shortcuts work on the bare viewer only.
          if (_drawerOpen || _dialogOpen || _dimmer.dimmed) {
            _remote.cancelPending();
            return KeyEventResult.ignored;
          }
          return _remote.handleKey(event);
        },
        child: Stack(
          children: [
            Positioned.fill(
              child: TvViewer(
                module: widget.scene,
                decoder: widget.decoder,
                sizedDecoder: widget.sizedDecoder,
                settings: _settings,
                phoneCount: widget.server.connectedPhones,
                address: _host == null ? null : '$_host:${widget.server.port}',
              ),
            ),
            if (_drawerOpen)
              Positioned.fill(
                child: TvDrawer(
                  key: _drawerKey,
                  server: widget.server,
                  images: widget.images,
                  settings: _settings,
                  storage: _storage,
                  updater: _updater,
                  version: widget.version,
                  lanResolver: widget.lanResolver,
                  onClose: () => _setDrawer(false),
                  onPair: _pairFromDrawer,
                  onExit: _shutdown.run,
                ),
              ),
            Positioned.fill(child: ShortcutLabelOverlay(label: _remote.label)),
            if (_dimmer.dimmed)
              const Positioned.fill(
                child: ColoredBox(
                  key: ValueKey('dim-overlay'),
                  color: Colors.black,
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

Future<void> _platformWakelock(bool on) => WakelockPlus.toggle(enable: on);
