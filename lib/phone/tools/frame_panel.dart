import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';

import '../phone_controller.dart';
import '../theme/phone_theme.dart';
import 'crop_editor.dart';
import 'tool_panel_registry.dart';

/// The Frame tab: rotate, mirror, fit, fill, crop and background on the TV.
ToolPanel framePanel() => ToolPanel(
  tab: ToolTab.frame,
  title: 'Frame',
  builder: (context, tools) => FramePanel(tools: tools),
  onReset: (tools) async {
    final c = tools.controller;
    // Stop at the first failure; the sheet reports it.
    if (c.scene.crop != Crop.full && !await c.resetCrop()) {
      throw StateError('crop reset failed');
    }
    if (!await c.resetView()) throw StateError('view reset failed');
    if (c.scene.background.color.toUpperCase() != c.defaultBackgroundHex &&
        !await c.setBackground(c.defaultBackground)) {
      throw StateError('background reset failed');
    }
  },
);

class FramePanel extends StatelessWidget {
  const FramePanel({super.key, required this.tools});

  final ToolPanelContext tools;

  @override
  Widget build(BuildContext context) {
    final c = tools.controller;
    final on = tools.online && c.scene.imageId != null;
    Future<void> report(Future<bool> Function() run) async {
      final messenger = ScaffoldMessenger.of(context);
      if (!await run()) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Could not reach the TV, try again')),
        );
      }
    }

    Widget button(
      String key,
      IconData icon,
      String label,
      Future<bool> Function() run,
    ) => OutlinedButton.icon(
      key: ValueKey(key),
      onPressed: on ? () => report(run) : null,
      icon: Icon(icon),
      label: Text(label),
    );
    final bg = c.scene.background.color.toUpperCase();
    Widget swatch(String name, String label, Color color) {
      final selected = PhoneAppController.backgroundHex[name] == bg;
      return Semantics(
        button: true,
        selected: selected,
        label: 'Background $label',
        excludeSemantics: true,
        child: InkWell(
          key: ValueKey('frame-bg-$name'),
          onTap: tools.online
              ? () => report(() => c.setBackground(name))
              : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: kTapTarget,
              minHeight: kTapTarget,
            ),
            child: Padding(
              padding: const EdgeInsets.all(Gap.xs),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 28,
                    decoration: BoxDecoration(
                      color: color,
                      border: Border.all(
                        width: selected ? 3 : 1,
                        color: selected
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.outline,
                      ),
                    ),
                  ),
                  Text(label, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
          ),
        ),
      );
    }

    Widget head(String text) => Padding(
      padding: const EdgeInsets.only(top: Gap.m, bottom: Gap.s),
      child: Text(text.toUpperCase(), style: DarkroomText.overline),
    );
    Widget group(List<Widget> children) =>
        Wrap(spacing: Gap.s, runSpacing: Gap.s, children: children);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        head('Fit on the TV'),
        group([
          button('frame-fit', Icons.fit_screen, 'Fit', c.fitView),
          button('frame-fill', Icons.fullscreen, 'Fill', c.fill),
        ]),
        head('Turn'),
        group([
          button(
            'frame-rotate-left',
            Icons.rotate_90_degrees_ccw,
            'Rotate -90°',
            () => c.rotateBy(-90),
          ),
          button(
            'frame-rotate-right',
            Icons.rotate_90_degrees_cw,
            'Rotate +90°',
            () => c.rotateBy(90),
          ),
          button('frame-mirror-h', Icons.flip, 'Mirror H', () => c.mirror()),
          button(
            'frame-mirror-v',
            Icons.flip,
            'Mirror V',
            () => c.mirror(horizontal: false),
          ),
        ]),
        head('Zoom'),
        Row(
          children: [
            ValueListenableBuilder<ViewState>(
              valueListenable: c.view,
              builder: (context, v, _) => Text(
                '${(v.scale * 100).round()}%',
                key: const ValueKey('frame-zoom'),
                style: DarkroomText.numeric,
              ),
            ),
            const SizedBox(width: Gap.m),
            Expanded(
              child: Text(
                'Pinch on the preview to change',
                style: DarkroomText.caption,
              ),
            ),
            button('frame-reset', Icons.restart_alt, 'Reset view', c.resetView),
          ],
        ),
        head('Crop'),
        group([
          OutlinedButton.icon(
            key: const ValueKey('frame-crop'),
            onPressed: on
                ? () => CropEditor.open(
                    context,
                    controller: c,
                    settings: tools.settings,
                  )
                : null,
            icon: const Icon(Icons.crop),
            label: const Text('Crop'),
          ),
          button(
            'frame-reset-crop',
            Icons.crop_free,
            'Reset crop',
            c.resetCrop,
          ),
        ]),
        head('Background'),
        group([
          swatch('black', 'Black', const Color(0xFF000000)),
          swatch('grey18', 'Grey 18%', const Color(0xFF2E2E2E)),
          swatch('white', 'White', const Color(0xFFFFFFFF)),
        ]),
      ],
    );
  }
}
