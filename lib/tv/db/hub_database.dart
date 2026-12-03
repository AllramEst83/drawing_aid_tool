import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'hub_database.g.dart';

/// Computes a lowercase hex SHA-256 hash of a raw pairing token.
String hashToken(String rawToken) =>
    sha256.convert(utf8.encode(rawToken)).toString();

/// Constant-time comparison of two UTF-8 strings.
bool constantTimeEquals(String a, String b) {
  final ab = utf8.encode(a);
  final bb = utf8.encode(b);
  if (ab.length != bb.length) return false;
  var diff = 0;
  for (var i = 0; i < ab.length; i++) {
    diff |= ab[i] ^ bb[i];
  }
  return diff == 0;
}

@DataClassName('DeviceRow')
class Devices extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get role => text()(); // 'owner' | 'controller'
  IntColumn get createdAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('PairingRow')
class Pairings extends Table {
  TextColumn get tokenHash => text()();
  TextColumn get deviceId =>
      text().references(Devices, #id, onDelete: KeyAction.cascade)();
  TextColumn get clientName => text()();
  IntColumn get createdAt => integer()();
  IntColumn get lastSeenAt => integer()();

  @override
  Set<Column> get primaryKey => {tokenHash};
}

@DataClassName('ImageRow')
class Images extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get w => integer()();
  IntColumn get h => integer()();
  TextColumn get sha256 => text().unique()();
  IntColumn get bytes => integer()();
  IntColumn get createdAt => integer()();
  IntColumn get lastUsedAt => integer()();
  BoolColumn get favourite => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('AlbumRow')
class Albums extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('AlbumImageRow')
class AlbumImages extends Table {
  TextColumn get albumId =>
      text().references(Albums, #id, onDelete: KeyAction.cascade)();
  TextColumn get imageId =>
      text().references(Images, #id, onDelete: KeyAction.cascade)();
  IntColumn get addedAt => integer()();

  @override
  Set<Column> get primaryKey => {albumId, imageId};
}

/// The scene the TV shows: a single row (`id` is always 1).
@DataClassName('SceneStateRow')
class SceneStates extends Table {
  IntColumn get id => integer()();
  TextColumn get json => text()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Named scenes the user saved: the undoable scene fields as JSON.
@DataClassName('SavedSceneRow')
class SavedScenes extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get json => text()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(
  tables: [
    Devices,
    Pairings,
    Images,
    SceneStates,
    Albums,
    AlbumImages,
    SavedScenes,
  ],
)
class HubDatabase extends _$HubDatabase {
  HubDatabase(super.e);

  factory HubDatabase.open() =>
      HubDatabase(driftDatabase(name: 'drawing_aid_v1'));

  factory HubDatabase.inMemory() => HubDatabase(NativeDatabase.memory());

  @override
  int get schemaVersion => 5;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: (m, from, to) async {
      if (from < 2) await m.createTable(images);
      if (from < 3) await m.createTable(sceneStates);
      if (from < 4) {
        if (from >= 2) await m.addColumn(images, images.favourite);
        await m.createTable(albums);
        await m.createTable(albumImages);
      }
      if (from < 5) await m.createTable(savedScenes);
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  // ---- Devices ----

  Future<List<DeviceRow>> allDevices() =>
      (select(devices)..orderBy([(t) => OrderingTerm.asc(t.createdAt)])).get();

  /// Latest pairing activity per device id (epoch ms).
  Future<Map<String, int>> lastSeenByDevice() async {
    final out = <String, int>{};
    for (final p in await select(pairings).get()) {
      final old = out[p.deviceId];
      if (old == null || p.lastSeenAt > old) out[p.deviceId] = p.lastSeenAt;
    }
    return out;
  }

  Future<DeviceRow?> getDevice(String id) =>
      (select(devices)..where((t) => t.id.equals(id))).getSingleOrNull();

  /// Role for the next paired device: the first one is `owner`, the rest
  /// `controller`.
  Future<String> nextDeviceRole() async =>
      (await allDevices()).isEmpty ? 'owner' : 'controller';

  Future<void> insertDevice({
    required String id,
    required String name,
    required String role,
    required int nowMs,
  }) => into(devices).insertOnConflictUpdate(
    DevicesCompanion.insert(id: id, name: name, role: role, createdAt: nowMs),
  );

  Future<void> renameDevice(String id, String name) => (update(
    devices,
  )..where((t) => t.id.equals(id))).write(DevicesCompanion(name: Value(name)));

  /// Deletes the device and (by cascade) its pairings.
  Future<void> deleteDevice(String id) async {
    await (delete(pairings)..where((t) => t.deviceId.equals(id))).go();
    await (delete(devices)..where((t) => t.id.equals(id))).go();
  }

  // ---- Pairings ----

  Future<List<PairingRow>> allPairings() => select(pairings).get();

  Future<PairingRow?> verifyRawToken(String rawToken) async {
    final candidateHash = hashToken(rawToken);
    final rows = await select(pairings).get();
    PairingRow? matched;
    for (final row in rows) {
      if (constantTimeEquals(row.tokenHash, candidateHash)) {
        matched = row;
      }
    }
    return matched;
  }

  /// The pairing whose stored hash equals [tokenHash], if any.
  Future<PairingRow?> pairingByHash(String tokenHash) => (select(
    pairings,
  )..where((t) => t.tokenHash.equals(tokenHash))).getSingleOrNull();

  Future<void> insertPairing({
    required String rawToken,
    required String deviceId,
    required String clientName,
    required int nowMs,
  }) => into(pairings).insertOnConflictUpdate(
    PairingsCompanion.insert(
      tokenHash: hashToken(rawToken),
      deviceId: deviceId,
      clientName: clientName,
      createdAt: nowMs,
      lastSeenAt: nowMs,
    ),
  );

  Future<void> touchPairing(String tokenHash, int nowMs) =>
      (update(pairings)..where((t) => t.tokenHash.equals(tokenHash))).write(
        PairingsCompanion(lastSeenAt: Value(nowMs)),
      );

  Future<void> deleteAllPairings() async {
    await delete(pairings).go();
    await delete(devices).go();
  }

  // ---- Images ----

  Future<ImageRow?> imageById(String id) =>
      (select(images)..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<ImageRow?> imageBySha256(String sha) =>
      (select(images)..where((t) => t.sha256.equals(sha))).getSingleOrNull();

  Future<int> imageCount() async {
    final count = images.id.count();
    final row = await (selectOnly(images)..addColumns([count])).getSingle();
    return row.read(count) ?? 0;
  }

  Future<void> insertImage({
    required String id,
    required String name,
    required int w,
    required int h,
    required String sha256,
    required int bytes,
    required int nowMs,
  }) => into(images).insert(
    ImagesCompanion.insert(
      id: id,
      name: name,
      w: w,
      h: h,
      sha256: sha256,
      bytes: bytes,
      createdAt: nowMs,
      lastUsedAt: nowMs,
    ),
  );

  Future<void> touchImage(String id, int nowMs) =>
      (update(images)..where((t) => t.id.equals(id))).write(
        ImagesCompanion(lastUsedAt: Value(nowMs)),
      );

  Future<List<ImageRow>> allImages() => select(images).get();

  /// Images of one library view in display order. `recent` and `favourites`
  /// order by `lastUsedAt` then `createdAt` descending; an album orders by when
  /// the image was added to it (newest first). The name filter [q] is a
  /// case-insensitive substring match.
  Future<List<ImageRow>> listImages({
    required String view,
    String? albumId,
    String? q,
  }) async {
    final List<ImageRow> rows;
    if (view == 'album') {
      final query =
          select(images).join([
              innerJoin(albumImages, albumImages.imageId.equalsExp(images.id)),
            ])
            ..where(albumImages.albumId.equals(albumId ?? ''))
            ..orderBy([
              OrderingTerm.desc(albumImages.addedAt),
              OrderingTerm.desc(images.createdAt),
              OrderingTerm.desc(images.id),
            ]);
      rows = [for (final r in await query.get()) r.readTable(images)];
    } else {
      final query = select(images);
      if (view == 'favourites') query.where((t) => t.favourite.equals(true));
      query.orderBy([
        (t) => OrderingTerm.desc(t.lastUsedAt),
        (t) => OrderingTerm.desc(t.createdAt),
        (t) => OrderingTerm.desc(t.id),
      ]);
      rows = await query.get();
    }
    final needle = q?.trim().toLowerCase() ?? '';
    if (needle.isEmpty) return rows;
    return [
      for (final r in rows)
        if (r.name.toLowerCase().contains(needle)) r,
    ];
  }

  Future<void> renameImage(String id, String name) => (update(
    images,
  )..where((t) => t.id.equals(id))).write(ImagesCompanion(name: Value(name)));

  Future<void> setFavourite(String id, bool on) =>
      (update(images)..where((t) => t.id.equals(id))).write(
        ImagesCompanion(favourite: Value(on)),
      );

  /// Total stored bytes of all images.
  Future<int> imageBytes() async {
    final sum = images.bytes.sum();
    final row = await (selectOnly(images)..addColumns([sum])).getSingle();
    return row.read(sum) ?? 0;
  }

  /// Whether [id] belongs to at least one album.
  Future<bool> imageInAnyAlbum(String id) async {
    final rows = await (select(
      albumImages,
    )..where((t) => t.imageId.equals(id))).get();
    return rows.isNotEmpty;
  }

  /// Deletes the row and its album memberships.
  Future<void> deleteImageRow(String id) async {
    await (delete(albumImages)..where((t) => t.imageId.equals(id))).go();
    await (delete(images)..where((t) => t.id.equals(id))).go();
  }

  /// Images that may be removed to free space, oldest `lastUsedAt` first:
  /// not a favourite and not in any album.
  Future<List<ImageRow>> removableImagesOldestFirst() async {
    final members = (await select(
      albumImages,
    ).get()).map((r) => r.imageId).toSet();
    final rows =
        await (select(images)
              ..where((t) => t.favourite.equals(false))
              ..orderBy([
                (t) => OrderingTerm.asc(t.lastUsedAt),
                (t) => OrderingTerm.asc(t.createdAt),
                (t) => OrderingTerm.asc(t.id),
              ]))
            .get();
    return [
      for (final r in rows)
        if (!members.contains(r.id)) r,
    ];
  }

  // ---- Albums ----

  Future<AlbumRow?> albumById(String id) =>
      (select(albums)..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<void> insertAlbum({
    required String id,
    required String name,
    required int nowMs,
  }) =>
      into(albums)
          .insert(AlbumsCompanion.insert(id: id, name: name, createdAt: nowMs));

  Future<void> renameAlbum(String id, String name) => (update(
    albums,
  )..where((t) => t.id.equals(id))).write(AlbumsCompanion(name: Value(name)));

  Future<void> deleteAlbum(String id) async {
    await (delete(albumImages)..where((t) => t.albumId.equals(id))).go();
    await (delete(albums)..where((t) => t.id.equals(id))).go();
  }

  /// Adds the existing images among [imageIds] to the album (idempotent).
  /// Returns the ids that do not exist and were skipped.
  Future<List<String>> addToAlbum(
    String albumId,
    Iterable<String> imageIds,
    int nowMs,
  ) async {
    final wanted = imageIds.toSet().toList();
    final existing = <String>{};
    for (final chunk in _chunks(wanted)) {
      final rows = await (select(images)..where((t) => t.id.isIn(chunk))).get();
      existing.addAll(rows.map((r) => r.id));
    }
    for (final imageId in wanted) {
      if (!existing.contains(imageId)) continue;
      await into(albumImages).insert(
        AlbumImagesCompanion.insert(
          albumId: albumId,
          imageId: imageId,
          addedAt: nowMs,
        ),
        mode: InsertMode.insertOrIgnore,
      );
    }
    return [
      for (final id in wanted)
        if (!existing.contains(id)) id,
    ];
  }

  Future<void> removeFromAlbum(
    String albumId,
    Iterable<String> imageIds,
  ) async {
    for (final chunk in _chunks(imageIds.toSet().toList())) {
      await (delete(
        albumImages,
      )..where((t) => t.albumId.equals(albumId) & t.imageId.isIn(chunk))).go();
    }
  }

  /// Batches of at most 500 so a statement stays under SQLite's variable limit.
  static Iterable<List<String>> _chunks(List<String> ids) sync* {
    for (var i = 0; i < ids.length; i += 500) {
      yield ids.sublist(i, i + 500 > ids.length ? ids.length : i + 500);
    }
  }

  /// Albums with their image counts, oldest first.
  Future<List<({String id, String name, int count})>> albumsWithCounts() async {
    final all = await (select(
      albums,
    )..orderBy([(t) => OrderingTerm.asc(t.createdAt)])).get();
    final links = await select(albumImages).get();
    final counts = <String, int>{};
    for (final l in links) {
      counts[l.albumId] = (counts[l.albumId] ?? 0) + 1;
    }
    return [
      for (final a in all) (id: a.id, name: a.name, count: counts[a.id] ?? 0),
    ];
  }

  // ---- Scene ----

  /// The saved scene JSON, or null when none was saved yet.
  Future<String?> loadSceneJson() async {
    final row = await (select(
      sceneStates,
    )..where((t) => t.id.equals(1))).getSingleOrNull();
    return row?.json;
  }

  Future<void> saveSceneJson(String json, int nowMs) => into(sceneStates)
      .insertOnConflictUpdate(
        SceneStatesCompanion.insert(
          id: const Value(1),
          json: json,
          updatedAt: nowMs,
        ),
      );

  /// The per-image setups (guides, values, view, crop of each image), as one
  /// JSON object keyed by image id; null when none were saved yet. Row 2 of
  /// the scene table: row 1 is the scene on screen.
  Future<String?> loadSetupsJson() async {
    final row = await (select(
      sceneStates,
    )..where((t) => t.id.equals(2))).getSingleOrNull();
    return row?.json;
  }

  Future<void> saveSetupsJson(String json, int nowMs) => into(sceneStates)
      .insertOnConflictUpdate(
        SceneStatesCompanion.insert(
          id: const Value(2),
          json: json,
          updatedAt: nowMs,
        ),
      );

  // ---- Saved scenes ----

  /// Saved scenes, most recently updated first.
  Future<List<SavedSceneRow>> allSavedScenes() =>
      (select(savedScenes)..orderBy([
            (t) => OrderingTerm.desc(t.updatedAt),
            (t) => OrderingTerm.asc(t.name),
          ]))
          .get();

  Future<SavedSceneRow?> savedSceneById(String id) =>
      (select(savedScenes)..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<SavedSceneRow?> savedSceneByName(String name) => (select(
    savedScenes,
  )..where((t) => t.name.equals(name))).getSingleOrNull();

  Future<int> savedSceneCount() async {
    final count = savedScenes.id.count();
    final row = await (selectOnly(
      savedScenes,
    )..addColumns([count])).getSingle();
    return row.read(count) ?? 0;
  }

  Future<void> insertSavedScene({
    required String id,
    required String name,
    required String json,
    required int nowMs,
  }) => into(savedScenes).insert(
    SavedScenesCompanion.insert(
      id: id,
      name: name,
      json: json,
      createdAt: nowMs,
      updatedAt: nowMs,
    ),
  );

  Future<void> updateSavedSceneJson(String id, String json, int nowMs) =>
      (update(savedScenes)..where((t) => t.id.equals(id))).write(
        SavedScenesCompanion(json: Value(json), updatedAt: Value(nowMs)),
      );

  Future<void> deleteSavedScene(String id) =>
      (delete(savedScenes)..where((t) => t.id.equals(id))).go();

  Future<void> deleteAllSavedScenes() => delete(savedScenes).go();
}
