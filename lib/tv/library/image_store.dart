import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../../image_header.dart';
import '../db/hub_database.dart';

/// Thumbnail and preview long edges stored next to every image.
const kThumbLongEdge = 320;
const kPreviewLongEdge = 1280;

/// A stored library image as exposed to modules and routes.
class StoredImage {
  const StoredImage({
    required this.id,
    required this.name,
    required this.w,
    required this.h,
    required this.sha256,
  });

  factory StoredImage.fromRow(ImageRow r) =>
      StoredImage(id: r.id, name: r.name, w: r.w, h: r.h, sha256: r.sha256);

  final String id;
  final String name;
  final int w;
  final int h;
  final String sha256;

  Map<String, Object?> toAddedJson() => {
    'id': id,
    'name': name,
    'w': w,
    'h': h,
  };
}

/// Outcome of [ImageStore.ingest].
class IngestResult {
  const IngestResult(this.image, {required this.created});
  final StoredImage image;

  /// False when the SHA-256 was already stored and nothing was written.
  final bool created;
}

/// How much the TV library may hold (connection spec 7.5). Constructor-injected
/// so a settings screen can change the values later.
class LibraryLimits {
  LibraryLimits({this.maxCount = 500, this.maxBytes = 3000 * 1000 * 1000});

  int maxCount;
  int maxBytes;

  /// Cleanup frees space until usage is under this fraction of both caps.
  static const cleanupTarget = 0.9;
}

/// Current library usage.
class LibraryStats {
  const LibraryStats({required this.count, required this.bytes});
  final int count;
  final int bytes;
}

/// The library has reached its cap; nothing was stored.
class LibraryFullException implements Exception {
  const LibraryFullException();
}

/// The uploaded bytes are not a JPEG or PNG that can be decoded.
class NotAnImageException implements Exception {
  const NotAnImageException();
}

/// The image declares more than [kMaxStoredPixels] pixels.
class ImageTooLargeException implements Exception {
  const ImageTooLargeException();
}

class _Processed {
  _Processed(this.w, this.h, this.thumb, this.preview) : tooLarge = false;
  _Processed.tooLarge()
    : w = 0,
      h = 0,
      thumb = Uint8List(0),
      preview = Uint8List(0),
      tooLarge = true;
  final bool tooLarge;
  final int w;
  final int h;
  final Uint8List thumb;
  final Uint8List preview;
}

/// Largest pixel count the TV decodes (decompression-bomb guard).
const kMaxStoredPixels = 40 * 1000 * 1000;

/// Decodes the file at [path] and renders thumb and preview. Runs in a
/// background isolate. Returns null when the file is not a decodable JPEG or
/// PNG.
_Processed? _process(String path) {
  final bytes = File(path).readAsBytesSync();
  final size = readImageHeaderSize(bytes);
  if (size == null) return null;
  if (size.width * size.height > kMaxStoredPixels) return _Processed.tooLarge();
  final img.Image? decoded;
  try {
    if (isJpegBytes(bytes)) {
      decoded = img.decodeJpg(bytes);
    } else if (isPngBytes(bytes)) {
      decoded = img.decodePng(bytes);
    } else {
      return null;
    }
  } catch (_) {
    return null;
  }
  if (decoded == null) return null;
  var base = decoded;
  if (base.hasPalette || base.format != img.Format.uint8) {
    base = base.convert(format: img.Format.uint8, numChannels: 4);
  }
  if (base.hasAlpha) {
    // JPEG has no alpha: flatten onto white.
    final flat = img.Image(width: base.width, height: base.height)
      ..clear(img.ColorRgb8(255, 255, 255));
    img.compositeImage(flat, base);
    base = flat;
  }
  final source = base;
  Uint8List render(int longEdge) {
    final long = max(source.width, source.height);
    final scaled = long <= longEdge
        ? source
        : (source.width >= source.height
              ? img.copyResize(
                  source,
                  width: longEdge,
                  interpolation: img.Interpolation.average,
                )
              : img.copyResize(
                  source,
                  height: longEdge,
                  interpolation: img.Interpolation.average,
                ));
    return img.encodeJpg(scaled, quality: 85);
  }

  return _Processed(
    decoded.width,
    decoded.height,
    render(kThumbLongEdge),
    render(kPreviewLongEdge),
  );
}

/// Files and database rows for the TV image library.
///
/// Files live in [dir]: `<id>.jpg`, `<id>_thumb.jpg`, `<id>_preview.jpg`.
class ImageStore {
  ImageStore({
    required this.db,
    required this.dir,
    DateTime Function()? now,
    LibraryLimits? limits,
  }) : _now = now ?? DateTime.now,
       limits = limits ?? LibraryLimits();

