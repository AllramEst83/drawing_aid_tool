import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../lan/hub_client.dart';
import '../onboarding/first_run_guide.dart';
import '../phone_controller.dart';
import '../settings/phone_settings.dart';
import '../theme/phone_theme.dart';
import 'main_screen.dart' show ConnectionIcon;
import 'saved_tvs.dart';

/// Opens the phone settings as a tall sheet.
Future<void> showPhoneSettingsSheet(
  BuildContext context, {
  required PhoneAppController controller,
  required PhoneSettingsController settings,
  VoidCallback? pairAnotherTv,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (ctx) => SizedBox(
    height: MediaQuery.sizeOf(ctx).height * 0.9,
    child: PhoneSettingsSheet(
      controller: controller,
      settings: settings,
      pairAnotherTv: pairAnotherTv,
      onClose: () => Navigator.of(ctx).maybePop(),
    ),
  ),
);

const _segmentStyle = ButtonStyle(
  minimumSize: WidgetStatePropertyAll(Size(kTapTarget, kTapTarget)),
);

/// Settings that live on this phone (`settings.md` Phone).
class PhoneSettingsSheet extends StatefulWidget {
  const PhoneSettingsSheet({
    super.key,
    required this.controller,
    required this.settings,
    required this.onClose,
    this.pairAnotherTv,
  });

  final PhoneAppController controller;
  final PhoneSettingsController settings;
  final VoidCallback onClose;
  final VoidCallback? pairAnotherTv;

  @override
  State<PhoneSettingsSheet> createState() => _PhoneSettingsSheetState();
}

class _PhoneSettingsSheetState extends State<PhoneSettingsSheet> {
  late final TextEditingController _name = TextEditingController(
    text: widget.controller.me?.name ?? '',
  );
  String? _nameError;
  bool _savingName = false;

  PhoneSettingsController get _s => widget.settings;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _saveName() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _nameError = 'Enter a name');
      return;
    }
    if (name.length > kMaxNameLength || hasControlChars(name)) {
      setState(() => _nameError = 'Use up to $kMaxNameLength plain characters');
      return;
    }
    setState(() {
      _nameError = null;
      _savingName = true;
    });
    String? error;
    try {
      await widget.controller.rename(name);
    } catch (e) {
      error = "Couldn't rename this phone. Check the TV connection.";
    }
    if (!mounted) return;
    setState(() {
      _savingName = false;
      _nameError = error;
    });
    if (error == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('This phone is now "$name"')));
    }
  }

  void _replayGuide() {
    final nav = Navigator.of(context, rootNavigator: true);
    unawaited(
      nav.push(
        MaterialPageRoute<void>(
          builder: (ctx) => FirstRunGuide(
            onDone: () {
              _s.resetOnboarding();
              Navigator.of(ctx).pop();
            },
          ),
        ),
      ),
    );
  }

  void _tips() {
    unawaited(
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Tips'),
          content: const Text(
            'Pinch, drag and twist the preview to move the picture on the '
            'TV.\n\n'
            'Double-check the paper: the app never draws for you.\n\n'
            'Lock mode puts big buttons on the screen when the phone lies '
            'on your desk.\n\n'
            'Every tool has a Reset button, so it is safe to try.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _about() async {
    var version = '';
    try {
      final info = await PackageInfo.fromPlatform();
      version = '${info.version}+${info.buildNumber}';
    } catch (_) {}
    if (!mounted) return;
    showAboutDialog(
      context: context,
      applicationName: 'Drawing Aid',
      applicationVersion: version.isEmpty ? null : version,
      children: const [
        Text('A reference display for drawing: the TV shows, you draw.'),
      ],
    );
  }

  Widget _section(String title) => Padding(
    padding: const EdgeInsets.only(top: Gap.l, bottom: Gap.xs),
    child: Text(title.toUpperCase(), style: DarkroomText.overline),
  );

  /// The connected TV is the thing people look for, so it leads.
  Widget _tvCard() {
    final st = widget.controller.client.state.value;
    final online = st.phase == HubConnectionPhase.connected;
    return Container(
      key: const ValueKey('settings-tv-card'),
      margin: const EdgeInsets.only(top: Gap.s),
      padding: const EdgeInsets.all(Gap.m),
      decoration: BoxDecoration(
        color: Neutral.i150,
        borderRadius: BorderRadius.circular(Radii.l),
      ),
      child: Row(
        children: [
          ConnectionIcon(phase: st.phase),
          const SizedBox(width: Gap.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  st.hubName ?? 'No TV connected',
                  style: DarkroomText.heading,
                ),
                Text(
                  online ? 'Connected' : 'Not connected',
                  style: DarkroomText.caption,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _labelled(String label, Widget child) => Padding(
    padding: const EdgeInsets.symmetric(vertical: Gap.xs),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label),
        const SizedBox(height: Gap.xs),
        child,
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _s,
    builder: (context, _) {
      final v = _s.value;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Gap.l),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Settings',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                TextButton.icon(
                  key: const ValueKey('settings-close'),
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close),
                  label: const Text('Close'),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: Gap.l),
              children: [
                _tvCard(),
                _section('Feel'),
                _labelled(
                  'Interface dimming ${v.interfaceDimming}%',
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Slider(
                        key: const ValueKey('setting-dimming'),
                        value: v.interfaceDimming.toDouble(),
                        min: 0,
                        max: kMaxInterfaceDimming.toDouble(),
                        divisions: kMaxInterfaceDimming ~/ 5,
                        label: '${v.interfaceDimming}%',
                        semanticFormatterCallback: (x) =>
                            'Interface dimming ${x.round()} percent',
                        onChanged: (x) => _s.update(
                          (s) => s.copyWith(interfaceDimming: x.round()),
                        ),
                      ),
                      Text(
                        'Lowers the brightness of everything except the '
                        'picture, for drawing in a dark room.',
                        style: DarkroomText.caption,
                      ),
                    ],
                  ),
                ),
                SwitchListTile(
                  key: const ValueKey('setting-left-handed'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Left-handed layout'),
                  subtitle: const Text('Mirrors the top bar and quick actions'),
                  value: v.leftHanded,
                  onChanged: (on) =>
                      _s.update((x) => x.copyWith(leftHanded: on)),
                ),
                _labelled(
                  'Language',
                  SegmentedButton<bool>(
                    key: const ValueKey('setting-language'),
                    style: _segmentStyle,
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: false, label: Text('System')),
                      ButtonSegment(value: true, label: Text('English')),
                    ],
                    selected: {v.englishOnly},
                    onSelectionChanged: (s) =>
                        _s.update((x) => x.copyWith(englishOnly: s.first)),
                  ),
                ),
                SwitchListTile(
                  key: const ValueKey('setting-haptics'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Haptic feedback'),
                  subtitle: const Text('A tick when the picture snaps'),
                  value: v.haptics,
                  onChanged: (on) => _s.update((x) => x.copyWith(haptics: on)),
                ),
                SwitchListTile(
                  key: const ValueKey('setting-keep-awake'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Keep screen on while connected'),
                  value: v.keepScreenOn,
                  onChanged: (on) =>
                      _s.update((x) => x.copyWith(keepScreenOn: on)),
                ),
                _labelled(
                  'Preview quality',
                  SegmentedButton<PreviewQuality>(
                    key: const ValueKey('setting-quality'),
                    style: _segmentStyle,
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: PreviewQuality.high,
                        label: Text('High'),
                      ),
                      ButtonSegment(
                        value: PreviewQuality.dataSaver,
                        label: Text('Data saver'),
                      ),
                    ],
                    selected: {v.previewQuality},
                    onSelectionChanged: (s) =>
                        _s.update((x) => x.copyWith(previewQuality: s.first)),
                  ),
                ),
                _section('Drawing defaults'),
                _labelled(
                  'Units',
                  SegmentedButton<LengthUnits>(
                    key: const ValueKey('setting-units'),
                    style: _segmentStyle,
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: LengthUnits.cm, label: Text('cm')),
                      ButtonSegment(value: LengthUnits.inch, label: Text('in')),
                    ],
                    selected: {v.units},
                    onSelectionChanged: (s) =>
                        _s.update((x) => x.copyWith(units: s.first)),
                  ),
                ),
                _labelled(
                  'Default paper size',
                  Semantics(
                    label: 'Default paper size',
                    child: DropdownButton<PaperSize>(
                      key: const ValueKey('setting-paper'),
                      value: v.paperSize,
                      itemHeight: kTapTarget,
                      items: [
                        for (final p in PaperSize.values)
                          DropdownMenuItem(value: p, child: Text(p.label)),
                      ],
                      onChanged: (p) {
                        if (p != null) {
                          _s.update((x) => x.copyWith(paperSize: p));
                        }
                      },
                    ),
                  ),
                ),
                _labelled(
                  'Paper orientation',
                  SegmentedButton<bool>(
                    key: const ValueKey('setting-orientation'),
                    style: _segmentStyle,
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: false,
                        icon: Icon(Icons.crop_portrait),
                        label: Text('Portrait'),
                      ),
                      ButtonSegment(
                        value: true,
                        icon: Icon(Icons.crop_landscape),
                        label: Text('Landscape'),
                      ),
                    ],
                    selected: {v.paperLandscape},
                    onSelectionChanged: (s) =>
                        _s.update((x) => x.copyWith(paperLandscape: s.first)),
                  ),
                ),
                _section('Upload'),
                const ListTile(
                  key: ValueKey('setting-upload-info'),
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.info_outline),
                  title: Text(
                    'Images are sent at up to 4096 px, compressed at most once',
                  ),
                  subtitle: Text(
                    'Location and camera details are always removed.',
                  ),
                ),
                _section('TVs'),
                SavedTvs(
                  client: widget.controller.client,
                  onClose: widget.onClose,
                  pairAnotherTv: widget.pairAnotherTv,
                ),
                _section('This phone'),
                TextField(
                  key: const ValueKey('phone-name-field'),
                  controller: _name,
                  textInputAction: TextInputAction.done,
                  inputFormatters: [
                    LengthLimitingTextInputFormatter(kMaxNameLength),
                  ],
                  onSubmitted: (_) => _saveName(),
                  decoration: InputDecoration(
                    labelText: 'Name shown on the TV',
                    errorText: _nameError,
                  ),
                ),
                const SizedBox(height: Gap.s),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.icon(
                    key: const ValueKey('phone-name-save'),
                    onPressed: _savingName ? null : _saveName,
                    icon: const Icon(Icons.save),
                    label: const Text('Save name'),
                  ),
                ),
                _section('Help'),
                ListTile(
                  key: const ValueKey('help-replay'),
                  minTileHeight: kTapTarget,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.replay),
                  title: const Text('Replay the first-run guide'),
                  onTap: _replayGuide,
                ),
                ListTile(
                  key: const ValueKey('help-tips'),
                  minTileHeight: kTapTarget,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.lightbulb_outline),
                  title: const Text('Tips'),
                  onTap: _tips,
                ),
                ListTile(
                  key: const ValueKey('help-about'),
                  minTileHeight: kTapTarget,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.info_outline),
                  title: const Text('About'),
                  onTap: _about,
                ),
                const SizedBox(height: Gap.xl),
              ],
            ),
          ),
        ],
      );
    },
  );
}
