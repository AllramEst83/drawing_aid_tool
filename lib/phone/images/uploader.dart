import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';

import '../../lan/hub_client.dart';
import 'image_prep.dart';

/// Where the bytes of an image to add come from.
abstract class UploadSource {
  UploadSource();

  String get name;
  Future<Uint8List> read();

  /// Frees temporary storage once the image no longer needs this source.
  Future<void> release() async {}
}

class BytesUploadSource extends UploadSource {
  BytesUploadSource(this.name, this.bytes);

  @override
  final String name;
  final Uint8List bytes;

  @override
  Future<Uint8List> read() async => bytes;
}

class FileUploadSource extends UploadSource {
  FileUploadSource(this.file, {String? name, this.deleteWhenDone = false})
    : name = name ?? file.uri.pathSegments.last;

  /// True for private cache copies of shared images.
  final bool deleteWhenDone;

  @override
  Future<void> release() async {
    if (!deleteWhenDone) return;
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  final File file;

  @override
  final String name;

  @override
  Future<Uint8List> read() => file.readAsBytes();
}

class PickedUploadSource extends UploadSource {
  PickedUploadSource(this.file);

  final XFile file;

  @override
  String get name => file.name;

  @override
  Future<Uint8List> read() => file.readAsBytes();
}

enum UploadStatus { waiting, preparing, uploading, done, failed }

/// One image moving from the phone to the TV.
class UploadItem extends ChangeNotifier {
  UploadItem(this.source);

  final UploadSource source;
  UploadStatus _status = UploadStatus.waiting;
  double _progress = 0;
  String? _error;
  String? _imageId;
  bool _alreadyOnTv = false;
  bool _libraryFull = false;

  String get name => source.name;
  UploadStatus get status => _status;

  /// 0..1 while uploading.
  double get progress => _progress;
  String? get error => _error;

  /// Id the TV assigned (or already had) once [status] is done.
  String? get imageId => _imageId;
  bool get alreadyOnTv => _alreadyOnTv;

  /// The TV refused the upload because its library is full.
  bool get libraryFull => _libraryFull;

  void _set({
    UploadStatus? status,
    double? progress,
    String? error,
    bool clearError = false,
    String? imageId,
    bool? alreadyOnTv,
    bool? libraryFull,
  }) {
    _status = status ?? _status;
    _progress = progress ?? _progress;
    _error = clearError ? null : (error ?? _error);
    _imageId = imageId ?? _imageId;
    _alreadyOnTv = alreadyOnTv ?? _alreadyOnTv;
    _libraryFull = libraryFull ?? _libraryFull;
    notifyListeners();
  }
}

/// Sequential upload queue: prepare, hash, `image.exists`, streamed
/// `POST /images` with progress, and retry.
class ImageUploader extends ChangeNotifier {
  ImageUploader({required this.client});

  final HubClient client;
  final List<UploadItem> items = [];
  bool _running = false;

  static const failedMessage = 'Upload failed';
  static const libraryFullMessage = 'Library full';

  /// Whether anything is still waiting or running.
  bool get busy => items.any(
    (i) =>
        i.status == UploadStatus.waiting ||
        i.status == UploadStatus.preparing ||
        i.status == UploadStatus.uploading,
  );

  /// Queues [sources] and starts uploading them one after another.
  List<UploadItem> add(Iterable<UploadSource> sources) {
    final added = [for (final s in sources) UploadItem(s)];
    items.addAll(added);
    notifyListeners();
    unawaited(_pump());
    return added;
  }

  /// Tries a failed [item] again.
  void retry(UploadItem item) {
    if (item.status != UploadStatus.failed) return;
    item._set(
      status: UploadStatus.waiting,
      progress: 0,
      clearError: true,
      libraryFull: false,
    );
    notifyListeners();
    unawaited(_pump());
  }

  /// Removes finished and failed items from the list and frees their sources.
  void clearFinished() {
    final gone = [
      for (final i in items)
        if (i.status == UploadStatus.done || i.status == UploadStatus.failed) i,
    ];
    items.removeWhere(gone.contains);
    for (final i in gone) {
      unawaited(i.source.release());
    }
    notifyListeners();
  }

  /// Resolves when the queue is idle (used by tests).
  Future<void> whenIdle() async {
    while (busy || _running) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final i in items) {
      unawaited(i.source.release());
    }
    super.dispose();
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    try {
      while (!_disposed) {
        final next = items
            .where((i) => i.status == UploadStatus.waiting)
            .firstOrNull;
        if (next == null) break;
        await _uploadOne(next);
        notifyListeners();
      }
    } finally {
      _running = false;
    }
  }

