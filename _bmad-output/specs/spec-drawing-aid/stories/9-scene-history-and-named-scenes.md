---
title: 'Scene history and named scenes'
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
warnings: []
deferred: []
---

<intent-contract>

## Intent

**Problem:** Every change to what the TV shows is final. A mis-tap on an image or a view cannot be taken back, a good setup cannot be kept for next time, and the Undo and Redo buttons on the phone do nothing.

**Approach:** Route every discrete scene change on the TV through one commit path that records undo history (session only, depth 50), add `scene.undo` and `scene.redo`, and add named scenes (save, list, load, delete) stored on the TV.

## Boundaries & Constraints

**Always:** Follow connection spec §8.3 and §9, and image-tools.md "Scene history". History snapshots cover the undoable scene fields: `imageId`, `view`, `crop`, `overlays`, `filters`, `background`; never `rev`, never `timer` (story 15 owns timers). One step per discrete change: `image.select`, `scene.step`, `view.set`, `view.reset`, and every later tool's request (they must call the same `commit`); `view.live` frames never create steps; a change that leaves the scene equal creates none. A new change clears redo. Depth 50, oldest dropped. History is session only: empty on TV start; saved scenes persist. `scene.undo` and `scene.redo` (any role) restore the exact previous or next snapshot, reply `ok {label}` (for example "Image changed", "View changed"), broadcast a revisioned event `scene.restored {scene, by, history}` and apply the view to the live notifier; with nothing to undo they reply `err invalid`. When an image is deleted, history entries that reference it are purged and the current scene is cleared as already done by `clearImage` (not undoable). Every scene event and the snapshot carry `history: {undo, redo}` counts. Named scenes: table `SavedScenes(id,name,json,createdAt,updatedAt)`, schema 5; requests `scene.save {name, overwrite?}` (any role; trimmed 1-40 chars, no control characters; an existing name without `overwrite` gives `err conflict`; at most 50 scenes, then `err invalid` "Too many saved scenes"), `scene.list` → `{scenes:[{id,name,imageId,updatedAt,missing}]}` (`missing` when the image no longer exists), `scene.load {id}` (any role; applies as one undoable step, `err not_found` for an unknown id or a missing image, leaving the scene unchanged), `scene.delete {id}` (owner only); events `scene.saved {id,name}`, `scene.deleted {id}`. A saved scene stores the undoable fields, not the timer. Phone: Undo and Redo in the top bar are enabled from the history counts and call the new requests; the Image panel gets a "Saved scenes" row that opens a sheet to save the current scene under a name (overwrite asks to confirm), load, and delete (owner only, confirm); a short snackbar says what was undone or redone. English strings.

**Never:** No persistent undo; no history of timers or library actions; no per-phone history (one shared history for the TV); no automatic scene naming; no tool UIs.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Undo view | `view.set` then `scene.undo` | previous view restored exactly, `scene.restored` to all, `ok {label}` | none |
| Undo image | `image.select` A then B, undo | scene shows A with its prior view | none |
| Redo | undo then `scene.redo` | the undone state returns | nothing to redo gives `err invalid` |
| New change | undo, then `view.set` | redo cleared (`history.redo` 0) | none |
| No-op change | `view.set` equal to current | no step | none |
| Depth | 60 changes | 50 undos available, oldest gone | undo past 50 gives `err invalid` |
| Live frames | 100 `view.live` then `view.set` | exactly one step | none |
| Deleted image | image in history deleted | those entries purged | undo skips them |
| TV restart | history existed | empty history, saved scenes kept | none |
| Save | `scene.save {name}` | row stored, `scene.saved` to all | empty or long name `invalid` |
| Duplicate name | save same name | `err conflict`; with `overwrite:true` replaces | none |
| Load | `scene.load {id}` | scene applied, undoable, `scene.restored` | image missing gives `not_found`, unchanged |
| Delete scene | controller `scene.delete` | `err forbidden` | owner succeeds, `scene.deleted` |
| Limit | 51st scene | `err invalid` "Too many saved scenes" | none |
| Two phones | A undoes | B receives `scene.restored` and updates | none |

</intent-contract>

## Code Map

- `lib/tv/scene/scene_module.dart` -- `_select`, `_step`, `_selectId`, `_set`, `_reset`, `clearImage`, `resetScene`, `restore`, `trackLiveStats`, the live path and `_scheduleSave`: introduce a private `commit(Scene next, {by, label, kind})` used by every discrete change (it records history, bumps `rev`, emits the event with `history` counts, schedules the save); live frames keep the existing unrevisioned path
- `packages/drawing_scene/lib/src/scene.dart` -- `Scene`, `ViewState`, `Crop`, `OverlaySpec`, `Filters`, `Background`, equality and `toJson`; add a small `SceneSnapshot` helper (undoable fields only, equality, JSON) and the history class `SceneHistory` (past/future stacks, depth, push, undo, redo, purge by image) with unit tests
- `lib/tv/db/hub_database.dart` -- add `SavedScenes`, schema 5, migration test pattern in `test/image_hardening_test.dart` and `test/scene_module_test.dart`; re-run `build_runner`
- `lib/tv/library/wiring.dart`, `lib/main_tv.dart` -- delete hook already calls `scene.clearImage`; add history purge there
- `lib/phone/phone_controller.dart` -- `history` notifier with `HistoryActions` (set to null today), `scene` state, event handling for `scene.restored`, `scene.saved`, `scene.deleted`, `_request`; `lib/phone/screens/main_screen.dart` -- top-bar Undo and Redo (disabled when `history` is null)
- `lib/phone/tools/image_panel.dart`, `lib/phone/tools/tool_panel_registry.dart` -- add the "Saved scenes" row; `lib/phone/library/library_sheet.dart` -- sheet and dialog patterns to reuse
- `test/support/fake_phone_harness.dart`, `test/scene_module_test.dart`, `test/phone_main_screen_test.dart` -- rig and patterns

