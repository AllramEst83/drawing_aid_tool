---
title: 'Measuring tools'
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
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/stories/11-composition-overlays-and-paper-grid.md'
  - '{project-root}/SPEC-phone-tv-connection.md'
warnings: ['oversized']
deferred: []
---

<intent-contract>

## Intent

**Problem:** The artist can lay composition guides over the reference but cannot measure it: how steep an edge is, whether two features line up vertically, how long one part is compared with another, or mark key landmarks to find again on paper.

**Approach:** Add four measuring overlay kinds on top of the story 11 overlay system (angle, plumb and level line, proportion ruler, landmark pins), with exact readouts drawn on the TV and the phone and point-by-point editing on the phone preview.

## Boundaries & Constraints

**Always:** Build on story 11: the new kinds are overlay kinds (`angle`, `plumb`, `ruler`, `pins`) that use `overlay.add`, `overlay.update`, `overlay.remove`, hot `overlay.live`, `SceneModule.commit` (undoable), the 12-guide limit, the live-drag claim and timeout, `OverlayGeometry` plus `defaultOverlayRegistry()` renderers, the shared style params (`color`, `opacity`, `width`, `halo`, `space`), the Guides panel and chips. No new message types. Measurements are computed in image-pixel space of the cropped image (frame size), so they are exact for any aspect ratio and unchanged by zoom, rotation and mirroring. Kinds and params (all points normalized to the cropped image, finite, within -1..2):
- `angle`: `points` = three points `[{x,y},{x,y},{x,y}]` (middle is the vertex), or `mode: "horizontal"` with two points (the angle between the line and the horizontal, 0 to 90°); `OverlayGeometry.angleDegrees(params, frame)` returns the angle between 0 and 180 (rounded to 0.1° for display) and the renderer draws both arms, an arc and the label "47.3°" beside the vertex.
- `plumb`: `orientation` `vertical|horizontal` and `pos` 0..1 (x for vertical, y for horizontal); a full-length line with the label "Plumb" or "Level"; draggable.
- `ruler`: `segments` up to 6 of `{x1,y1,x2,y2}` and `unit` (index of the segment that equals 1.00); the renderer draws numbered segments with the label "1.00" on the unit and "2.40×" style ratios on the others (`OverlayGeometry.rulerRatios`); a zero-length unit segment shows "-" for all ratios; an invalid `unit` index falls back to 0.
- `pins`: up to 20 `{x,y}` drawn as numbered markers 1 to n (renumbered when one is removed).
All four go through `OverlayGeometry.validate` (counts, ranges, finite, required keys, `unit` in range) and the renderers must tolerate malformed params without throwing. Readout text is drawn in the overlay colour with the halo so it is legible on any image, with a minimum on-screen size on both TV and phone. Phone: the Guides panel gets a "Measure" section with four add tiles (icon, label, one-line explanation, for example "Angle: measures the angle between two edges"), an editor per kind showing the live readout, and placement and editing on the preview: tapping the preview places the next point of the tool being edited (angle: 3 taps, pins: one tap per pin, ruler: 2 taps per segment), endpoints and pins are draggable with 48 dp targets and send `overlay.live` while dragging and one `overlay.update` on release (reuse the story 11 handle-drag machinery, generalized from custom lines; a system cancel restores the original points), plumb has a draggable handle, "Delete point" for a selected pin or segment, and the readouts also appear in the editor. Editing mode ends with a chip "Editing angle ×" like story 11. Chips for existing tools read for example "Angle 47.3° ×", "Ruler ×", "Pins 5 ×". `overlay.add` for these kinds with no params creates sensible defaults (angle: three points forming a visible 90° corner; plumb vertical at 0.5; ruler: one segment as the unit; pins: none) so the tool is usable at once. English strings.

