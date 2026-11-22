import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../lan/protocol.dart';
import '../db/hub_database.dart';
import '../server/hub_module.dart';
import 'image_store.dart';

final _sha256Re = RegExp(r'^[0-9a-f]{64}$');

/// Items per `library.list` page.
const kLibraryPageSize = 60;

/// Most images one `library.delete {ids}` removes.
const int kMaxDeleteBatch = 200;

/// How the scenes use library images: what the scene shows now and how many
/// named scenes use each image.
typedef ImageUsageLookup =
    Future<Map<String, ({bool onScreen, int scenes})>> Function();

/// TV image library (connection spec 7.5, 9).
///
/// - snapshot: `{count}`
/// - `image.exists {sha256}` -> `{id?}`
/// - `library.list {view: recent|favourites|album, albumId?, q?, sort?:
///   added|size|name, cursor?, limit?}` -> `{items:[{id,name,w,h,favourite,
///   bytes,onScreen,scenes}], next?}` (`size` largest first, `name` A to Z;
///   `onScreen` when the scene shows it, `scenes` the named scenes using it)
/// - `library.rename {id,name}`, `library.favourite {id,on}`: event
///   `library.updated {id,name,favourite}`
/// - `library.albums` -> `{albums:[{id,name,count}]}`; `album.create`,
///   `album.rename`, `album.delete`, `album.add`, `album.remove`: event
///   `library.albums.changed`
/// - `library.stats` -> `{count,bytes,maxCount,maxBytes}`
/// - `library.delete {id}` or `{ids: [..]}` (up to [kMaxDeleteBatch]) and
///   `library.cleanup {}` (owner only): event `library.deleted {id}` per
///   image; `ids` skips unknown ones and replies `{deleted: [ids]}`. Cleanup never deletes the current
///   image, favourites or album members, and never runs unasked.
/// - events `library.added {id, name, w, h}` and `library.full`
class LibraryModule implements HubModule {
  LibraryModule({
    required this.db,
    required this.store,
    this.currentImageId,
    this.onImageDeleted,
    this.beforeCleanupDelete,
    this.usage,
  }) {
    _sub = store.added.listen(_onAdded);
    _fullSub = store.full.listen((_) => _onFull());
  }

  final HubDatabase db;
  final ImageStore store;

  /// The image the scene shows right now (protected from cleanup).
  final String? Function()? currentImageId;

  /// Called after an image was deleted (the scene clears it when current).
  final Future<void> Function(String id)? onImageDeleted;

  /// Which images the scene and the named scenes use (the manage view).
  final ImageUsageLookup? usage;

  /// Test hook: runs after a cleanup candidate was picked, right before the
  /// protection re-check and the delete.
  @visibleForTesting
  final Future<void> Function(String id)? beforeCleanupDelete;

  final _events = StreamController<HubOutboundEvent>.broadcast();
  StreamSubscription<StoredImage>? _sub;
  StreamSubscription<void>? _fullSub;
  final Random _random = Random.secure();

  @override
  String get id => 'library';

  @override
  Stream<HubOutboundEvent> get events => _events.stream;

  @override
  Map<String, HubHandlerSpec> get handlers => {
    'image.exists': HubHandlerSpec(handler: _exists),
    'library.list': HubHandlerSpec(handler: _list),
    'library.rename': HubHandlerSpec(handler: _rename),
    'library.favourite': HubHandlerSpec(handler: _favourite),
    'library.albums': HubHandlerSpec(handler: _albums),
    'library.stats': HubHandlerSpec(handler: (_) async => _statsJson()),
    'library.delete': HubHandlerSpec(requireOwner: true, handler: _delete),
    'library.cleanup': HubHandlerSpec(
      requireOwner: true,
      handler: (_) => cleanup(),
    ),
    'album.create': HubHandlerSpec(handler: _albumCreate),
    'album.rename': HubHandlerSpec(handler: _albumRename),
    'album.delete': HubHandlerSpec(handler: _albumDelete),
    'album.add': HubHandlerSpec(handler: _albumAdd),
    'album.remove': HubHandlerSpec(handler: _albumRemove),
  };

  @override
  Future<Map<String, Object?>> snapshotFor(DeviceInfo device) async => {
    'count': await db.imageCount(),
  };

  @override
  Future<void> onPresenceChanged(Set<String> onlineDeviceIds) async {}

  void _emit(String kind, Map<String, Object?> data) {
    if (_events.isClosed) return;
    _events.add(HubOutboundEvent.broadcast(module: id, kind: kind, data: data));
  }

  void _onAdded(StoredImage image) =>
      _emit('library.added', image.toAddedJson());

  void _onFull() {
    _statsJson()
        .then((s) => _emit('library.full', s))
        .catchError((Object _) {});
  }

  Future<Map<String, Object?>> _statsJson() async {
    final s = await store.stats();
    return {
      'count': s.count,
      'bytes': s.bytes,
      'maxCount': store.limits.maxCount,
      'maxBytes': store.limits.maxBytes,
    };
  }

