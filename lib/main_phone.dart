import 'dart:async';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'lan/hub_client.dart';
import 'lan/hub_scanner.dart';
import 'lan/token_store.dart';
import 'phone/phone_controller.dart';
import 'phone/screens/connect_screen.dart';
import 'phone/images/share_intake.dart';
import 'phone/onboarding/first_run_guide.dart';
import 'phone/screens/main_screen.dart';
import 'phone/settings/phone_settings.dart';
import 'phone/theme/phone_theme.dart';
import 'phone/tools/register_tools.dart';
import 'phone/tools/tool_panel_registry.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  var name = 'Phone';
  try {
    final info = await DeviceInfoPlugin().androidInfo;
    if (info.model.trim().isNotEmpty) name = info.model.trim();
  } catch (_) {}
  runApp(
    PhoneApp(
      client: HubClient(tokenStore: SecureHubTokenStore(), clientName: name),
    ),
  );
}

/// Phone app: first-run guide, pairing screen until paired, then the main
/// screen.
class PhoneApp extends StatefulWidget {
  const PhoneApp({
    super.key,
    required this.client,
    this.scanner,
    this.settings,
    this.registry,
    this.shareIntake,
    this.wakelock,
  });

  final HubClient client;

  /// Replaces mDNS discovery (tests).
  final HubScanner? scanner;

  /// Replaces the saved phone settings (tests).
  final PhoneSettingsController? settings;

  /// Replaces the tool panels (tests).
  final ToolPanelRegistry? registry;

  /// Replaces the Android share-to-app source (tests).
  final ShareIntake? shareIntake;

  /// Switches the screen wakelock (defaults to the platform wakelock).
  final Future<void> Function(bool on)? wakelock;

  @override
  State<PhoneApp> createState() => _PhoneAppState();
}

class _PhoneAppState extends State<PhoneApp> {
  late final PhoneAppController _controller = PhoneAppController(
    client: widget.client,
  );
  late final ToolPanelRegistry _registry =
      widget.registry ?? buildToolRegistry();
  PhoneSettingsController? _settings;
  bool _booting = true;
  bool _wakeOn = false;

  @override
  void initState() {
    super.initState();
    widget.client.state.addListener(_onState);
    unawaited(_boot());
  }

  @override
  void dispose() {
    widget.client.state.removeListener(_onState);
    widget.client.state.removeListener(_applyWakelock);
    _settings?.removeListener(_applyWakelock);
    if (widget.settings == null) _settings?.dispose();
    if (_wakeOn) unawaited(_setWake(false));
    _controller.dispose();
    super.dispose();
  }

  /// Reconnects to the last paired TV on start, if there is one.
  Future<void> _boot() async {
    PhoneSettingsController settings;
    try {
      settings = widget.settings ?? await PhoneSettingsController.load();
    } catch (_) {
      settings = PhoneSettingsController();
    }
    if (!mounted) return;
    _settings = settings;
    settings.addListener(_applyWakelock);
    widget.client.state.addListener(_applyWakelock);
    SavedHubPairing? saved;
    try {
      saved = await widget.client.tokenStore.getLastPairing();
    } catch (_) {}
    if (saved == null) {
      if (mounted) setState(() => _booting = false);
      return;
    }
    try {
      await widget.client.reconnectSavedHub();
    } catch (_) {}
    if (mounted && _booting) setState(() => _booting = false);
  }

  Future<void> _setWake(bool on) async {
    _wakeOn = on;
    try {
      await (widget.wakelock ?? (v) => WakelockPlus.toggle(enable: v))(on);
    } catch (_) {}
  }

  /// The screen stays on while connected, when the setting asks for it.
  void _applyWakelock() {
    final want =
        (_settings?.value.keepScreenOn ?? false) &&
        widget.client.state.value.phase == HubConnectionPhase.connected;
    if (want != _wakeOn) unawaited(_setWake(want));
  }

  void _onState() {
    final s = widget.client.state.value;
    if (_booting &&
        (s.knownPairing || s.phase != HubConnectionPhase.disconnected)) {
      if (mounted) setState(() => _booting = false);
    }
  }

  bool _showConnected(HubClientState s) {
    switch (s.phase) {
      case HubConnectionPhase.connected:
        return true;
      case HubConnectionPhase.reconnecting:
      case HubConnectionPhase.offline:
      case HubConnectionPhase.appNotOpen:
        return s.knownPairing;
      default:
        return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = _settings;
    if (settings == null) {
      return MaterialApp(
        title: 'Drawing Aid',
        theme: PhoneTheme.light(),
        darkTheme: PhoneTheme.dark(),
        home: const Scaffold(body: Center(child: CircularProgressIndicator())),
      );
    }
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final v = settings.value;
        return MaterialApp(
          title: 'Drawing Aid',
          theme: PhoneTheme.light(),
          darkTheme: PhoneTheme.dark(),
          themeMode: v.themeMode,
          locale: v.englishOnly ? const Locale('en') : null,
          home: !v.guideSeen
              ? FirstRunGuide(onDone: settings.markGuideSeen)
              : _booting
              ? const Scaffold(body: Center(child: CircularProgressIndicator()))
              : ValueListenableBuilder<HubClientState>(
                  valueListenable: widget.client.state,
                  builder: (context, s, _) => _showConnected(s)
                      ? MainScreen(
                          controller: _controller,
                          settings: settings,
                          registry: _registry,
                          shareIntake: widget.shareIntake,
                        )
                      : ConnectScreen(
                          client: widget.client,
                          scanner: widget.scanner,
                        ),
                ),
        );
      },
    );
  }
}
