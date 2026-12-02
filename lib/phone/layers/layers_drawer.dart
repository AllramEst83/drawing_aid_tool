import 'dart:typed_data';

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';

import '../phone_controller.dart';
import '../theme/phone_theme.dart';
import '../tools/guide_editors.dart' show guideLabel;
import '../tools/guides_panel.dart' show guideKindIcon;
import 'guide_thumb.dart';

/// Everything on the canvas, as a list you can read: each image with its
/// guides beneath it. Tap a row to pick it, the eye hides it, the padlock keeps
/// it from moving, and guides drag to reorder within their image.
///
/// It is a side panel over the canvas, not a modal: the picture behind keeps
/// taking touches.
class LayersDrawer extends StatelessWidget {
  const LayersDrawer({
    super.key,
    required this.controller,
    required this.online,
    required this.onClose,
    this.onEditGuide,
    this.width = 304,
  });

  final PhoneAppController controller;
  final bool online;
  final VoidCallback onClose;

  /// Opens the settings of the picked guide (the Guides sheet).
  final VoidCallback? onEditGuide;
  final double width;

  PhoneAppController get _c => controller;

  @override
  Widget build(BuildContext context) => Material(
    key: const ValueKey('layers-drawer'),
    color: Neutral.i150,
    elevation: 8,
    borderRadius: BorderRadius.circular(Radii.l),
    clipBehavior: Clip.antiAlias,
    child: SizedBox(
      width: width,
      child: ListenableBuilder(
        listenable: Listenable.merge([
          _c,
          _c.selectedLayer,
          _c.selectedGuide,
          _c.liveOverlays,
          _c.liveLayers,
        ]),
        builder: (context, _) {
          final layers = _c.scene.layers;
          final guides = _c.liveOverlays.value;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: Gap.m, right: Gap.xs),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Layers',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('layers-close'),
                      tooltip: 'Close layers',
                      constraints: const BoxConstraints.tightFor(
                        width: kTapTarget,
                        height: kTapTarget,
                      ),
                      onPressed: onClose,
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: layers.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(Gap.m),
                        child: Text('Show an image on the TV first.'),
                      )
                    : ListView(
                        key: const ValueKey('layers-list'),
                        shrinkWrap: true,
                        padding: const EdgeInsets.only(bottom: Gap.s),
                        children: [
                          // Top of the stack first, as it looks on the canvas.
                          for (var i = layers.length - 1; i >= 0; i--)
                            _ImageGroup(
                              controller: _c,
                              layer: layers[i],
                              index: i,
                              count: layers.length,
                              number: i + 1,
                              guides: guidesOf(layers, guides, layers[i].id),
                              online: online,
                            ),
                        ],
                      ),
              ),
              _PickedFooter(
                controller: _c,
                online: online,
                onEditGuide: onEditGuide,
              ),
            ],
          );
        },
      ),
    ),
  );
}

/// What can be done with the picked guide or image, without leaving the
/// drawer: edit its settings, remove it, bring an image inside, finish.
class _PickedFooter extends StatelessWidget {
  const _PickedFooter({
    required this.controller,
    required this.online,
    required this.onEditGuide,
  });

