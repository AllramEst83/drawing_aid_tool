import 'dart:async';

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';

import '../phone_controller.dart';
import '../picker/picker_panel.dart';
import '../settings/phone_settings.dart';
import '../theme/phone_theme.dart';
import 'tool_panel_registry.dart';

/// The Values tab: filters that help judge values and shapes. Reset switches
/// every filter off.
ToolPanel valuesPanel() => ToolPanel(
  tab: ToolTab.valuesTab,
  title: 'Values',
  builder: (context, tools) => ValuesPanel(tools: tools, pinCompare: true),
  footer: (context, tools) => CompareButton(
    controller: tools.controller,
    enabled: tools.online && tools.controller.scene.imageId != null,
  ),
  onReset: (tools) async {
    if (tools.controller.scene.filters.isOff) return;
    if (!await tools.controller.resetFilters()) {
      throw StateError('filters reset failed');
    }
  },
);

/// A preset that ships with the app.
class BuiltinPreset {
  const BuiltinPreset(this.id, this.label, this.filters);

  final String id;
  final String label;
  final Filters filters;
}

const kBuiltinPresets = <BuiltinPreset>[
  BuiltinPreset('original', 'Original', Filters.off),
  BuiltinPreset('greyscale', 'Greyscale', Filters(greyscale: true)),
  BuiltinPreset('notan', 'Values (notan 3)', Filters(posterize: 3)),
  BuiltinPreset('squint', 'Squint', Filters(blur: 10)),
];

/// The request that makes the filters equal [f]: every key, thresholds
/// included, but not `split` (that is a way of viewing, not a look).
Map<String, dynamic> presetRequest(Filters f) {
  final json = f.toJson()..remove('split');
  return {...json, 'thresholds': f.thresholds};
}

class ValuesPanel extends StatelessWidget {
  const ValuesPanel({super.key, required this.tools, this.pinCompare = false});

  final ToolPanelContext tools;

  /// The sheet pins Hold to compare at its foot, so the body leaves it out.
  final bool pinCompare;

