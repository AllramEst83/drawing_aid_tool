import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:drawing_scene/drawing_scene.dart';
import 'package:flutter/material.dart';

import '../library/library_sheet.dart';
import '../phone_controller.dart';
import '../theme/phone_theme.dart';

/// Crop shapes a layer offers (width / height); 0 is the whole image (a menu
/// value cannot be null).
const Map<String, double> kLayerCropPresets = {
  'Whole image': 0,
  '1:1': 1,
  '4:3': 4 / 3,
  '3:2': 3 / 2,
  '16:9': 16 / 9,
};

/// The images on the canvas: add more, pick one to move, and change each
/// (show or hide, mirror, turn, crop, order, remove). Shown in the Image tab.
class LayersSection extends StatelessWidget {
  const LayersSection({
    super.key,
    required this.controller,
    required this.online,
  });

  final PhoneAppController controller;

  /// False while the TV is not reachable: the buttons are off.
  final bool online;

  PhoneAppController get _c => controller;

  void _toast(BuildContext context, String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _add(BuildContext context) async {
    final ids = await showLibraryPicker(context, _c);
    if (ids == null || ids.isEmpty || !context.mounted) return;
    for (final id in ids) {
      final error = await _c.addToCanvas(id);
      if (error != null) {
        if (context.mounted) _toast(context, error);
        return;
      }
    }
  }

  Future<void> _change(
    BuildContext context,
    Future<String?> Function() action,
  ) async {
    final error = await action();
    if (error != null && context.mounted) _toast(context, error);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_c, _c.selectedLayer]),
    builder: (context, _) {
      final layers = _c.scene.layers;
      if (layers.isEmpty) return const SizedBox.shrink();
      final selected = _c.selectedLayer.value;
      final atLimit = layers.length >= kMaxLayers;
      final enabled = online;
      return Padding(
        padding: const EdgeInsets.only(top: Gap.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    layers.length > 1
                        ? 'On the canvas (${layers.length} of $kMaxLayers)'
                        : 'Build a composite',
                    key: const ValueKey('layers-title'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('add-to-canvas'),
                  onPressed: enabled && !atLimit ? () => _add(context) : null,
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  label: const Text('Add to canvas'),
                ),
              ],
            ),
            if (atLimit)
              Padding(
                padding: const EdgeInsets.only(top: Gap.xs),
                child: Text(
                  'A composite holds up to $kMaxLayers images',
                  key: const ValueKey('layers-limit'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            if (layers.length > 1)
              Padding(
                padding: const EdgeInsets.only(top: Gap.xs),
                child: Text(
                  'Tap a picture on the preview, or a row here, then drag it '
                  'to move, pinch to resize and turn.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            // Top layer first, like a stack of papers; drag the handle to put an
            // image anywhere in the stack. One image alone needs no list.
            ReorderableListView.builder(
              key: const ValueKey('layer-list'),
              shrinkWrap: true,
              primary: false,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: layers.length > 1 ? layers.length : 0,
              onReorderItem: (from, to) {
                // The list is top first; the TV counts from the back.
                final id = layers[layers.length - 1 - from].id;
                _change(
                  context,
                  () => _c.reorderLayer(id, layers.length - 1 - to),
                );
              },
              itemBuilder: (context, row) {
                final i = layers.length - 1 - row;
                return _LayerRow(
                  key: ValueKey('layer-row-${layers[i].id}'),
                  controller: _c,
                  layer: layers[i],
                  index: i,
                  row: row,
                  count: layers.length,
                  selected: layers[i].id == selected,
                  enabled: enabled,
                  onChange: (action) => _change(context, action),
                );
              },
            ),
          ],
        ),
      );
    },
  );
}

class _LayerRow extends StatelessWidget {
  const _LayerRow({
    super.key,
    required this.controller,
    required this.layer,
    required this.index,
    required this.row,
    required this.count,
    required this.selected,
    required this.enabled,
    required this.onChange,
  });

  final PhoneAppController controller;
  final Layer layer;
  final int index;

