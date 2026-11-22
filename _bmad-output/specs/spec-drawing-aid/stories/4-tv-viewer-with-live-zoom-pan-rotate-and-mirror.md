---
title: 'TV viewer with live zoom, pan, rotate and mirror'
type: 'feature'
created: '2026-11-20'
status: 'done'
baseline_revision: 'NO_VCS'
review_loop_iteration: 0
followup_review_recommended: true
context:
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/SPEC.md'
  - '{project-root}/SPEC-phone-tv-connection.md'
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/image-tools.md'
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/phone-ux.md'
warnings: ['oversized']
deferred: []
---

<intent-contract>

## Intent

**Problem:** The TV can store images but cannot show one, and a phone cannot move what is shown. This is the product's core feeling, the TV image following the fingers, and its biggest technical risk.

**Approach:** Add a `scene` module on the TV that owns the current image and view, relays live gestures on the hot path, and persists on release; build the TV viewer that decodes once and repaints only the image layer; give the phone a gesture-driven preview that applies gestures locally first.

## Boundaries & Constraints

**Always:** Follow connection spec §6 and §8. Live frames carry the full absolute view `{scale,cx,cy,rot,flipH,flipV}`; `view.live` is `hot`: no `await` on disk or DB before relaying; relay to every ready phone except the sender; drop a frame whose `seq` is not higher than the device's last; while a device sent live frames in the last 300 ms other devices' live frames are dropped (use the server clock). The phone sends at most one `view.live` per display frame (latest state, no backlog) and one `view.set` on gesture end. `view.set`, `view.reset` and `image.select` are requests that bump `rev` and broadcast `view.changed` / `scene.image`; the scene is saved debounced (about 1 s) and on app pause, never per live frame, and restored on TV start. A snapshot carries `scene` (`Scene.toJson()`). Rendering: a dedicated `ValueNotifier<ViewState>` drives only the image `Transform` and overlay painter; decode the image once at roughly screen resolution (`instantiateImageCodec` with `targetWidth` ≤ 2560); one decode at a time, always ending on the newest selection. Phone gestures use raw pointer events (no drag slop): one finger pans at once, two fingers pinch and twist, and the image point under the fingers stays under them. Snap scale to 1.0 (±3 %) and rotation to 0/90/180/270 (±3°) on release, as in `snapView`. Mirror H and V and "Fit" are one-tap actions on the phone sent as `view.set`. Phone preview shows the 1280 px `preview.jpg` (token in a header) with the same `SceneCanvas` at the TV's 16:9 aspect.

**Never:** No library browsing (story 5), crop, overlays, filters or timers; no per-frame logging; no whole-tree rebuild on a live frame; no polling.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Select | `image.select{imageId}` of a stored image | `ok`, scene image set, view reset to fit, `scene.image` event, TV shows it | unknown id gives `err not_found` |
| Live relay | 1,000 `view.live` from phone A | phone B receives them in order, zero DB writes, TV view follows | none |
| Stale frame | `seq` ≤ last from that device | dropped, no relay | none |
| Claim | A live frames, then B within 300 ms | B's frames dropped; after 300 ms of A silence B's are accepted | none |
| Release | `view.set{v}` | `ok`, `view.changed{v,by}` to all, saved after ~1 s | invalid view (scale ≤ 0, NaN) gives `err invalid` |
| Bad live frame | malformed `v` | dropped silently | none |
| Reconnect | phone reconnects mid-session | snapshot has the current scene and view | none |
| Out-of-order decode | image B selected while A is decoding | A finishes, then only B is decoded and shown | none |
| TV restart | saved scene exists | same image and view shown | missing image file gives an empty scene |
| Gesture | one-finger drag; two-finger pinch + twist | image point under fingers stays under them; phone preview moves the same frame | none |

</intent-contract>

## Code Map

