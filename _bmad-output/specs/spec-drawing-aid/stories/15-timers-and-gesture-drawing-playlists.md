---
title: 'Timers and gesture-drawing playlists'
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
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/settings.md'
  - '{project-root}/SPEC-phone-tv-connection.md'
---

<intent-contract>

## Intent

**Problem:** Drawing practice is often timed: a stopwatch for a study, or a gesture-drawing session where a new reference appears every 30 seconds or few minutes, with rests in between. The artist has their hands busy with paper and cannot manage this by hand.

**Approach:** Make the TV the owner of a session timer (stopwatch or gesture playlist, plus an optional eye-rest reminder) that runs and advances images by itself, with phone controls, shared countdowns that agree to within 100 ms, and end-of-pose signals.

## Boundaries & Constraints

**Always:** Follow connection spec §5.3 (absolute TV times, never "seconds left") and §9 timer rows, image-tools.md "Timers" and the TV settings `endOfPose`. The TV owns the timer and keeps running with no phone connected, using its own clock (the server clock, injectable for tests). Timer state is `Scene.timer` (`TimerState`, extend it additively and tolerantly: `mode` `off|stopwatch|gesture`, `phase` `pose|break|done`, `startedAt`, `pausedAt`, `endsAt` (absolute epoch ms of the end of the current pose or break), `elapsedMs` (stopwatch time accumulated before the current run), `poseSeconds`, `breakSeconds`, `shuffle`, `playlist` (image ids), `order` (the shuffled index order), `index`, `remindEveryMin`, `nextReminderAt`). It is part of the snapshot and every timer event, excluded from undo history (it never goes through `commit`'s history), and **session only**: it is reset to off when the TV app starts and it is not stored in saved scenes. Requests (any role, validated, `err invalid` otherwise): `timer.start {mode, seconds?, breakSeconds?, shuffle?, playlist?, remindEveryMin?}` (`stopwatch` needs no seconds; `gesture` needs `playlist` of 1-100 existing image ids and `seconds` 5-3600; `breakSeconds` 0-300; `remindEveryMin` 0 or 10-120), `timer.pause`, `timer.resume`, `timer.skip` (gesture: next pose now, previous is not needed), `timer.stop` and `timer.reminder {minutes}` (set or clear the eye-rest reminder alone, also while no session runs). Each broadcasts a revisioned `timer.changed {timer, by, now}` (with the TV's current epoch ms). Gesture session rules: on start the first image (after shuffle) is shown through the same selection path as `image.select` without adding a history step (reset view, keep filters and guides), the pose ends at `endsAt`, then if `breakSeconds > 0` a break phase starts (the TV shows a calm break screen with the next-pose countdown and the image hidden), then the next image is shown; after the last pose the phase becomes `done` ("Session complete" for 6 s) and the timer turns off. Missing images (deleted) are skipped; if none are left the session ends. Pause freezes the countdown (`endsAt` is recomputed on resume), pause also holds the reminder. A manual image change by a user during a session does not stop it. Skip during a break starts the next pose at once. `view`, filters and overlays carry over from pose to pose. The eye-rest reminder shows the banner "Rest your eyes for 20 seconds" for 10 s on the TV every N minutes while a timer or the viewer is on. End-of-pose signal per the TV setting `endOfPose`: `flash` (a 400 ms white edge flash overlay), `sound` (`SystemSound.play(SystemSoundType.alert)`), `none`. Display: the TV shows a corner timer (mm:ss, "Pose 3 of 12", a thin progress bar, a pause icon when paused) computed from absolute times with a 1 s ticker (no polling), the break screen, the completion message and the reminder banner; the phone shows the same countdown computed with the phone-to-TV clock offset (`ClockOffsetEstimator` from `hub_client`), so the phone and TV differ by under 100 ms; use the lowest-RTT offset sample. Phone Timer tab (registered in the tool panel registry): modes (Stopwatch, Gesture session, Eye-rest reminder), for a gesture session: choose images (an album, the recent images, or a multi-select from the library sheet in selection mode), pose length chips 30 s, 1, 2, 5, 10 min and custom, shuffle switch, break chips off, 10, 30, 60 s, "Start session"; while running: big remaining time, pose number, Pause or Resume, Skip, Stop (with confirm), the reminder switch; stopwatch: Start, Pause, Reset. The lock mode "Pause timer" button (story 8, now disabled) becomes live: pause or resume, disabled with no timer. Chips show "Timer 0:42 ×" while running with × to stop (confirm). Quick state survives phone reconnects (the phone gets the timer in the snapshot). English strings.