**Never:** No physical units or calibration (the ruler is relative, "unit = 1"); no drawing or tracing of the user's own work; no new request types; no CPU-heavy per-frame geometry (cache by params and frame); no change to story 11 behaviour for existing kinds; do not exceed the 12-guide limit.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Right angle | points (1,0.5), (0.5,0.5), (0.5,0) (vertex in the middle) on any image | 90.0° | none |
| Aspect | same normalized points on a 4:3 image | angle computed in pixel space, not normalized space | none |
| Horizontal mode | two points rising 45° in pixels | 45.0° | none |
| Degenerate | arm of length 0 | readout "-", nothing drawn for that arm | no throw |
| Plumb | `vertical`, pos 0.25 | full-height line at x = 0.25 of the cropped image, moves with the image | pos clamped 0..1 on input, rejected outside |
| Ruler | segments lengths 100, 240, 50 px, unit 0 | "1.00", "2.40×", "0.50×" | unit out of range falls back to 0 |
| Zero unit | unit segment length 0 | all ratios "-" | none |
| Pins | 5 pins, remove the 2nd | markers renumbered 1 to 4 | none |
| Limits | 7th ruler segment, 21st pin | `err invalid` | scene unchanged |
| Bad params | NaN, wrong point count, missing keys | `err invalid` | scene unchanged |
| Transform | pinch, rotate, mirror | marks follow the image; readouts unchanged | none |
| Live | dragging an endpoint | `overlay.live` relayed, TV repaints overlay layer only, one undo step after release | cancel restores original points |
| Tap placement | angle editor, 3 taps | three points placed in order, readout appears after the third | taps outside the image ignored |
| Undo | add, drag, remove, undo | each reverts exactly | none |
| Crop | cropped image | measures in the cropped frame | none |

</intent-contract>

## Code Map

- `packages/drawing_scene/lib/src/overlay_geometry.dart` -- `kGuideKinds`, `OverlayGeometry.validate(kind, params)`, `lines`, `kMaxGuides`, `kMaxCustomLines`; add the four kinds' validation and geometry (`angleDegrees`, `rulerRatios`, pin and plumb geometry) and defaults
- `packages/drawing_scene/lib/src/overlay_renderers.dart` -- `GuideRenderer`, `defaultOverlayRegistry()`, halo, width scaling, label painting with a `TextPainter` cache; add renderers for the new kinds
- `lib/tv/scene/scene_module.dart` -- `_overlayAdd` (defaults, validation, 12 limit), `_overlayUpdate`, `_overlayLive`, restore/clean of saved overlays; extend default params for the new kinds; no new handlers
- `lib/phone/phone_controller.dart` -- `addGuide`, `updateGuide`, `liveGuide`, `startEditingGuide`, drag state (`_draggingGuides`); `lib/phone/scene/scene_preview.dart` -- custom-lines handle layer (`_grabHandle`, `_dragHandle`, `_releaseHandle`, cancel); generalize to a point-handle layer for any kind with points
- `lib/phone/tools/guides_panel.dart`, `guide_editors.dart`, `register_tools.dart`, `active_tool_chips.dart` -- add the Measure section, editors, chips
- `test/overlay_module_test.dart`, `test/guides_panel_test.dart`, `packages/drawing_scene/test/overlay_geometry_test.dart`, `overlay_renderers_test.dart`, `test/support/fake_phone_harness.dart` -- patterns, rig and the counting-renderer approach

## Tasks & Acceptance

**Execution:**
- `packages/drawing_scene/lib/src/overlay_geometry.dart` -- new kinds: validation, defaults, `angleDegrees`, `rulerRatios`, point and line geometry; golden unit tests including non-square frames -- shared geometry
- `packages/drawing_scene/lib/src/overlay_renderers.dart` -- renderers with readout labels, tolerance for malformed params; renderer tests -- shared render
- `lib/tv/scene/scene_module.dart` -- accept the kinds, defaults on empty params, save and restore -- TV logic
- `lib/phone/scene/scene_preview.dart`, `phone_controller.dart` -- generalized point-handle layer, tap placement, delete point, cancel -- phone interaction
- `lib/phone/tools/guides_panel.dart`, `guide_editors.dart`, `active_tool_chips.dart` -- Measure section, editors with readouts, chips -- phone UI
- `test/` -- every matrix row (real rig for server rows, widget tests for placement, dragging, readouts, chips), crop and transform cases -- coverage

**Acceptance Criteria:**
- Given an image on the TV, when a phone adds an angle tool and taps three points on the preview, then the TV shows the two arms, the arc and the angle in degrees, matching the pixel-space geometry.
- Given a ruler with three segments, when the second is 2.4 times the unit, then both screens show "2.40×" and the value stays the same after zoom, rotation and mirroring.
- Given an endpoint drag is cancelled by the system, then the original points return on the phone and the TV.
- Given the repo, `flutter analyze`, `flutter test` and both APK builds succeed.

