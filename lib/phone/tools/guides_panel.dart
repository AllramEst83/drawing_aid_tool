import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';

import '../phone_controller.dart';
import '../settings/phone_settings.dart';
import '../theme/phone_theme.dart';
import 'guide_editors.dart';
import 'tool_panel_registry.dart';

/// The Guides tab: add guides over the picture, edit and remove them, hide
/// them all. Reset removes every guide.
ToolPanel guidesPanel() => ToolPanel(
  tab: ToolTab.guides,
  title: 'Guides',
  builder: (context, tools) => GuidesPanel(tools: tools),
  onReset: (tools) async {
    if (tools.controller.scene.overlays.isEmpty) return;
    if (!await tools.controller.clearGuides()) {
      throw StateError('guides reset failed');
    }
  },
);

class GuidesPanel extends StatefulWidget {
  const GuidesPanel({super.key, required this.tools});

  final ToolPanelContext tools;

  @override
  State<GuidesPanel> createState() => _GuidesPanelState();
}

class _GuidesPanelState extends State<GuidesPanel> {
  String? _selected;

  PhoneAppController get _c => widget.tools.controller;

  Map<String, String> get _defaultPaper {
    final s = widget.tools.settings?.value;
    return {
      'size': (s?.paperSize ?? PaperSize.a4).label,
      'orientation': (s?.paperLandscape ?? false) ? 'landscape' : 'portrait',
    };
  }

  Future<void> _add(GuideTile tile) async {
    final params = <String, dynamic>{
      for (final e in tile.params.entries)
        e.key: e.value is List ? <Object?>[] : e.value,
    };
    final id = await _c.addGuide(tile.kind, params: params);
    if (!mounted) return;
    if (id == null) return;
    setState(() => _selected = id);
    if (tile.kind == 'pins') {
      // Pins start empty: the next taps on the preview place them.
      _c.startEditingGuide(id, place: true);
      widget.tools.close();
    }
  }

  Widget addTile(GuideTile tile, bool on) => ListTile(
    key: ValueKey('guide-add-${tile.kind}'),
    contentPadding: EdgeInsets.zero,
    enabled: on,
    leading: Icon(tile.icon),
    title: Text(tile.label),
    subtitle: Text(tile.explanation),
    onTap: on ? () => _add(tile) : null,
  );

  @override
  Widget build(BuildContext context) {
    final tools = widget.tools;
    final c = tools.controller;
    final atLimit = c.scene.overlays.length >= kMaxGuides;
    final on = tools.online && c.scene.imageId != null && !atLimit;
    final theme = Theme.of(context);
    final overlays = [
      for (final o in c.scene.overlays)
        if (kGuideKinds.contains(o.kind)) o,
    ];
    if (_selected != null && !overlays.any((o) => o.id == _selected)) {
      _selected = null;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          key: const ValueKey('guides-hidden'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Hide all guides'),
          subtitle: const Text(
            'They stay saved and come back when you switch this off',
          ),
          value: c.scene.guidesHidden,
          onChanged: tools.online ? (v) => c.setGuidesHidden(v) : null,
        ),
        if (overlays.isNotEmpty) ...[
          Text('Your guides', style: theme.textTheme.titleMedium),
          for (final o in overlays) ...[
            ListTile(
              key: ValueKey('guide-item-${o.id}'),
              contentPadding: EdgeInsets.zero,
              selected: o.id == _selected,
              leading: Icon(_iconFor(o.kind)),
              title: Text(guideLabel(o, frame: c.frameSize)),
              onTap: () =>
                  setState(() => _selected = _selected == o.id ? null : o.id),
              trailing: IconButton(
                key: ValueKey('guide-remove-${o.id}'),
                tooltip: 'Remove ${guideLabel(o, frame: c.frameSize)}',
                icon: const Icon(Icons.close),
                onPressed: tools.online ? () => c.removeGuide(o.id) : null,
              ),
            ),
            if (o.id == _selected)
              GuideEditor(
                key: ValueKey('guide-editor-${o.id}'),
                controller: c,
                guideId: o.id,
                online: tools.online,
                units: tools.settings?.value.units ?? LengthUnits.cm,
                defaultPaper: _defaultPaper,
                closeSheet: tools.close,
              ),
          ],
          const Divider(),
        ],
        Text('Add guide', style: theme.textTheme.titleMedium),
        if (c.scene.imageId == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: Gap.s),
            child: Text('Show an image on the TV first.'),
          ),
        if (atLimit)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: Gap.s),
            child: Text(
              'Guide limit reached (12)',
              key: ValueKey('guides-limit'),
            ),
          ),
        for (final tile in kGuideTiles) addTile(tile, on),
        const Divider(),
        Text('Measure', style: theme.textTheme.titleMedium),
        for (final tile in kMeasureTiles) addTile(tile, on),
      ],
    );
  }

  static IconData _iconFor(String kind) {
    for (final t in [...kGuideTiles, ...kMeasureTiles]) {
      if (t.kind == kind) return t.icon;
    }
    return Icons.grid_on;
  }
}
