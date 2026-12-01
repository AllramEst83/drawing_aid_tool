---
title: 'Upload images without quality loss'
type: 'feature'
created: '2026-11-22'
status: 'done'
route: 'oneshot'
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** Photos were compressed twice before reaching the TV (the picker's 2560 px re-encode, then JPEG q88) and capped at 2560 px, so a 4K TV showed visible compression (CAP-3 amended, CAP-21).

**Approach:** Take the original from the picker, keep an upright JPEG that fits 4096 px byte-for-byte except metadata, and otherwise downscale to 4096 px and encode once at q95; raise the default storage cap to 3 GB (`image-fidelity.md` §Upload, §Storage).

</frozen-after-approval>

## Implementation Notes

- `lib/phone/images/jpeg_strip.dart`: `stripJpegMetadata` copies the primary image, drops EXIF/XMP/IPTC/other APPn, MPF index, comments and anything after EOI (Ultra HDR gain map); keeps JFIF, ICC profile and Adobe marker; null when malformed.
- `image_prep.dart`: `kMaxLongEdge` 4096, `kJpegQuality` 95; upright JPEG (no/1 EXIF orientation, no alpha) within 4096 px and ≤ 20 MB takes the passthrough path, anything else decodes, bakes orientation, resizes (average) and encodes once. The package encoder is 4:4:4 by default.
- `image_panel.dart`: gallery and camera pickers no longer pass `maxWidth/maxHeight`.
- Storage cap default 3 GB in `LibraryLimits` and `TvSettings.maxGb` (stepper range still 0.5–4.0); phone settings info row says "up to 4096 px, compressed at most once".
- TV side needed no change: it stores `full` as uploaded and its pixel guard (40 MP) is above 4096².
- Tests: `test/image_fidelity_test.dart` (strip, passthrough pixel identity, 5000×3750 → 4096×3072, tall photo); updated upload, picker, settings and phone-settings tests.
- Not verified on device: real camera JPEGs (Ultra HDR) and a >20 MB passthrough fallback on a 50 MP photo.