  /// Where this row sits in the list (top first), for its drag handle.
  final int row;
  final int count;
  final bool selected;
  final bool enabled;
  final void Function(Future<String?> Function() action) onChange;

  String get _id => layer.id;

  Future<String?> _crop(double ratio) {
    if (ratio <= 0) {
      return controller.setLayer(_id, {'crop': Crop.full.toJson()});
    }
    final rect = presetRect(
      ui.Size(layer.iw.toDouble(), layer.ih.toDouble()),
      ratio,
    );
    if (rect == null) {
      return Future.value("That shape doesn't fit this image");
    }
    return controller.setLayer(_id, {'crop': rect.toJson()});
  }

  Widget _icon(
    String key,
    IconData icon,
    String tip,
    VoidCallback? onPressed,
  ) => IconButton(
    key: ValueKey('$key-$_id'),
    tooltip: tip,
    icon: Icon(icon),
    onPressed: enabled ? onPressed : null,
    constraints: const BoxConstraints(
      minWidth: kTapTarget,
      minHeight: kTapTarget,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(top: Gap.xs),
      color: selected ? theme.colorScheme.secondaryContainer : null,
      child: InkWell(
        onTap: layer.visible
            ? () => controller.selectedLayer.value = selected ? null : _id
            : null,
        child: Padding(
          padding: const EdgeInsets.all(Gap.xs),
          child: Row(
            children: [
              SizedBox(
                width: 56,
                height: 56,
                child: FutureBuilder<Uint8List?>(
                  future: controller.thumbs.get(layer.imageId),
                  builder: (context, snap) {
                    final bytes = snap.data;
                    return Opacity(
                      opacity: layer.visible ? 1 : 0.4,
                      child: bytes == null
                          ? const ColoredBox(color: Neutral.i200)
                          : Image.memory(bytes, fit: BoxFit.cover),
                    );
                  },
                ),
              ),
              const SizedBox(width: Gap.s),
              Expanded(
                child: Wrap(
                  children: [
                    _icon(
                      'layer-visible',
                      layer.visible ? Icons.visibility : Icons.visibility_off,
                      layer.visible ? 'Hide' : 'Show',
                      () => onChange(
                        () => controller.setLayer(_id, {
                          'visible': !layer.visible,
                        }),
                      ),
                    ),
                    _icon(
                      'layer-flip',
                      Icons.flip,
                      'Mirror',
                      () => onChange(
                        () => controller.setLayer(_id, {'flipH': !layer.flipH}),
                      ),
                    ),
                    _icon(
                      'layer-rotate',
                      Icons.rotate_90_degrees_cw,
                      'Turn 90°',
                      () => onChange(
                        () => controller.setLayer(_id, {
                          'rot': (layer.rot + 90 + 180) % 360 - 180,
                        }),
                      ),
                    ),
                    PopupMenuButton<double>(
                      key: ValueKey('layer-crop-$_id'),
                      tooltip: 'Crop',
                      enabled: enabled,
                      icon: const Icon(Icons.crop),
                      onSelected: (ratio) => onChange(() => _crop(ratio)),
                      itemBuilder: (context) => [
                        for (final e in kLayerCropPresets.entries)
                          PopupMenuItem<double>(
                            key: ValueKey('layer-crop-${e.key}-$_id'),
                            value: e.value,
                            child: Text(e.key),
                          ),
                      ],
                    ),
                    _icon(
                      'layer-inside',
                      Icons.filter_center_focus,
                      'Bring inside',
                      controller.layerHangsOver(_id)
                          ? () =>
                                onChange(() => controller.bringLayerInside(_id))
                          : null,
                    ),
                    _icon(
                      'layer-remove',
                      Icons.delete_outline,
                      'Remove from canvas',
                      count > 1
                          ? () => onChange(() => controller.removeLayer(_id))
                          : null,
                    ),
                  ],
                ),
              ),
              ReorderableDragStartListener(
                index: row,
                child: const SizedBox(
                  key: ValueKey('layer-handle'),
                  width: 40,
                  height: kTapTarget,
                  child: Icon(Icons.drag_handle),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