  // ---- Argument helpers ----

  String _str(HubCall call, String key) {
    final v = call.args[key];
    if (v is! String || v.isEmpty) {
      throw HubError(HubErrorCode.invalid, '$key is missing');
    }
    return v;
  }

  String _name(HubCall call, String key) {
    final v = call.args[key];
    final name = v is String ? v.trim() : '';
    if (name.isEmpty || name.runes.length > 80) {
      throw const HubError(
        HubErrorCode.invalid,
        'Name must be 1-80 characters',
      );
    }
    return name;
  }

  List<String> _ids(HubCall call) {
    final v = call.args['imageIds'];
    if (v is! List ||
        v.isEmpty ||
        v.length > 1000 ||
        v.any((e) => e is! String)) {
      throw const HubError(HubErrorCode.invalid, 'imageIds must be a list');
    }
    return v.cast<String>();
  }

  Future<ImageRow> _image(String imageId) async {
    final row = await db.imageById(imageId);
    if (row == null) {
      throw const HubError(HubErrorCode.notFound, 'Unknown image');
    }
    return row;
  }

  Future<AlbumRow> _album(String albumId) async {
    final row = await db.albumById(albumId);
    if (row == null) {
      throw const HubError(HubErrorCode.notFound, 'Unknown album');
    }
    return row;
  }

  // ---- Handlers ----

  Future<Object?> _exists(HubCall call) async {
    final raw = call.args['sha256'];
    final sha = raw is String ? raw.toLowerCase() : '';
    if (!_sha256Re.hasMatch(sha)) {
      throw const HubError(HubErrorCode.invalid, 'sha256 must be 64 hex chars');
    }
    final found = await store.bySha256(sha);
    return found == null ? <String, Object?>{} : {'id': found.id};
  }

  Future<Object?> _list(HubCall call) async {
    final view = call.args['view'] ?? 'recent';
    if (view is! String ||
        !const ['recent', 'favourites', 'album'].contains(view)) {
      throw const HubError(HubErrorCode.invalid, 'Unknown view');
    }
    String? albumId;
    if (view == 'album') {
      albumId = _str(call, 'albumId');
      await _album(albumId);
    }
    final rawQ = call.args['q'];
    if (rawQ != null && rawQ is! String) {
      throw const HubError(HubErrorCode.invalid, 'q must be text');
    }
    var offset = 0;
    final cursor = call.args['cursor'];
    if (cursor != null) {
      final parsed = cursor is String ? int.tryParse(cursor) : null;
      if (parsed == null || parsed < 0) {
        throw const HubError(HubErrorCode.invalid, 'Bad cursor');
      }
      offset = parsed;
    }
    var limit = kLibraryPageSize;
    final rawLimit = call.args['limit'];
    if (rawLimit != null) {
      if (rawLimit is! int || rawLimit < 1) {
        throw const HubError(HubErrorCode.invalid, 'Bad limit');
      }
      limit = min(rawLimit, kLibraryPageSize);
    }
    final sort = call.args['sort'] ?? 'added';
    if (sort is! String || !const ['added', 'size', 'name'].contains(sort)) {
      throw const HubError(HubErrorCode.invalid, 'Unknown sort');
    }
    final rows = await db.listImages(
      view: view,
      albumId: albumId,
      q: rawQ as String?,
    );
    if (sort == 'size') {
      rows.sort((a, b) => b.bytes.compareTo(a.bytes));
    } else if (sort == 'name') {
      rows.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    }
    final page = rows.skip(offset).take(limit).toList();
    final used = await _usage();
    final end = offset + page.length;
    return {
      'items': [
        for (final r in page)
          {
            'id': r.id,
            'name': r.name,
            'w': r.w,
            'h': r.h,
            'favourite': r.favourite,
            'bytes': r.bytes,
            'onScreen': used[r.id]?.onScreen ?? false,
            'scenes': used[r.id]?.scenes ?? 0,
          },
      ],
      if (end < rows.length) 'next': '$end',
    };
  }

  Future<Map<String, ({bool onScreen, int scenes})>> _usage() async {
    try {
      return await usage?.call() ?? const {};
    } catch (_) {
      return const {};
    }
  }

  Future<Object?> _rename(HubCall call) async {
    final imageId = _str(call, 'id');
    final name = _name(call, 'name');
    final row = await _image(imageId);
    await db.renameImage(imageId, name);
    _emit('library.updated', {
      'id': imageId,
      'name': name,
      'favourite': row.favourite,
    });
    return null;
  }

  Future<Object?> _favourite(HubCall call) async {
    final imageId = _str(call, 'id');
    final on = call.args['on'];
    if (on is! bool) {
      throw const HubError(HubErrorCode.invalid, 'on must be true or false');
    }
    final row = await _image(imageId);
    await db.setFavourite(imageId, on);
    _emit('library.updated', {
      'id': imageId,
      'name': row.name,
      'favourite': on,
    });
    return null;
  }

