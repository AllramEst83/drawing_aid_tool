# Image fidelity (CAP-3, CAP-21)

Replaces image prep step 3 (2560 px, JPEG q88) and the 2560 px decode in `../spec-drawing-aid/scene-protocol.md`.

## Where v0.2.0 lost quality

1. `image_picker` was called with `maxWidth/maxHeight: 2560`, which re-encodes the photo. `image_prep` then encoded it again at q88: two lossy generations.
2. A 2560 px image is enlarged ~1.5× to fill a 3840 px panel.
3. Zoom enlarges the single fixed 2560 px decode.
4. Unverified: the TV may render the app surface at 1920×1080 (SPEC assumption: 4K output is the target).

## Upload (phone)

- Pickers get the original file: no `maxWidth`, `maxHeight` or `imageQuality`.
- Long edge ≤ 4096 px. Larger images are downscaled with a high-quality filter (area average or better) and encoded once at JPEG q95.
- A JPEG that is already ≤ 4096 px and upright is sent **without re-encoding**: metadata segments (EXIF/GPS, XMP, comments) are removed byte-wise. If it carries an orientation tag, it is re-encoded once at q95 with the rotation applied.
- PNG stays PNG when it has transparency; otherwise as above.
- Metadata stripping (CAP-3) and sha256 duplicate skip are unchanged. The 20 MB upload limit stays.

## Storage (TV)

- Stores the uploaded file as is (`full`), plus thumb and the ~1280 px phone preview, as today.
- Default storage cap: 500 images / 3 GB (overrides base `settings.md`).

## Decoding and rendering (TV)

- Each layer decodes at its **displayed size**: on-screen pixels of that layer × current zoom. Capped at the stored size, never upscaled in decode.
- **Budget:** decoded RGBA across all layers ≤ 160 MB (assumption, tune on device). If over budget, layers scale down in proportion to their on-screen area.
- Re-decode after a gesture release or layer change, debounced (~300 ms). Never per live frame. The previous decode stays on screen until the new one is ready, then swaps without a flash.
- Unchanged layers keep their decode. Decodes run one at a time, newest request wins.
- Draw with `FilterQuality.medium` or higher. Filters keep running on the GPU (SPEC constraint).

## Verification

- Before anything else, record the X90K surface size (`adb shell wm size`, `dumpsys display`) and the Flutter view size × DPR.
- Test chart (4000×3000, 1 px line pairs and a gradient). After upload, the stored file vs the original resized to the same size has PSNR ≥ 40 dB. A JPEG ≤ 4096 px has identical pixel data to the original.
- At 1× and 3× zoom on the TV, the line pairs the stored file resolves are visible, with no 8×8 block artefacts in the gradient.
- With 6 full-screen layers, the decoded total stays within budget and a 30-minute session has no OOM or decode stall.