**Never:** No timer persistence across TV restarts; no per-phone timers; no notifications outside the app; no audio files or new audio packages (`SystemSound` only); no change to library or crop behaviour; no wall-clock polling loops; do not add timer steps to undo history.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Stopwatch | start, pause 10 s, resume | elapsed excludes the pause; `timer.changed` each time | none |
| Gesture start | playlist of 3, 30 s, break 10 s | image 1 shown, `endsAt` = now + 30 s | empty playlist or seconds 4 give `err invalid` |
| Auto advance | pose ends | signal per `endOfPose`, break screen 10 s, image 2 shown, with no phone connected | none |
| Last pose | pose 3 ends | "Session complete", timer off after 6 s | none |
| Pause | during a pose with 20 s left | countdown frozen; resume gives `endsAt` = now + 20 s | pause when off gives `err invalid` |
| Skip | during pose 1 | pose 2 starts now (during a break: next pose now) | skip on the last pose ends the session |
| Stop | `timer.stop` | timer off, current image stays | confirm on the phone |
| Deleted image | playlist image removed mid-session | skipped | all removed: session ends |
| Shuffle | `shuffle:true` | deterministic order with a seeded test `Random`; each image once | none |
| Manual select | user picks another image mid-session | image changes, session continues | none |
| Reminder | every 20 min | banner 10 s at each interval, paused while paused | 5 min gives `err invalid` |
| Clock sync | phone offset 250 ms | countdowns differ by under 100 ms after offset correction | none |
| TV restart | session running | timer is off after restart | none |
| Reconnect | phone reconnects mid-session | snapshot carries the timer, countdown resumes | none |
| History | timer changes then undo | undo never touches the timer | none |
| Lock mode | pause button | pauses and resumes; disabled with no timer | none |

</intent-contract>

## Code Map

- `packages/drawing_scene/lib/src/scene.dart` -- `TimerState` (`mode`, `endsAt`, `playlist`, `index`), `Scene.timer`, JSON; extend additively and tolerantly; `scene_history.dart` -- `SceneSnapshot` excludes `timer` already (keep it excluded)
- `lib/tv/scene/scene_module.dart` -- `commit`, `_selectId`/`image.select` path (reuse for the pose image without history), `_publishScene`, hot/claim timers pattern (`liveGuideTimeout`, peek timers: injectable clock and timers), `restore` (reset the timer to off), `onPresenceChanged`, snapshot; add the `timer.*` handlers, a ticking engine using the injectable clock, a `timer` notifier for the viewer
- `lib/tv/scene/viewer.dart` -- overlays on the image (corner timer, break screen, completion message, reminder banner, flash); `lib/tv/settings/tv_settings.dart` -- `endOfPose` (`flash|sound|none`)
- `lib/lan/hub_client.dart`, `lib/lan/clock_offset.dart` -- `ClockOffsetEstimator`, `_clock`, `tvNow`; expose a `tvNowMs()` helper the phone controller can use
- `lib/phone/phone_controller.dart` -- scene state, events, snapshot; add timer state, requests, a ticking `remaining` notifier; `lib/phone/screens/lock_screen.dart` -- placeholder "Pause timer" button (`lock-pause`) to wire; `lib/phone/tools/tool_panel_registry.dart`, `register_tools.dart`, `active_tool_chips.dart` -- the Timer tab is empty today; `lib/phone/library/library_sheet.dart` -- add a selection mode returning chosen ids; `lib/phone/tools/image_panel.dart` -- patterns
- `test/scene_module_test.dart`, `test/overlay_module_test.dart`, `test/phone_main_screen_test.dart`, `test/tv_viewer_test.dart`, `test/support/fake_phone_harness.dart` -- patterns, the fake server clock and rig

## Tasks & Acceptance

**Execution:**
- `packages/drawing_scene/lib/src/scene.dart` -- extend `TimerState` with validation helpers and tolerant JSON; unit tests -- model
- `lib/tv/scene/timer_engine.dart` -- pure session state machine driven by an injectable clock: start, pause, resume, skip, stop, advance on `endsAt`, shuffle with an injectable `Random`, reminder schedule; unit tests with a fake clock -- logic
- `lib/tv/scene/scene_module.dart` -- the six `timer.*` handlers, engine wiring, image advance without history, events, snapshot, reset on restore, missing-image skipping -- TV logic
- `lib/tv/scene/viewer.dart`, `lib/tv/scene/timer_overlay.dart` -- corner timer, break screen, completion, reminder banner, end-of-pose flash and sound -- TV render
- `lib/phone/phone_controller.dart`, `lib/lan/hub_client.dart` -- timer state, requests, offset-corrected remaining-time notifier -- phone state
- `lib/phone/tools/timer_panel.dart`, `lib/phone/library/library_sheet.dart`, `register_tools.dart`, `active_tool_chips.dart`, `lock_screen.dart` -- panel, selection mode, chips, lock-mode button -- phone UI
- `test/` -- every matrix row (engine unit tests, real rig with the fake clock for advance, break, completion, pause, skip, deleted images, restart, reconnect snapshot; widget tests for the panel, countdown with a clock offset, chips, lock mode, TV overlay) -- coverage

