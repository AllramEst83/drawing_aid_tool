import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../image_header.dart';
import '../server/hub_server.dart';
import 'image_store.dart';

class _DigestSink implements Sink<Digest> {
  late Digest digest;

  @override
  void add(Digest data) => digest = data;

  @override
  void close() {}
}

/// Sanitises the client-supplied `X-Image-Name` header value.
String cleanImageName(String? raw) {
  var name = raw ?? '';
  try {
    name = Uri.decodeComponent(name);
  } catch (_) {}
  name = name.replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '').trim();
  final runes = name.runes;
  if (runes.length > 80) name = String.fromCharCodes(runes.take(80));
  return name.isEmpty ? 'Image' : name;
}

/// HTTP image routes (connection spec section 7.3), all behind
/// `Authorization: Bearer <token>`:
///
/// - `POST /images` raw JPEG/PNG body, headers `X-Image-Name`,
///   `X-Image-Sha256` -> `201 {id,w,h,sha256}` (`200` for a duplicate)
/// - `GET /images/<id>/{thumb,preview,full}.jpg`
class ImageRoutes {
  ImageRoutes({required this.server, required this.store});

  final HubServer server;
  final ImageStore store;

  /// A client that sends nothing for this long loses its upload.
  static const _idleTimeout = Duration(seconds: 30);

  static final _sha256Re = RegExp(r'^[0-9a-f]{64}$');
  static final _getRe = RegExp(
    r'^/images/([A-Za-z0-9_]+)/(thumb|preview|full)\.jpg$',
  );

  /// Handler for [HubServer.registerHttpHandler]. Returns false for paths that
  /// are not image routes.
  Future<bool> handle(HttpRequest request) async {
    final path = request.uri.path;
    if (path != '/images' && !path.startsWith('/images/')) return false;

    final device = await server.authenticateHttp(request);
    if (device == null) {
      await _reply(request, HttpStatus.unauthorized, 'Unauthorized');
      return true;
    }

    if (path == '/images' && request.method == 'POST') {
      await _upload(request);
      return true;
    }
    final m = _getRe.firstMatch(path);
    if (m != null && request.method == 'GET') {
      await _download(request, m.group(1)!, m.group(2)!);
      return true;
    }
    await _reply(request, HttpStatus.notFound, 'Not found');
    return true;
  }

  Future<void> _reply(
    HttpRequest request,
    int status,
    String message, {
    bool close = false,
  }) async {
    final res = request.response;
    try {
      res.statusCode = status;
      if (close) res.persistentConnection = false;
      res.headers.contentType = ContentType.text;
      res.write(message);
      await res.close();
    } catch (_) {}
  }