  static String _messageFor(int status) => switch (status) {
    HttpStatus.unauthorized => 'This phone is no longer paired',
    HttpStatus.requestEntityTooLarge => 'Image is too large for the TV',
    HttpStatus.unsupportedMediaType => 'Not a supported image',
    HttpStatus.unprocessableEntity => 'Photo is too large for the TV',
    HttpStatus.badRequest => 'Upload was damaged, try again',
    HttpStatus.insufficientStorage => libraryFullMessage,
    _ => failedMessage,
  };

  Future<void> _uploadOne(UploadItem item) async {
    try {
      item._set(status: UploadStatus.preparing, progress: 0);
      final raw = await item.source.read();
      final PreparedImage prepared;
      try {
        prepared = await prepareImage(raw);
      } on ImagePrepException catch (e) {
        item._set(status: UploadStatus.failed, error: e.message);
        return;
      }
      if (_disposed) return;

      final exists = await client.request('image.exists', {
        'sha256': prepared.sha256,
      });
      final known = exists['id'];
      if (known is String && known.isNotEmpty) {
        item._set(
          status: UploadStatus.done,
          progress: 1,
          imageId: known,
          alreadyOnTv: true,
        );
        await item.source.release();
        return;
      }

      // A full library refuses the body anyway: say so before sending it.
      if (await _libraryFull(prepared.bytes.length) == true) {
        item._set(
          status: UploadStatus.failed,
          error: libraryFullMessage,
          libraryFull: true,
        );
        return;
      }
      item._set(status: UploadStatus.uploading, progress: 0);
      final req = await client.openAuthorized(
        'POST',
        '/images',
        headers: {
          'X-Image-Name': Uri.encodeComponent(item.name),
          'X-Image-Sha256': prepared.sha256,
        },
      );
      req.headers.contentType = ContentType.parse(prepared.mime);
      req.contentLength = prepared.bytes.length;
      const chunk = 64 * 1024;
      for (var off = 0; off < prepared.bytes.length; off += chunk) {
        if (_disposed) {
          req.abort();
          return;
        }
        final end = (off + chunk).clamp(0, prepared.bytes.length);
        req.add(Uint8List.sublistView(prepared.bytes, off, end));
        await req.flush();
        item._set(progress: end / prepared.bytes.length);
      }
      final res = await req.close().timeout(const Duration(seconds: 60));
      final body = await res
          .fold<List<int>>(<int>[], (a, b) => a..addAll(b))
          .timeout(const Duration(seconds: 60));
      if (res.statusCode != HttpStatus.created &&
          res.statusCode != HttpStatus.ok) {
        item._set(
          status: UploadStatus.failed,
          error: _messageFor(res.statusCode),
          libraryFull: res.statusCode == HttpStatus.insufficientStorage,
        );
        return;
      }
      final id = _idFrom(body);
      if (id == null) {
        item._set(status: UploadStatus.failed, error: failedMessage);
        return;
      }
      item._set(
        status: UploadStatus.done,
        progress: 1,
        imageId: id,
        alreadyOnTv: res.statusCode == HttpStatus.ok,
      );
      await item.source.release();
    } catch (_) {
      // Never log the photo or its metadata; the message is all the user gets.
      // The TV may have hung up because the library is full: ask once.
      final full =
          item.status == UploadStatus.uploading &&
          !_disposed &&
          await _libraryFull(0) == true;
      item._set(
        status: UploadStatus.failed,
        error: full ? libraryFullMessage : failedMessage,
        libraryFull: full,
      );
    }
  }

  /// Whether the TV library cannot take [incoming] more bytes and one more
  /// image; null when that could not be found out.
  Future<bool?> _libraryFull(int incoming) async {
    try {
      final r = await client.request('library.stats');
      final count = (r['count'] as num?)?.toInt();
      final bytes = (r['bytes'] as num?)?.toInt();
      final maxCount = (r['maxCount'] as num?)?.toInt();
      final maxBytes = (r['maxBytes'] as num?)?.toInt();
      if (count == null ||
          bytes == null ||
          maxCount == null ||
          maxBytes == null) {
        return null;
      }
      return count >= maxCount || bytes + incoming > maxBytes;
    } catch (_) {
      return null;
    }
  }

  String? _idFrom(List<int> body) {
    try {
      final json = jsonDecode(utf8.decode(body));
      final id = json is Map ? json['id'] : null;
      return id is String && id.isNotEmpty ? id : null;
    } catch (_) {
      return null;
    }
  }
}