  @override
  Widget build(BuildContext context) {
    final settings = tools.settings;
    if (settings == null) return _body(context, const []);
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => _body(context, settings.value.filterPresets),
    );
  }

  Widget _body(BuildContext context, List<FilterPreset> saved) {
    final c = tools.controller;
    final f = c.scene.filters;
    final on = tools.online;
    final theme = Theme.of(context);
    final t = f.effectiveThresholds;

    bool isPreset(Filters p) => p.copyWith(split: f.split) == f;

    Widget slider({
      required String id,
      required String label,
      required String value,
      required double current,
      required double min,
      required double max,
      required String key,
      required String explanation,
      int? divisions,
      double? neutral,
    }) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(label, style: theme.textTheme.titleSmall)),
              Text(value, key: ValueKey('values-$id-value')),
            ],
          ),
          Slider(
            key: ValueKey('values-$id'),
            value: current.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            semanticFormatterCallback: (_) => '$label $value',
            onChanged: on
                ? (v) => c.filtersLive({
                    // A detent: close to neutral snaps to it.
                    key:
                        neutral != null &&
                            (v - neutral).abs() <= Filters.neutralTolerance
                        ? neutral
                        : v,
                  })
                : null,
            onChangeEnd: on ? (_) => c.filtersEnd() : null,
          ),
          if (explanation.isNotEmpty)
            Text(explanation, style: theme.textTheme.bodySmall),
          const SizedBox(height: Gap.s),
        ],
      );
    }

    String two(double v) => v.toStringAsFixed(2);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Pick colour', style: theme.textTheme.titleMedium),
        const SizedBox(height: Gap.xs),
        ListenableBuilder(
          listenable: c.picker,
          builder: (context, _) {
            final ready = c.picker.ready;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FilledButton.icon(
                  key: const ValueKey('values-pick-colour'),
                  onPressed: ready
                      ? () {
                          if (c.picker.enter()) tools.close();
                        }
                      : null,
                  icon: const Icon(Icons.colorize),
                  label: const Text('Pick colour'),
                ),
                if (!ready)
                  Padding(
                    padding: const EdgeInsets.only(top: Gap.xs),
                    child: Text(
                      c.picker.decodeFailed
                          ? 'Could not read this image'
                          : 'Waiting for the image',
                      key: const ValueKey('values-pick-wait'),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: Gap.s),
        PickerReadout(controller: c, online: on),
        const SizedBox(height: Gap.m),
        Text('Palette', style: theme.textTheme.titleMedium),
        const SizedBox(height: Gap.xs),
        PaletteList(controller: c),
        const Divider(),
        Text('Presets', style: theme.textTheme.titleMedium),
        const SizedBox(height: Gap.xs),
        Wrap(
          spacing: Gap.s,
          runSpacing: Gap.xs,
          children: [
            for (final p in kBuiltinPresets)
              ChoiceChip(
                key: ValueKey('values-preset-${p.id}'),
                label: Text(p.label),
                selected: isPreset(p.filters),
                onSelected: on
                    ? (_) => c.setFilters(presetRequest(p.filters))
                    : null,
              ),
            for (final p in saved)
              InputChip(
                key: ValueKey('values-saved-${p.name}'),
                label: Text(p.name),
                selected: isPreset(p.filters),
                onPressed: on
                    ? () => c.setFilters(presetRequest(p.filters))
                    : null,
                deleteIcon: const Icon(Icons.close, size: 18),
                deleteButtonTooltipMessage: 'Delete preset ${p.name}',
                onDeleted: () => _confirmDelete(context, p),
              ),
          ],
        ),
        const SizedBox(height: Gap.m),
        if (!pinCompare) ...[
          CompareButton(controller: c, enabled: on),
          const SizedBox(height: Gap.xs),
        ],
        SwitchListTile(
          key: const ValueKey('values-split'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Side by side'),
          subtitle: const Text('Original on the left, filtered on the right'),
          value: f.split,
          onChanged: on ? (v) => c.setFilters({'split': v}) : null,
        ),
        const Divider(),
        SwitchListTile(
          key: const ValueKey('values-greyscale'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Greyscale'),
          subtitle: const Text(
            'Takes the colour away so you see light and dark',
          ),
          value: f.greyscale,
          onChanged: on ? (v) => c.setFilters({'greyscale': v}) : null,
        ),
        const SizedBox(height: Gap.xs),
        Text('Notan', style: theme.textTheme.titleSmall),
        Wrap(
          spacing: Gap.s,
          children: [
            for (final n in const [0, 2, 3, 4, 5])
              ChoiceChip(
                key: ValueKey('values-notan-${n == 0 ? 'off' : n}'),
                label: Text(n == 0 ? 'Off' : '$n'),
                selected: f.posterize == n,
                onSelected: on ? (_) => c.setFilters({'posterize': n}) : null,
              ),
          ],
        ),
        const Padding(
          padding: EdgeInsets.only(top: Gap.xs, bottom: Gap.s),
          child: Text('Notan: shows only light and dark shapes'),
        ),
        const _ProgramsNote(),
        if (f.posterize >= Filters.minBands)
          for (var i = 0; i < t.length; i++) _thresholdTile(c, f, i, on),
        slider(
          id: 'blur',
          label: 'Squint',
          value: '${f.blur.toStringAsFixed(1)} px',
          current: f.blur,
          min: 0,
          max: Filters.maxBlur,
          divisions: 40,
          key: 'blur',
          explanation: 'Squint: blurs detail so you judge big shapes',
        ),
        slider(
          id: 'brightness',
          label: 'Brightness',
          value: two(f.brightness),
          current: f.brightness,
          min: -1,
          max: 1,
          key: 'brightness',
          neutral: 0,
          explanation: 'Lighter or darker overall',
        ),
        slider(
          id: 'contrast',
          label: 'Contrast',
          value: two(f.contrast),
          current: f.contrast,
          min: 0.5,
          max: 2,
          key: 'contrast',
          neutral: 1,
          explanation: 'Pushes lights lighter and darks darker',
        ),
        slider(
          id: 'saturation',
          label: 'Saturation',
          value: two(f.saturation),
          current: f.saturation,
          min: 0,
          max: 2,
          key: 'saturation',
          neutral: 1,
          explanation: 'How strong the colours are',
        ),
        slider(
          id: 'edge',
          label: 'Outline',
          value: two(f.edge),
          current: f.edge,
          min: 0,
          max: 1,
          key: 'edge',
          explanation: 'Outline: draws the edges of shapes',
        ),
        SwitchListTile(
          key: const ValueKey('values-invert'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Invert'),
          subtitle: const Text('Flips light and dark to check your values'),
          value: f.invert,
          onChanged: on ? (v) => c.setFilters({'invert': v}) : null,
        ),
        const Divider(),
        const Divider(),
        OutlinedButton.icon(
          key: const ValueKey('values-save-preset'),
          onPressed: tools.settings == null || f.copyWith(split: false).isOff
              ? null
              : () => _savePreset(context, tools.settings!, f),
          icon: const Icon(Icons.bookmark_add_outlined),
          label: const Text('Save as preset'),
        ),
      ],
    );
  }

  Future<void> _savePreset(
    BuildContext context,
    PhoneSettingsController settings,
    Filters filters,
  ) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _PresetNameDialog(settings: settings),
    );
    if (name == null) return;
    settings.savePreset(name, filters);
  }

  Future<void> _confirmDelete(BuildContext context, FilterPreset p) async {
    final settings = tools.settings;
    if (settings == null) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete preset "${p.name}"?'),
        actions: [
          TextButton(
            key: const ValueKey('values-delete-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const ValueKey('values-delete-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (yes == true) settings.deletePreset(p.name);
  }
}

/// A threshold slider: it stays between its neighbours and sends all edges
/// together.
Widget _thresholdTile(PhoneAppController c, Filters f, int i, bool on) {
  final t = f.effectiveThresholds;
  final lo = i == 0 ? 0.0 : t[i - 1];
  final hi = i == t.length - 1 ? 1.0 : t[i + 1];
  return _ThresholdTile(
    key: ValueKey('values-threshold-tile-$i'),
    index: i,
    value: t[i],
    enabled: on,
    onChanged: (v) {
      final next = [...t];
      next[i] = v.clamp(lo, hi);
      c.filtersLive({'thresholds': next});
    },
    onEnd: c.filtersEnd,
  );
}

class _ThresholdTile extends StatelessWidget {
  const _ThresholdTile({
    super.key,
    required this.index,
    required this.value,
    required this.enabled,
    required this.onChanged,
    required this.onEnd,
  });

  final int index;
  final double value;
  final bool enabled;
  final ValueChanged<double> onChanged;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final label = 'Where band ${index + 1} ends';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(label, style: Theme.of(context).textTheme.titleSmall),
            ),
            Text(
              value.toStringAsFixed(2),
              key: ValueKey('values-threshold-$index-value'),
            ),
          ],
        ),
        Slider(
          key: ValueKey('values-threshold-$index'),
          value: value.clamp(0.0, 1.0),
          onChanged: enabled ? onChanged : null,
          onChangeEnd: enabled ? (_) => onEnd() : null,
          semanticFormatterCallback: (_) =>
              '$label ${value.toStringAsFixed(2)}',
        ),
      ],
    );
  }
}

