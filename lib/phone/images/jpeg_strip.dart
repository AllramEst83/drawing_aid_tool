import 'dart:typed_data';

/// Copies the primary image of a JPEG without touching its pixel data and
/// drops the metadata segments: EXIF, XMP, IPTC and other APPn blocks
/// (including the Multi-Picture "MPF" index), comments, and anything appended
/// after the end-of-image marker (e.g. an Ultra HDR gain map).
///
/// Kept: JFIF (APP0), the ICC colour profile (APP2 "ICC_PROFILE") and the
/// Adobe colour-transform marker (APP14), because they change how the pixels
/// are interpreted, not who took the photo.
///
/// Returns null when [b] is not a well-formed JPEG; the caller then falls back
/// to a full re-encode.
Uint8List? stripJpegMetadata(Uint8List b) {
  final n = b.length;
  if (n < 4 || b[0] != 0xFF || b[1] != 0xD8) return null;
  final out = BytesBuilder(copy: false)..add(const [0xFF, 0xD8]);
  var i = 2;
  while (i < n) {
    if (b[i] != 0xFF) return null;
    // Fill bytes before a marker.
    while (i + 1 < n && b[i + 1] == 0xFF) {
      i++;
    }
    if (i + 1 >= n) return null;
    final marker = b[i + 1];
    i += 2;
    if (marker == 0xD9) {
      out.add(const [0xFF, 0xD9]);
      return out.takeBytes();
    }
    // Markers without a length field.
    if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD8)) {
      out.add([0xFF, marker]);
      continue;
    }
    if (i + 2 > n) return null;
    final length = (b[i] << 8) | b[i + 1];
    if (length < 2 || i + length > n) return null;
    final payloadStart = i + 2;
    final end = i + length;
    if (_keep(marker, b, payloadStart, end)) {
      out.add([0xFF, marker]);
      out.add(Uint8List.sublistView(b, i, end));
    }
    i = end;
    if (marker == 0xDA) {
      // Entropy-coded data runs until the next real marker.
      var j = i;
      while (j < n) {
        if (b[j] != 0xFF) {
          j++;
          continue;
        }
        if (j + 1 >= n) return null;
        final next = b[j + 1];
        if (next == 0x00 || (next >= 0xD0 && next <= 0xD7)) {
          j += 2;
        } else if (next == 0xFF) {
          j++;
        } else {
          break;
        }
      }
      out.add(Uint8List.sublistView(b, i, j));
      i = j;
    }
  }
  return null; // no end-of-image marker
}

bool _keep(int marker, Uint8List b, int start, int end) {
  if (marker == 0xFE) return false; // comment
  if (marker < 0xE0 || marker > 0xEF) return true; // not an APPn segment
  if (marker == 0xE0) return true; // JFIF
  if (marker == 0xE2) return _startsWith(b, start, end, 'ICC_PROFILE\u0000');
  if (marker == 0xEE) return _startsWith(b, start, end, 'Adobe');
  return false;
}

bool _startsWith(Uint8List b, int start, int end, String tag) {
  if (end - start < tag.length) return false;
  for (var k = 0; k < tag.length; k++) {
    if (b[start + k] != tag.codeUnitAt(k)) return false;
  }
  return true;
}