  Future<Object?> _albums(HubCall call) async => {
    'albums': [
      for (final a in await db.albumsWithCounts())
        {'id': a.id, 'name': a.name, 'count': a.count},
    ],
  };

  Future<Object?> _albumCreate(HubCall call) async {
    final name = _name(call, 'name');
    final albumId =
        'alb_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
        '${_random.nextInt(1 << 20).toRadixString(36)}';
    await db.insertAlbum(
      id: albumId,
      name: name,
      nowMs: DateTime.now().millisecondsSinceEpoch,
    );
    _emit('library.albums.changed', {});
    return {'id': albumId};
  }

  Future<Object?> _albumRename(HubCall call) async {
    final albumId = _str(call, 'albumId');
    final name = _name(call, 'name');
    await _album(albumId);
    await db.renameAlbum(albumId, name);
    _emit('library.albums.changed', {});
    return null;
  }

  Future<Object?> _albumDelete(HubCall call) async {
    final albumId = _str(call, 'albumId');
    await _album(albumId);
    await db.deleteAlbum(albumId);
    _emit('library.albums.changed', {});
    return null;
  }

  Future<Object?> _albumAdd(HubCall call) async {
    final albumId = _str(call, 'albumId');
    final ids = _ids(call);
    await _album(albumId);
    final skipped = await db.addToAlbum(
      albumId,
      ids,
      DateTime.now().millisecondsSinceEpoch,
    );
    _emit('library.albums.changed', {});
    return {'skipped': skipped};
  }

  Future<Object?> _albumRemove(HubCall call) async {
    final albumId = _str(call, 'albumId');
    final ids = _ids(call);
    await _album(albumId);
    await db.removeFromAlbum(albumId, ids);
    _emit('library.albums.changed', {});
    return null;
  }

  /// Removes one image: files, rows, scene reference; then the events.
  Future<bool> _remove(String imageId) async {
    final wasMember = await db.imageInAnyAlbum(imageId);
    if (!await store.delete(imageId)) return false;
    try {
      await onImageDeleted?.call(imageId);
    } catch (_) {}
    _emit('library.deleted', {'id': imageId});
    if (wasMember) _emit('library.albums.changed', {});
    return true;
  }

  Future<Object?> _delete(HubCall call) async {
    final raw = call.args['ids'];
    if (raw != null) {
      if (raw is! List ||
          raw.isEmpty ||
          raw.length > kMaxDeleteBatch ||
          raw.any((e) => e is! String || e.isEmpty)) {
        throw const HubError(HubErrorCode.invalid, 'ids must be a list');
      }
      return {'deleted': await deleteImages(raw.cast<String>())};
    }
    final imageId = _str(call, 'id');
    await _image(imageId);
    await _remove(imageId);
    return null;
  }

  /// Removes the images in [ids] that exist (the manage view, phone or TV):
  /// one `library.deleted` event each. Returns the ids that were removed.
  Future<List<String>> deleteImages(Iterable<String> ids) async {
    final deleted = <String>[];
    for (final id in ids.toSet()) {
      if (await db.imageById(id) == null) continue;
      if (await _remove(id)) deleted.add(id);
    }
    return deleted;
  }

  /// Removes every image (TV remote "Delete all images"): files, rows, scene
  /// reference and one `library.deleted` event per image. Returns the count.
  Future<int> deleteAll() async {
    var n = 0;
    for (final row in await db.allImages()) {
      if (await _remove(row.id)) n++;
    }
    return n;
  }

  /// The cleanup behind `library.cleanup` and the TV's "Remove oldest
  /// unused": `{deleted: [ids], remaining: {count, bytes}}`.
  Future<Map<String, Object?>> cleanup() async {
    final limits = store.limits;
    final countTarget = limits.maxCount * LibraryLimits.cleanupTarget;
    final bytesTarget = limits.maxBytes * LibraryLimits.cleanupTarget;
    final stats = await store.stats();
    var count = stats.count;
    var bytes = stats.bytes;
    final deleted = <String>[];
    if (count >= countTarget || bytes >= bytesTarget) {
      for (final row in await db.removableImagesOldestFirst()) {
        if (count < countTarget && bytes < bytesTarget) break;
        await beforeCleanupDelete?.call(row.id);
        // The snapshot may be stale: a phone can have shown, favourited or
        // filed the image since. Look again right before deleting.
        final fresh = await db.imageById(row.id);
        if (fresh == null) continue;
        if (fresh.id == currentImageId?.call() ||
            fresh.favourite ||
            await db.imageInAnyAlbum(fresh.id)) {
          continue;
        }
        if (!await _remove(fresh.id)) continue;
        deleted.add(fresh.id);
        count--;
        bytes -= fresh.bytes;
      }
    }
    final left = await store.stats();
    return {
      'deleted': deleted,
      'remaining': {'count': left.count, 'bytes': left.bytes},
    };
  }

  @override
  Future<void> dispose() async {
    await _sub?.cancel();
    await _fullSub?.cancel();
    await _events.close();
  }
}
