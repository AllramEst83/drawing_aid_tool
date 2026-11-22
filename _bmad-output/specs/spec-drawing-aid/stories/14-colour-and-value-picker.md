---
title: 'Colour and value picker with palette'
type: 'feature'
created: '2026-11-21'
status: 'done'
baseline_revision: 'NO_VCS'
review_loop_iteration: 0
followup_review_recommended: false
context:
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/SPEC.md'
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/image-tools.md'
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/phone-ux.md'
  - '{project-root}/SPEC-phone-tv-connection.md'
---

<intent-contract>

## Intent

**Problem:** The artist wants to know exactly what a spot of the reference is: its colour, how light or dark it is on a 1 to 10 value scale, and what the main colours of the whole picture are, to mix paint or choose pencils.

**Approach:** Add a phone-local picker (tap and hold on the preview shows a loupe, then hex, RGB and value step) and a dominant-colour palette, computed on the phone from the preview image with no TV involvement, plus an optional "Mark on TV" that drops a pin on the picked point.

## Boundaries & Constraints

**Always:** Follow image-tools.md "Picker and palette" and SPEC constraint "colour picker and palette are computed on the phone from the preview image". Reading comes from the **original** (unfiltered) preview pixels of the cropped frame: map the touch point from screen to the preview image with the current view (`screenToImage` plus the crop and the preview image size), so it is exact under zoom, rotation, mirroring and crop. Value step: convert sRGB to CIE L* (0 to 100) and `step = clamp(ceil(L* / 10), 1, 10)` (1 darkest, 10 lightest; pure black is 1); readouts show hex (`#RRGGBB`), RGB (`R 120 G 85 B 60`), L* rounded, and the step with a 10-step grey value strip with the picked step marked. Picker mode is entered from the Values panel ("Pick colour") and is exited with Done or Back: while it is on, one-finger touch moves the picker (tap and hold, then drag, shows a loupe magnified 8 times about 80 dp above the finger with a crosshair and the swatch) and pan and pinch are disabled; on release the last reading stays in the panel with "Copy hex" (clipboard) and "Mark on TV". The loupe and the readout update on every pointer move from cached pixel bytes: decode the preview once to RGBA bytes (`toByteData`) when the preview image changes, never per touch, and never on the UI thread for the palette. Palette: 5 to 8 dominant colours of the cropped frame by median-cut quantization on a copy downsampled to at most 64 by 64, computed in an isolate (or `compute`) when the image or the crop changes, sorted by share of the image, each shown as a swatch with hex and value step and its share in percent; tapping a swatch shows its reading like a pick. "Mark on TV" adds a pin at the picked point to a `pins` guide (creating one if none exists, using the story 12 add and update requests; at the pin or guide limit it shows the limit message) and is the only TV request in this story; picking itself sends nothing. Everything is English. Picker and palette state is phone-local and resets when the image changes.

**Never:** No new TV message types or TV changes; no pixel data leaves the phone; no editing, no saved palettes or export files; no CPU per-pixel work on the TV; do not alter filters or the scene; do not decode the preview per touch.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Pick | touch a known #78503C pixel | hex #78503C, RGB 120 80 60, L* and value step shown, loupe visible while held | none |
| Value step | black, mid grey, white | steps 1, 5 or 6 by L*, 10 | none |
| Transform | pinch, rotate 90, mirror before picking | reading matches the pixel under the finger | none |
| Crop | image cropped | picking and palette use the cropped frame | none |
| Edge | finger outside the image | no reading, loupe hidden | previous reading kept |
| Filters on | greyscale or notan active | reading still from the original colours | note "Reads the original image" |
| Release | lift finger | reading stays, Copy hex and Mark on TV enabled | none |
| Copy | Copy hex | clipboard holds `#RRGGBB`, short confirmation | none |
| Palette | image with 3 flat colours | 3 swatches (or up to 8 for richer images), shares add to 100 % | single-colour image gives one swatch |
| Palette recompute | crop or image changes | recomputed off the UI thread, old list shown until ready | none |
| Palette tap | tap a swatch | reading shown like a pick | none |
| Mark on TV | after a pick | pin added at that point via story 12 requests | limit reached shows the message |
| Phone-local | picking | no request is sent while picking | none |
| Image change | another image selected | picker and palette reset | none |
| No preview yet | preview not loaded | Pick colour disabled with the reason "Waiting for the image" | none |

