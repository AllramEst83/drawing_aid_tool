---
title: 'TV remote-only basics'
type: 'feature'
created: '2026-11-21'
status: 'done'
baseline_revision: 'NO_VCS'
review_loop_iteration: 0
followup_review_recommended: true
context:
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/SPEC.md'
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/tv-ui.md'
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/settings.md'
  - '{project-root}/SPEC-phone-tv-connection.md'
---

<intent-contract>

## Intent

**Problem:** While drawing, the artist may not have the phone in hand and wants to flip to the next reference, show a grid, check values in greyscale or pause the timer using only the TV remote. Today the viewer ignores the D-pad.

**Approach:** Add the viewer's remote-control shortcuts from tv-ui.md (previous and next image, grid, greyscale, OK for pause or hide guides, long-press OK to reset the view), each acting through the same scene operations the phones use, with a short on-screen confirmation and a drawer panel that lists them.

## Boundaries & Constraints

**Always:** Follow tv-ui.md "Remote control on the viewer" and CAP-15: everything works with no phone connected. The TV remote counts as owner, and actions go through the same module code paths as phone requests (not a socket), so they are undoable where the phone versions are, persisted, and broadcast to connected phones. Key map (viewer shown, drawer closed, no dialog open): ▶ next image (`scene.step +1`), ◀ previous image (`scene.step -1`); while a gesture session is running ▶ is `timer.skip` and ◀ shows "No previous pose" and does nothing; ▲ toggles the grid (adds a `grid` guide with the last-used grid parameters, or 3 × 3 with the TV defaults for colour and opacity if none was used, or removes the existing grid guide but remembers its parameters; at the guide limit it shows "Guide limit reached"); ▼ toggles greyscale (`filters.set greyscale`); OK short press: pause or resume a running timer, otherwise toggle "hide all guides" (`guides.set`); OK held for 600 ms: reset the view (`view.reset`, flips kept as in the phone's Fit? no: a full reset, same as `view.reset`); Back and Menu keep opening the drawer (existing behaviour). Act on key-down only and ignore repeats for all shortcuts; OK distinguishes short and long by timing (a timer started on down, cancelled on up, short action on up when it did not fire); a long press fires once and the following up does nothing. With no image shown, ◀ ▶ ▲ ▼ and OK do nothing except OK's timer or guides toggle where applicable, and ▶ on an empty library does nothing. While the drawer, a dialog or the dim overlay is active the shortcuts are inactive (the dim overlay wakes and swallows the key as before). Every shortcut shows a short confirmation label on the TV for 1.2 s near the bottom ("Image 3 of 12", "Grid on", "Grid off", "Greyscale on", "Greyscale off", "Timer paused", "Timer resumed", "Guides hidden", "Guides shown", "View reset", "Next pose"), drawn above the image, never intercepting focus, and replaced (not stacked) by the next one. A "Remote shortcuts" panel in the drawer (a new item under Settings) lists the keys. `scene.step` ordering is the library order from story 8; the "Image n of m" position comes from that order. English strings.

**Never:** No new phone UI; no new message types; no phone-only logic on the TV remote path; no repeating (held-key) image flipping; no changes to Back and Menu behaviour; no shortcuts while the drawer or a dialog has focus; no accidental image change from the OK key.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Next | ▶ with 5 images, image 2 shown | image 3 shown, label "Image 3 of 5", phones updated | empty library: nothing |
| Wrap | ▶ on the last image | first image, "Image 1 of 5" | none |
| Previous | ◀ | previous image | none |
| Grid on | ▲ with no grid | 3 × 3 grid added with TV defaults, "Grid on" | at the limit: "Guide limit reached" |
| Grid off | ▲ with a grid | grid removed, parameters remembered, "Grid off" | none |
| Grid memory | grid 5 × 4 removed then ▲ | grid 5 × 4 returns | none |
| Greyscale | ▼ twice | on, then off, other filters kept | none |
| OK pause | OK with a running timer | timer pauses, "Timer paused"; again resumes | none |
| OK guides | OK with no timer | guides hidden or shown | none |
| OK long | hold OK 600 ms | view reset, "View reset", the release does nothing else | none |
| Repeat | hold ▶ | one step only | none |
| Session | ▶ during a gesture session | next pose, "Next pose"; ◀ shows "No previous pose" | none |
| Undo | ▲ then a phone's Undo | grid removed (undoable like a phone add) | none |
| Drawer open | ▶ pressed | focus moves in the drawer, no image change | none |
| Dimmed | any key | wakes and is swallowed | none |
| No image | ▲ or ▼ | nothing happens, no label | none |
| Phones | a phone connected | sees every change | none |
| No phone | nothing connected | everything works | none |

## Code Map

- `lib/main_tv.dart` -- `_TvHomeState.build`: `Focus(focusNode: _viewerFocus, autofocus: true, skipTraversal: true, onKeyEvent: ...)` handles only Menu today; `_onAnyKey` (early handler for dim wake), `_drawerOpen`, `_dimmer`, `_shutdown`; add the key handling here or in a new `TvRemoteShortcuts` controller
- `lib/tv/scene/scene_module.dart` -- `invokeLocal` pattern, `scene.step`, `filters.set`, `overlay.add/remove`, `guides.set`, `view.reset`, `timer.pause/resume/skip`, `timer` state notifier; `lib/tv/server/hub_server.dart` -- `invokeLocal(type, args)` with `DeviceInfo.tv` as owner
- `lib/tv/scene/viewer.dart`, `lib/tv/scene/timer_overlay.dart` -- overlay stack where the confirmation label goes
- `lib/tv/drawer/tv_drawer.dart`, `lib/tv/drawer/*` -- drawer items and panels; add a "Remote shortcuts" panel
- `lib/tv/library/image_store.dart` -- count and order for "Image n of m" if not available from `scene.step`'s reply
- `test/tv_app_test.dart`, `test/tv_drawer_test.dart`, `test/tv_timer_overlay_test.dart`, `test/support/fake_phone_harness.dart` -- TvApp widget test patterns with a real server and key events

## Tasks & Acceptance

**Execution:**
- `lib/tv/remote/remote_shortcuts.dart` -- key-to-action mapping, OK short and long press by timer, repeat suppression, action dispatch through the scene module and `invokeLocal`, last-used grid memory, label stream; unit tests with a fake clock -- logic
- `lib/main_tv.dart` -- wire the controller into the viewer's key handler, inactive while the drawer, a dialog or the dim overlay is active -- integration
- `lib/tv/remote/shortcut_label.dart`, `lib/tv/scene/viewer.dart` -- confirmation label overlay -- feedback
- `lib/tv/drawer/remote_shortcuts_panel.dart`, `tv_drawer.dart` -- "Remote shortcuts" panel and item -- discoverability
- `test/` -- every matrix row with `TvApp`, a real server and no phone connected, plus one with a connected phone checking it receives the events; key repeat, long press, drawer open, dim wake, labels -- coverage

**Acceptance Criteria:**
- Given an image on the TV and no phone connected, when the user presses ▶, ▲, ▼ and OK, then the next image shows, a grid appears, greyscale toggles and the timer or guides toggle, each with a short label.
- Given a connected phone, when a shortcut changes the scene, then the phone's preview follows through the normal events.
- Given the drawer is open, when ▶ is pressed, then nothing changes in the scene.
- Given the repo, `flutter analyze`, `flutter test` and both APK builds succeed.

## Design Notes

Reuse `invokeLocal` so role checks, validation and events are identical to a phone's. Remember the last-used grid on the TV in memory only (it is a convenience, not scene state). The OK long-press timer should be created on key-down and cancelled on key-up. When a gesture session is running, ▶ and the timer pause are the only timer shortcuts; do not add new timer requests.

## Verification

**Commands:**
- `flutter analyze`, `flutter test` and `cd packages/drawing_scene && flutter test` -- expected: clean, all pass
- `flutter build apk --release --target-platform android-arm -t lib/main_tv.dart` and `flutter build apk --debug -t lib/main_phone.dart` -- expected: APKs built

**Manual checks (if no CLI):**
- On the Sony with the phone app closed, use only the remote to change image, toggle the grid and greyscale, pause a timer and reset the view.

## Spec Change Log

(empty: no bad_spec loopback)

## Review Triage Log

### 2026-11-21 — Review pass
- verdicts: 28 findings — high 0, medium 6, low 21, false 1, maybe-false 0
- findings (B = blind, V = verification gap, E = edge case; rows list the finding ids they cover):
  - `[medium]` `[patch]` B1, E10: after Back woke the dim overlay and no key-up arrived, `_wakeKey` stayed set and later Back presses never opened the drawer — cleared on the next key-down of any key and after 1 s, tested
  - `[medium]` `[patch]` E1, E2, E3, V2: the 600 ms OK long press could fire under an open drawer, dialog or dim overlay, or after focus left the viewer; Menu did not cancel a pending press — `isActive` guard, a new OK key-down resets a stuck press, Menu cancels
  - `[low]` `[patch]` B2, E5: toggles were not serialized, two fast Up presses added two grids — dropped while in flight
  - `[low]` `[patch]` B3, E6, E7, E8: grid toggle with hidden guides, several grids, an invalid remembered grid — unhides guides, per-grid error handling, falls back to 3 × 3
  - `[low]` `[patch]` E4, B6: unexpected exceptions unhandled or silent — caught, "Not available" label
  - `[low]` `[patch]` B8, E9: "Image n of m" cost two queries per press and could be null — position and count come from the `scene.step` reply
  - `[low]` `[patch]` B7: panel rows incomplete and duplicated — built from one key map table with the missing rows
  - `[low]` `[patch]` V1: finished-timer branch untested — tests added
  - `[low]` `[reject]` B4, B5, B9, B10, B11, E11: label serial and fade, other panels' Back behaviour, brittle test helpers, small code-quality items, traceability, key map split between files — cosmetic
  - `[false]` `[reject]` claim on "running timer" semantics: stopwatch and break count as running — that is the specified behaviour

## Auto Run Result

Status: done

**Summary:** TV remote shortcuts on the viewer, working with no phone connected and going through the same scene operations as the phone: ▶/◀ next and previous image (wrapping, with "Image n of m"), ▶ skips a pose in a gesture session, ▲ toggles a grid (remembers the last-used grid), ▼ toggles greyscale, OK pauses or resumes a running timer or else hides or shows guides, holding OK for 600 ms resets the view. Each shows a 1.2 s label; a "Remote shortcuts" panel in the drawer lists the keys.

**Files:** `lib/tv/remote/{remote_shortcuts,shortcut_label}.dart`, `lib/tv/drawer/{remote_shortcuts_panel,tv_drawer}.dart`, `lib/main_tv.dart`, `lib/tv/scene/scene_module.dart`, tests.

**Review:** 28 findings; patch rows applied in 8 groups (2 medium, 6 low); 0 deferred; the rest rejected with reasons above.

**Follow-up review recommended:** true. Two medium patches changed key handling around Back, dim and long press; they were tested with simulated keys only, never with the Sony remote.

**Verification:** `flutter analyze` clean; 687 app tests and 185 package tests pass; TV release APK (23.6 MB) and phone debug APK build.

**Residual risks:** never tried with the Sony remote; the drawer's item padding was tightened and now scrolls, so its look should be checked on the TV.
