import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';

import '../phone_controller.dart';
import '../settings/phone_settings.dart';
import '../theme/phone_theme.dart';

/// Colour presets of a guide.
const Map<String, String> kGuideColors = {
  'White': '#FFFFFF',
  'Black': '#000000',
  'Red': '#FF0000',
  'Yellow': '#FFFF00',
  'Cyan': '#00FFFF',
  'Blue': '#0000FF',
};

/// One "Add guide" tile: icon, label and a one-line explanation.
class GuideTile {
  const GuideTile({
    required this.kind,
    required this.icon,
    required this.label,
    required this.explanation,
    this.params = const {},
  });

  final String kind;
  final IconData icon;
  final String label;
  final String explanation;

  /// Parameters a new guide starts with.
  final Map<String, dynamic> params;
}

const List<GuideTile> kGuideTiles = [
  GuideTile(
    kind: 'grid',
    icon: Icons.grid_on,
    label: 'Grid',
    explanation: 'Squares over the picture, to copy it cell by cell',
    params: {'cols': 4, 'rows': 4},
  ),
  GuideTile(
    kind: 'thirds',
    icon: Icons.grid_3x3,
    label: 'Rule of thirds',
    explanation: 'Splits the picture into nine equal parts',
  ),
  GuideTile(
    kind: 'golden_grid',
    icon: Icons.table_chart_outlined,
    label: 'Golden grid',
    explanation: 'Lines at 38 % and 62 %, a more natural split than thirds',
  ),
  GuideTile(
    kind: 'golden_spiral',
    icon: Icons.settings_backup_restore,
    label: 'Golden spiral',
    explanation: 'A spiral that leads the eye to a focal point',
    params: {'corner': 'tl', 'rot': 0},
  ),
  GuideTile(
    kind: 'diagonals',
    icon: Icons.close,
    label: 'Diagonals',
    explanation: 'Corner to corner lines that show the main directions',
    params: {'mode': 'both'},
  ),
  GuideTile(
    kind: 'centre',
    icon: Icons.add,
    label: 'Centre lines',
    explanation: 'A cross through the middle of the picture',
    params: {'style': 'cross'},
  ),
  GuideTile(
    kind: 'custom_lines',
    icon: Icons.show_chart,
    label: 'Custom lines',
    explanation: 'Your own lines; drag the ends on the preview',
    params: {'lines': <Map<String, dynamic>>[]},
  ),
];

/// The "Measure" add tiles.
const List<GuideTile> kMeasureTiles = [
  GuideTile(
    kind: 'angle',
    icon: Icons.square_foot,
    label: 'Angle',
    explanation: 'Measures the angle between two edges',
  ),
  GuideTile(
    kind: 'plumb',
    icon: Icons.vertical_align_center,
    label: 'Plumb line',
    explanation: 'A true vertical or level line, to see what lines up',
  ),
  GuideTile(
    kind: 'ruler',
    icon: Icons.straighten,
    label: 'Proportion ruler',
    explanation: 'Compares lengths against one unit, like pencil measuring',
  ),
  GuideTile(
    kind: 'pins',
    icon: Icons.place_outlined,
    label: 'Landmark pins',
    explanation: 'Numbered markers on key points to find again on paper',
  ),
];

/// Short name of a guide for chips and the active list ("Grid 4 x 4").
/// [frame] is the cropped image size in pixels, for the angle's reading.
String guideLabel(OverlaySpec o, {Size? frame}) {
  final p = o.params;
  switch (o.kind) {
    case 'angle':
      return 'Angle ${frame == null ? '-' : OverlayGeometry.angleLabel(p, frame)}';
    case 'plumb':
      return OverlayGeometry.plumbLabel(p);
    case 'ruler':
      return 'Ruler';
    case 'pins':
      final n = OverlayGeometry.pins(p, const Size(1, 1)).length;
      return n == 0 ? 'Pins' : 'Pins $n';
    case 'grid':
      return 'Grid ${p['cols'] ?? 3} x ${p['rows'] ?? 3}';
    case 'thirds':
      return 'Thirds';
    case 'golden_grid':
      return 'Golden grid';
    case 'golden_spiral':
      return 'Spiral';
    case 'diagonals':
      return 'Diagonals';
    case 'centre':
      return 'Centre';
    case 'custom_lines':
      return 'Lines';
  }
  return o.kind;
}

