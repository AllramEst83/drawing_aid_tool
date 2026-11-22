---
title: 'TV settings'
type: 'feature'
created: '2026-11-20'
status: 'done'
baseline_revision: 'NO_VCS'
review_loop_iteration: 0
followup_review_recommended: false
context:
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/SPEC.md'
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/settings.md'
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/tv-ui.md'
  - '{project-root}/SPEC-phone-tv-connection.md'
warnings: ['oversized']
deferred: []
---

<intent-contract>

## Intent

**Problem:** The TV has fixed behaviour: it cannot be calibrated to its screen, renamed, kept awake or dimmed on purpose, limited in storage, locked against new phones, or reset, and the drawer's Settings entry is a stub.

**Approach:** Add a typed settings store and a Settings panel in the drawer covering every TV setting in settings.md, apply each setting to the behaviour it controls, expose settings to phones in the snapshot, and let only the owner change them from a phone.

## Boundaries & Constraints

**Always:** Follow settings.md §TV. Settings are one immutable `TvSettings` value (tolerant `fromJson`: unknown keys ignored, bad values fall back to defaults, never throws) persisted as JSON in `TvStore`; changes apply at once and survive restart. The TV remote counts as owner. Phones: snapshot `settings` module `{settings}`, request `settings.set {…partial}` is owner-only (`forbidden` otherwise), validated per key (`invalid` for out-of-range), broadcasts `settings.changed {settings}`. Settings and their effect:
- General: TV name (1–40 chars; saved, shown in `ready`, mDNS re-announced); Language `system|en` (stored; English is the only translation).
- Display: overscan insets per edge, 0–10 % in 0.5 steps, edited on a calibration screen with four corner markers and D-pad; the viewer lays the scene out inside the inset rectangle ("screen space"); status strip `always|auto|off` (auto hides after 5 s) showing TV name and connected phone count; picture-mode tip shown once on the viewer ("Use Graphics, PC or Game picture mode for true values"), repeatable from Settings; default background `black|grey18|white` used for a scene created empty or restored empty; default overlay colour (hex) and opacity 10–100 % stored for story 11.
- Screen: keep screen on while an image shows (wakelock, on); dim after `off|5|10|30` min with no image and no connected phone (black overlay, any key or a phone connecting wakes); end-of-pose signal `flash|sound|none` stored for story 15.
- Session: restore last scene on start (on); when off the TV starts with an empty scene.
- Storage: library cap images (100–2000) and GB (0.5–4.0) feeding `LibraryLimits`; usage bar from `library.stats`; "Remove oldest unused…" runs the library cleanup after a confirm and shows how many were removed; "Delete all images" needs two confirms, removes every image and clears the scene image.
- Pairing: "Allow new phones to pair" off makes the server refuse `hello` without a valid token and pair attempts (`err forbidden`, "Pairing is turned off") and the pairing dialog says so; paired phones keep working; "Forget all phones" repeats the drawer action.
- Updates: update source address (existing flow) and "Check at start" (on).
- Diagnostics: profiling overlay toggle (default from `PROFILE_OVERLAY`); show IP and port on the viewer.
- Reset: "Reset settings" (one confirm) restores defaults; "Factory reset" (two confirms) also deletes images, clears the scene, forgets all phones and resets settings.
Every row is a `TvFocusable`; toggles flip on OK, option rows cycle with OK or Left/Right, steppers use Left/Right; Back leaves the panel. English strings.

**Never:** No phone UI for TV settings (the phone only receives them); no language translations; no per-scene settings (story 10+); no network or accounts.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Persist | change any setting, restart | value restored | corrupt stored JSON gives defaults |
| Owner set | owner `settings.set {statusStrip:"off"}` | applied, `settings.changed` to all | none |
| Controller set | controller `settings.set` | `err forbidden` | nothing changes |
| Bad value | `overscan` 50 or `dimMinutes` 7 | `err invalid` | nothing changes |
| Overscan | insets 3 % | scene drawn inside the inset area, markers at the corners while calibrating, saved on exit | Back without saving keeps the old value |
| Dim | no image, no phone, 5 min idle | black overlay; key press or phone connect removes it | image shown or phone present blocks dimming |
| Pairing off | `hello` without token | `err forbidden` "Pairing is turned off"; token holders still connect | pair dialog says pairing is off |
| Cap | maxImages lowered under current count | stored; next upload gets `507`; nothing deleted | usage bar shows over 100 % |
| Delete all | two confirms | all images gone, scene cleared, `library.deleted` events | cancel at either confirm does nothing |
| Factory reset | two confirms | images, scene, pairings, settings reset; sockets closed | cancel does nothing |
| Restore off | restart | empty scene | none |
| Name | rename TV | `ready.name` and mDNS use the new name | empty or over 40 chars rejected |