</intent-contract>

## Code Map

- `packages/drawing_scene/lib/src/view_math.dart` -- `screenToImage(view, imageSize, screenSize, point)` (normalized image point), `crop_math.dart` -- `croppedSize`, `Crop`; use them for the mapping with the crop applied
- `lib/phone/scene/scene_preview.dart` -- gesture handling with `Listener`, `_c.placing`, handle layer, `FilteredImage` of the preview `ui.Image`; add a picker overlay layer and the picker mode that disables pan and pinch; `lib/phone/phone_controller.dart` -- preview image, `imageSize`, `loadPreview`, guide requests (`addGuide`, `updateGuide`, `guideById`), scene state
- `lib/phone/tools/values_panel.dart`, `tool_panel_registry.dart`, `register_tools.dart` -- Values panel (filters, story 13): add a "Pick colour" button and a "Palette" section, or a second panel entry under the same tab
- `packages/drawing_scene/lib/src/` -- add `colour_math.dart` (sRGB to L*, `valueStep`, hex and RGB formatting, median-cut `extractPalette` as pure Dart on RGBA bytes) with golden unit tests
- `lib/phone/tools/guide_editors.dart`, `packages/drawing_scene/lib/src/overlay_geometry.dart` -- `pins` kind and `kMaxPins`, to add a pin
- `test/phone_main_screen_test.dart`, `test/values_panel_test.dart`, `test/scene_preview_test.dart`, `test/measure_panel_test.dart`, `test/support/fake_phone_harness.dart` -- widget test patterns (request stub, preview image setup)

## Tasks & Acceptance

**Execution:**
- `packages/drawing_scene/lib/src/colour_math.dart` -- `srgbToLabL`, `valueStep`, formatting helpers, `extractPalette(rgba, width, height, max: 8)` median cut with deterministic ordering; golden unit tests (known colours, step boundaries, 1/2/3-colour images, share percentages sum to 100) -- shared math
- `lib/phone/picker/pixel_source.dart` -- decode a `ui.Image` once to RGBA bytes, `colourAt(normalizedPoint)`, palette in an isolate; tests -- sampling
- `lib/phone/picker/picker_layer.dart`, `scene_preview.dart` -- picker mode layer, mapping with view and crop, loupe (8x, crosshair, swatch), disabling pan and pinch while on -- interaction
- `lib/phone/picker/picker_panel.dart`, `values_panel.dart`, `register_tools.dart` -- readout card (swatch, hex, RGB, L*, value strip), Copy hex, Mark on TV, palette list, "Reads the original image" note -- UI
- `lib/phone/phone_controller.dart` -- pixel source lifecycle (new image resets), mark-on-TV helper that reuses the guide requests -- state
- `test/` -- every matrix row: unit tests for the math, widget tests for mapping under rotation, flip, zoom and crop with a synthetic image, loupe visibility, no requests while picking, copy, mark on TV and limits, palette recompute -- coverage

**Acceptance Criteria:**
- Given a preview image with a known pixel, when the user holds on that pixel in picker mode, then the loupe shows and the panel reads that pixel's hex, RGB, L* and value step, whatever the zoom, rotation, mirroring or crop.
- Given picker mode, when the user picks and drags, then no request is sent to the TV; "Mark on TV" sends only the pin add or update.
- Given a loaded image, when the Values panel opens, then 5 to 8 dominant colours (fewer for flat images) appear with value steps and shares without blocking the UI.
- Given the repo, `flutter analyze`, `flutter test` and both APK builds succeed.

## Design Notes

