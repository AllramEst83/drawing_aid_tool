---
title: 'Value and colour filters'
type: 'feature'
created: '2026-11-21'
status: 'done'
baseline_revision: 'NO_VCS'
review_loop_iteration: 0
followup_review_recommended: true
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

**Problem:** The artist studies a reference by values and shapes, but the TV can only show the photo as it is: there is no way to see it in greyscale, reduce it to a few tones, squint it, boost contrast, invert it, or outline its edges, and no quick way to compare with the original.

**Approach:** Add non-destructive, GPU-rendered image filters to the scene, rendered identically on the TV and the phone preview, with a Values panel that has presets, per-filter controls, hold-to-compare and a side-by-side view.

## Boundaries & Constraints

**Always:** Follow connection spec §6.5 (filters run on the GPU, no per-pixel CPU work) and image-tools.md "Values and colour". The stored original is never changed. `Scene.filters` (model from story 1) is extended additively and tolerantly: `greyscale` bool, `posterize` 0 or 2-5 bands, `thresholds` (optional ascending list of `posterize - 1` values in 0..1, default evenly spaced), `blur` 0-20 (px at 1080p, scaled by screen height / 1080), `brightness` -1..1 (default 0), `contrast` 0.5-2 (default 1), `saturation` 0-2 (default 1), `invert` bool, `edge` 0-1 outline strength (0 off), `split` bool. Unknown keys are ignored, bad values fall back to defaults, `fromJson` never throws on filters. Requests: `filters.set {…partial}` (any role; merges, validates every key, `err invalid` for a bad value with nothing changed; goes through `SceneModule.commit` so it is undoable with the label "Filters changed", persisted and broadcast as a revisioned `filters.changed {filters, by}`); consecutive `filters.set` from the same device within 1.5 s update the top history entry instead of adding a step (so dragging a slider is one undo step); `filters.set {}` of all defaults equals off. `filters.peek {on}` is a hot, unrevisioned request/frame (any role): while any phone holds peek the TV and every phone show the unfiltered image; it is TV-local state, never persisted or in history, and is released automatically when that phone disconnects or after 8 s without a refresh (the phone repeats `on:true` every 2 s while held). Rendering: a shared `FilteredImage` in `packages/drawing_scene` draws the decoded `ui.Image` through a fragment shader program plus `ColorFilter`/`ImageFilter.blur` where that is enough: greyscale, brightness, contrast, saturation and invert are one composed colour matrix; posterize (notan: luminance split into bands rendered as evenly spaced greys using the thresholds) and edge outline (Sobel on luminance) are fragment shaders; blur is `ImageFilter.blur`, applied before the value filters ("squint first"). Shader assets are declared in the package `pubspec.yaml` (`flutter: shaders:`) and must build and run in the 32-bit ARM release TV APK and on the phone with the same output. When a shader program is unavailable (for example in widget tests or an unsupported backend) the renderer falls back to the colour-matrix and blur subset and draws posterize and edge as unchanged, never throwing. Split view (`split: true`) draws the original on the left half and the filtered image on the right, with a thin divider, inside the same transformed image frame (the split follows the image, not the screen). Filters apply to the image layer only, never to overlays. Live view gestures keep running at display frame rate with filters on: the filter pipeline must use the same decoded image and must not re-decode or rebuild the widget tree on `view` changes. Phone Values panel (registered into the Values tab): preset row (Original, Greyscale, "Values (notan 3)", Squint; plus the user's saved presets), toggles and sliders for every filter with value labels and one-line explanations ("Notan: shows only light and dark shapes", "Squint: blurs detail so you judge big shapes"), notan band chips Off/2/3/4/5 with threshold sliders when 2 or more, a large "Hold to compare" button (press and hold sends `filters.peek`, release stops it; the phone preview shows the original while held), a "Side by side" switch, "Save as preset" (name, up to 10 presets stored in phone settings, delete with confirm) and Reset (all filters off). Sliders update the phone preview at once and send at most one `filters.set` per 100 ms with a final one on release. Chips appear for active filters ("Greyscale ×", "Notan 3 ×", "Squint ×", "Contrast ×", "Outline ×", "Invert ×", "Side by side ×") and × clears that filter. English strings.

**Never:** No CPU per-pixel loops over the image; no filtering of overlays or UI; no export or saving of filtered images; no colour picker or palette (story 14); no timers; do not change story 4's decode-once rule.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Greyscale | `filters.set {greyscale:true}` | TV and phones greyscale, `filters.changed` | none |
| Notan | `{posterize:3}` | 3 value bands, evenly spaced greys, default thresholds | `posterize:1` or `6` gives `err invalid` |
| Thresholds | `{posterize:3, thresholds:[0.2,0.7]}` | band edges at 0.2 and 0.7 | wrong length or unsorted gives `err invalid` |
| Squint | `{blur:12}` | detail blurred, scaled by screen height | `blur:50` gives `err invalid` |
| Colour | brightness 0.3, contrast 1.4, saturation 0 | matches the composed matrix | out of range gives `err invalid` |
| Outline | `{edge:0.8}` | edge outline strength 0.8 | `edge:2` gives `err invalid` |
| Invert | `{invert:true}` | inverted image | none |
| Combined | greyscale + notan 4 + blur 6 | blur, then greyscale, then bands | none |
| Partial merge | set `blur` only | other filters kept | none |
| Undo | slider drag then `scene.undo` | one step restores the pre-drag filters | none |
| Peek | `filters.peek{on:true}` held | everyone sees the original; release or disconnect restores filters | auto-release after 8 s |
| Split | `{split:true}` | original left, filtered right, divider, follows pan/zoom | none |
| Fallback | no shader available | colour matrix and blur only, no throw | none |
| Restart | filters set | restored with the scene | corrupt saved filters give defaults |
| Gestures | pinch with filters on | image follows fingers at display frame rate, no re-decode | none |
| No image | filters with nothing shown | stored (filters are scene state); nothing drawn | none |

</intent-contract>

## Code Map

- `packages/drawing_scene/lib/src/scene.dart` -- `Filters` (`greyscale`, `posterize`, `blur`, `contrast`, `invert`, `isOff`, `fromJson`, `copyWith`, equality), `Scene`; extend additively; `scene_history.dart` -- `SceneSnapshot` already includes `filters`
- `packages/drawing_scene/lib/src/scene_canvas.dart` -- layout: `image` child inside the crop frame and the `view` `Transform` (`SceneCanvas(scene, view, imageSize, image, registry, liveOverlays)`); the `image` is a `Widget` today, so add a `FilteredImage` widget the TV viewer and phone preview use instead of a plain `RawImage`
- `lib/tv/scene/scene_module.dart` -- `commit` (add a coalescing option keyed by device and kind), `_publishScene`, hot handlers pattern (`_live`, `_overlayLive`: seq, claim, no await), `onPresenceChanged`, `liveGuideTimeout` pattern for auto-release; add `filters.set`, `filters.peek`, a `peeking` notifier and `filters.changed`
- `lib/tv/scene/viewer.dart` -- builds the decoded `ui.Image` into `SceneCanvas` (decode once); pass peek and filters to the new `FilteredImage`
- `lib/phone/phone_controller.dart`, `lib/phone/scene/scene_preview.dart` -- scene state, events, `sendLive`, preview image (`ui.Image` from `loadPreview`); `lib/phone/settings/phone_settings.dart` -- store the saved presets; `lib/phone/tools/tool_panel_registry.dart`, `register_tools.dart`, `active_tool_chips.dart` -- `ToolTab.valuesTab` slot is empty today ("arrives in a later update")
- `packages/drawing_scene/pubspec.yaml`, `pubspec.yaml` -- shader declaration; `lib/tv/settings/tv_settings.dart` -- no change needed
- `test/scene_module_test.dart`, `test/overlay_module_test.dart`, `test/guides_panel_test.dart`, `test/support/fake_phone_harness.dart`, `test/tv_viewer_test.dart` -- patterns and rig

## Tasks & Acceptance

**Execution:**
- `packages/drawing_scene/lib/src/scene.dart` -- extend `Filters` with validation helpers (`Filters.validate(partial)`), tolerant JSON, `isOff`, equality; unit tests -- model
- `packages/drawing_scene/lib/src/filter_math.dart` -- colour-matrix composition, threshold defaults, band mapping reference function (`posterizeBand`), blur scaling; golden unit tests -- shared math
- `packages/drawing_scene/shaders/*.frag`, `lib/src/filtered_image.dart`, `pubspec.yaml` -- posterize and Sobel shaders, `FilteredImage` with fallback, split view, peek; widget tests for the fallback path and split layout -- render
- `lib/tv/scene/scene_module.dart` -- `filters.set` (coalescing commit), `filters.peek` (hot, auto-release), events, snapshot, restore validation -- TV logic
- `lib/tv/scene/viewer.dart` -- use `FilteredImage` -- TV render
- `lib/phone/phone_controller.dart`, `scene_preview.dart` -- filter requests (100 ms coalescing), peek holding, local preview, saved presets -- phone state
- `lib/phone/tools/values_panel.dart`, `register_tools.dart`, `active_tool_chips.dart`, `lib/phone/settings/phone_settings.dart` -- panel, presets, chips -- phone UI
- `test/` -- every matrix row on the real rig (set, validation, merge, undo coalescing, peek with release on disconnect and timeout, persistence, corrupt saved filters), widget tests for panel, presets, hold-to-compare, chips, split, TV viewer adoption -- coverage

**Acceptance Criteria:**
- Given an image on the TV, when a phone turns on notan 3 and squint, then the TV and every phone show the filtered image, and Undo restores the previous look in one step.
- Given hold-to-compare is pressed on a phone, when it is released or the phone disconnects, then the filtered image returns everywhere.
- Given the TV release APK on the Sony, when filters are on and the phone pinches, then the image still follows the fingers (verified manually on the TV; the code must not re-decode or rebuild the tree per frame).
- Given the repo, `flutter analyze`, `flutter test` and both APK builds succeed.

## Design Notes

Colour matrix order: brightness and contrast about 0.5 grey, saturation by luminance blend (0.2126, 0.7152, 0.0722), invert last; greyscale is saturation 0. The posterize shader reads the filtered luminance, finds the band from the thresholds and outputs `band / (n - 1)` as grey; the Sobel shader outputs a dark edge line over the image scaled by `edge`. Keep shader uniform sets small (floats and a sampler) so they run on 32-bit ARM Impeller (Vulkan) and on the phone alike. Peek is a `ValueNotifier<bool>` on the TV; the phone mirrors it from the relayed hot frame.

## Verification

**Commands:**
- `flutter analyze`, `flutter test` and `cd packages/drawing_scene && flutter test` -- expected: clean, all pass
- `flutter build apk --release --target-platform android-arm -t lib/main_tv.dart` and `flutter build apk --debug -t lib/main_phone.dart` -- expected: APKs built (the shaders are compiled into both)

**Manual checks (if no CLI):**
- On the Sony with notan 3 plus squint on, pinch and pan on the phone and confirm the image follows smoothly and hold-to-compare flips instantly.

## Spec Change Log

(empty: no bad_spec loopback)

## Review Triage Log

### 2026-11-21 — Review pass
- verdicts: 40 findings — high 0, medium 4, low 34, false 2, maybe-false 0
- findings (B = blind, V = verification gap, E = edge case; rows list the finding ids they cover):
  - `[medium]` `[patch]` B1: sliders could not return to neutral, so chips stayed lit and "Original" never selected — 0.02 neutral band and slider detent
  - `[medium]` `[patch]` B4, E8, V1: a failed shader load was cached forever, silent, and no app-level test proved the shaders are bundled — not cached, logged, a "not available" note, and a root test that `FilterPrograms.load()` is non-null
  - `[low]` `[patch]` B2: rendering ran inside `build()` — scheduled after the frame, latest request wins
  - `[low]` `[patch]` B3: outline thickness differed between phone and TV — `uStep` uniform from the fit factor
  - `[low]` `[patch]` B5, E10, E11: a failed render stage lost everything, partial leaks, retire timing — last good stage, reported, disposed
  - `[low]` `[patch]` B6, B7, B8, E13, E15: blur wording, label rounding, `copyWith` thresholds — fixed
  - `[low]` `[patch]` B11, E14: undo coalescing by time only, view drift folded in — subset keys only, drift absorbed first
  - `[low]` `[patch]` B12: unknown `filters.set` keys accepted — rejected on the request path
  - `[low]` `[patch]` B13: preset name clashes, saving while off, damaged stored presets — fixed
  - `[low]` `[patch]` E1, E2, E3, E4, V2: peek timers shared and late, remote peeker never expiring, unknown holder cleared by others, disconnect during a hold — per-peeker expiry, each refresh relayed with an aggregate flag
  - `[low]` `[patch]` E5, E6, V3: pending thresholds dropped wrongly, stale pending filters after reconnect — fixed, tested
  - `[low]` `[patch]` V-others: rollback test, split plus peek — tests added
  - `[low]` `[reject]` B9, B10, B15, E7, E9, E12: accessibility of hold, TV cue and filters persisting across images, test gaps, own-event ordering — not specified or rare
  - `[false]` `[reject]` B14 and the split claim: split follows the image, not the screen — the spec says "inside the same transformed image frame"
  - `[low]` `[reject]` the slider-undo claim: one drag with another commit mid-drag becomes several steps — acceptable

## Auto Run Result

Status: done

**Summary:** Non-destructive GPU filters rendered identically on the TV and the phone preview: greyscale, notan (2-5 bands with thresholds), squint blur, brightness, contrast, saturation, invert, edge outline, side-by-side, and hold-to-compare. `filters.set` is undoable and coalesces slider drags; `filters.peek` is hot and releases on disconnect or timeout. Two fragment shaders (`posterize.frag`, `edge.frag`) are bundled; without them the renderer falls back to colour matrix and blur. Phone Values panel with presets (including user presets), sliders, notan chips, hold-to-compare, split switch, chips and Reset.

**Files:** `packages/drawing_scene/lib/src/{scene,filter_math,filtered_image}.dart`, `packages/drawing_scene/shaders/*.frag`, `lib/tv/scene/{scene_module,viewer}.dart`, `lib/phone/{phone_controller,scene/scene_preview,tools/values_panel,tools/active_tool_chips,settings/phone_settings}.dart`, tests.

**Review:** 40 findings; patch rows applied in 12 groups (2 medium, 10 low); 0 deferred; the rest rejected with reasons above.

**Follow-up review recommended:** true. Two medium patches (shader loading and slider neutral) plus a changed peek relay protocol; the GPU cost on the Sony and the shaders actually loading in the release APK have not been verified on the device.

**Verification:** `flutter analyze` clean; 538 app tests and 169 package tests pass; TV release APK (23.5 MB) and phone debug APK build; shader pixel tests pass in `flutter test`.

**Residual risks:** each filter change re-renders up to 2560 px images on the GPU (unmeasured on the Sony); the first use of notan or outline can show a brief unfiltered frame while the shader loads; filters persist across image changes.