</intent-contract>

## Code Map

- `lib/tv/tv_store.dart` -- `TvStore` and `PrefsTvStore`/memory fake; add `settingsJson()` and `setSettingsJson()` with a key `drawing_aid_tv_settings`
- `lib/tv/drawer/settings_stub.dart`, `lib/tv/drawer/tv_drawer.dart`, `tv_widgets.dart` -- replace the stub; reuse `TvFocusable`, confirm helper and panel widgets
- `lib/tv/scene/viewer.dart`, `lib/main_tv.dart` -- viewer layout (overscan inset, status strip, dim overlay, picture tip, IP/port, profiling overlay), wakelock, start-up restore, advertiser name
- `lib/tv/scene/scene_module.dart` -- `restore()` and the empty scene (background default, skip restore when off), `clearImage`
- `lib/tv/library/image_store.dart`, `library_module.dart`, `wiring.dart` -- `LibraryLimits` (mutable), `stats()`, cleanup and delete-all helpers; `lib/tv/library/image_routes.dart` -- cap enforcement already reads the limits
- `lib/tv/server/hub_server.dart`, `devices_module.dart` -- add an `allowPairing` check in `_beforeReady` for new pairs, `forgetPairings()`; module pattern for a `settings` module
- `lib/lan/advertiser.dart` -- re-register with a new name
- `lib/tv/update/updater.dart`, `lib/main_tv.dart` -- quiet check at start respects the "Check at start" setting
- `lib/tv/app_shutdown.dart`, `test/tv_drawer_test.dart`, `test/library_module_test.dart`, `test/support/fake_phone_harness.dart` -- patterns and fakes to extend

## Tasks & Acceptance

**Execution:**
- `lib/tv/settings/tv_settings.dart` -- `TvSettings` (all fields, defaults, validation, `copyWith`, tolerant JSON) and `TvSettingsController` (ValueNotifier, persists through `TvStore`) -- model
- `lib/tv/tv_store.dart` -- settings JSON accessors -- storage
- `lib/tv/settings/settings_module.dart` -- `settings` module with owner-only `settings.set`, snapshot and event -- phones
- `lib/tv/server/hub_server.dart` -- pairing switch -- pairing
- `lib/tv/drawer/settings_panel.dart`, `overscan_calibration.dart` -- full settings UI and calibration screen -- UI
- `lib/tv/scene/viewer.dart`, `lib/main_tv.dart`, `scene_module.dart` -- apply display, screen, session, diagnostics and name settings; wakelock and dim behind injectable hooks -- behaviour
- `lib/tv/library/*`, `lib/tv/settings/storage_actions.dart` -- cap wiring, delete-all and factory reset actions -- storage
- `test/` -- model, controller, module, server pairing switch, panel widget tests, calibration, viewer inset/strip/dim/tip, restore off, storage actions, factory reset -- coverage

**Acceptance Criteria:**
- Given any setting is changed on the TV, when the app restarts, then the value is kept and in effect.
- Given a controller phone sends `settings.set`, when the TV handles it, then it is refused and nothing changes.
- Given pairing is off, when a new phone tries to pair, then it is refused while already-paired phones keep working.
- Given the repo, `flutter analyze`, `flutter test` and both APK builds succeed.

## Verification

**Commands:**
- `flutter analyze`, `flutter test` and `cd packages/drawing_scene && flutter test` -- expected: clean, all pass
- `flutter build apk --release --target-platform android-arm -t lib/main_tv.dart` and `flutter build apk --debug -t lib/main_phone.dart` -- expected: APKs built

