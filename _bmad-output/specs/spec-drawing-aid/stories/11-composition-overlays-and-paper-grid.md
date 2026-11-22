---
title: 'Composition overlays and paper grid'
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
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/settings.md'
  - '{project-root}/SPEC-phone-tv-connection.md'
warnings: ['oversized']
deferred: []
---

<intent-contract>

## Intent

**Problem:** The artist has the reference framed but no composition guides over it: no grid to transfer proportions to paper, no thirds, golden ratio, diagonals or centre lines, and no way to know what cell size to draw on the sheet.

**Approach:** Implement the guide overlays as shared vector renderers used identically by the TV and the phone preview, add the overlay requests (including a hot live path for continuous edits), and add a Guides panel with a paper-grid mode that tells the artist the cell size to draw.

## Boundaries & Constraints

**Always:** Follow connection spec §6.3, §8, §9 "Overlay kinds for v1" and image-tools.md "Composition overlays". Kinds and params (all kinds also take `color` hex #RRGGBB, `opacity` 0.1-1, `width` 1-8 in 1080p pixels (renderers scale by screen height / 1080), `halo` bool (a dark 40 % outline under the line so it reads on light and dark areas; default on), and `space` `image|screen`):
- `grid`: `cols` 1-20, `rows` 1-20, `diagonals` bool, `labels` bool (A1 style: letters for columns, numbers for rows), optional paper mode `paper` `{size: A5|A4|A3|A2|Letter, orientation: portrait|landscape}`. In paper mode the grid is drawn over the largest rectangle of the paper's aspect centred in the (cropped) image, the rest of the image is dimmed lightly, and `OverlayGeometry.paperCells` returns the cell size in mm (`paperW/cols`, `paperH/rows`) for the phone to show in cm or in per the units setting, for example "A3 landscape, 4 x 4 cells of 10.5 x 7.4 cm".
- `thirds`, `golden_grid` (lines at 0.382 and 0.618), `centre` (`style` `cross|lines`: cross is two lines through the middle, lines adds the diagonals' midpoints), `diagonals` (`mode` `baroque|sinister|both|reciprocal`; reciprocal adds the perpendiculars from the corners to the diagonals, the armature), `golden_spiral` (`corner` `tl|tr|bl|br`, `rot` 0-3 quarter turns, drawn in the largest golden-ratio rectangle inside the image anchored at that corner, with its rectangle subdivisions), `custom_lines` (`lines` up to 20 of `{x1,y1,x2,y2}` in image space, finite, within -1..2).
Image-space overlays move, zoom, rotate and mirror with the image through `viewMatrix`; screen-space overlays stay on the screen. Geometry lives in a pure Dart class in the shared package (`OverlayGeometry`: line lists, spiral polyline, paper window, cell labels) so it is testable with golden values at several view transforms; `defaultOverlayRegistry()` registers one `OverlayRenderer` per kind and is used by the TV viewer and the phone preview. Requests (any role, bounds-checked): `overlay.add {kind, space, params}` → `{id}`, event `overlay.added {overlay}`; `overlay.update {id, params}` (merge, validated), event `overlay.updated {id, params}`; `overlay.remove {id}`, event `overlay.removed {id}`; `overlay.clear {}`; `guides.set {hidden}` toggles a transient, persisted `Scene.guidesHidden` flag (not in undo history) with event `guides.changed {hidden}`. Add, update, remove and clear go through `SceneModule.commit` (undoable, labels "Guide added", "Guide changed", "Guide removed", "Guides cleared"); at most 12 overlays (`err invalid` "Too many guides"); unknown `kind` or invalid params give `err invalid`. `overlay.live {id, seq, params}` is `hot`: validated, per-device `seq`, 300 ms claim per overlay id, applied to the TV's live overlay notifier with no `await`, no DB access, relayed unrevisioned to other phones; the closing `overlay.update` records one history step. Rendering: overlays paint in a `RepaintBoundary` repainted by the live view and live overlay notifiers only, never by rebuilding the tree. New overlays default colour and opacity from the TV settings snapshot (`overlayColor`, `overlayOpacity`). Phone: the Guides tab registers a panel with "Add guide" tiles (icon, label and one-line explanation each, for example "Rule of thirds: splits the picture into nine equal parts"), a list of active guides (tap to edit, × to remove), a "Hide all guides" switch, per-kind editors (colour presets white, black, red, yellow, cyan and blue; opacity and width sliders that send `overlay.live` once per display frame and `overlay.update` on release; grid steppers, paper mode toggle with paper size and orientation defaulting from the phone's paper settings and the cell-size readout in the phone's units; spiral corner and rotation buttons; diagonals mode chips; centre style; custom lines: "Add line" then drag the endpoints on the preview, which sends `overlay.live` while dragging), and Reset removes all guides; chips show each guide ("Grid 4 x 4 ×", "Thirds ×") with × to remove. English strings.

**Never:** No angle, plumb, ruler or pin tools (story 12); no filters (story 13); no freehand drawing; no per-pixel CPU painting; no raster guides; do not rebuild the whole widget tree on `overlay.live`.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Add grid | `overlay.add {grid, cols 4, rows 4}` | `{id}`, grid drawn on TV and phones, `overlay.added` | none |
| Image space | pinch, rotate, mirror | grid follows the image | none |
| Screen space | `space: screen` thirds | stays put while the image moves | none |
| Paper mode | A3 landscape, 4 x 4 | grid over a 42:29.7 window, cell readout 10.5 x 7.4 cm (4.1 x 2.9 in in inches) | none |
| Labels | `labels: true` | A1 to D4 style cell labels | none |
| Spiral | corner `br`, rot 1 | spiral in the golden rectangle anchored bottom-right, rotated a quarter turn | none |
| Reciprocal | `mode: reciprocal` | diagonals plus corner perpendiculars | none |
| Custom lines | 3 lines, 21st added | lines drawn; 21st gives `err invalid` | none |
| Live | 500 `overlay.live` from one phone | relayed in order, TV repaints only the overlay layer, zero DB writes, one history step after `overlay.update` | stale `seq` dropped; other device's frames dropped within 300 ms |
| Limit | 13th overlay | `err invalid` "Too many guides" | scene unchanged |
| Bad params | `cols` 0, `opacity` 5, bad hex, unknown kind | `err invalid` | scene unchanged |
| Undo | add, update, remove, then undo | each reverts exactly | none |
| Hide | `guides.set {hidden:true}` | no guides drawn anywhere, overlays kept | none |
| Defaults | TV overlay colour red | new guides start red | none |
| Persist | restart | overlays restored with the scene | invalid saved overlay dropped |
| Crop | cropped image | image-space guides use the cropped frame | none |

</intent-contract>

## Code Map

- `packages/drawing_scene/lib/src/scene_canvas.dart` -- `OverlayRenderer`, `OverlayRendererRegistry`, `_OverlayPainter` (paints `scene.overlays` repainted by the `view` notifier; `registry[o.kind]?.paint(ctx, o)`); add a live overlay notifier (`ValueListenable` of current overlays) merged into the painter's `repaint`, and the `RepaintBoundary`
- `packages/drawing_scene/lib/src/scene.dart` -- `OverlaySpec{id,kind,space,params}`, `OverlaySpace`, `Scene` (add `guidesHidden` additively, tolerant JSON), `scene_history.dart` -- `SceneSnapshot` includes `overlays` already; `view_math.dart` -- `viewMatrix`, `imageToScreen`; `crop_math.dart` -- `croppedSize`
- `lib/tv/scene/scene_module.dart` -- `commit`, `validView`, `_live` (hot pattern: seq, claim, `_maxSeq`, no await), snapshot, restore, `_travel`; add overlay handlers and a live overlay notifier; `lib/tv/scene/viewer.dart` -- builds `SceneCanvas(...)`; pass registry and the notifier
- `lib/phone/phone_controller.dart`, `lib/phone/scene/scene_preview.dart` -- scene state, events, `settings` snapshot, `sendLive` pattern for `view.live`; `lib/phone/tools/tool_panel_registry.dart`, `register_tools.dart`, `active_tool_chips.dart` -- register the Guides panel and chips; `lib/phone/settings/phone_settings.dart` -- units and default paper
- `lib/tv/settings/tv_settings.dart` -- `overlayColor` presets and `overlayOpacity` stored for this story
- `test/scene_module_test.dart`, `test/framing_test.dart`, `test/scene_preview_test.dart`, `test/support/fake_phone_harness.dart` -- patterns, rig and the write-counting DB

## Tasks & Acceptance

**Execution:**
- `packages/drawing_scene/lib/src/overlay_geometry.dart` -- pure geometry for every kind, paper window, cell labels, `paperCells`, validation helper `validateOverlay(kind, params)`; golden unit tests at several view transforms -- shared geometry
- `packages/drawing_scene/lib/src/overlay_renderers.dart` -- renderers and `defaultOverlayRegistry()`, halo and width scaling, screen vs image space; painter tests -- shared render
- `packages/drawing_scene/lib/src/scene_canvas.dart`, `scene.dart` -- live overlay notifier, `guidesHidden` -- plumbing
- `lib/tv/scene/scene_module.dart` -- `overlay.add/update/remove/clear`, hot `overlay.live`, `guides.set`, limits, validation, events -- TV logic
- `lib/tv/scene/viewer.dart` -- registry and notifier -- TV render
- `lib/phone/phone_controller.dart`, `scene_preview.dart` -- overlay state, requests, live frame per display frame, custom-line dragging -- phone state
- `lib/phone/tools/guides_panel.dart`, `guide_editors.dart`, `register_tools.dart`, `active_tool_chips.dart` -- panel, editors, chips -- phone UI
- `test/` -- every matrix row on the real server, geometry goldens, renderers, panel and editor widget tests, live coalescing, TV viewer overlay-only repaint -- coverage

**Acceptance Criteria:**
- Given an image on the TV, when a phone adds a 4 x 4 grid in paper mode A3 landscape, then the TV shows the grid over the A3-shaped window and the phone shows the cell size to draw.
- Given a guide is being dragged on the phone, when frames arrive, then the TV overlay follows without database writes and the release leaves one undo step.
- Given the repo, `flutter analyze`, `flutter test` and both APK builds succeed.

## Design Notes

Golden spiral: with rectangle width `W` and height `W/φ`, repeatedly cut the largest square and draw the quarter arc inside it, turning `rot`/corner so the focal point lands in the chosen corner; 8 iterations is enough. Paper window: scale the paper aspect to fit inside the cropped image, centred; cell labels use letters for columns (A, B, ...), numbers for rows. Widths: `stroke = width * screenHeight / 1080`.

## Verification

**Commands:**
- `flutter analyze`, `flutter test` and `cd packages/drawing_scene && flutter test` -- expected: clean, all pass
- `flutter build apk --release --target-platform android-arm -t lib/main_tv.dart` and `flutter build apk --debug -t lib/main_phone.dart` -- expected: APKs built

**Manual checks (if no CLI):**
- On the Sony, show a 4 x 4 A3 grid, pinch the image, and confirm the lines follow smoothly with no stutter.

## Spec Change Log

(empty: no bad_spec loopback)

## Review Triage Log

### 2026-11-21 — Review pass
- verdicts: 38 findings — high 0, medium 2, low 34, false 2, maybe-false 0
- findings (B = blind, V = verification gap, E = edge case; rows list the finding ids they cover):
  - `[medium]` `[patch]` B1, E3, V-other: a phone dropping mid-drag left uncommitted guide geometry on the TV — claim released and committed geometry restored when the claimant goes offline, after 3 s without a frame, on the closing update and on undo
  - `[low]` `[patch]` E2: another phone's commit snapped a dragged guide back — live-dragged guides with a fresh claim are kept
  - `[low]` `[patch]` E1: TV default colour or opacity invalid broke `overlay.add` — validated, falls back to white and 0.6
  - `[low]` `[patch]` E16: no-op `overlay.update` bumped the revision — no-op
  - `[low]` `[patch]` B2, E10, E11, E13, E14: one bad guide hid all guides, bad custom lines, cols or rows 0, empty frame — per-overlay try/catch, guards, clamps
  - `[low]` `[patch]` E12: paper dimming stacked per grid — dims once
  - `[low]` `[patch]` B7, B10: stale comments, spiral direction undocumented — documented per corner
  - `[low]` `[patch]` B12, E4, E5, E6, E8, E9: phone drag state stuck, rollback over newer remote state, aliasing of line lists, malformed lines — cleared and guarded, copies
  - `[low]` `[patch]` B8, B11: tiles not disabled at 12, accessibility labels — disabled with a reason, labels
  - `[low]` `[patch]` V1, V2, V3: rollback, handle drag cancel, viewer adoption untested — tests added
  - `[low]` `[reject]` B3, B4, B5, B6, B9, E7, E15: colour parsing duplication, renderer disposal, per-paint caching, stroke scale on the phone, edge ranges, stale lines on release, unknown keys — cosmetic or by spec, performance to be measured on the TV
  - `[false]` `[reject]` E17: seq recorded before the claim check can drop later frames — a rejected frame never lowers the next valid seq
  - `[false]` `[reject]` claim on the validation helper name (`validateOverlay` versus `OverlayGeometry.validate`) — naming only
  - `[low]` `[reject]` other claims (centre `lines` style, unknown kinds counting toward 12): behaviour is documented in the code, harmless

## Auto Run Result

Status: done

**Summary:** Guide overlays are real: shared `OverlayGeometry` and renderers (grid, paper grid with window, dimming and A1 labels, thirds, golden grid, golden spiral, diagonals including reciprocal, centre, custom lines) used identically by the TV and phone preview. TV requests `overlay.add/update/remove/clear`, hot `overlay.live`, `guides.set`, all undoable (except hide). Phone Guides tab with add tiles, editors, paper-cell readout in cm or in, custom-line handle dragging, chips and Hide all guides.

**Files:** `packages/drawing_scene/lib/src/{overlay_geometry,overlay_renderers,scene,scene_canvas}.dart`, `lib/tv/scene/{scene_module,viewer}.dart`, `lib/phone/{phone_controller,scene/scene_preview,tools/guides_panel,tools/guide_editors,tools/register_tools,tools/active_tool_chips}.dart`, tests.

**Review:** 38 findings; patch rows applied in 10 groups (1 medium, 9 low); 0 deferred; the rest rejected with reasons above.

**Follow-up review recommended:** false (one medium patched).

**Verification:** `flutter analyze` clean; 424 app tests and 87 package tests pass; TV release APK (23.4 MB) and phone debug APK build.

**Residual risks:** no on-device frame-rate check with 12 guides on the Sony; auto-contrast colour is not implemented (the halo covers it); the spiral anchors its rectangle at the chosen corner rather than putting the focal point there.
