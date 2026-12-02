import 'dart:typed_data';

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';

import '../phone_controller.dart';
import '../theme/phone_theme.dart';
import '../tools/guide_editors.dart' show guideLabel;
import '../tools/guides_panel.dart' show guideKindIcon;
import 'guide_thumb.dart';

/// Everything on the canvas, as one stack you can read, front first: images
/// and guides alike. Tap a row to pick it, the eye hides it, the padlock keeps
/// a guide from moving, and the handle drags any row above or below any other.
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

  /// One list of images and guides, front first. Dragging a row anywhere puts
  /// it there in the stack; the TV works out which image each guide sits under.
  Widget _stack(List<Layer> layers, List<OverlaySpec> guides) {
    final rows = stackOf(layers, guides).reversed.toList();
    return ReorderableListView.builder(
      key: const ValueKey('layers-list'),
      shrinkWrap: true,
      buildDefaultDragHandles: false,
      padding: const EdgeInsets.only(bottom: Gap.s),
      itemCount: rows.length,
      onReorderItem: (from, to) {
        final ids = [for (final r in rows) r.id];
        final moved = ids.removeAt(from);
        ids.insert(to, moved);
        // The list is front first; the TV takes back first.
        _c.reorderStack(ids.reversed.toList());
      },
      itemBuilder: (context, row) {
        final e = rows[row];
        final layer = e.layer;
        if (layer != null) {
          return _ImageRow(
            key: ValueKey('drawer-row-${layer.id}'),
            controller: _c,
            layer: layer,
            number: layers.indexWhere((l) => l.id == layer.id) + 1,
            row: row,
            online: online,
          );
        }
        final g = e.guide!;
        final owner = overlayOwner(layers, g);
        return _GuideRow(
          key: ValueKey('drawer-guide-${g.id}'),
          controller: _c,
          guide: g,
          owner: owner == null
              ? null
              : layers.indexWhere((l) => l.id == owner.id) + 1,
          row: row,
          online: online,
        );
      },
    );
  }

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
                    : _stack(layers, guides),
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

class _ImageRow extends StatelessWidget {
  const _ImageRow({
    super.key,
    required this.controller,
    required this.layer,
    required this.number,
    required this.row,
    required this.online,
  });

  final PhoneAppController controller;
  final Layer layer;
  final int number;
  final int row;
  final bool online;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final picked = c.selectedLayer.value == layer.id;
    final theme = Theme.of(context);
    return Material(
      color: picked ? theme.colorScheme.primaryContainer : Colors.transparent,
      child: InkWell(
        key: ValueKey('drawer-image-${layer.id}'),
        onTap: () {
          c.selectedGuide.value = null;
          c.selectedLayer.value = picked ? null : layer.id;
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.only(
              left: Gap.s,
              right: Gap.xs,
              top: Gap.xs,
              bottom: Gap.xs,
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
                  key: ValueKey('drawer-image-visible-${layer.id}'),
                  icon: layer.visible ? Icons.visibility : Icons.visibility_off,
                  tip: layer.visible ? 'Hide image' : 'Show image',
                  onPressed: online
                      ? () => c.setLayer(layer.id, {'visible': !layer.visible})
                      : null,
                ),
                // Images have no padlock; the space keeps the rows in line.
                const SizedBox(width: 44),
                _DragHandle(row: row),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DragHandle extends StatelessWidget {
  const _DragHandle({required this.row});

  final int row;

  @override
  Widget build(BuildContext context) => ReorderableDragStartListener(
    index: row,
    child: const SizedBox(
      key: ValueKey('drawer-handle'),
      width: 32,
      height: kTapTarget,
      child: Icon(Icons.drag_handle, size: 20),
    ),
  );
}

class _GuideRow extends StatelessWidget {
  const _GuideRow({
    super.key,
    required this.controller,
    required this.guide,
    required this.owner,
    required this.row,
    required this.online,
  });

  final PhoneAppController controller;
  final OverlaySpec guide;

  /// The number of the image this guide belongs to.
  final int? owner;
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
              left: Gap.s,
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
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: DarkroomText.label,
                      ),
                      if (owner != null)
                        Text(
                          'On image $owner',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                    ],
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
                _DragHandle(row: row),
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