**Manual checks (if no CLI):**
- On the Sony, run overscan calibration with a picture mode that crops the edges and confirm the markers and the image edges line up.

## Spec Change Log

(empty: no bad_spec loopback)

## Review Triage Log

### 2026-11-20 — Review pass
- verdicts: 47 findings — high 0, medium 2, low 38, false 7, maybe-false 0
- findings (B = blind, V = verification gap, E = edge case; rows list the finding ids they cover):
  - `[medium]` `[patch]` B1, E1: pairing switch, caps and name were applied only after the server started listening — `applyInitialSettings` runs before `server.start()`, tested
  - `[low]` `[patch]` B2, E8, E9: overlapping mDNS re-announce, name marked announced on failure — chained stop/start, name set only on success
  - `[low]` `[patch]` E2, E3, E4, B8: factory reset order and leftovers — settings first, albums, update source and legacy name cleared, id captured before delete-all
  - `[low]` `[patch]` E28: "Removed 0 images" under the cap — explains
  - `[low]` `[patch]` B9, E11: dim minutes change ignored while pending — timer restarts
  - `[low]` `[patch]` E12, E13, E14, V3: Back, pair request, toast and held wake key under the dim overlay — wakes and swallows, tested
  - `[low]` `[patch]` E22: control characters in the TV name — rejected
  - `[low]` `[patch]` V1, V2: update check off and profiling binding untested — tests added
  - `[low]` `[reject]` E5, E6, E7: delete-all racing an upload, pairing wipe racing a token issue, stale op cache — narrow, ids are random UUIDs
  - `[low]` `[reject]` E10: caps lowered below current usage — spec: stored, next upload refused, nothing deleted
  - `[low]` `[reject]` B3, B4, E24: persistence failure swallowed — prefs failures are exceptional, revisit if seen
  - `[low]` `[reject]` B5, B6, B7, B10, B11: range steps, reserved keys, remotely writable flags, chunked upload, fallback module — by spec or already handled in story 3
  - `[low]` `[reject]` E15, E19, E20, E21, E23, E25, E26: IP re-resolve, toggle during rebuild, stale stats, Back from updates, corrupt legacy name, empty overscan map, tip reset — cosmetic
  - `[false]` `[reject]` E16: wakelock should include phones — spec says while an image shows
  - `[false]` `[reject]` E17, E18, C29, C30, V-other: default background not applied to restored scene, language, overlay colour, end-of-pose have no consumer — spec says restored-empty only and stored for stories 11 and 15
  - `[false]` `[reject]` E27: forget-all leaves the next phone without owner — `deleteAllPairings` also deletes devices
  - `[low]` `[reject]` V-other: `SettingsModule` registered only in `main()` — one line, covered by `applyInitialSettings` test pattern

## Auto Run Result

Status: done

**Summary:** A typed `TvSettings` store (tolerant JSON, `TvStore` persistence), a `settings` module (snapshot, owner-only `settings.set`, `settings.changed`), and a Settings panel in the drawer for every setting in settings.md §TV. Settings now drive behaviour: TV name and mDNS, pairing on/off, library caps and usage bar, overscan inset with a corner-marker calibration screen, status strip, picture-mode tip, dim after idle, wakelock, restore on start, update check at start, profiling overlay, IP and port line, reset and factory reset.

**Files:** `lib/tv/settings/*`, `lib/tv/drawer/{settings_panel,overscan_calibration}.dart`, `lib/tv/scene/{viewer,scene_module}.dart`, `lib/tv/server/hub_server.dart`, `lib/tv/library/library_module.dart`, `lib/tv/tv_store.dart`, `lib/main_tv.dart`, tests.

**Review:** 47 findings; patch rows applied in 8 groups (1 medium, 7 low); 0 deferred; the rest rejected with reasons above.

**Follow-up review recommended:** false (one medium patched).

**Verification:** `flutter analyze` clean; 267 app tests and 38 package tests pass; TV release APK (23.3 MB) and phone debug APK build.

**Residual risks:** overscan calibration, dimming, wakelock and Back-versus-key handling never ran on the Sony; the overlay colour is a preset cycle, not free hex entry; language, overlay defaults and end-of-pose signal are stored but have no consumer until stories 11 and 15.