## Design Notes

Angle at vertex `B` for points `A, B, C` in pixel space: `acos(((A-B)·(C-B)) / (|A-B||C-B|))` in degrees, with `x*frame.width`, `y*frame.height` first. For `mode: horizontal` use `atan2(|dy|, |dx|)`. Labels are placed offset from the vertex along the angle bisector inside the screen. Reuse the story 11 claim/timeout, so a dropped phone mid-drag restores the committed points.

## Verification

**Commands:**
- `flutter analyze`, `flutter test` and `cd packages/drawing_scene && flutter test` -- expected: clean, all pass
- `flutter build apk --release --target-platform android-arm -t lib/main_tv.dart` and `flutter build apk --debug -t lib/main_phone.dart` -- expected: APKs built

**Manual checks (if no CLI):**
- On the TV, measure the slope of a roof edge and compare it against the same line drawn on paper with a protractor.

## Spec Change Log

(empty: no bad_spec loopback; the "Right angle" example in the matrix was corrected: the vertex is the middle point)

## Review Triage Log

### 2026-11-21 — Review pass
- verdicts: 25 findings — high 0, medium 0, low 22, false 3, maybe-false 0
- findings (B = blind, V = verification gap, E = edge case; rows list the finding ids they cover):
  - `[low]` `[patch]` B1: a failed undo or redo left stale live drag geometry on the TV — released and republished before throwing
  - `[low]` `[patch]` B3: readouts used a made-up 1280×720 frame until the preview loaded — null frame size, "-" shown
  - `[low]` `[patch]` E1: a tap near an existing point while placing grabbed the handle — placing taps always place
  - `[low]` `[patch]` E4, E5, B7: lost pending points on a failed final tap, mode change, remote update; pin limit kept placing — restored, cleared, ends
  - `[low]` `[patch]` E8: a mode-only angle update was rejected — defaults substituted on the TV
  - `[low]` `[patch]` B2: `points`/`pins` alias inconsistency — normalized in one place
  - `[low]` `[patch]` B9: "Delete point" for a ruler segment — labelled per kind; stray block removed
  - `[low]` `[patch]` V1, V2, V3 and the B tests: angle mode chip, placement limits, renderer readout counts, ruler unit shift, crop and screen-space cases — tests added
  - `[low]` `[reject]` B6, B8, B10, B11, E2, E3, E6, E7, E9-claim: overlapping readouts, rollback detail, duplicated hex, formatting, malformed entries, off-screen clamping, stale chip during a drag, per-paint caching — cosmetic or performance to measure on the TV
  - `[false]` `[reject]` B4 and claim: ruler labels "1.00" versus "2.40×" differ — specified exactly that way
  - `[false]` `[reject]` B5: no real-world ruler scale — explicit non-goal
  - `[false]` `[reject]` E10-claim: handle targets under 48 dp — the hit radius is 36 logical px, a 72 px diameter

## Auto Run Result

Status: done

**Summary:** Four measuring overlay kinds on the story 11 overlay system: `angle` (three points or against the horizontal, readout to 0.1°), `plumb` (vertical or level line), `ruler` (up to 6 segments, one is the unit, others show ratios like "2.40×"), `pins` (up to 20 numbered landmarks). All computed in pixel space of the cropped image, exact under zoom, rotation and mirroring. Phone Measure section with explained tiles, tap placement, draggable handles, live readouts and chips; system cancel restores points.

**Files:** `packages/drawing_scene/lib/src/{overlay_geometry,overlay_renderers}.dart`, `lib/tv/scene/scene_module.dart`, `lib/phone/{phone_controller,scene/scene_preview,tools/guides_panel,tools/guide_editors,tools/active_tool_chips}.dart`, tests.

**Review:** 25 findings; patch rows applied in 8 groups (all low); 0 deferred; the rest rejected with reasons above.

**Follow-up review recommended:** false.

**Verification:** `flutter analyze` clean; 458 app tests and 132 package tests pass; TV release APK (23.4 MB) and phone debug APK build.

**Residual risks:** never compared against a protractor on the TV; geometry is recomputed per paint (cheap for these shapes, not measured on the Sony); a few measure readouts can overlap when points are close together.
