import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../format_bytes.dart';
import '../../lan/protocol.dart';
import '../../tv/server/hub_module.dart';
import '../phone_controller.dart';
import '../theme/phone_theme.dart';

export '../../format_bytes.dart' show formatBytes;

/// Opens the storage manager: every image the TV holds with its size,
/// resolution and where it is used, to pick some and delete them. Owner only.
Future<void> showManageSheet(
  BuildContext context,
  PhoneAppController controller,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (ctx) => FractionallySizedBox(
    heightFactor: 0.92,
    child: ManageSheet(controller: controller),
  ),
);

enum _Sort { added, size, name }

/// The storage manager. Host it in a bottom sheet ([showManageSheet]).
class ManageSheet extends StatefulWidget {
  const ManageSheet({super.key, required this.controller});

  final PhoneAppController controller;

  @override
  State<ManageSheet> createState() => _ManageSheetState();
}

class _ManageSheetState extends State<ManageSheet> {
  PhoneAppController get _c => widget.controller;

  _Sort _sort = _Sort.added;
  List<LibraryItem> _items = const [];
  LibraryStats? _stats;
  final Set<String> _selected = {};
  bool _loading = true;
  bool _busy = false;
  String? _error;
  int _generation = 0;
  final _messenger = GlobalKey<ScaffoldMessengerState>();

  @override
  void initState() {
    super.initState();
    _c.libraryRevision.addListener(_reload);
    unawaited(_reload());
  }