## Tasks & Acceptance

**Execution:**
- `packages/drawing_scene/lib/src/scene_history.dart` -- `SceneSnapshot`, `SceneHistory`, exports, unit tests -- shared logic
- `lib/tv/db/hub_database.dart` -- `SavedScenes`, schema 5, DAO helpers -- persistence
- `lib/tv/scene/scene_module.dart` -- commit path, `scene.undo`, `scene.redo`, `scene.save`, `scene.list`, `scene.load`, `scene.delete`, history counts in snapshot and events, purge on image delete -- TV logic
- `lib/main_tv.dart`, `lib/tv/library/wiring.dart` -- wiring -- integration
- `lib/phone/phone_controller.dart`, `main_screen.dart` -- history actions, counts, snackbar, events -- phone state
- `lib/phone/scenes/scenes_sheet.dart`, `image_panel.dart` -- saved scenes UI -- phone UI
- `test/` -- every matrix row on the real server (undo exactness compares full scenes), history unit tests, migration test, phone button states and sheet widget tests, two-phone undo -- coverage

**Acceptance Criteria:**
- Given a view change on the TV, when any phone presses Undo, then the previous view returns on the TV and on every phone, and Redo brings it back.
- Given a saved scene, when it is loaded after the TV restarts, then the same image and view are shown, and Undo returns to the scene before the load.
- Given the repo, `flutter analyze`, `flutter test` and both APK builds succeed.

## Design Notes

`commit` is the extension point: stories 10-14 add their requests by building the next `Scene` and calling it, so they get undo, events and saving without extra work. Compare snapshots with value equality to skip no-ops. Keep restored scenes' `rev` monotonic (new rev on restore).

## Verification

**Commands:**
- `dart run build_runner build --delete-conflicting-outputs` -- expected: generated
- `flutter analyze`, `flutter test` and `cd packages/drawing_scene && flutter test` -- expected: clean, all pass
- `flutter build apk --release --target-platform android-arm -t lib/main_tv.dart` and `flutter build apk --debug -t lib/main_phone.dart` -- expected: APKs built

**Manual checks (if no CLI):**
- With two phones: change views on one, undo from the other, confirm both previews and the TV agree.

## Spec Change Log

(empty: no bad_spec loopback)

## Review Triage Log

### 2026-11-20 — Review pass
- verdicts: 35 findings — high 0, medium 0, low 32, false 3, maybe-false 0
- findings (B = blind, V = verification gap, E = edge case; rows list the finding ids they cover):
  - `[low]` `[patch]` B1, B2, E2, E3: concurrent `scene.save` could duplicate a name, exceed 50 or save to a deleted row — save, load and delete run through one queue, overwrite re-checks the row
  - `[low]` `[patch]` E5: `scene.step` with `delta` 1.0 threw — requires an int of 1 or -1
  - `[low]` `[patch]` E6, claim: loading an identical scene claimed an undoable step — replies `unchanged`, no event, no history change
  - `[low]` `[patch]` E7: loaded view not validated — validated
  - `[low]` `[patch]` E10: factory reset kept saved scenes — cleared
  - `[low]` `[patch]` B5: misplaced doc comment — moved
  - `[low]` `[patch]` E12, E13, E14, E15, B8: sheet disposed save, stale hints, out-of-order reloads, double delete — mounted check, rebuild from controller, request counter, busy guard, not_found treated as success
  - `[low]` `[patch]` V1, V2 and other VG notes: drift undo, phone reaction to saved and deleted events, conflict-then-confirm, file-missing `missing` — tests added
  - `[low]` `[reject]` B3: overwrite open to every role — spec lets any role save; delete stays owner-only
  - `[low]` `[reject]` B4, B6, B7, B10, B11: broken scenes counting toward the cap, no `by` on scene events, no rename or thumbnails, test layout, scene JSON versioning — not in scope
  - `[low]` `[reject]` B9, E4, E8, E11, E16, E17, E18: drift on discrete change, look-alike names, undo into a removed file, depth assert, rapid undo taps (users want several), malformed restored payload, restore during a gesture — rare or intended
  - `[false]` `[reject]` E1: absorbed drift leaves stale redo — `push` clears redo and `undo` then fills it correctly
  - `[false]` `[reject]` E9: `_list` computes `missing` differently from `_load` — both use `_imageExists`
  - `[false]` `[reject]` E19: image delete and reset bypass `commit` — by design, they are not undoable per the spec

## Auto Run Result

Status: done

**Summary:** One commit path on the TV records undo history (50 deep, session only, labelled) for every discrete scene change; `scene.undo` and `scene.redo` restore exact snapshots and broadcast `scene.restored`. Named scenes (`scene.save`, `scene.list`, `scene.load`, `scene.delete`) persist in SQLite (schema 5). The phone's Undo and Redo are live, with a "Saved scenes" sheet in the Image panel.

**Files:** `packages/drawing_scene/lib/src/scene_history.dart`, `lib/tv/scene/scene_module.dart`, `lib/tv/db/hub_database.dart` (schema 5), `lib/phone/phone_controller.dart`, `lib/phone/scenes/scenes_sheet.dart`, `lib/phone/tools/image_panel.dart`, tests.

**Review:** 35 findings; patch rows applied in 8 groups (all low); 0 deferred; the rest rejected with reasons above.

**Follow-up review recommended:** false.

**Verification:** `flutter analyze` clean; 346 app tests and 42 package tests pass; TV release APK (23.3 MB) and phone debug APK build.

**Residual risks:** two real phones undoing at the same moment has only been tested in-process; history is lost when the TV app restarts (by design).
