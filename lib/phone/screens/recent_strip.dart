import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../library/library_sheet.dart';
import '../phone_controller.dart';
import '../theme/phone_theme.dart';

/// The last six pictures under the quick row. One tap puts a picture on the
/// TV without opening the Library, which has its own link here.
class RecentStrip extends StatefulWidget {
  const RecentStrip({
    super.key,
    required this.controller,
    required this.online,
  });

  final PhoneAppController controller;
  final bool online;

  @override
  State<RecentStrip> createState() => _RecentStripState();
}

class _RecentStripState extends State<RecentStrip> {
  static const _count = 6;
  List<LibraryItem> _items = const [];
  bool _loaded = false;
  int _gen = 0;

  PhoneAppController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _c.libraryRevision.addListener(_load);
    unawaited(_load());
  }

  @override
  void didUpdateWidget(RecentStrip old) {
    super.didUpdateWidget(old);
    if (widget.online && !old.online) unawaited(_load());
  }

  @override
  void dispose() {
    _c.libraryRevision.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    if (!widget.online) return;
    final gen = ++_gen;
    try {
      final page = await _c.libraryList();
      if (!mounted || gen != _gen) return;
      setState(() {
        _items = page.items.take(_count).toList();
        _loaded = true;
      });
    } catch (_) {
      if (mounted && gen == _gen) setState(() => _loaded = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.m, Gap.xs, Gap.m, Gap.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'RECENT',
                  style: DarkroomText.overline,
                  semanticsLabel: 'Recent pictures',
                ),
              ),
              TextButton(
                key: const ValueKey('recent-library'),
                onPressed: widget.online
                    ? () => showLibrarySheet(context, _c)
                    : null,
                child: const Text('Library'),
              ),
            ],
          ),
          SizedBox(
            height: 64,
            child: _items.isEmpty
                ? Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _loaded || !widget.online
                          ? 'No pictures yet'
                          : 'Loading...',
                      key: const ValueKey('recent-empty'),
                      style: DarkroomText.caption,
                    ),
                  )
                : ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _items.length,
                    separatorBuilder: (_, _) => const SizedBox(width: Gap.s),
                    itemBuilder: (context, i) => _Thumb(
                      key: ValueKey('recent-${_items[i].id}'),
                      item: _items[i],
                      controller: _c,
                      enabled: widget.online,
                      ring: scheme.primary,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({
    super.key,
    required this.item,
    required this.controller,
    required this.enabled,
    required this.ring,
  });

  final LibraryItem item;
  final PhoneAppController controller;
  final bool enabled;
  final Color ring;

  @override
  Widget build(BuildContext context) {
    final onScreen = controller.scene.imageId == item.id;
    return Semantics(
      button: true,
      enabled: enabled,
      label: 'Show ${item.name}',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: enabled ? () => controller.selectImage(item.id) : null,
        child: Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Radii.s),
            color: Neutral.i200,
            border: onScreen ? Border.all(color: ring, width: 2) : null,
          ),
          clipBehavior: Clip.antiAlias,
          child: FutureBuilder<Uint8List?>(
            future: controller.thumbs.get(item.id),
            initialData: controller.thumbs.peek(item.id),
            builder: (context, snap) {
              final bytes = snap.data;
              return bytes == null
                  ? const SizedBox.shrink()
                  : Image.memory(
                      bytes,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    );
            },
          ),
        ),
      ),
    );
  }
}
