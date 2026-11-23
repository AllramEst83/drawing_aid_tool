import 'dart:async';

import 'manage_sheet.dart';

import 'package:drawing_scene/drawing_scene.dart' show kTimerMaxPlaylist;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../lan/protocol.dart';
import '../../tv/server/hub_module.dart';
import '../phone_controller.dart';
import '../theme/phone_theme.dart';

/// Opens the library as a bottom sheet. Tapping an image shows it on the TV
/// and closes the sheet.
Future<void> showLibrarySheet(
  BuildContext context,
  PhoneAppController controller, {
  VoidCallback? onAdd,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (ctx) => FractionallySizedBox(
    heightFactor: 0.9,
    child: LibrarySheet(
      controller: controller,
      onAdd: onAdd == null
          ? null
          : () {
              _popIfCurrent(ctx);
              onAdd();
            },
      onShown: () => _popIfCurrent(ctx),
    ),
  ),
);

/// Opens the library in selection mode and returns the ids the user chose
/// (in the order they were picked), or null when the sheet was dismissed.
Future<List<String>?> showLibraryPicker(
  BuildContext context,
  PhoneAppController controller,
) => showModalBottomSheet<List<String>>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (ctx) => FractionallySizedBox(
    heightFactor: 0.9,
    child: LibrarySheet(
      controller: controller,
      onPicked: (ids) {
        // A double tap on "Use" must pop only once.
        if (ModalRoute.of(ctx)?.isCurrent ?? false) Navigator.pop(ctx, ids);
      },
    ),
  ),
);

/// Closes the sheet, but only while it is still the top route.
void _popIfCurrent(BuildContext sheetContext) {
  if (!sheetContext.mounted) return;
  if (ModalRoute.of(sheetContext)?.isCurrent ?? false) {
    Navigator.pop(sheetContext);
  }
}

/// "Library full" dialog. The owner gets the explicit "Remove oldest unused"
/// action; nothing is ever deleted without it.
Future<void> showLibraryFullDialog(
  BuildContext context,
  PhoneAppController controller,
) => showDialog<void>(
  context: context,
  builder: (ctx) {
    final owner = controller.isOwner;
    return AlertDialog(
      title: const Text('Library full'),
      content: Text(
        owner
            ? 'The TV has no room for more images. Nothing was deleted. You '
                  'can remove the oldest images that are not favourites, not '
                  'in an album and not showing now.'
            : 'The TV has no room for more images. Ask the owner to free '
                  'space.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Close'),
        ),
        if (owner)
          FilledButton(
            key: const ValueKey('remove-oldest'),
            onPressed: () {
              Navigator.pop(ctx);
              unawaited(() async {
                final deleted = await runLibraryCleanup(context, controller);
                if (deleted != null && deleted.isNotEmpty) {
                  retryFullUploads(controller);
                }
              }());
            },
            child: const Text('Remove oldest unused'),
          ),
      ],
    );
  },
);

/// Tries again every upload the TV refused for lack of space.
void retryFullUploads(PhoneAppController controller) {
  for (final item in [...controller.uploader.items]) {
    if (item.libraryFull) controller.uploader.retry(item);
  }
}

/// Runs the owner's cleanup and reports the outcome in a snack bar. Returns
/// the deleted ids, or null when the request failed.
Future<List<String>?> runLibraryCleanup(
  BuildContext context,
  PhoneAppController controller,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  String text;
  List<String>? deleted;
  try {
    deleted = await controller.cleanupLibrary();
    text = deleted.isEmpty
        ? 'Nothing to remove: every image is a favourite, in an album or '
              'showing now'
        : 'Removed ${deleted.length} ${deleted.length == 1 ? 'image' : 'images'}';
  } catch (e) {
    text = _errorText(e);
  }
  messenger?.showSnackBar(SnackBar(content: Text(text)));
  return deleted;
}

String _errorText(Object e) {
  if (e is HubError) {
    if (e.code == 'forbidden') return 'Only the owner can do this';
    if (e.code == 'not_found') return 'That item is gone';
    final m = e.message;
    if (m != null && m.isNotEmpty) return m;
  }
  return "Couldn't reach the TV. Try again.";
}

enum _Tab { recent, favourites, albums }

/// The library browser: Recent, Favourites and Albums tabs, name search, a
/// thumbnail grid, a long-press menu and multi-select. Host it in a bottom
/// sheet ([showLibrarySheet]) or anywhere else.
class LibrarySheet extends StatefulWidget {
  const LibrarySheet({
    super.key,
    required this.controller,
    this.onShown,
    this.onAdd,
    this.onPicked,
  });

