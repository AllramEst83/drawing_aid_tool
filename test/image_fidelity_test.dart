import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:drawing_aid_tool/phone/images/image_prep.dart';
import 'package:drawing_aid_tool/phone/images/jpeg_strip.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

Uint8List _photo(int w, int h, {int quality = 90}) {
  final rnd = Random(5);
  final im = img.Image(width: w, height: h)..clear(img.ColorRgb8(30, 60, 90));
  for (var i = 0; i < 60; i++) {
    img.fillRect(
      im,
      x1: rnd.nextInt(w),
      y1: rnd.nextInt(h),
      x2: rnd.nextInt(w),
      y2: rnd.nextInt(h),
      color: img.ColorRgb8(rnd.nextInt(256), rnd.nextInt(256), 200),
    );
  }
  return img.encodeJpg(im, quality: quality);
}

Uint8List _segment(int marker, List<int> payload) {
  final len = payload.length + 2;
  return Uint8List.fromList([0xFF, marker, len >> 8, len & 0xFF, ...payload]);
}

/// [jpeg] with an EXIF APP1 (orientation 1 plus a GPS marker), XMP, a comment,
/// an ICC profile segment and a fake gain-map image after the end marker.
Uint8List _dirty(Uint8List jpeg) {
  final exif = _segment(0xE1, [...latin1.encode('Exif\u0000\u0000'), 1, 2, 3]);
  final xmp = _segment(
    0xE1,
    latin1.encode('http://ns.adobe.com/xap/1.0/\u0000x'),
  );
  final com = _segment(0xFE, latin1.encode('shot at home'));
  final icc = _segment(0xE2, [...latin1.encode('ICC_PROFILE\u0000'), 1, 1, 9]);
  final mpf = _segment(0xE2, [...latin1.encode('MPF\u0000'), 7, 7]);
  final tail = [0xFF, 0xD8, 0xFF, 0xE1, 0x00, 0x04, 0xAA, 0xBB, 0xFF, 0xD9];
  return Uint8List.fromList([
    0xFF, 0xD8, //
    ...exif, ...xmp, ...com, ...icc, ...mpf,
    ...jpeg.sublist(2),
    ...tail,
  ]);
}

bool _contains(Uint8List b, String s) =>
    latin1.decode(b, allowInvalid: true).contains(s);

void main() {
  group('stripJpegMetadata', () {
    test('drops EXIF, XMP, comments, MPF and appended images; keeps ICC', () {
      final src = _dirty(_photo(300, 200));
      final out = stripJpegMetadata(src)!;
      expect(_contains(out, 'Exif'), isFalse);
      expect(_contains(out, 'xap'), isFalse);
      expect(_contains(out, 'shot at home'), isFalse);
      expect(_contains(out, 'MPF'), isFalse);
      expect(_contains(out, 'ICC_PROFILE'), isTrue);
      expect(out.sublist(out.length - 2), [0xFF, 0xD9]);
      expect(out.length, lessThan(src.length));
    });

    test('pixel data is untouched', () {
      final clean = _photo(300, 200);
      final out = stripJpegMetadata(_dirty(clean))!;
      final a = img.decodeJpg(clean)!;
      final b = img.decodeJpg(out)!;
      expect((b.width, b.height), (a.width, a.height));
      expect(b.getBytes(), a.getBytes());
    });

    test('a clean JPEG comes back byte-identical', () {
      final clean = _photo(120, 80);
      expect(stripJpegMetadata(clean), clean);
    });

    test('malformed input gives null', () {
      expect(stripJpegMetadata(Uint8List.fromList([1, 2, 3, 4])), isNull);
      final cut = _photo(100, 100);
      expect(stripJpegMetadata(cut.sublist(0, cut.length ~/ 2)), isNull);
    });
  });

  group('prepareImage fidelity', () {
    test('an upright JPEG within 4096 px is not re-encoded', () async {
      final clean = _photo(1200, 900);
      final out = await prepareImage(_dirty(clean));
      expect(out.mime, 'image/jpeg');
      expect((out.width, out.height), (1200, 900));
      expect(out.bytes, stripJpegMetadata(_dirty(clean)));
      expect(
        img.decodeJpg(out.bytes)!.getBytes(),
        img.decodeJpg(clean)!.getBytes(),
      );
      expect(_contains(out.bytes, 'Exif'), isFalse);
    });

    test('a photo over 4096 px is downscaled once to 4096', () async {
      final out = await prepareImage(_photo(5000, 3750, quality: 92));
      expect((out.width, out.height), (4096, 3072));
      final decoded = img.decodeJpg(out.bytes)!;
      expect((decoded.width, decoded.height), (4096, 3072));
      expect(out.bytes.length, lessThan(20 * 1024 * 1024));
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('a tall photo over 4096 px is limited on its height', () async {
      final out = await prepareImage(_photo(3000, 4500, quality: 92));
      expect(out.height, 4096);
      expect(out.width, 2731);
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