- `lib/tv/server/hub_module.dart`, `hub_server.dart` -- `HubHandlerSpec(hot: true)` skips the per-frame DB refresh (line ~725); `HubOutboundEvent.unrevisioned(..., excludeConnectionId)` for relay and `broadcast` for revisioned events; server clock `currentTime` for claims
- `lib/tv/server/devices_module.dart`, `lib/tv/library/library_module.dart` -- module shape and DB-access pattern to copy; `lib/tv/library/image_store.dart` -- `fileFor(id, 'full'|'preview')`, image lookup, `lastUsedAt`
- `packages/drawing_scene/lib/src/{scene,view_math,scene_canvas}.dart` -- `Scene`, `ViewState`, `snapView`, `viewMatrix`, `SceneCanvas`; add `viewFromGesture(startView, imageSize, screenSize, startPoints, nowPoints)` here with golden unit tests
- `lib/main_tv.dart` -- `TvHome` holds a placeholder `Scene` and `SceneCanvas`; replace with the live viewer and welcome card (QR hint, "Pair a phone" stays until story 6)
- `lib/phone/phone_controller.dart`, `lib/phone/screens/connected_screen.dart`, `lib/phone/images/uploader.dart` -- hold scene state from snapshot and events; show the preview under the upload controls; select the first uploaded image automatically when the TV shows nothing
- `lib/lan/hub_client.dart` -- `request`, `sendFireAndForget`, `openAuthorized` (preview download), events and snapshot streams
- `test/support/fake_phone_harness.dart`, `test/hardening_test.dart` -- rig with write-counting DB and a fake clock; follow the hot-relay test for the 1,000-frame case
- `lib/tv/db/hub_database.dart` -- add a single-row `SceneStates` table (json, updatedAt), schema 3 with migration test pattern from `test/image_hardening_test.dart`

## Tasks & Acceptance

**Execution:**
- `packages/drawing_scene/lib/src/gesture_math.dart` -- `viewFromGesture` and exports; golden tests for pan, pinch, twist, flips -- shared geometry
- `lib/tv/db/hub_database.dart` -- `SceneStates`, schema 3, load/save helpers -- persistence
- `lib/tv/scene/scene_module.dart` -- `scene` module: snapshot, `image.select`, hot `view.live`, `view.set`, `view.reset`, claim and seq logic, debounced save, restore, `ValueNotifier<ViewState>` and image-change stream for the TV UI -- core
- `lib/tv/scene/viewer.dart` -- viewer screen: single-flight decoder, `SceneCanvas`, welcome card when empty, optional profiling overlay (frame time, gap between live frames; on via `--dart-define=PROFILE_OVERLAY=true`) -- TV surface
- `lib/main_tv.dart` -- register the module, use the viewer, save on pause -- wiring
- `lib/phone/scene/scene_preview.dart` -- gesture preview: local-first, per-frame coalesced `view.live`, `view.set` on end, remote updates applied, mirror/fit buttons -- phone surface
- `lib/phone/phone_controller.dart`, `connected_screen.dart`, `uploader.dart` -- scene state plumbing, preview download, auto-select -- integration
- `test/` -- every matrix row against the real server and rig (fake clock for the claim), TV viewer decode-order widget test with a fake decoder, phone preview widget test for one live frame per display frame -- coverage

**Acceptance Criteria:**
- Given two paired phones and a selected image, when phone A pinches, then phone B and the TV view follow with no database write per frame and `view.set` persists once on release.
- Given the TV app restarts, when it opens, then the last image and view are shown again.
- Given the repo, `flutter analyze`, `flutter test` and both APK builds succeed.

## Design Notes

`viewFromGesture` keeps the image point under the focal point fixed: derive scale from pointer distance ratio, rotation from angle delta, then solve `cx,cy` so `imageToScreen(newView, anchor) == focal`. The on-device latency check (profiling overlay on the X90K) is a manual step; the code only has to expose the numbers.

## Verification

**Commands:**
- `dart run build_runner build --delete-conflicting-outputs` -- expected: generated
- `flutter analyze`, `flutter test` and `cd packages/drawing_scene && flutter test` -- expected: clean, all pass
- `flutter build apk --release --target-platform android-arm -t lib/main_tv.dart` and `flutter build apk --debug -t lib/main_phone.dart` -- expected: APKs built

**Manual checks (if no CLI):**
- On the X90K with `PROFILE_OVERLAY=true`, pinch on the phone; expect finger-to-TV under 100 ms and live-frame gaps near 16 ms.

## Spec Change Log

(empty: no bad_spec loopback)

## Review Triage Log