  final PhoneAppController controller;

  /// Selection mode: tapping toggles images and a "Use" button hands the
  /// chosen ids to this callback. Nothing is sent to the TV.
  final void Function(List<String> ids)? onPicked;

  /// Called after an image was tapped and sent to the TV.
  final VoidCallback? onShown;

  /// Shows a "+" button that starts adding images.
  final VoidCallback? onAdd;

  @override
  State<LibrarySheet> createState() => _LibrarySheetState();
}

class _LibrarySheetState extends State<LibrarySheet> {
  PhoneAppController get _c => widget.controller;

  _Tab _tab = _Tab.recent;
  LibraryAlbum? _album;
  List<LibraryAlbum> _albums = const [];
  List<LibraryItem> _items = const [];
  String? _next;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  String _query = '';
  Timer? _debounce;
  int _generation = 0;
  final Set<String> _selected = {};
  final _scroll = ScrollController();
  final _search = TextEditingController();
  final _messenger = GlobalKey<ScaffoldMessengerState>();

  bool get _inAlbumList => _tab == _Tab.albums && _album == null;
  bool get _selecting => _selected.isNotEmpty;
  bool get _picking => widget.onPicked != null;

  @override
  void initState() {
    super.initState();
    _c.libraryRevision.addListener(_reload);
    _scroll.addListener(_onScroll);
    _reload();
  }