/// What a guide is called while its points are edited ("Editing angle").
String editingLabel(OverlaySpec? o) {
  switch (o?.kind) {
    case 'angle':
      return 'Editing angle';
    case 'plumb':
      return 'Editing plumb line';
    case 'ruler':
      return 'Editing ruler';
    case 'pins':
      return 'Editing pins';
  }
  return 'Editing lines';
}

/// "A3 landscape, 4 x 4 cells of 10.5 x 7.4 cm" for a paper-mode grid, or
/// null when the grid has no paper.
String? paperReadout(Map<String, dynamic> params, LengthUnits units) {
  final cells = OverlayGeometry.paperCells(params);
  final paper = params['paper'];
  if (cells == null || paper is! Map) return null;
  String f(double mm) => units == LengthUnits.cm
      ? (mm / 10).toStringAsFixed(1)
      : (mm / 25.4).toStringAsFixed(1);
  final unit = units == LengthUnits.cm ? 'cm' : 'in';
  return '${paper['size']} ${paper['orientation']}, '
      '${params['cols'] ?? 3} x ${params['rows'] ?? 3} cells of '
      '${f(cells.widthMm)} x ${f(cells.heightMm)} $unit';
}

/// The editor of one guide: colour, opacity, width, halo and the options of
/// its kind. Sliders send `overlay.live` while dragging and `overlay.update`
/// on release.
class GuideEditor extends StatelessWidget {
  const GuideEditor({
    super.key,
    required this.controller,
    required this.guideId,
    required this.online,
    required this.units,
    required this.defaultPaper,
    this.closeSheet,
  });

  final PhoneAppController controller;
  final String guideId;
  final bool online;
  final LengthUnits units;

  /// Paper size and orientation from the phone's settings.
  final Map<String, String> defaultPaper;

  /// Closes the tool sheet (custom lines are dragged on the preview).
  final VoidCallback? closeSheet;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<List<OverlaySpec>>(
        valueListenable: controller.liveOverlays,
        builder: (context, list, _) {
          OverlaySpec? spec;
          for (final o in list) {
            if (o.id == guideId) spec = o;
          }
          if (spec == null) return const SizedBox.shrink();
          return _build(context, spec);
        },
      );

  void _set(Map<String, dynamic> params) {
    if (!online) return;
    controller.updateGuide(guideId, params);
  }

