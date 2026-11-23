import 'dart:async';

import 'package:flutter/material.dart';

import '../../format_bytes.dart';
import '../library/image_store.dart';
import '../settings/storage_actions.dart';
import '../tv_theme.dart';
import 'tv_widgets.dart';

/// The images stored on the TV, to browse with the D-pad, mark with OK and
/// delete (the pruning view; the remote counts as owner).
class ImagesPanel extends StatefulWidget {
  const ImagesPanel({super.key, required this.images, required this.storage});

  final ImageStore images;
  final StorageActions storage;

  @override
  State<ImagesPanel> createState() => _ImagesPanelState();
}

class _ImagesPanelState extends State<ImagesPanel> {
  List<ManagedImage> _items = const [];
  LibraryStats? _stats;
  final Set<String> _marked = {};
  bool _loading = true;
  bool _busy = false;
  String? _status;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final items = await widget.storage.managedImages();
      final stats = await widget.images.stats();
      if (!mounted) return;
      setState(() {
        _items = items;
        _stats = stats;
        _loading = false;
        _marked.removeWhere((id) => !items.any((i) => i.id == id));
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _status = "Couldn't read the images";
        });
      }
    }
  }

  List<ManagedImage> get _chosen => [
    for (final i in _items)
      if (_marked.contains(i.id)) i,
  ];

  void _toggle(String id) => setState(() {
    if (!_marked.remove(id)) _marked.add(id);
  });

  Future<void> _delete() async {
    final chosen = _chosen;
    if (chosen.isEmpty || _busy) return;
    final bytes = chosen.fold<int>(0, (s, i) => s + i.bytes);
    final inScenes = chosen.where((i) => i.scenes > 0).length;
    final n = chosen.length;
    final warn = StringBuffer();
    if (inScenes > 0) {
      warn.write(
        inScenes == 1
            ? ' 1 is used in a saved scene and will show as missing there.'
            : ' $inScenes are used in saved scenes and will show as missing '
                  'there.',
      );
    }
    if (chosen.any((i) => i.onScreen)) warn.write(' One is on screen now.');
    final ok = await showTvConfirm(
      context,
      message:
          '${n == 1 ? 'Delete this image?' : 'Delete $n images?'} '
          'Frees ${formatBytes(bytes)}.$warn',
      confirmLabel: 'Delete',
      cancelLabel: 'Keep them',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      final deleted = await widget.storage.deleteImages([
        for (final i in chosen) i.id,
      ]);
      if (!mounted) return;
      _marked.clear();
      _status = deleted.length == 1
          ? 'Deleted 1 image'
          : 'Deleted ${deleted.length} images';
      await _load();
    } catch (_) {
      if (mounted) setState(() => _status = "Couldn't delete. Try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final stats = _stats;
    final n = _marked.length;
    final bytes = _chosen.fold<int>(0, (s, i) => s + i.bytes);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const TvPanelTitle('Images'),
        if (stats != null)
          Text(
            '${formatBytes(stats.bytes)} of ${formatBytes(widget.images.limits.maxBytes)}'
            ' · ${stats.count} of ${widget.images.limits.maxCount} images',
            key: const ValueKey('images-usage'),
            style: const TextStyle(fontSize: 20, color: TvColors.textMid),
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            TvButton(
              key: const ValueKey('images-delete'),
              label: n == 0 ? 'Delete marked' : 'Delete $n marked',
              icon: Icons.delete_outline,
              primary: n > 0,
              onTap: n == 0 || _busy ? null : _delete,
            ),
            TvButton(
              key: const ValueKey('images-mark-all'),
              label: n == _items.length && n > 0 ? 'Clear marks' : 'Mark all',
              onTap: _items.isEmpty
                  ? null
                  : () => setState(() {
                      if (n == _items.length) {
                        _marked.clear();
                      } else {
                        _marked.addAll(_items.map((i) => i.id));
                      }
                    }),
            ),
          ],
        ),
        if (n > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Frees ${formatBytes(bytes)}',
              key: const ValueKey('images-frees'),
              style: const TextStyle(fontSize: 20),
            ),
          ),
        if (_status != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _status!,
              key: const ValueKey('images-status'),
              style: const TextStyle(fontSize: 20),
            ),
          ),
        const SizedBox(height: 12),
        Expanded(child: _grid()),
      ],
    );
  }

  Widget _grid() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_items.isEmpty) {
      return const Text(
        'No images on the TV',
        key: ValueKey('images-empty'),
        style: TextStyle(fontSize: 22),
      );
    }
    return FocusTraversalGroup(
      child: GridView.builder(
        key: const ValueKey('images-grid'),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 1.05,
        ),
        itemCount: _items.length,
        itemBuilder: (context, i) => _cell(_items[i]),
      ),
    );
  }

  Widget _cell(ManagedImage item) {
    final marked = _marked.contains(item.id);
    return TvFocusable(
      key: ValueKey('img-cell-${item.id}'),
      onTap: () => _toggle(item.id),
      focusedColor: TvColors.focusFill,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.file(
            widget.images.fileFor(item.id, 'thumb'),
            fit: BoxFit.cover,
            cacheWidth: 320,
            errorBuilder: (_, _, _) => const ColoredBox(color: TvColors.row),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              color: TvColors.veil,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Text(
                '${item.w}×${item.h} · ${formatBytes(item.bytes)}'
                '${item.onScreen ? ' · On screen' : ''}'
                '${item.scenes > 0 ? ' · ${item.scenes} scene${item.scenes == 1 ? '' : 's'}' : ''}',
                key: ValueKey('img-info-${item.id}'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TvText.caption.copyWith(color: Colors.white),
              ),
            ),
          ),
          if (marked)
            Positioned(
              key: ValueKey('img-mark-${item.id}'),
              top: 6,
              right: 6,
              child: const CircleAvatar(
                radius: 16,
                backgroundColor: TvColors.accent,
                child: Icon(Icons.check, size: 22),
              ),
            ),
        ],
      ),
    );
  }
}
