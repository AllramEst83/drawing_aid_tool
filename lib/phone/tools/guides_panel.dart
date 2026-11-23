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

  /// One tile: an icon, a name and its one-line explanation.
  Widget addTile(GuideTile tile, bool on) => Material(
    color: Neutral.i200,
    borderRadius: BorderRadius.circular(Radii.m),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      key: ValueKey('guide-add-${tile.kind}'),
      onTap: on ? () => _add(tile) : null,
      child: Padding(
        padding: const EdgeInsets.all(Gap.s),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(tile.icon, color: on ? null : Neutral.i500),
            const SizedBox(height: Gap.xs),
            Text(
              tile.label,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DarkroomText.label.copyWith(
                color: on ? Neutral.i900 : Neutral.i500,
              ),
            ),
            Text(
              tile.explanation,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: DarkroomText.caption.copyWith(
                color: on ? Neutral.i600 : Neutral.i500,
              ),
            ),
          ],
        ),
      ),
    ),
  );

  /// Two columns of tiles; each grows with the text size instead of
  /// clipping its explanation.
  Widget tiles(List<GuideTile> list, bool on) => LayoutBuilder(
    builder: (context, box) {
      final w = (box.maxWidth - Gap.s) / 2;
      return Wrap(
        spacing: Gap.s,
        runSpacing: Gap.s,
        children: [
          for (final t in list)
            SizedBox(
              width: w,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 84),
                child: addTile(t, on),
              ),
            ),
        ],
      );
    },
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
          Text(
            'Your guides · ${overlays.length} of $kMaxGuides',
            key: const ValueKey('guides-count'),
            style: theme.textTheme.titleMedium,
          ),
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
        tiles(kGuideTiles, on),
        const Divider(),
        Text('Measure', style: theme.textTheme.titleMedium),
        tiles(kMeasureTiles, on),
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