  Widget _build(BuildContext context, OverlaySpec o) {
    final p = o.params;
    final theme = Theme.of(context);
    final current = (p['color'] as String? ?? '#FFFFFF').toUpperCase();

    Widget swatches() => Wrap(
      spacing: Gap.s,
      children: [
        for (final e in kGuideColors.entries)
          Semantics(
            button: true,
            selected: current == e.value,
            label: 'Colour ${e.key}',
            excludeSemantics: true,
            child: InkWell(
              key: ValueKey('guide-color-${e.key.toLowerCase()}'),
              onTap: online ? () => _set({'color': e.value}) : null,
              child: SizedBox(
                width: kTapTarget,
                height: kTapTarget,
                child: Center(
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(
                        0xFF000000 | int.parse(e.value.substring(1), radix: 16),
                      ),
                      border: Border.all(
                        width: current == e.value ? 4 : 1,
                        color: current == e.value
                            ? theme.colorScheme.primary
                            : theme.colorScheme.outline,
                      ),
                    ),
                    child: current == e.value
                        ? Icon(
                            Icons.check,
                            size: 16,
                            color:
                                Color(
                                      0xFF000000 |
                                          int.parse(
                                            e.value.substring(1),
                                            radix: 16,
                                          ),
                                    ).computeLuminance() >
                                    0.5
                                ? Colors.black
                                : Colors.white,
                          )
                        : null,
                  ),
                ),
              ),
            ),
          ),
      ],
    );

    Widget slider(
      String key,
      String label,
      String param,
      double value,
      double min,
      double max,
      String Function(double) show,
    ) => Row(
      children: [
        SizedBox(width: 72, child: Text(label)),
        Expanded(
          child: Slider(
            key: ValueKey(key),
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: online
                ? (v) => controller.liveGuide(guideId, {param: v})
                : null,
            onChangeEnd: online ? (v) => _set({param: v}) : null,
          ),
        ),
        SizedBox(width: 44, child: Text(show(value))),
      ],
    );

    Widget chips(
      String key,
      String param,
      Map<String, String> options,
      String selected,
    ) => Wrap(
      spacing: Gap.s,
      children: [
        for (final e in options.entries)
          ChoiceChip(
            key: ValueKey('$key-${e.key}'),
            label: Text(e.value),
            selected: selected == e.key,
            onSelected: online ? (_) => _set({param: e.key}) : null,
          ),
      ],
    );

    Widget stepper(String key, String label, String param, int value) => Row(
      children: [
        SizedBox(width: 72, child: Text(label)),
        IconButton(
          key: ValueKey('$key-minus'),
          tooltip: 'Fewer $label',
          onPressed: online && value > 1
              ? () => _set({param: value - 1})
              : null,
          icon: const Icon(Icons.remove_circle_outline),
        ),
        SizedBox(
          width: 32,
          child: Text(
            '$value',
            key: ValueKey('$key-value'),
            textAlign: TextAlign.center,
          ),
        ),
        IconButton(
          key: ValueKey('$key-plus'),
          tooltip: 'More $label',
          onPressed: online && value < 20
              ? () => _set({param: value + 1})
              : null,
          icon: const Icon(Icons.add_circle_outline),
        ),
      ],
    );

    Widget toggle(String key, String label, String param, bool value) =>
        SwitchListTile(
          key: ValueKey(key),
          contentPadding: EdgeInsets.zero,
          title: Text(label),
          value: value,
          onChanged: online ? (v) => _set({param: v}) : null,
        );

    Widget editOnPreview() => TextButton(
      key: const ValueKey('guide-edit-points'),
      onPressed: () {
        controller.startEditingGuide(guideId);
        closeSheet?.call();
      },
      child: const Text('Move points on the preview'),
    );

    Widget deletePoint(Map<String, dynamic> params) =>
        ValueListenableBuilder<int?>(
          valueListenable: controller.selectedHandle,
          builder: (context, sel, _) {
            final can =
                online &&
                sel != null &&
                controller.editingGuide.value == guideId &&
                OverlayGeometry.deleteHandle(o.kind, params, sel) != null;
            return TextButton.icon(
              key: const ValueKey('guide-delete-point'),
              onPressed: can ? controller.deleteSelectedPoint : null,
              icon: const Icon(Icons.delete_outline),
              label: Text(
                o.kind == 'ruler'
                    ? 'Delete segment'
                    : o.kind == 'pins'
                    ? 'Delete pin'
                    : 'Delete point',
              ),
            );
          },
        );

    final kindOptions = <Widget>[];
    switch (o.kind) {
      case 'grid':
        final paper = p['paper'];
        final paperOn = paper is Map;
        final readout = paperReadout(p, units);
        kindOptions.addAll([
          stepper('guide-cols', 'Columns', 'cols', (p['cols'] as int?) ?? 3),
          stepper('guide-rows', 'Rows', 'rows', (p['rows'] as int?) ?? 3),
          toggle(
            'guide-diagonals',
            'Diagonals',
            'diagonals',
            p['diagonals'] == true,
          ),
          toggle(
            'guide-labels',
            'Cell labels (A1, B2...)',
            'labels',
            p['labels'] == true,
          ),
          SwitchListTile(
            key: const ValueKey('guide-paper'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Paper grid'),
            subtitle: const Text('Match the grid to your sheet of paper'),
            value: paperOn,
            onChanged: online
                ? (on) => _set({'paper': on ? defaultPaper : null})
                : null,
          ),
          if (paperOn) ...[
            Wrap(
              spacing: Gap.s,
              children: [
                for (final s in PaperSize.values)
                  ChoiceChip(
                    key: ValueKey('guide-paper-size-${s.label}'),
                    label: Text(s.label),
                    selected: paper['size'] == s.label,
                    onSelected: online
                        ? (_) => _set({
                            'paper': {...paper, 'size': s.label},
                          })
                        : null,
                  ),
              ],
            ),
            Wrap(
              spacing: Gap.s,
              children: [
                for (final orient in const ['portrait', 'landscape'])
                  ChoiceChip(
                    key: ValueKey('guide-paper-$orient'),
                    label: Text(
                      orient == 'portrait' ? 'Portrait' : 'Landscape',
                    ),
                    selected: paper['orientation'] == orient,
                    onSelected: online
                        ? (_) => _set({
                            'paper': {...paper, 'orientation': orient},
                          })
                        : null,
                  ),
              ],
            ),
            if (readout != null)
              Padding(
                padding: const EdgeInsets.only(top: Gap.s),
                child: Text(
                  'Draw $readout',
                  key: const ValueKey('guide-paper-readout'),
                  style: theme.textTheme.titleSmall,
                ),
              ),
          ],
        ]);
      case 'centre':
        kindOptions.add(
          chips('guide-centre', 'style', const {
            'cross': 'Cross',
            'lines': 'Cross and diagonals',
          }, p['style'] as String? ?? 'cross'),
        );
      case 'diagonals':
        kindOptions.add(
          chips('guide-diagonals-mode', 'mode', const {
            'baroque': 'Baroque',
            'sinister': 'Sinister',
            'both': 'Both',
            'reciprocal': 'Reciprocal',
          }, p['mode'] as String? ?? 'both'),
        );
      case 'golden_spiral':
        kindOptions.addAll([
          chips('guide-corner', 'corner', const {
            'tl': 'Top left',
            'tr': 'Top right',
            'bl': 'Bottom left',
            'br': 'Bottom right',
          }, p['corner'] as String? ?? 'tl'),
          OutlinedButton.icon(
            key: const ValueKey('guide-rotate'),
            onPressed: online
                ? () => _set({'rot': (((p['rot'] as int?) ?? 0) + 1) % 4})
                : null,
            icon: const Icon(Icons.rotate_90_degrees_cw),
            label: const Text('Turn 90°'),
          ),
        ]);
      case 'angle':
        final frame = controller.guideFrameSize(o);
        final horizontal = p['mode'] == 'horizontal';
        kindOptions.addAll([
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Gap.xs),
            child: Text(
              frame == null ? '-' : OverlayGeometry.angleLabel(p, frame),
              key: const ValueKey('guide-angle-readout'),
              style: theme.textTheme.headlineSmall,
            ),
          ),
          Wrap(
            spacing: Gap.s,
            children: [
              ChoiceChip(
                key: const ValueKey('guide-angle-mode-three'),
                label: const Text('Three points'),
                selected: !horizontal,
                onSelected: online && horizontal
                    ? (_) => _set({
                        'mode': 'three',
                        ...OverlayGeometry.defaults('angle', const {}),
                      })
                    : null,
              ),
              ChoiceChip(
                key: const ValueKey('guide-angle-mode-horizontal'),
                label: const Text('Against horizontal'),
                selected: horizontal,
                onSelected: online && !horizontal
                    ? (_) => _set({
                        'mode': 'horizontal',
                        ...OverlayGeometry.defaults('angle', {
                          'mode': 'horizontal',
                        }),
                      })
                    : null,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Gap.xs),
            child: Text(
              horizontal ? 'Tap two points on the preview to place the line.' : 'Tap three points on the preview; the middle one is the corner.',
            ),
          ),
          OutlinedButton.icon(
            key: const ValueKey('guide-place'),
            onPressed: online
                ? () {
                    controller.startEditingGuide(guideId, place: true);
                    closeSheet?.call();
                  }
                : null,
            icon: const Icon(Icons.touch_app_outlined),
            label: const Text('Place points'),
          ),
          editOnPreview(),
        ]);
      case 'plumb':
        final horizontal = p['orientation'] == 'horizontal';
        kindOptions.addAll([
          chips('guide-plumb', 'orientation', const {
            'vertical': 'Plumb (vertical)',
            'horizontal': 'Level (horizontal)',
          }, horizontal ? 'horizontal' : 'vertical'),
          slider(
            'guide-plumb-pos',
            'Position',
            'pos',
            (p['pos'] as num?)?.toDouble() ?? 0.5,
            0,
            1,
            (v) => '${(v * 100).round()}%',
          ),
          editOnPreview(),
        ]);
      case 'ruler':
        final frame = controller.guideFrameSize(o);
        final labels = frame == null
            ? List.filled(
                OverlayGeometry.rulerSegments(p, const Size(1, 1)).length,
                '-',
              )
            : OverlayGeometry.rulerLabels(p, frame);
        final unit = OverlayGeometry.rulerUnit(p, labels.length);
        kindOptions.addAll([
          const Padding(
            padding: EdgeInsets.symmetric(vertical: Gap.xs),
            child: Text(
              'Pick the segment that equals 1.00; the others read as multiples of it.',
            ),
          ),
          for (var i = 0; i < labels.length; i++)
            ListTile(
              key: ValueKey('guide-segment-$i'),
              contentPadding: EdgeInsets.zero,
              selected: i == unit,
              title: Text(
                'Segment ${i + 1}: ${labels[i]}',
                key: ValueKey('guide-segment-readout-$i'),
              ),
              trailing: i == unit
                  ? const Text('Unit')
                  : TextButton(
                      key: ValueKey('guide-segment-unit-$i'),
                      onPressed: online ? () => _set({'unit': i}) : null,
                      child: const Text('Use as 1.00'),
                    ),
            ),
          OutlinedButton.icon(
            key: const ValueKey('guide-add-segment'),
            onPressed: online && labels.length < kMaxRulerSegments
                ? () {
                    controller.startEditingGuide(guideId, place: true);
                    closeSheet?.call();
                  }
                : null,
            icon: const Icon(Icons.add),
            label: const Text('Add segment (2 taps)'),
          ),
          deletePoint(p),
          editOnPreview(),
        ]);
      case 'pins':
        final n = OverlayGeometry.pins(p, const Size(1, 1)).length;
        kindOptions.addAll([
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Gap.xs),
            child: Text(
              '$n of $kMaxPins pins',
              key: const ValueKey('guide-pins-count'),
            ),
          ),
          OutlinedButton.icon(
            key: const ValueKey('guide-add-pins'),
            onPressed: online && n < kMaxPins
                ? () {
                    controller.startEditingGuide(guideId, place: true);
                    closeSheet?.call();
                  }
                : null,
            icon: const Icon(Icons.add_location_alt_outlined),
            label: const Text('Add pins (tap the preview)'),
          ),
          deletePoint(p),
          editOnPreview(),
        ]);
      case 'custom_lines':
        final lines = [
          if (p['lines'] is List)
            for (final l in p['lines'] as List)
              if (l is Map) Map<String, dynamic>.from(l),
        ];
        kindOptions.addAll([
          OutlinedButton.icon(
            key: const ValueKey('guide-add-line'),
            onPressed: online && lines.length < kMaxCustomLines
                ? () async {
                    final i = lines.length;
                    final y = (0.3 + 0.1 * (i % 5)).clamp(0.0, 1.0);
                    final next = [
                      ...lines,
                      {'x1': 0.25, 'y1': y, 'x2': 0.75, 'y2': y},
                    ];
                    controller.startEditingGuide(guideId);
                    await controller.updateGuide(guideId, {'lines': next});
                    closeSheet?.call();
                  }
                : null,
            icon: const Icon(Icons.add),
            label: const Text('Add line'),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: Gap.xs),
            child: Text(
              'Drag the round handles on the preview to place a line.',
            ),
          ),
          for (var i = 0; i < lines.length; i++)
            ListTile(
              key: ValueKey('guide-line-$i'),
              contentPadding: EdgeInsets.zero,
              title: Text('Line ${i + 1}'),
              trailing: IconButton(
                key: ValueKey('guide-line-remove-$i'),
                tooltip: 'Remove line ${i + 1}',
                icon: const Icon(Icons.close),
                onPressed: online
                    ? () => _set({
                        'lines': [
                          for (var j = 0; j < lines.length; j++)
                            if (j != i) lines[j],
                        ],
                      })
                    : null,
              ),
            ),
          TextButton(
            key: const ValueKey('guide-edit-lines'),
            onPressed: lines.isEmpty
                ? null
                : () {
                    controller.startEditingGuide(guideId);
                    closeSheet?.call();
                  },
            child: const Text('Edit on the preview'),
          ),
        ]);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Colour', style: theme.textTheme.titleSmall),
        swatches(),
        slider(
          'guide-opacity',
          'Opacity',
          'opacity',
          (p['opacity'] as num?)?.toDouble() ?? 0.6,
          0.1,
          1,
          (v) => '${(v * 100).round()}%',
        ),
        slider(
          'guide-width',
          'Width',
          'width',
          (p['width'] as num?)?.toDouble() ?? 2,
          1,
          8,
          (v) => v.toStringAsFixed(1),
        ),
        toggle(
          'guide-halo',
          'Dark outline (reads on light areas)',
          'halo',
          p['halo'] != false,
        ),
        ...kindOptions,
      ],
    );
  }
}