Median cut: put all downsampled pixels in one box, repeatedly split the box with the largest channel range at the median of that channel until the box count reaches the target, average each box, sort by pixel count descending; merge near duplicates (distance under 12 in RGB) so flat images give few swatches. sRGB to L*: linearize each channel, `Y = 0.2126R + 0.7152G + 0.0722B`, `L* = 116 f(Y) - 16` with `f(t) = t^(1/3)` for `t > 0.008856`, else `7.787 t + 16/116`. Cache the RGBA of the preview (about 3.7 MB at 1280 by 720); free it when the image changes.

## Verification

**Commands:**
- `flutter analyze`, `flutter test` and `cd packages/drawing_scene && flutter test` -- expected: clean, all pass
- `flutter build apk --release --target-platform android-arm -t lib/main_tv.dart` and `flutter build apk --debug -t lib/main_phone.dart` -- expected: APKs built

**Manual checks (if no CLI):**
- On a phone, pick the same spot on the TV image and on a colour chart and compare the hex.

## Spec Change Log

(empty: no bad_spec loopback)

## Review Triage Log

### 2026-11-21 — Review pass
- verdicts: 30 findings — high 0, medium 0, low 27, false 3, maybe-false 0
- findings (B = blind, V = verification gap, E = edge case; rows list the finding ids they cover):
  - `[low]` `[patch]` B2: "Reads the original image" was misleading — now "Reads the unfiltered image"
  - `[low]` `[patch]` B3, E3, E4: decode or palette failure showed "waiting" forever — visible failed states with Try again, errors logged
  - `[low]` `[patch]` E2: a crop change after a pick kept a stale reading, so Mark on TV pinned the wrong spot — reading cleared
  - `[low]` `[patch]` B6, E1, E8: Mark on TV had no in-flight guard, no success message, always used the first pins guide — guarded, uses one with room, "Pin added"
  - `[low]` `[patch]` B7: a palette tap dropped the last pick point — kept
  - `[low]` `[patch]` E5, E10: clipboard failure unhandled, "0 %" shares — handled, "<1 %"
  - `[low]` `[patch]` E7 and its note: picker mode entered with a finger already down — pointers and live state cleared
  - `[low]` `[patch]` V1, V2, V3: preview wiring (crop change, image switch), stale-result guards, value strip marking — tests added
  - `[low]` `[reject]` B4, B8–B14, E6, claims: crop-drag throttle (crop is discrete), duplicated L* constant, loupe painter style, accessibility, strings, test strictness, palette choices, nits, remote view during a hold, file layout, no hold delay — cosmetic or documented
  - `[false]` `[reject]` B1, E9: alpha ignored — the preview the phone downloads is an opaque JPEG
  - `[false]` `[reject]` B5: `syncCrop` may recompute on every notification — `Crop` has value equality

## Auto Run Result

Status: done

**Summary:** A phone-local colour and value picker: in "Pick colour" mode one finger moves a loupe (8x, crosshair, swatch) over the preview and the panel reads the pixel's hex, RGB, L* and value step 1-10 with a value strip; Copy hex; "Mark on TV" adds a pin via the story 12 requests (the only TV request). A palette of 5-8 dominant colours (median cut on a 64 px copy in an isolate) with value steps and shares; tapping a swatch shows its reading. Mapping holds under zoom, rotation, mirroring and crop.

**Files:** `packages/drawing_scene/lib/src/colour_math.dart`, `lib/phone/picker/{pixel_source,picker_state,picker_panel}.dart`, `lib/phone/scene/scene_preview.dart`, `lib/phone/phone_controller.dart`, `lib/phone/tools/values_panel.dart`, `lib/phone/screens/main_screen.dart`, tests.

**Review:** 30 findings; patch rows applied in 8 groups (all low); 0 deferred; the rest rejected with reasons above.

**Follow-up review recommended:** false.

**Verification:** `flutter analyze` clean; 575 app tests and 179 package tests pass; TV release APK (23.5 MB) and phone debug APK build.

**Residual risks:** never compared with a colour chart; the loupe's 8x drawing is untested beyond appearing and hiding; picking starts on finger-down with no hold delay.