  final PhoneAppController controller;
  final bool online;
  final VoidCallback? onEditGuide;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final guide = c.guideById(c.selectedGuide.value ?? '');
    final layerId = c.selectedLayer.value;
    final hangs = layerId != null && c.layerHangsOver(layerId);
    if (guide == null && layerId == null) return const SizedBox.shrink();
    return Container(
      key: const ValueKey('drawer-footer'),
      padding: const EdgeInsets.symmetric(horizontal: Gap.s, vertical: Gap.xs),
      decoration: const BoxDecoration(
        color: Neutral.i200,
        border: Border(top: BorderSide(color: Neutral.i250)),
      ),
      child: Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: Gap.xs,
        children: [
          if (guide != null) ...[
            TextButton.icon(
              key: const ValueKey('drawer-guide-edit'),
              onPressed: onEditGuide,
              icon: const Icon(Icons.tune),
              label: const Text('Edit'),
            ),
            IconButton(
              key: const ValueKey('drawer-guide-remove'),
              tooltip: 'Remove guide',
              onPressed: online ? () => c.removeGuide(guide.id) : null,
              icon: const Icon(Icons.delete_outline),
            ),
          ] else if (hangs)
            TextButton.icon(
              key: const ValueKey('drawer-inside'),
              onPressed: online ? () => c.bringLayerInside(layerId) : null,
              icon: const Icon(Icons.filter_center_focus),
              label: const Text('Bring inside'),
            ),
          FilledButton.tonal(
            key: const ValueKey('drawer-done'),
            onPressed: () {
              c.selectedGuide.value = null;
              c.selectedLayer.value = null;
            },
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }
}

class _ImageGroup extends StatelessWidget {
  const _ImageGroup({
    required this.controller,
    required this.layer,
    required this.index,
    required this.count,
    required this.number,
    required this.guides,
    required this.online,
  });

  final PhoneAppController controller;
  final Layer layer;
  final int index;
  final int count;
  final int number;
  final List<OverlaySpec> guides;
  final bool online;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final picked = c.selectedLayer.value == layer.id;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: picked
              ? theme.colorScheme.primaryContainer
              : Colors.transparent,
          child: InkWell(
            key: ValueKey('drawer-image-${layer.id}'),
            onTap: () {
              c.selectedGuide.value = null;
              c.selectedLayer.value = picked ? null : layer.id;
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: Gap.s,
                  vertical: Gap.xs,
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 56,
                      height: 40,
                      child: FutureBuilder<Uint8List?>(
                        future: c.thumbs.get(layer.imageId),
                        builder: (context, snap) {
                          final bytes = snap.data;
                          return ClipRRect(
                            borderRadius: BorderRadius.circular(Radii.s),
                            child: Opacity(
                              opacity: layer.visible ? 1 : 0.4,
                              child: bytes == null
                                  ? const ColoredBox(color: Neutral.i200)
                                  : Image.memory(bytes, fit: BoxFit.cover),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: Gap.s),
                    Expanded(
                      child: Text(
                        'Image $number',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: DarkroomText.label,
                      ),
                    ),
                    _MiniButton(
                      key: ValueKey('drawer-image-up-${layer.id}'),
                      icon: Icons.arrow_upward,
                      tip: 'Bring forward',
                      onPressed: online && index < count - 1
                          ? () => c.reorderLayer(layer.id, index + 1)
                          : null,
                    ),
                    _MiniButton(
                      key: ValueKey('drawer-image-down-${layer.id}'),
                      icon: Icons.arrow_downward,
                      tip: 'Send back',
                      onPressed: online && index > 0
                          ? () => c.reorderLayer(layer.id, index - 1)
                          : null,
                    ),
                    _MiniButton(
                      key: ValueKey('drawer-image-visible-${layer.id}'),
                      icon: layer.visible
                          ? Icons.visibility
                          : Icons.visibility_off,
                      tip: layer.visible ? 'Hide image' : 'Show image',
                      onPressed: online
                          ? () => c.setLayer(layer.id, {
                              'visible': !layer.visible,
                            })
                          : null,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (guides.isNotEmpty)
          // The guides of this image, front first; drag a handle to reorder.
          ReorderableListView.builder(
            key: ValueKey('drawer-guides-${layer.id}'),
            shrinkWrap: true,
            primary: false,
            buildDefaultDragHandles: false,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: guides.length,
            onReorderItem: (from, to) {
              final id = guides[guides.length - 1 - from].id;
              // The list shows the front first: flip to a back-first index.
              c.reorderGuide(id, guides.length - 1 - to);
            },
            itemBuilder: (context, row) {
              final g = guides[guides.length - 1 - row];
              return _GuideRow(
                key: ValueKey('drawer-guide-${g.id}'),
                controller: c,
                guide: g,
                row: row,
                online: online,
              );
            },
          ),
      ],
    );
  }
}

class _GuideRow extends StatelessWidget {
  const _GuideRow({
    super.key,
    required this.controller,
    required this.guide,
    required this.row,
    required this.online,
  });

  final PhoneAppController controller;
  final OverlaySpec guide;
  final int row;
  final bool online;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final picked = c.selectedGuide.value == guide.id;
    final theme = Theme.of(context);
    final label = guideLabel(guide, frame: c.guideFrameSize(guide));
    return Material(
      color: picked ? theme.colorScheme.primaryContainer : Colors.transparent,
      child: InkWell(
        onTap: () {
          c.selectedGuide.value = picked ? null : guide.id;
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.only(
              left: Gap.l,
              right: Gap.xs,
              top: Gap.xs,
              bottom: Gap.xs,
            ),
            child: Row(
              children: [
                GuideThumb(
                  guide: guide,
                  icon: guideKindIcon(guide.kind),
                  size: const Size(48, 36),
                  dimmed: !guide.visible,
                ),
                const SizedBox(width: Gap.s),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: DarkroomText.label,
                  ),
                ),
                _MiniButton(
                  key: ValueKey('drawer-guide-visible-${guide.id}'),
                  icon: guide.visible ? Icons.visibility : Icons.visibility_off,
                  tip: guide.visible ? 'Hide guide' : 'Show guide',
                  onPressed: online
                      ? () => c.placeGuide(guide.id, visible: !guide.visible)
                      : null,
                ),
                _MiniButton(
                  key: ValueKey('drawer-guide-lock-${guide.id}'),
                  icon: guide.locked ? Icons.lock : Icons.lock_open,
                  tip: guide.locked ? 'Unlock guide' : 'Lock guide',
                  onPressed: online
                      ? () => c.placeGuide(guide.id, locked: !guide.locked)
                      : null,
                ),
                ReorderableDragStartListener(
                  index: row,
                  child: const SizedBox(
                    key: ValueKey('drawer-guide-handle'),
                    width: 32,
                    height: kTapTarget,
                    child: Icon(Icons.drag_handle, size: 20),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniButton extends StatelessWidget {
  const _MiniButton({
    super.key,
    required this.icon,
    required this.tip,
    required this.onPressed,
  });

  final IconData icon;
  final String tip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tip,
    iconSize: 20,
    // 44 wide and 48 tall, with no extra padding around it: three of them fit
    // in a row and still leave the label room to be read.
    style: IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      minimumSize: const Size(44, kTapTarget),
      padding: EdgeInsets.zero,
    ),
    onPressed: onPressed,
    icon: Icon(icon),
  );
}