  @override
  void dispose() {
    _c.libraryRevision.removeListener(_reload);
    _debounce?.cancel();
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scroll.hasClients &&
        _scroll.position.extentAfter < 300 &&
        _next != null) {
      unawaited(_loadMore());
    }
  }

  Future<void> _reload() async {
    final gen = ++_generation;
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      if (_inAlbumList) {
        final albums = await _c.libraryAlbums();
        if (!mounted || gen != _generation) return;
        setState(() {
          _albums = albums;
          _items = const [];
          _next = null;
          _loading = false;
        });
        return;
      }
      final page = await _c.libraryList(
        view: switch (_tab) {
          _Tab.recent => 'recent',
          _Tab.favourites => 'favourites',
          _Tab.albums => 'album',
        },
        albumId: _album?.id,
        q: _query,
      );
      if (!mounted || gen != _generation) return;
      setState(() {
        _items = _fresh(page.items, const []);
        _next = page.next;
        _loading = false;
        if (!_picking) {
          _selected.removeWhere((id) => !page.items.any((i) => i.id == id));
        }
      });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      if (e is HubError && e.code == 'not_found' && _album != null) {
        // The open album was deleted elsewhere.
        _album = null;
        unawaited(_reload());
        return;
      }
      setState(() {
        _loading = false;
        _error = _errorText(e);
      });
    }
  }

  Future<void> _loadMore() async {
    final cursor = _next;
    if (cursor == null || _loadingMore || _loading) return;
    final gen = _generation;
    setState(() => _loadingMore = true);
    try {
      final page = await _c.libraryList(
        view: switch (_tab) {
          _Tab.recent => 'recent',
          _Tab.favourites => 'favourites',
          _Tab.albums => 'album',
        },
        albumId: _album?.id,
        q: _query,
        cursor: cursor,
      );
      if (!mounted || gen != _generation) return;
      setState(() {
        _items = [..._items, ..._fresh(page.items, _items)];
        _next = page.next;
      });
    } catch (_) {
      // The next scroll tries again.
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  /// Page items without empty ids and without ones already shown.
  List<LibraryItem> _fresh(
    List<LibraryItem> page,
    Iterable<LibraryItem> existing,
  ) {
    final seen = {for (final i in existing) i.id};
    return [
      for (final i in page)
        if (i.id.isNotEmpty && seen.add(i.id)) i,
    ];
  }

  void _setTab(_Tab tab) {
    if (tab == _tab && _album == null) return;
    setState(() {
      _tab = tab;
      _album = null;
      _items = const [];
      _albums = const [];
      _next = null;
      if (!_picking) _selected.clear();
    });
    unawaited(_reload());
  }

  void _onSearch(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted || text == _query) return;
      _query = text;
      unawaited(_reload());
    });
  }

  void _toast(String text) {
    if (!mounted) return;
    _messenger.currentState?.showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _guard(Future<void> Function() action) async {
    try {
      await action();
      // The TV's event reloads too; this keeps the list right if it is late.
      if (mounted) unawaited(_reload());
    } catch (e) {
      _toast(_errorText(e));
    }
  }

  // ---- Actions ----

  Future<void> _tap(LibraryItem item) async {
    if (_selecting || _picking) {
      _toggle(item);
      return;
    }
    final ok = await _c.selectImage(item.id);
    if (!mounted) return;
    if (!ok) {
      _toast("Couldn't show that image. Try again.");
      return;
    }
    widget.onShown?.call();
  }

  void _toggle(LibraryItem item) => setState(() {
    if (!_selected.remove(item.id)) _selected.add(item.id);
  });

  Future<String?> _askName(String title, String initial, String action) {
    if (!mounted) return Future.value();
    return showDialog<String>(
      context: context,
      builder: (ctx) =>
          _NameDialog(title: title, initial: initial, action: action),
    );
  }

  Future<bool> _confirm(String title, String body, String action) async {
    if (!mounted) return false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _rename(LibraryItem item) async {
    final name = await _askName('Rename image', item.name, 'Rename');
    if (name == null) return;
    await _guard(() => _c.renameImage(item.id, name));
  }

  Future<void> _favourite(Iterable<LibraryItem> items, bool on) =>
      _guard(() async {
        for (final i in items) {
          if (i.favourite != on) await _c.setFavourite(i.id, on);
        }
        if (mounted) setState(_selected.clear);
      });

  Future<void> _delete(List<LibraryItem> items) async {
    final n = items.length;
    final ok = await _confirm(
      n == 1 ? 'Delete this image?' : 'Delete $n images?',
      'This removes ${n == 1 ? 'it' : 'them'} from the TV library for '
          'good.',
      'Delete',
    );
    if (!ok) return;
    await _guard(() async {
      for (final i in items) {
        try {
          await _c.deleteImage(i.id);
        } on HubError catch (e) {
          if (e.code != HubErrorCode.notFound) rethrow;
          // Already gone (deleted elsewhere): carry on with the rest.
        }
      }
      if (mounted) setState(_selected.clear);
    });
  }

  Future<void> _addToAlbum(List<LibraryItem> items) async {
    List<LibraryAlbum> albums;
    try {
      albums = await _c.libraryAlbums();
    } catch (e) {
      _toast(_errorText(e));
      return;
    }
    if (!mounted) return;
    final choice = await showDialog<Object>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Add to album'),
        children: [
          for (final a in albums)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, a),
              child: Text('${a.name} (${a.count})'),
            ),
          SimpleDialogOption(
            key: const ValueKey('new-album-option'),
            onPressed: () => Navigator.pop(ctx, 'new'),
            child: const Text('New album...'),
          ),
        ],
      ),
    );
    if (choice == null) return;
    await _guard(() async {
      String albumId;
      if (choice is LibraryAlbum) {
        albumId = choice.id;
      } else {
        final name = await _askName('New album', '', 'Create');
        if (name == null) return;
        albumId = await _c.createAlbum(name);
      }
      await _c.addToAlbum(albumId, [for (final i in items) i.id]);
      if (mounted) setState(_selected.clear);
      _toast('Added to album');
    });
  }

  Future<void> _removeFromAlbum(List<LibraryItem> items) async {
    final album = _album;
    if (album == null) return;
    await _guard(() async {
      await _c.removeFromAlbum(album.id, [for (final i in items) i.id]);
      if (mounted) setState(_selected.clear);
    });
  }

  Future<void> _newAlbum() async {
    final name = await _askName('New album', '', 'Create');
    if (name == null) return;
    await _guard(() => _c.createAlbum(name));
  }

  Future<void> _renameAlbum(LibraryAlbum album) async {
    final name = await _askName('Rename album', album.name, 'Rename');
    if (name == null) return;
    await _guard(() => _c.renameAlbum(album.id, name));
  }

  Future<void> _deleteAlbum(LibraryAlbum album) async {
    final ok = await _confirm(
      'Delete album "${album.name}"?',
      'The images stay in the library.',
      'Delete album',
    );
    if (!ok) return;
    await _guard(() => _c.deleteAlbum(album.id));
  }

  Future<void> _menu(LibraryItem item) async {
    if (_selecting || _picking) {
      _toggle(item);
      return;
    }
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ListTileTheme(
          data: const ListTileThemeData(minTileHeight: 56),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: Text(
                    item.name,
                    overflow: TextOverflow.ellipsis,
                    style: DarkroomText.heading,
                  ),
                  subtitle: Text('${item.w} x ${item.h}'),
                ),
                if (_c.scene.imageId != null)
                  ListTile(
                    key: const ValueKey('menu-add-to-canvas'),
                    leading: const Icon(Icons.add_photo_alternate_outlined),
                    title: const Text('Add to canvas'),
                    subtitle: const Text(
                      'Build a composite from several pictures',
                    ),
                    onTap: () => Navigator.pop(ctx, 'canvas'),
                  ),
                ListTile(
                  leading: const Icon(Icons.edit),
                  title: const Text('Rename'),
                  onTap: () => Navigator.pop(ctx, 'rename'),
                ),
                ListTile(
                  leading: Icon(
                    item.favourite ? Icons.star : Icons.star_border,
                  ),
                  title: Text(
                    item.favourite
                        ? 'Remove from favourites'
                        : 'Add to favourites',
                  ),
                  onTap: () => Navigator.pop(ctx, 'favourite'),
                ),
                ListTile(
                  leading: const Icon(Icons.photo_album),
                  title: const Text('Add to album'),
                  onTap: () => Navigator.pop(ctx, 'album'),
                ),
                if (_album != null)
                  ListTile(
                    leading: const Icon(Icons.remove_circle_outline),
                    title: const Text('Remove from this album'),
                    onTap: () => Navigator.pop(ctx, 'unalbum'),
                  ),
                ListTile(
                  leading: const Icon(Icons.check_circle_outline),
                  title: const Text('Select several'),
                  onTap: () => Navigator.pop(ctx, 'select'),
                ),
                if (_c.isOwner) ...[
                  const Divider(height: 1),
                  ListTile(
                    leading: Icon(
                      Icons.delete_outline,
                      color: Theme.of(ctx).colorScheme.error,
                    ),
                    title: Text(
                      'Delete',
                      style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                    ),
                    onTap: () => Navigator.pop(ctx, 'delete'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    switch (action) {
      case 'canvas':
        final error = await _c.addToCanvas(item.id);
        if (!mounted) return;
        if (error != null) {
          _toast(error);
        } else {
          widget.onShown?.call();
        }
      case 'rename':
        await _rename(item);
      case 'favourite':
        await _favourite([item], !item.favourite);
      case 'album':
        await _addToAlbum([item]);
      case 'unalbum':
        await _removeFromAlbum([item]);
      case 'select':
        _toggle(item);
      case 'delete':
        await _delete([item]);
    }
  }

  // ---- UI ----

  List<LibraryItem> get _chosen => [
    for (final i in _items)
      if (_selected.contains(i.id)) i,
  ];

  @override
  Widget build(BuildContext context) => ScaffoldMessenger(
    key: _messenger,
    child: Scaffold(
      backgroundColor: Colors.transparent,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: SegmentedButton<_Tab>(
              key: const ValueKey('library-tabs'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: _Tab.recent, label: Text('Recent')),
                ButtonSegment(
                  value: _Tab.favourites,
                  label: Text('Favourites'),
                ),
                ButtonSegment(value: _Tab.albums, label: Text('Albums')),
              ],
              selected: {_tab},
              onSelectionChanged: (s) => _setTab(s.first),
            ),
          ),
          if (!_inAlbumList)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: TextField(
                key: const ValueKey('library-search'),
                controller: _search,
                textInputAction: TextInputAction.search,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search by name',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                onChanged: _onSearch,
              ),
            ),
          Expanded(child: _body()),
        ],
      ),
    ),
  );

  Widget _pickHeader() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Row(
      children: [
        IconButton(
          tooltip: 'Cancel',
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.maybePop(context),
        ),
        Expanded(
          child: Text(
            _selected.isEmpty
                ? 'Choose images'
                : '${_selected.length} selected',
            key: const ValueKey('selection-count'),
          ),
        ),
        TextButton(
          key: const ValueKey('library-select-all'),
          onPressed: _items.isEmpty
              ? null
              : () {
                  setState(() {
                    for (final i in _items) {
                      if (_selected.length >= kTimerMaxPlaylist) break;
                      _selected.add(i.id);
                    }
                  });
                  if (_next != null || _selected.length >= kTimerMaxPlaylist) {
                    _toast(
                      _selected.length >= kTimerMaxPlaylist
                          ? 'Selected the first $kTimerMaxPlaylist images'
                          : 'Selected the loaded images only',
                    );
                  }
                },
          child: const Text('Select all'),
        ),
        FilledButton(
          key: const ValueKey('library-pick-use'),
          onPressed: _selected.isEmpty
              ? null
              : () => widget.onPicked!(_selected.toList()),
          child: const Text('Use'),
        ),
        const SizedBox(width: 8),
      ],
    ),
  );

  Widget _header() {
    if (_picking) return _pickHeader();
    if (_selecting) {
      final chosen = _chosen;
      final allFav = chosen.isNotEmpty && chosen.every((i) => i.favourite);
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Cancel selection',
              icon: const Icon(Icons.close),
              onPressed: () => setState(_selected.clear),
            ),
            Expanded(
              child: Text(
                '${_selected.length} selected',
                key: const ValueKey('selection-count'),
              ),
            ),
            IconButton(
              tooltip: allFav ? 'Remove from favourites' : 'Add to favourites',
              icon: Icon(allFav ? Icons.star : Icons.star_border),
              onPressed: () => _favourite(chosen, !allFav),
            ),
            IconButton(
              tooltip: 'Add to album',
              icon: const Icon(Icons.photo_album),
              onPressed: () => _addToAlbum(chosen),
            ),
            if (_album != null)
              IconButton(
                tooltip: 'Remove from this album',
                icon: const Icon(Icons.remove_circle_outline),
                onPressed: () => _removeFromAlbum(chosen),
              ),
            if (_c.isOwner)
              IconButton(
                key: const ValueKey('delete-selected'),
                tooltip: 'Delete',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _delete(chosen),
              ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
      child: Row(
        children: [
          if (_album != null)
            IconButton(
              tooltip: 'Back to albums',
              icon: const Icon(Icons.arrow_back),
              onPressed: () => _setTab(_Tab.albums),
            ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                _album?.name ?? 'Library',
                style: Theme.of(context).textTheme.titleLarge,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          if (_c.isOwner && !_picking)
            IconButton(
              key: const ValueKey('library-manage'),
              tooltip: 'Manage storage',
              icon: const Icon(Icons.storage_outlined),
              onPressed: () => showManageSheet(context, _c),
            ),
          if (widget.onAdd != null)
            IconButton.filledTonal(
              key: const ValueKey('library-add'),
              tooltip: 'Add images',
              icon: const Icon(Icons.add),
              onPressed: widget.onAdd,
            ),
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading && _items.isEmpty && _albums.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!),
            TextButton(onPressed: _reload, child: const Text('Try again')),
          ],
        ),
      );
    }
    if (_inAlbumList) return _albumList();
    if (_items.isEmpty) {
      final text = _query.trim().isNotEmpty
          ? 'No images match "${_query.trim()}"'
          : switch (_tab) {
              _Tab.favourites =>
                'No favourites yet. Long-press an image to add one.',
              _Tab.albums => 'This album is empty.',
              _Tab.recent => 'No images yet. Tap + to add some.',
            };
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(text, textAlign: TextAlign.center),
        ),
      );
    }
    return GridView.builder(
      key: const ValueKey('library-grid'),
      controller: _scroll,
      padding: const EdgeInsets.all(8),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 6,
        crossAxisSpacing: 6,
      ),
      itemCount: _items.length,
      itemBuilder: (context, i) {
        final item = _items[i];
        return _Tile(
          key: ValueKey('tile-${item.id}'),
          item: item,
          controller: _c,
          selected: _selected.contains(item.id),
          selecting: _selecting,
          onTap: () => _tap(item),
          onLongPress: () => _menu(item),
        );
      },
    );
  }

  Widget _albumList() => GridView.count(
    padding: const EdgeInsets.all(Gap.m),
    crossAxisCount: 2,
    mainAxisSpacing: Gap.m,
    crossAxisSpacing: Gap.m,
    childAspectRatio: 0.85,
    children: [
      for (final a in _albums)
        InkWell(
          key: ValueKey('album-${a.id}'),
          borderRadius: BorderRadius.circular(Radii.m),
          onTap: () {
            setState(() {
              _album = a;
              _items = const [];
              _next = null;
              _selected.clear();
            });
            unawaited(_reload());
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: Neutral.i200,
                        borderRadius: BorderRadius.circular(Radii.m),
                      ),
                      child: const Icon(Icons.photo_album, size: 40),
                    ),
                    Positioned(
                      top: 0,
                      right: 0,
                      child: PopupMenuButton<String>(
                        tooltip: 'Album options',
                        onSelected: (v) =>
                            v == 'rename' ? _renameAlbum(a) : _deleteAlbum(a),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'rename', child: Text('Rename')),
                          PopupMenuItem(
                            value: 'delete',
                            child: Text('Delete album'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: Gap.xs),
              Text(a.name, style: DarkroomText.heading, maxLines: 1),
              Text(
                '${a.count} ${a.count == 1 ? 'image' : 'images'}',
                style: DarkroomText.caption,
              ),
            ],
          ),
        ),
      InkWell(
        key: const ValueKey('new-album'),
        borderRadius: BorderRadius.circular(Radii.m),
        onTap: _newAlbum,
        child: CustomPaint(
          painter: _DashedBorder(Neutral.i400, Radii.m),
          child: const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [Icon(Icons.add), Text('New album')],
            ),
          ),
        ),
      ),
      if (_albums.isEmpty) const SizedBox.shrink(),
    ],
  );
}