  Future<void> _replyJson(
    HttpRequest request,
    int status,
    Map<String, Object?> body,
  ) async {
    final res = request.response;
    try {
      res.statusCode = status;
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode(body));
      await res.close();
    } catch (_) {}
  }

  Future<void> _replyFull(HttpRequest request) async {
    final res = request.response;
    try {
      res.statusCode = HttpStatus.insufficientStorage;
      res.persistentConnection = false;
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode({'code': 'library_full'}));
      await res.close();
    } catch (_) {}
  }

  /// Reads and discards the rest of an oversized body for a few seconds after
  /// the 413 or 507 went out. Closing a socket with unread data resets the
  /// connection and can swallow the reply on the phone.
  Future<void> _drainQuietly(
    HttpRequest request, [
    StreamIterator<List<int>>? it,
  ]) async {
    final end = DateTime.now().add(const Duration(seconds: 3));
    final iterator = it ?? StreamIterator<List<int>>(request);
    try {
      while (true) {
        final left = end.difference(DateTime.now());
        if (left <= Duration.zero) break;
        if (!await iterator.moveNext().timeout(left)) break;
      }
    } catch (_) {}
    try {
      await iterator.cancel();
    } catch (_) {}
  }

  Future<void> _upload(HttpRequest request) async {
    final declared = request.contentLength;
    if (declared > kMaxUploadBytes) {
      await _reply(
        request,
        HttpStatus.requestEntityTooLarge,
        'Image is larger than 20 MB',
        close: true,
      );
      await _drainQuietly(request);
      return;
    }
    final claimedSha = request.headers
        .value('x-image-sha256')
        ?.trim()
        .toLowerCase();
    if (claimedSha == null || !_sha256Re.hasMatch(claimedSha)) {
      await _reply(
        request,
        HttpStatus.badRequest,
        'X-Image-Sha256 header is missing or invalid',
        close: true,
      );
      return;
    }
    final name = cleanImageName(request.headers.value('x-image-name'));

    // Cap check before reading the body; an already stored image costs
    // nothing and is let through.
    if (await store.bySha256(claimedSha) == null &&
        await store.wouldExceed(declared)) {
      store.reportFull();
      await _replyFull(request);
      await _drainQuietly(request);
      return;
    }

    final part = store.newPartFile();
    final sink = part.openWrite();
    final digestSink = _DigestSink();
    final hasher = sha256.startChunkedConversion(digestSink);
    var received = 0;
    var tooBig = false;
    var failed = false;
    final it = StreamIterator<List<int>>(request);
    try {
      while (await it.moveNext().timeout(_idleTimeout)) {
        final chunk = it.current;
        received += chunk.length;
        if (received > kMaxUploadBytes) {
          tooBig = true;
          break;
        }
        hasher.add(chunk);
        sink.add(chunk);
      }
    } catch (_) {
      // Connection dropped mid-upload: no partial file may remain.
      failed = true;
    }
    hasher.close();
    try {
      await sink.close();
    } catch (_) {
      failed = true;
    }

    Future<void> discard() async {
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
    }

    if (failed) {
      // Client gone: the reply goes nowhere. Client still there (disk or
      // stream error): it must not believe the upload worked.
      await discard();
      await _reply(
        request,
        HttpStatus.internalServerError,
        'Upload failed',
        close: true,
      );
      return;
    }
    if (tooBig) {
      await discard();
      await _reply(
        request,
        HttpStatus.requestEntityTooLarge,
        'Image is larger than 20 MB',
        close: true,
      );
      await _drainQuietly(request, it);
      return;
    }
    if (declared >= 0 && received != declared) {
      await discard();
      await _reply(request, HttpStatus.badRequest, 'Incomplete body');
      return;
    }
    if (digestSink.digest.toString() != claimedSha) {
      await discard();
      await _reply(request, HttpStatus.badRequest, 'SHA-256 does not match');
      return;
    }
    try {
      final result = await store.ingest(
        part: part,
        name: name,
        sha256: claimedSha,
        bytes: received,
      );
      final img = result.image;
      await _replyJson(
        request,
        result.created ? HttpStatus.created : HttpStatus.ok,
        {'id': img.id, 'w': img.w, 'h': img.h, 'sha256': img.sha256},
      );
    } on LibraryFullException {
      await discard();
      await _replyFull(request);
    } on ImageTooLargeException {
      await discard();
      await _reply(
        request,
        HttpStatus.unprocessableEntity,
        'Image has too many pixels',
      );
    } on NotAnImageException {
      await discard();
      await _reply(
        request,
        HttpStatus.unsupportedMediaType,
        'Body is not a JPEG or PNG image',
      );
    } catch (_) {
      await discard();
      await _reply(request, HttpStatus.internalServerError, 'Storage failed');
    }
  }

  Future<void> _download(HttpRequest request, String id, String variant) async {
    final image = await store.byId(id);
    final file = image == null ? null : store.fileFor(id, variant);
    if (image == null || file == null || !await file.exists()) {
      await _reply(request, HttpStatus.notFound, 'Not found');
      return;
    }
    try {
      var type = ContentType('image', 'jpeg');
      if (variant == 'full') {
        final raf = await file.open();
        try {
          final head = Uint8List.fromList(await raf.read(8));
          if (isPngBytes(head)) type = ContentType('image', 'png');
        } finally {
          await raf.close();
        }
      }
      final length = await file.length();
      final res = request.response;
      res.statusCode = HttpStatus.ok;
      res.headers.contentType = type;
      res.headers.set(HttpHeaders.cacheControlHeader, 'private, max-age=86400');
      res.contentLength = length;
      await res.addStream(file.openRead());
      await res.close();
    } on PathNotFoundException {
      await _reply(request, HttpStatus.notFound, 'Not found');
    } catch (_) {
      try {
        await request.response.close();
      } catch (_) {}
    }
  }
}