  final HubDatabase db;
  final Directory dir;
  final LibraryLimits limits;
  final DateTime Function() _now;
  final Random _random = Random.secure();

  final _added = StreamController<StoredImage>.broadcast();

  /// Emits every newly stored image (not duplicates).
  Stream<StoredImage> get added => _added.stream;

  final _full = StreamController<void>.broadcast();

  /// Emits whenever an upload was refused because the library is full.
  Stream<void> get full => _full.stream;

  Future<void> _lock = Future.value();

  Future<LibraryStats> stats() async =>
      LibraryStats(count: await db.imageCount(), bytes: await db.imageBytes());

  /// True when one more image of about [incomingBytes] would not fit.
  Future<bool> wouldExceed(int incomingBytes) async {
    final s = await stats();
    return s.count >= limits.maxCount ||
        s.bytes + (incomingBytes < 0 ? 0 : incomingBytes) > limits.maxBytes;
  }

  /// Tells listeners an upload was refused for lack of space.
  void reportFull() {
    if (!_full.isClosed) _full.add(null);
  }

  /// Deletes the image's files and rows (and album memberships). Returns false
  /// when the id is unknown.
  Future<bool> delete(String id) async {
    final row = await db.imageById(id);
    if (row == null) return false;
    await db.deleteImageRow(id);
    for (final v in const ['full', 'thumb', 'preview']) {
      await _tryDelete(fileFor(id, v));
    }
    return true;
  }

  /// Creates [dir] and removes partial uploads left by a crash.
  Future<void> init() async {
    await dir.create(recursive: true);
    await for (final e in dir.list()) {
      if (e is File && e.path.endsWith('.part')) {
        try {
          await e.delete();
        } catch (_) {}
      }
    }
  }

  /// A fresh temp file for streaming an upload into.
  File newPartFile() =>
      File('${dir.path}${Platform.pathSeparator}upload_${_hex(8)}.part');

  File fileFor(String id, String variant) {
    final suffix = switch (variant) {
      'thumb' => '_thumb',
      'preview' => '_preview',
      _ => '',
    };
    return File('${dir.path}${Platform.pathSeparator}$id$suffix.jpg');
  }

  Future<StoredImage?> byId(String id) async {
    final row = await db.imageById(id);
    return row == null ? null : StoredImage.fromRow(row);
  }

  Future<StoredImage?> bySha256(String sha) async {
    final row = await db.imageBySha256(sha);
    return row == null ? null : StoredImage.fromRow(row);
  }

  /// Stores the verified upload in [part] (consumed: moved or deleted).
  ///
  /// Throws [NotAnImageException] when it does not decode.
  Future<IngestResult> ingest({
    required File part,
    required String name,
    required String sha256,
    required int bytes,
  }) {
    final run = _lock.then((_) => _ingest(part, name, sha256, bytes));
    _lock = run.then((_) {}, onError: (Object _) {});
    return run;
  }

  Future<IngestResult> _ingest(
    File part,
    String name,
    String sha256,
    int bytes,
  ) async {
    try {
      final existing = await bySha256(sha256);
      if (existing != null) {
        return IngestResult(existing, created: false);
      }
      if (await wouldExceed(bytes)) {
        reportFull();
        throw const LibraryFullException();
      }
      final path = part.path;
      final processed = await Isolate.run(() => _process(path));
      if (processed == null) throw const NotAnImageException();
      if (processed.tooLarge) throw const ImageTooLargeException();

      final id = 'img_${_hex(6)}';
      final full = fileFor(id, 'full');
      final thumb = fileFor(id, 'thumb');
      final preview = fileFor(id, 'preview');
      try {
        await thumb.writeAsBytes(processed.thumb, flush: true);
        await preview.writeAsBytes(processed.preview, flush: true);
        await part.rename(full.path);
        await db.insertImage(
          id: id,
          name: name,
          w: processed.w,
          h: processed.h,
          sha256: sha256,
          bytes: bytes + processed.thumb.length + processed.preview.length,
          nowMs: _now().millisecondsSinceEpoch,
        );
      } catch (_) {
        await _tryDelete(full);
        await _tryDelete(thumb);
        await _tryDelete(preview);
        rethrow;
      }
      final image = StoredImage(
        id: id,
        name: name,
        w: processed.w,
        h: processed.h,
        sha256: sha256,
      );
      if (!_added.isClosed) _added.add(image);
      return IngestResult(image, created: true);
    } finally {
      await _tryDelete(part);
    }
  }

  Future<void> _tryDelete(File f) async {
    try {
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  String _hex(int n) => List<int>.generate(
    n,
    (_) => _random.nextInt(256),
  ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  Future<void> dispose() async {
    await _added.close();
    await _full.close();
  }
}