/// A dashed rounded outline: the "New album" tile, not a floating button.
class _DashedBorder extends CustomPainter {
  _DashedBorder(this.color, this.radius);

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
      );
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 12) {
        canvas.drawPath(m.extractPath(d, d + 6), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorder old) =>
      old.color != color || old.radius != radius;
}

class _Tile extends StatefulWidget {
  const _Tile({
    super.key,
    required this.item,
    required this.controller,
    required this.selected,
    required this.selecting,
    required this.onTap,
    required this.onLongPress,
  });

  final LibraryItem item;
  final PhoneAppController controller;
  final bool selected;
  final bool selecting;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  State<_Tile> createState() => _TileState();
}

class _TileState extends State<_Tile> {
  Future<Uint8List?>? _future;

  @override
  Widget build(BuildContext context) {
    final cache = widget.controller.thumbs;
    final cached = cache.peek(widget.item.id);
    _future ??= cached == null ? cache.get(widget.item.id) : null;
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: widget.item.name,
      button: true,
      child: InkWell(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: scheme.surfaceContainerHighest),
            if (cached != null)
              _img(cached)
            else
              FutureBuilder<Uint8List?>(
                future: _future,
                builder: (context, snap) {
                  final bytes = snap.data;
                  if (bytes != null) return _img(bytes);
                  if (snap.connectionState == ConnectionState.done) {
                    return Center(
                      child: IconButton(
                        tooltip: 'Reload thumbnail',
                        icon: const Icon(Icons.refresh),
                        onPressed: () => setState(() {
                          _future = cache.get(widget.item.id);
                        }),
                      ),
                    );
                  }
                  return const SizedBox.shrink();
                },
              ),
            if (widget.item.favourite)
              Positioned(
                top: 4,
                right: 4,
                child: Icon(
                  Icons.star,
                  color: DarkroomColors.dark.warn,
                  size: 20,
                ),
              ),
            if (widget.selecting)
              Positioned(
                top: 4,
                left: 4,
                child: Icon(
                  widget.selected
                      ? Icons.check_circle
                      : Icons.radio_button_unchecked,
                  color: widget.selected ? scheme.primary : Neutral.i700,
                ),
              ),
            if (widget.item.onScreen && !widget.selecting) ...[
              DecoratedBox(
                key: ValueKey('on-tv-${widget.item.id}'),
                decoration: BoxDecoration(
                  border: Border.all(color: scheme.primary, width: 2),
                ),
              ),
              Positioned(
                left: 4,
                bottom: 4,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xCC000000),
                    borderRadius: BorderRadius.circular(Radii.pill),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    child: Text('On TV', style: DarkroomText.caption),
                  ),
                ),
              ),
            ],
            if (widget.selected)
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: scheme.primary, width: 3),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _img(Uint8List bytes) =>
      Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true);
}

/// Name entry dialog that owns (and disposes) its text controller.
class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.initial,
    required this.action,
  });

  final String title;
  final String initial;
  final String action;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _text = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ok = _text.text.trim().isNotEmpty;
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _text,
        autofocus: true,
        maxLength: 80,
        inputFormatters: [LengthLimitingTextInputFormatter(80)],
        decoration: const InputDecoration(labelText: 'Name'),
        onChanged: (_) => setState(() {}),
        onSubmitted: ok ? (v) => Navigator.pop(context, v.trim()) : null,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: ok
              ? () => Navigator.pop(context, _text.text.trim())
              : null,
          child: Text(widget.action),
        ),
      ],
    );
  }
}
