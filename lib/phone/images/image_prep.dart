import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;

import '../../image_header.dart';
import 'jpeg_strip.dart';

/// Long edge limit of images stored on the TV. Above a 4K panel's 3840 px so a
/// full-screen image is never enlarged and zoom has headroom.
const kMaxLongEdge = 4096;

/// Photos with more pixels than this are refused before decoding.
const kMaxSourcePixels = 64 * 1000 * 1000;

/// JPEG quality used when an image has to be encoded (once, never twice).
const kJpegQuality = 95;

/// The picked file cannot be read as an image.
class ImagePrepException implements Exception {
  const ImagePrepException([
    this.message = "That file isn't an image Drawing Aid can read.",
  ]);

  final String message;

  @override
  String toString() => message;
}

/// An image ready for upload: orientation applied, metadata stripped,
/// long edge at most [kMaxLongEdge], compressed at most once.
class PreparedImage {
  const PreparedImage({
    required this.bytes,
    required this.mime,
    required this.width,
    required this.height,
    required this.sha256,
  });

  final Uint8List bytes;

  /// `image/jpeg`, or `image/png` when the image has transparency.
  final String mime;
  final int width;
  final int height;

  /// Lowercase hex SHA-256 of [bytes].
  final String sha256;
}

/// Prepares [source] in a background isolate (connection spec section 7.2).
///
/// Throws [ImagePrepException] when [source] cannot be decoded.
Future<PreparedImage> prepareImage(Uint8List source) async {
  final result = await Isolate.run(() => prepareImageSync(source));
  if (result == null) throw const ImagePrepException();
  return result;
}

/// Synchronous worker behind [prepareImage]; null when undecodable.
PreparedImage? prepareImageSync(Uint8List source) {
  final size = readImageHeaderSize(source);
  if (size != null && size.width * size.height > kMaxSourcePixels) {
    throw const ImagePrepException('This photo is too large to process');
  }
  final img.Image? decoded;
  try {
    decoded = img.decodeImage(source);
  } catch (_) {
    return null;
  }
  if (decoded == null) return null;

  // An upright JPEG that already fits is sent with its original pixel data:
  // only the metadata segments are removed, so nothing is compressed again.
  if (isJpegBytes(source) &&
      max(decoded.width, decoded.height) <= kMaxLongEdge &&
      !decoded.hasAlpha &&
      _isUpright(source)) {
    final stripped = stripJpegMetadata(source);
    if (stripped != null && stripped.length <= kMaxUploadBytes) {
      return PreparedImage(
        bytes: stripped,
        mime: 'image/jpeg',
        width: decoded.width,
        height: decoded.height,
        sha256: sha256.convert(stripped).toString(),
      );
    }
  }

  var image = decoded;
  if (image.hasPalette || image.format != img.Format.uint8) {
    image = image.convert(
      format: img.Format.uint8,
      numChannels: image.hasAlpha ? 4 : 3,
    );
  }
  image = img.bakeOrientation(image);

  final long = max(image.width, image.height);
  if (long > kMaxLongEdge) {
    image = image.width >= image.height
        ? img.copyResize(
            image,
            width: kMaxLongEdge,
            interpolation: img.Interpolation.average,
          )
        : img.copyResize(
            image,
            height: kMaxLongEdge,
            interpolation: img.Interpolation.average,
          );
  }

  // Strip every kind of metadata (EXIF incl. GPS, ICC profile, text chunks).
  image
    ..exif = img.ExifData()
    ..iccProfile = null
    ..textData = null;

  final transparent = _hasTransparency(image);
  var out = transparent ? img.encodePng(image) : Uint8List(0);
  var outMime = 'image/png';
  if (!transparent || out.length > kMaxUploadBytes) {
    // Opaque photo, or a PNG too big for the TV: JPEG, flattened on white.
    if (image.hasAlpha) {
      final flat = img.Image(width: image.width, height: image.height)
        ..clear(img.ColorRgb8(255, 255, 255));
      img.compositeImage(flat, image);
      image = flat;
    }
    out = img.encodeJpg(image, quality: kJpegQuality);
    outMime = 'image/jpeg';
  }
  if (out.length > kMaxUploadBytes) {
    throw const ImagePrepException('Image is too large');
  }
  final bytes = out;
  final mime = outMime;
  return PreparedImage(
    bytes: bytes,
    mime: mime,
    width: image.width,
    height: image.height,
    sha256: sha256.convert(bytes).toString(),
  );
}

/// True when the JPEG carries no EXIF orientation, or orientation 1.
bool _isUpright(Uint8List jpeg) {
  try {
    final o = img.decodeJpgExif(jpeg)?.imageIfd.orientation;
    return o == null || o == 1;
  } catch (_) {
    return false;
  }
}

bool _hasTransparency(img.Image image) {
  if (!image.hasAlpha) return false;
  final opaque = image.maxChannelValue;
  for (final p in image) {
    if (p.a < opaque) return true;
  }
  return false;
}
