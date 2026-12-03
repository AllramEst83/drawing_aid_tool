import 'dart:async';

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';

import '../../timer_display.dart';
import '../phone_controller.dart';
import '../theme/phone_theme.dart';
import 'guide_editors.dart';
import 'timer_panel.dart';

/// One switched-on tool, shown over the preview; tapping × clears it.
class ActiveToolChip {
  const ActiveToolChip({
    required this.id,
    required this.label,
    required this.onClear,
    this.confirm,
  });

  final String id;
  final String label;
  final VoidCallback onClear;

  /// Asks before [onClear] runs (a running timer); false keeps the chip.
  final Future<bool> Function(BuildContext context)? confirm;
}

typedef ActiveToolChipSource = List<ActiveToolChip> Function(
  PhoneAppController controller,
);

/// Chips for what the scene shows: Mirror H and Mirror V now.
List<ActiveToolChip> sceneChips(PhoneAppController c) {
  final v = c.view.value;
  return [
    if (v.flipH)
      ActiveToolChip(
        id: 'mirror-h',
        label: 'Mirror',
        onClear: () => c.mirror(),
      ),
    if (v.flipV)
      ActiveToolChip(
        id: 'mirror-v',
        label: 'Flip',
        onClear: () => c.mirror(horizontal: false),
      ),
    if (c.scene.crop != Crop.full)
      ActiveToolChip(id: 'crop', label: 'Crop', onClear: c.resetCrop),
    if (c.scene.background.color.toUpperCase() != c.defaultBackgroundHex)
      ActiveToolChip(
        id: 'background',
        label: 'Background',
        onClear: () => c.setBackground(c.defaultBackground),
      ),
  ];
}

/// "Timer 0:42" while a stopwatch or gesture session runs; x stops it after a
/// confirmation. The label follows the countdown, so rebuild on
/// [PhoneAppController.timerTick].
List<ActiveToolChip> timerChips(PhoneAppController c) {
  final t = c.timer;
  if (!t.isRunning || t.phase == TimerState.phaseDone) return const [];
  final ms = timerDisplayMs(t, c.tvNowMs()) ?? 0;
  final clock = formatClock(ms, countdown: t.isGesture);
  return [
    ActiveToolChip(
      id: 'timer',
      label: t.isPaused ? 'Timer $clock paused' : 'Timer $clock',
      onClear: () {
        // The confirm dialog may have stayed open while a newer session
        // started: only stop the one the chip showed.
        final now = c.timer;
        if (now.isRunning && now.startedAt == t.startedAt) {
          unawaited(c.stopTimerOrTell());
        }
      },
      confirm: confirmStopTimer,
    ),
  ];
}

/// One chip per active value filter ("Greyscale", "Notan 3", "Squint"...);
/// x switches that filter off.
List<ActiveToolChip> filterChips(PhoneAppController c) {
  final f = c.scene.filters;
  ActiveToolChip chip(String id, String label, Map<String, dynamic> off) =>
      ActiveToolChip(
        id: 'filter-$id',
        label: label,
        onClear: () => c.setFilters(off),
      );
  return [
    if (f.greyscale) chip('greyscale', 'Greyscale', {'greyscale': false}),
    if (f.posterize >= Filters.minBands)
      chip('notan', 'Notan ${f.posterize}', {'posterize': 0}),
    if (f.blur > 0) chip('squint', 'Squint', {'blur': 0.0}),
    if (f.contrast != 1) chip('contrast', 'Contrast', {'contrast': 1.0}),
    if (f.brightness != 0)
      chip('brightness', 'Brightness', {'brightness': 0.0}),
    if (f.saturation != 1)
      chip('saturation', 'Saturation', {'saturation': 1.0}),
    if (f.edge > 0) chip('outline', 'Outline', {'edge': 0.0}),
    if (f.invert) chip('invert', 'Invert', {'invert': false}),
    if (f.split) chip('split', 'Side by side', {'split': false}),
  ];
}

/// One chip per guide ("Grid 4 x 4 x", "Thirds x"); x removes it. A hidden
/// set of guides shows one chip that brings them back.
List<ActiveToolChip> guideChips(PhoneAppController c) => [
  for (final o in c.scene.overlays)
    if (kGuideKinds.contains(o.kind))
      ActiveToolChip(
        id: 'guide-${o.id}',
        label: guideLabel(o, frame: c.guideFrameSize(o)),
        onClear: () => c.removeGuide(o.id),
      ),
  if (c.scene.guidesHidden && c.scene.overlays.isNotEmpty)
    ActiveToolChip(
      id: 'guides-hidden',
      label: 'Guides hidden',
      onClear: () => c.setGuidesHidden(false),
    ),
  if (c.editingGuide.value != null)
    ActiveToolChip(
      id: 'guide-editing',
      label: editingLabel(c.guideById(c.editingGuide.value!)),
      onClear: () => c.startEditingGuide(null),
    ),
];

/// The strip of chips under the picture, never on it. Each has a 48 dp tap
/// area and a semantic label; the strip scrolls sideways when it overflows.
class ActiveToolChips extends StatelessWidget {
  const ActiveToolChips({super.key, required this.chips, this.enabled = true});

  final List<ActiveToolChip> chips;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (chips.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: kTapTarget,
      child: ListView.separated(
        key: const ValueKey('tool-strip'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: Gap.m),
        itemCount: chips.length,
        separatorBuilder: (_, _) => const SizedBox(width: Gap.s),
        itemBuilder: (context, i) {
          final chip = chips[i];
          return Semantics(
            button: true,
            enabled: enabled,
            label: 'Switch off ${chip.label}',
            excludeSemantics: true,
            child: InkWell(
              key: ValueKey('chip-${chip.id}'),
              borderRadius: BorderRadius.circular(Radii.pill),
              onTap: enabled
                  ? () async {
                      final ask = chip.confirm;
                      if (ask != null && !await ask(context)) return;
                      chip.onClear();
                    }
                  : null,
              child: SizedBox(
                height: kTapTarget,
                child: Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Neutral.i200,
                      border: Border.all(color: Neutral.i300),
                      borderRadius: BorderRadius.circular(Radii.pill),
                    ),
                    child: SizedBox(
                      height: 32,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 12, right: 8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(chip.label, style: DarkroomText.label),
                            const SizedBox(width: Gap.xs),
                            const Icon(Icons.close, size: 16),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