**Acceptance Criteria:**
- Given a gesture session of 3 images at 30 s with a 10 s break, when it starts and the phone disconnects, then the TV advances through the images and breaks by itself and ends with "Session complete".
- Given a phone whose clock is 250 ms off, when it shows the countdown, then it differs from the TV's by under 100 ms.
- Given the session is paused from the phone's lock mode, then the countdown freezes everywhere and resumes with the remaining time.
- Given the repo, `flutter analyze`, `flutter test` and both APK builds succeed.

## Design Notes

Keep one timer per TV. Store `endsAt` in absolute epoch ms of the TV clock; each device derives `remaining = endsAt - tvNow()` where the phone's `tvNow` is `phoneNow + offset`. Use `Timer(Duration(milliseconds: remaining))` for the next transition on the TV (not a polling loop) and a 1 s `Timer.periodic` only for the display. Re-arm the transition timer after pause, resume and skip. Reuse the existing select path with a flag `history: false`.

## Verification

**Commands:**
- `flutter analyze`, `flutter test` and `cd packages/drawing_scene && flutter test` -- expected: clean, all pass
- `flutter build apk --release --target-platform android-arm -t lib/main_tv.dart` and `flutter build apk --debug -t lib/main_phone.dart` -- expected: APKs built

**Manual checks (if no CLI):**
- Run a 3-image 30 s session with a 10 s break, close the phone app, and confirm the TV finishes on its own.

## Spec Change Log

(empty: no bad_spec loopback)

## Review Triage Log

### 2026-11-21 — Review pass
- verdicts: 43 findings — high 0, medium 9, low 34, false 0, maybe-false 0
- findings (B = blind, V = verification gap, E = edge case; rows list the finding ids they cover):
  - `[medium]` `[patch]` V1 and its note: factory reset with a running timer left phones showing a phantom timer — `timer.changed` off is broadcast
  - `[medium]` `[patch]` B2, E6, E7, E8, claim: a pose whose image failed to load or was deleted left the old image up while the countdown ran — the pose is skipped, deletion of the current pose's image skips at once, stale selects dropped
  - `[medium]` `[patch]` B5, E21, claim: the phone countdown could be skewed until the first clock-sync reply — one-way seed from `ready`, snapshot and every `timer.changed`, replaced by the lowest-rtt sample
  - `[low]` `[patch]` B4, E20, claim: a malformed `timer.changed` was dropped silently — resync, older revisions ignored; `TimerState.fromJson` made tolerant
  - `[low]` `[patch]` B1, E1, E2, E3, E4: pause and skip edge cases with the reminder — fixed and tested; `timer.stop` idempotent
  - `[low]` `[patch]` E19, E18: lock-mode pause button and timer chip stale — rebuilt from the controller, chip only stops its own session
  - `[low]` `[patch]` B7, B8, B9, E11, E12, E13, E15, E17, E23: panel mounted checks, page cursor guard, custom pose error text, break label, Select all cap, single pop, tick delay clamp
  - `[low]` `[reject]` B3, B6, B10, B11, E5, E9, E10, E14, E16, E22, E24-E28 remainder: no mid-session scene-change policy, ticker rollover, accessibility, concurrency, wall-clock jumps, replace-without-confirm, toast rate — rare, by spec, or noted
  - `[low]` `[reject]` the DB record check in `_imageExists` stays synchronous: `timer.start` validates every playlist id through the database and a missing record at pose start skips the pose

## Auto Run Result

Status: done

**Summary:** The TV owns one session timer in `Scene.timer` (session only, never in undo): a stopwatch with pause and resume, a gesture playlist (1-100 images, 5-3600 s poses, optional shuffle, optional break) that advances by itself with no phone connected, ends with "Session complete", and an eye-rest reminder. `timer.start/pause/resume/skip/stop/reminder` broadcast `timer.changed` with absolute `endsAt`. TV shows a corner timer, break screen, completion message, reminder banner and end-of-pose signal (flash, sound or none); the phone shows the same countdown with the clock offset (under 100 ms apart). Phone Timer tab, library selection mode, timer chip and a live lock-mode pause button.

**Files:** `lib/tv/scene/{timer_engine,timer_overlay,scene_module,viewer}.dart`, `lib/timer_display.dart`, `packages/drawing_scene/lib/src/scene.dart`, `lib/lan/hub_client.dart`, `lib/phone/{phone_controller,tools/timer_panel,screens/lock_screen,library/library_sheet,tools/active_tool_chips}.dart`, tests.

**Review:** 43 findings; patch rows applied in 8 groups (3 medium, 5 low); 0 deferred; the rest rejected with reasons above.

**Follow-up review recommended:** true. Three medium patches changed pose advance, deletion handling and clock seeding; tested with fake clocks, not over hours on the Sony.

**Verification:** `flutter analyze` clean; 662 app tests and 185 package tests pass; TV release APK (23.5 MB) and phone debug APK build.

**Residual risks:** a real session was not run on the TV with the phone closed; `SystemSound` may be silent on some Android TV builds; the TV wall clock jumping (NTP) mid-session is not handled; the TV remote "pause timer" key arrives in story 16.
