---
title: 'Framing tools'
type: 'feature'
created: '2026-11-20'
status: 'done'
baseline_revision: 'NO_VCS'
review_loop_iteration: 0
followup_review_recommended: false
context:
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/SPEC.md'
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/image-tools.md'
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/phone-ux.md'
  - '{project-root}/SPEC-phone-tv-connection.md'
warnings: ['oversized']
deferred: []
---

<intent-contract>

## Intent

**Problem:** The artist can zoom, pan, rotate and mirror, but cannot show only the part of a reference they are drawing, cannot fill the screen instead of fitting it, and cannot change the surround colour, which alters how values read.

**Approach:** Make `crop` real: render it on the TV and phone, add a crop editor with aspect presets, add Fill alongside Fit, and add the background colour, all as undoable scene changes with phone panels in the Frame tab.

## Boundaries & Constraints

**Always:** Follow connection spec §8 and image-tools.md "View and framing". `crop` is `{x,y,w,h}` in normalized image coordinates, `w,h ≥ 0.05`, inside `[0,1]`; the *cropped* image is the frame `view`, overlays and fit/fill refer to (spec §8.1: `(0,0)` to `(1,1)` of the cropped image). `SceneCanvas` takes the full image size and the crop: it lays out the cropped region (full image offset by the crop origin, clipped to the crop) so view math, overlays and snaps stay unchanged and identical on phone and TV. `crop.set {x,y,w,h}` (any role) validates (finite, in range, minimum size; clamp tiny rounding errors, otherwise `err invalid`), applies through `SceneModule.commit` (undoable, label "Crop changed"), keeps the flips and rotation but resets position and scale to fit, and broadcasts a revisioned `crop.changed {crop, view, by}`; `crop.reset {}` restores the full image the same way. `view.fill`-style Fill is a `view.set` computed on the phone (and a TV-remote-free helper in the shared package): scale so the cropped image covers the screen (`max(sw/iw, sh/ih) / min(sw/iw, sh/ih)`, centred, rotation respected through the existing rot-aware fit math), Fit stays as is. `background.set {color}` (any role) accepts `black`, `grey18` (#2E2E2E for 18 % reflectance as displayed) or `white`, applies through `commit` (label "Background changed") and broadcasts `background.changed`. Crop editor on the phone: a full-screen mode showing the whole image (no rotation or flips applied) with a crop rectangle, four corner and four edge handles, drag to move, minimum 5 %, a preset chip row (Free, 1:1, 4:3, 3:2, 16:9, A-series (√2), Paper — uses the default paper ratio and orientation from phone settings, "As screen" for the TV's 16:9), Apply (sends `crop.set`), Cancel, and Reset crop; handles are at least 48 dp touch targets. Presets compute the largest rectangle of that ratio inside the image, centred, and keep it when handles move (aspect lock) until Free is chosen. Frame panel additions: Crop (opens the editor), Fill, a background selector (three swatches with labels), and "Reset crop"; the panel's Reset also resets crop and background. Active-tool chips show "Crop" and "Background" when they differ from the default, with × to clear. English strings.

**Never:** No pixel editing, no export of the cropped image; no rotation by arbitrary angle controls beyond gestures and ±90°; no change to the stored original; no crop of a different aspect than requested by the user; do not change story 8's existing Frame buttons' behaviour.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Crop | `crop.set {0.25,0.25,0.5,0.5}` | TV and phones show only that region; view reset to fit; event `crop.changed` | none |
| Overlay frame | overlays added later | positions relative to the cropped image | none |
| Bad crop | w 0.01, NaN, x 1.2 | `err invalid` | scene unchanged |
| Rounding | x 1.0000001 | clamped, accepted | none |
| Undo crop | crop then `scene.undo` | previous crop and view restored | none |
| Preset | 1:1 on a 4000×3000 image | centred 3000×3000 square (w 0.75, h 1.0) | none |
| Aspect lock | drag a corner with 4:3 chosen | ratio held, stays inside the image | none |
| Fill | 4:3 image on 16:9 screen | image covers the screen, centred | none |
| Fit | after Fill | whole cropped image visible | none |
| Background | `background.set {color:"white"}` | surround white on TV and phones; invalid colour `err invalid` | none |
| No image | crop or fill with nothing shown | controls disabled; requests give `err invalid` | none |
| Restart | crop saved | restored with the scene | none |
| Reset | panel Reset | full image, fit, default background | none |

</intent-contract>

## Code Map

- `packages/drawing_scene/lib/src/scene_canvas.dart` -- `SceneCanvas(scene, view, imageSize, image, registry)`; has no crop handling today; add crop-aware layout (effective size = crop × image size, translate/clip) keeping the `view` notifier-only repaint rule; `view_math.dart` -- `fitScale`, `viewMatrix`; add `fillScale` and crop helpers (`croppedSize`, `presetRect`, `clampCrop`) in a new `crop_math.dart`
- `packages/drawing_scene/lib/src/scene.dart` -- `Crop`, `Background`, `Scene.copyWith`; `scene_history.dart` -- `SceneSnapshot` already includes crop and background
- `lib/tv/scene/scene_module.dart` -- `commit`, `_set`, `_reset`, `validView`, event helpers; add `crop.set`, `crop.reset`, `background.set`; `lib/tv/scene/viewer.dart` -- passes image size and now the crop; the decoder cap (2560) stays
- `lib/phone/scene/scene_preview.dart`, `lib/phone/phone_controller.dart` -- preview uses `SceneCanvas`; add `setCrop`, `resetCrop`, `setBackground`, `fill`, event handling for `crop.changed`, `background.changed`
- `lib/phone/tools/frame_panel.dart`, `tool_panel_registry.dart`, `active_tool_chips.dart` -- panel and chips; `lib/phone/settings/phone_settings.dart` -- default paper size and orientation for the Paper preset
- `test/scene_module_test.dart`, `test/scene_history_test.dart`, `test/phone_main_screen_test.dart`, `test/tv_viewer_test.dart`, `test/support/fake_phone_harness.dart` -- patterns and rig

## Tasks & Acceptance

**Execution:**
- `packages/drawing_scene/lib/src/crop_math.dart` -- `croppedSize`, `clampCrop`, `presetRect` (ratio presets, as-screen, paper), `fillScale`, handle-drag with aspect lock; unit tests with golden values -- shared math
- `packages/drawing_scene/lib/src/scene_canvas.dart` -- crop-aware rendering, widget tests (cropped layout, view change still repaints only the transform layer) -- render
- `lib/tv/scene/scene_module.dart` -- `crop.set`, `crop.reset`, `background.set`, validation, events, snapshot unchanged -- TV logic
- `lib/tv/scene/viewer.dart` -- feed crop to the canvas -- TV render
- `lib/phone/scene/scene_preview.dart`, `phone_controller.dart` -- crop in preview, requests, events, Fill -- phone state
- `lib/phone/tools/crop_editor.dart`, `frame_panel.dart`, `active_tool_chips.dart` -- editor, presets, panel additions, chips -- phone UI
- `test/` -- every matrix row on the real server, undo of crop and background, editor widget tests (handles, presets, lock, apply, cancel, reset), Fill math, chips, TV viewer crop rendering -- coverage

**Acceptance Criteria:**
- Given an image on the TV, when a phone crops to a region and applies, then the TV and every phone show only that region at fit, and Undo restores the previous framing.
- Given a 4:3 image on the 16:9 TV, when Fill is used, then the image covers the screen with no letterbox, and Fit shows the whole image again.
- Given the repo, `flutter analyze`, `flutter test` and both APK builds succeed.

## Design Notes

Render the crop by laying the full image in a `SizedBox` of the cropped size with an `OverflowBox` + `Transform.translate(-crop.origin * imageSize)` inside a `ClipRect`; the existing view `Transform` then wraps that box, so `viewMatrix` keeps using the cropped size. The editor works in the full image's own coordinate space (normalized), independent of any view transform.

## Verification

**Commands:**
- `flutter analyze`, `flutter test` and `cd packages/drawing_scene && flutter test` -- expected: clean, all pass
- `flutter build apk --release --target-platform android-arm -t lib/main_tv.dart` and `flutter build apk --debug -t lib/main_phone.dart` -- expected: APKs built

**Manual checks (if no CLI):**
- On the TV, crop a landscape photo to a 1:1 square and confirm the square fills the screen height with the grey or black surround.

## Spec Change Log

(empty: no bad_spec loopback)

## Review Triage Log

### 2026-11-20 — Review pass
- verdicts: 32 findings — high 0, medium 2, low 29, false 1, maybe-false 0
- findings (B = blind, V = verification gap, E = edge case; rows list the finding ids they cover):
  - `[medium]` `[patch]` B1, E6: a crop drawn on one image was applied to another when a second phone switched images — `crop.set` and `crop.reset` carry `imageId` (conflict on mismatch), the editor closes when the image changes
  - `[low]` `[patch]` B2: returned revision discarded after a crop — adopted
  - `[low]` `[patch]` B3, E12: remote crop or restore during a gesture was overwritten on release — gesture cancelled by an epoch counter
  - `[low]` `[patch]` B4: handles unusable on small crops — placed outside the rectangle below 96 dp
  - `[low]` `[patch]` B5, E13, claim: Fill ignored overscan, Reset and the Background chip assumed black — computed from the TV settings snapshot
  - `[low]` `[patch]` B6, E11: failed or refused frame actions looked successful — return false, message shown
  - `[low]` `[patch]` B7: crop equal to the current one added a history step — no-op
  - `[low]` `[patch]` B9: handles lacked labels — added
  - `[low]` `[patch]` E3: old picture kept taking gestures while a new image loaded — dropped on image change
  - `[low]` `[patch]` E7, E8: extreme aspect presets and drags produced invalid crops — null or the start rectangle
  - `[low]` `[patch]` E9: restored or loaded crops not validated — clamped, else full
  - `[low]` `[patch]` claim (swatches without an image): enabled while online
  - `[low]` `[patch]` V1, V2, V3, V4 and the test expression: Frame panel reset, cropped gestures, clear and reset, Fill with crop and rotation — tests added
  - `[low]` `[reject]` B8, B10: duplicated background table, flip icon, other test gaps — cosmetic or covered
  - `[low]` `[reject]` E2, E4, E5, E10, E14: decoder throw, quality change mid-load, tap during remote view, dispose race, preview size cap — covered earlier or rare
  - `[false]` `[reject]` E1: failed decode cannot be retried — the story 4 viewer retries on re-select and has tests

## Auto Run Result

Status: done

**Summary:** `crop` is now real: `SceneCanvas` lays out the cropped region so view math and later overlays use the cropped frame on phone and TV. New requests `crop.set`, `crop.reset` and `background.set` (black, 18 % grey, white), all undoable. Phone Frame panel gained Crop, Fill, Reset crop and background swatches; a full-screen crop editor has eight 48 dp handles, a move area, presets (Free, 1:1, 4:3, 3:2, 16:9, A-series, Paper, As screen) with aspect lock, Apply, Cancel and Reset. Active-tool chips show Crop and Background.

**Files:** `packages/drawing_scene/lib/src/{crop_math,scene_canvas}.dart`, `lib/tv/scene/{scene_module,viewer}.dart`, `lib/phone/{phone_controller,scene/scene_preview,tools/crop_editor,tools/frame_panel,tools/active_tool_chips}.dart`, tests.

**Review:** 32 findings; patch rows applied in 15 groups (1 medium, 14 low); 0 deferred; the rest rejected with reasons above.

**Follow-up review recommended:** false (one medium patched).

**Verification:** `flutter analyze` clean; 384 app tests and 57 package tests pass; TV release APK (23.3 MB) and phone debug APK build.

**Residual risks:** the crop editor's handles and gestures were tested with simulated pointers only; for crops under 48 dp the top and bottom edge handles can overlap the shifted corner handles; selecting a new image resets the crop (the spec was silent).