### 2026-11-20 — Review pass
- verdicts: 54 findings — high 0, medium 7, low 46, false 1, maybe-false 0
- findings (B = blind, V = verification gap, E = edge case; rows list the finding ids they cover):
  - `[medium]` `[patch]` B1, E2, E3: live frames skipped view validation and the TV accepted absurd values — one shared validator, invalid live frames dropped, invalid `view.set` gets `err invalid`
  - `[low]` `[patch]` B2, E1, E11: huge `seq` locked a phone out — bounded, and reset when its connection changes
  - `[medium]` `[patch]` E5: a late `view.set` from the old image overwrote the new image's view — `sceneRev` sent and checked, `err conflict`
  - `[low]` `[patch]` E4: `view.set` and `view.reset` with no image — `err invalid`
  - `[medium]` `[patch]` B3, E9: a failed save dropped the scene change — kept dirty, retried, saves serialized
  - `[low]` `[patch]` E8, E29: live-only changes never marked dirty — marked, saved at the next flush
  - `[low]` `[patch]` B4, E10: `image.select` did not check the file — `not_found`
  - `[low]` `[patch]` E7, E28, B15: emit after dispose, notifiers never disposed — guarded and disposed
  - `[low]` `[patch]` E6: backwards clock made a claim stick — negative age counts as lapsed
  - `[low]` `[patch]` B5, E12: blank screen after a failed decode — card and retry on re-select
  - `[low]` `[patch]` B6: welcome card text did not match the screen — reworded
  - `[low]` `[patch]` E14: pair dialog guard stuck on error — try/finally
  - `[low]` `[patch]` B12, E16: twist across ±180° — rot normalized
  - `[low]` `[reject]` E15: clamp on pan jumped scale — moot, the server now clamps views and pan no longer clamps
  - `[low]` `[patch]` B7, E17: preview download retried on every notification — failed id remembered, tap to retry
  - `[low]` `[patch]` E18: old `ui.Image` disposed while painted — post-frame dispose
  - `[low]` `[patch]` B11: pointer cancel committed a half-finished view — reverts
  - `[low]` `[patch]` E19: Mirror or Fit during a gesture was undone — ignored while a finger is down
  - `[low]` `[patch]` B8, E25: failed `view.set` left the phone view diverged — previous view re-applied
  - `[low]` `[patch]` E21: non-numeric `rev` threw in the listener — tolerated
  - `[low]` `[patch]` E24: preview request leaked on timeout — aborted, codec disposed
  - `[low]` `[patch]` E26: shared files leaked if unmounted — released
  - `[low]` `[reject]` E13, E20, E22, E23, E27: viewer `didUpdateWidget`, controller swap, malformed device list, stuck `_selecting`, landscape overflow — not reachable today; the phone screen is a stop-gap replaced in story 8
  - `[false]` `[reject]` B10: stale events move `rev` backwards — events arrive in order on one socket and gaps trigger `sync`
  - `[low]` `[reject]` B9, B13, B14, B16, B17: `_seenUploads` growth, status-line wording and accessibility, startup failure handling, remaining test and quality notes — cosmetic or story 8 and 7 territory
  - `[low]` `[reject]` E30: Fit keeps the mirror while `view.reset` clears it — intended and documented
  - `[medium]` `[patch]` V4: `storeDecoder` untested — real JPEG tests added
  - `[low]` `[patch]` V1, V2, V3, V5, and the two other findings: lifecycle flush, stale `sceneRev` and no-image drops, preview in `ConnectedScreen`, pair auto-dialog, claim test comment — tests added or reworded

## Auto Run Result

Status: done

**Summary:** A `scene` module on the TV owns the image and view: `image.select`, hot `view.live` (validated, seq and claim checked, no DB before relay), `view.set`, `view.reset`, debounced save and restore. The TV viewer decodes once (≤ 2560 px, single-flight) and repaints only the image layer, with an optional profiling overlay. The phone has a raw-pointer gesture preview (local first, one live frame per display frame), Mirror, Flip and Fit.

**Files:** `packages/drawing_scene/lib/src/gesture_math.dart`, `lib/tv/scene/{scene_module,viewer}.dart`, `lib/tv/db/hub_database.dart` (schema 3), `lib/phone/scene/scene_preview.dart`, `lib/phone/phone_controller.dart`, `lib/phone/screens/connected_screen.dart`, `lib/main_tv.dart`, tests.

**Review:** 54 findings; patch rows applied in 29 groups (4 medium, 25 low); 0 deferred; the rest rejected with reasons above.

**Follow-up review recommended:** true. Four medium patches changed the hot path and persistence; they are tested on loopback only. The finger-to-TV latency target (< 100 ms) and the 16 ms live-frame gap have never been measured on the X90K.

**Verification:** `flutter analyze` clean; 129 app tests and 38 package tests pass; TV release APK (21.1 MB) and phone debug APK build.

**Residual risks:** latency unmeasured on hardware; gestures only tested with simulated pointers; no keep-alive for image decode memory on the TV beyond one decoded image.