  @override
  void dispose() {
    _c.libraryRevision.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    final gen = ++_generation;
    if (mounted) setState(() => _error = null);
    try {
      final all = <LibraryItem>[];
      String? cursor;
      do {
        final page = await _c.libraryList(
          sort: switch (_sort) {
            _Sort.added => 'added',
            _Sort.size => 'size',
            _Sort.name => 'name',
          },
          cursor: cursor,
        );
        all.addAll(page.items);
        cursor = page.next;
      } while (cursor != null && all.length < 5000);
      final stats = await _c.libraryStats();
      if (!mounted || gen != _generation) return;
      setState(() {
        _items = all;
        _stats = stats;
        _loading = false;
        _selected.removeWhere((id) => !all.any((i) => i.id == id));
      });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        _error = e is HubError && e.code == HubErrorCode.forbidden
            ? 'Only the owner can manage storage'
            : "Couldn't reach the TV. Try again.";
      });
    }
  }

  void _toast(String text) {
    if (!mounted) return;
    _messenger.currentState?.showSnackBar(SnackBar(content: Text(text)));
  }

  List<LibraryItem> get _chosen => [
    for (final i in _items)
      if (_selected.contains(i.id)) i,
  ];

  int get _chosenBytes => _chosen.fold(0, (sum, i) => sum + i.bytes);

  void _toggle(LibraryItem item) => setState(() {
    if (!_selected.remove(item.id)) _selected.add(item.id);
  });

  Future<void> _delete() async {
    final chosen = _chosen;
    if (chosen.isEmpty || _busy) return;
    final inScenes = chosen.where((i) => i.scenes > 0).length;
    final onScreen = chosen.any((i) => i.onScreen);
    final n = chosen.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          n == 1
              ? 'Delete this image? Frees ${formatBytes(_chosenBytes)}.'
              : 'Delete $n images? Frees ${formatBytes(_chosenBytes)}.',
          key: const ValueKey('manage-confirm-title'),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('They are removed from the TV for good.'),
            if (inScenes > 0)
              Padding(
                padding: const EdgeInsets.only(top: Gap.s),
                child: Text(
                  inScenes == 1
                      ? '1 is used in a saved scene. It will show as missing there.'
                      : '$inScenes are used in saved scenes. They will show as '
                            'missing there.',
                  key: const ValueKey('manage-confirm-scenes'),
                ),
              ),
            if (onScreen)
              const Padding(
                padding: EdgeInsets.only(top: Gap.s),
                child: Text(
                  'One is on the TV screen now.',
                  key: ValueKey('manage-confirm-onscreen'),
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            key: const ValueKey('manage-confirm-cancel'),
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep them'),
          ),
          FilledButton(
            key: const ValueKey('manage-confirm-delete'),
            style: FilledButton.styleFrom(
              backgroundColor: DarkroomColors.dark.dangerFill,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(n == 1 ? 'Delete image' : 'Delete $n images'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final deleted = await _c.deleteImages([for (final i in chosen) i.id]);
      if (!mounted) return;
      setState(_selected.clear);
      _toast(
        deleted.length == 1
            ? 'Deleted 1 image'
            : 'Deleted ${deleted.length} images',
      );
      await _reload();
    } catch (e) {
      _toast(
        e is HubError && e.code == HubErrorCode.forbidden
            ? 'Only the owner can delete images'
            : "Couldn't delete. Try again.",
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _setSort(_Sort sort) {
    if (sort == _sort) return;
    setState(() {
      _sort = sort;
      _loading = true;
    });
    unawaited(_reload());
  }

  @override
  Widget build(BuildContext context) => ScaffoldMessenger(
    key: _messenger,
    child: Scaffold(
      body: Column(
        children: [
          _header(context),
          Expanded(child: _body(context)),
          _footer(context),
        ],
      ),
    ),
  );

  Widget _header(BuildContext context) {
    final stats = _stats;
    final theme = Theme.of(context);
    final fraction = stats == null || stats.maxBytes <= 0
        ? 0.0
        : (stats.bytes / stats.maxBytes).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.m, Gap.m, Gap.m, Gap.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Manage storage', style: DarkroomText.title),
              ),
              IconButton(
                key: const ValueKey('manage-close'),
                tooltip: 'Close',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.maybePop(context),
              ),
            ],
          ),
          if (stats != null)
            Container(
              padding: const EdgeInsets.all(Gap.m),
              decoration: BoxDecoration(
                color: Neutral.i150,
                borderRadius: BorderRadius.circular(Radii.l),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    formatBytes(stats.bytes),
                    key: const ValueKey('manage-used'),
                    style: DarkroomText.numeric,
                  ),
                  Text(
                    '${formatBytes(stats.bytes)} of ${formatBytes(stats.maxBytes)} '
                    '· ${stats.count} of ${stats.maxCount} images',
                    key: const ValueKey('manage-usage'),
                    style: DarkroomText.label.copyWith(color: Neutral.i700),
                  ),
                  const SizedBox(height: Gap.s),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(Radii.pill),
                    child: LinearProgressIndicator(
                      key: const ValueKey('manage-bar'),
                      minHeight: 8,
                      value: fraction,
                      backgroundColor: Neutral.i300,
                      color: fraction >= 0.95
                          ? theme.colorScheme.error
                          : fraction >= 0.8
                          ? DarkroomColors.dark.warn
                          : theme.colorScheme.primary,
                    ),
                  ),
                  if (fraction >= 0.95) ...[
                    const SizedBox(height: Gap.s),
                    Row(
                      children: [
                        Icon(
                          Icons.error_outline,
                          size: 18,
                          color: theme.colorScheme.error,
                        ),
                        const SizedBox(width: Gap.xs),
                        Expanded(
                          child: Text(
                            'Storage is almost full. New images will not fit '
                            'until some are deleted.',
                            key: const ValueKey('manage-almost-full'),
                            style: DarkroomText.caption,
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          const SizedBox(height: Gap.s),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SegmentedButton<_Sort>(
                key: const ValueKey('manage-sort'),
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: _Sort.added,
                    label: Text('Newest'),
                    tooltip: 'By date added',
                  ),
                  ButtonSegment(
                    value: _Sort.size,
                    label: Text('Size'),
                    tooltip: 'Largest first',
                  ),
                  ButtonSegment(
                    value: _Sort.name,
                    label: Text('Name'),
                    tooltip: 'By name',
                  ),
                ],
                selected: {_sort},
                onSelectionChanged: (s) => _setSort(s.first),
              ),
              TextButton(
                key: const ValueKey('manage-select-all'),
                onPressed: _items.isEmpty
                    ? null
                    : () => setState(() {
                        if (_selected.length == _items.length) {
                          _selected.clear();
                        } else {
                          _selected.addAll(_items.map((i) => i.id));
                        }
                      }),
                child: Text(
                  _selected.length == _items.length && _items.isNotEmpty
                      ? 'Clear'
                      : 'Select all',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (_loading && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, key: const ValueKey('manage-error')),
            TextButton(onPressed: _reload, child: const Text('Try again')),
          ],
        ),
      );
    }
    if (_items.isEmpty) {
      return const Center(
        child: Text('The TV holds no images', key: ValueKey('manage-empty')),
      );
    }
    return ListView.builder(
      key: const ValueKey('manage-list'),
      itemCount: _items.length,
      itemBuilder: (context, i) {
        final item = _items[i];
        final picked = _selected.contains(item.id);
        return CheckboxListTile(
          key: ValueKey('manage-row-${item.id}'),
          value: picked,
          onChanged: (_) => _toggle(item),
          controlAffinity: ListTileControlAffinity.trailing,
          secondary: SizedBox(
            width: 56,
            height: 56,
            child: FutureBuilder<Uint8List?>(
              future: _c.thumbs.get(item.id),
              builder: (context, snap) {
                final bytes = snap.data;
                return bytes == null
                    ? const ColoredBox(color: Neutral.i200)
                    : Image.memory(bytes, fit: BoxFit.cover);
              },
            ),
          ),
          title: Text(item.name, overflow: TextOverflow.ellipsis),
          subtitle: Wrap(
            spacing: Gap.s,
            children: [
              Text('${item.w}×${item.h} · ${formatBytes(item.bytes)}'),
              if (item.onScreen)
                const Text(
                  'On screen',
                  key: ValueKey('badge-on-screen'),
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              if (item.scenes > 0)
                Text(
                  item.scenes == 1 ? 'In 1 scene' : 'In ${item.scenes} scenes',
                  key: ValueKey('badge-scenes-${item.id}'),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _footer(BuildContext context) {
    final n = _selected.length;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(Gap.m),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Deleting here removes the image from the TV and from every '
              'album and scene that uses it.',
              textAlign: TextAlign.center,
              style: DarkroomText.caption,
            ),
            const SizedBox(height: Gap.s),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const ValueKey('manage-delete'),
                style: FilledButton.styleFrom(
                  backgroundColor: DarkroomColors.dark.dangerFill,
                  foregroundColor: Colors.white,
                ),
                onPressed: n == 0 || _busy ? null : _delete,
                icon: const Icon(Icons.delete_outline),
                label: Text(
                  n == 0
                      ? 'Select images to delete'
                      : 'Delete $n (frees ${formatBytes(_chosenBytes)})',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