/// Press and hold: the phone and the TV show the original; let go and the
/// filters come back.
class CompareButton extends StatefulWidget {
  const CompareButton({
    super.key,
    required this.controller,
    required this.enabled,
  });

  final PhoneAppController controller;
  final bool enabled;

  @override
  State<CompareButton> createState() => _CompareButtonState();
}

class _CompareButtonState extends State<CompareButton> {
  bool _down = false;

  void _set(bool on) {
    if (_down == on) return;
    setState(() => _down = on);
    widget.controller.holdPeek(on);
  }

  @override
  void didUpdateWidget(CompareButton old) {
    super.didUpdateWidget(old);
    if (!widget.enabled && _down) _set(false);
  }

  @override
  void dispose() {
    if (_down) widget.controller.holdPeek(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      enabled: widget.enabled,
      label: 'Hold to compare with the original',
      excludeSemantics: true,
      child: Listener(
        key: const ValueKey('values-compare'),
        behavior: HitTestBehavior.opaque,
        onPointerDown: widget.enabled ? (_) => _set(true) : null,
        onPointerUp: (_) => _set(false),
        onPointerCancel: (_) => _set(false),
        child: Container(
          height: 64,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: !widget.enabled
                ? scheme.surfaceContainerHighest
                : _down
                ? scheme.primary
                : scheme.primaryContainer,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.compare,
                color: _down ? scheme.onPrimary : scheme.onPrimaryContainer,
              ),
              const SizedBox(width: Gap.s),
              Flexible(
                child: Text(
                  _down ? 'Showing the original' : 'Hold to compare',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: _down ? scheme.onPrimary : scheme.onPrimaryContainer,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PresetNameDialog extends StatefulWidget {
  const _PresetNameDialog({required this.settings});

  final PhoneSettingsController settings;

  @override
  State<_PresetNameDialog> createState() => _PresetNameDialogState();
}

class _PresetNameDialogState extends State<_PresetNameDialog> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String? get _problem {
    final name = _name.text.trim();
    if (name.isEmpty) return null;
    final list = widget.settings.value.filterPresets;
    final reserved = presetNameProblem(name);
    if (reserved != null) return reserved;
    final replaces = list.any(
      (p) => p.name.toLowerCase() == name.toLowerCase(),
    );
    if (!replaces && list.length >= kMaxFilterPresets) {
      return 'You can keep up to $kMaxFilterPresets presets. Delete one first.';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final name = _name.text.trim();
    final problem = _problem;
    return AlertDialog(
      title: const Text('Save as preset'),
      content: TextField(
        key: const ValueKey('values-preset-name'),
        controller: _name,
        autofocus: true,
        maxLength: kMaxPresetName,
        decoration: InputDecoration(
          labelText: 'Name',
          errorText: problem,
          helperText: 'Saving a name that exists replaces it',
        ),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) {
          if (name.isNotEmpty && problem == null) {
            Navigator.of(context).pop(name);
          }
        },
      ),
      actions: [
        TextButton(
          key: const ValueKey('values-preset-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          key: const ValueKey('values-preset-save'),
          onPressed: name.isEmpty || problem != null
              ? null
              : () => Navigator.of(context).pop(name),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// A small note when the shader filters (Notan, Outline) cannot run here.
class _ProgramsNote extends StatefulWidget {
  const _ProgramsNote();

  @override
  State<_ProgramsNote> createState() => _ProgramsNoteState();
}

class _ProgramsNoteState extends State<_ProgramsNote> {
  bool _missing = false;

  @override
  void initState() {
    super.initState();
    unawaited(
      FilterPrograms.load().then((p) {
        if (mounted && p == null) setState(() => _missing = true);
      }),
    );
  }

  @override
  Widget build(BuildContext context) => _missing
      ? Padding(
          padding: const EdgeInsets.only(bottom: Gap.s),
          child: Text(
            'Notan and Outline are not available on this device',
            key: const ValueKey('values-no-shaders'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        )
      : const SizedBox.shrink();
}
