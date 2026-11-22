---
title: 'Phone main screen, onboarding and phone settings'
type: 'feature'
created: '2026-11-20'
status: 'done'
baseline_revision: 'NO_VCS'
review_loop_iteration: 0
followup_review_recommended: false
context:
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/SPEC.md'
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/phone-ux.md'
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/settings.md'
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/image-tools.md'
  - '{project-root}/SPEC-phone-tv-connection.md'
warnings: ['oversized']
deferred: []
---

<intent-contract>

## Intent

**Problem:** After pairing, the phone shows a stop-gap screen of buttons. A first-time user cannot find the tools, there is no lock mode, no onboarding, no phone settings, and nowhere for later tools to live.

**Approach:** Replace the stop-gap with the one-screen main layout from phone-ux.md: live preview, active-tool chips, quick actions, and a five-tab bottom toolbar whose panels later stories register into; add lock mode, the first-run guide, saved TVs, and the phone settings sheet.

## Boundaries & Constraints

**Always:** Follow phone-ux.md and settings.md §Phone. Layout: top bar (status chip with TV name and state, Undo, Redo, Lock, Settings), preview with active-tool chips and the coach mark, quick actions (Mirror, Fit), bottom toolbar with tabs Image, Frame, Guides, Values, Timer. Every button has an icon and a label, targets are at least 48 dp, every control has a `Semantics` label, left-handed mode mirrors the quick actions and top-bar order. Tab panels open as half-height sheets through a `ToolPanelRegistry`: a feature registers `{tab, title, builder, onReset?}`; a tab with nothing registered shows "This tool arrives in a later update"; every registered panel gets a "Reset" action. Registered now: Image (Library launcher, add from gallery or camera, upload list with progress, retry and the library-full flow), Frame (Rotate -90°, +90°, Mirror H, Mirror V, Fit, Reset view as `view.set`/`view.reset`). Undo and Redo are always visible and disabled until story 9 registers history. Active-tool chips come from a `ActiveToolChips` list fed by the scene (Mirror H, Mirror V now); tapping × clears that tool. `scene.step {delta: 1|-1}` is a new TV request (any role): selects the next or previous image in library order (`createdAt` ascending, wrapping), `err invalid` when the library is empty; the TV remote's next/previous in story 16 reuses it. Lock mode hides the preview and gestures and shows large buttons: Previous image, Next image, Mirror, Fit, Pause timer (disabled until story 15) and an Unlock button that needs a long-press. First-run guide: three screens (what the app does; "On the TV press Back, then Pair a phone"; scan the QR code), then a one-time coach mark on the preview ("Pinch to zoom, the TV follows"); both remembered, replayable from Help. Offline: preview greyed, controls disabled, banner from story 2 with "Try again" and "Scan QR code". When another phone changes the image or view a short toast names it ("Anna's phone changed the image"), at most once per 5 s per phone. Phone settings (local, persisted in `SharedPreferences`): theme system/light/dark (applied app-wide with light and dark themes), left-handed, language system/English, haptics (haptic tick on scale and rotation snaps in the preview), keep screen on while connected (wakelock), preview quality high/data-saver (data-saver decodes the preview at 640 px), units cm/in (default from locale), default paper size (A5, A4, A3, A2, Letter) and orientation (stored for story 11), upload info (read-only: 2560 px, metadata stripped), saved TVs, this phone's name (`device.rename`), Help (replay guide, tips, about with version). Saved TVs lists every stored pairing with TV name and last address, switch active TV, rename (local label), forget (removes the token after a confirm), and "Pair another TV". English strings.

**Never:** No tool panels beyond Image and Frame (stories 10-15 register theirs); no crop, overlays, filters, timers or history logic; no TV-side changes except `scene.step`; no cloud, accounts or analytics; do not remove the share-to-app and upload flows from story 3.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| First run | fresh install, paired | 3-screen guide, then main screen with coach mark | skip is allowed at any step |
| Second run | guide and coach mark seen | straight to main screen | none |
| Tab with nothing | Guides tapped | sheet says "This tool arrives in a later update" | none |
| Registered panel | Frame tapped | sheet with rotate, mirror, fit, reset working on the TV | offline disables actions |
| Chips | mirror H on | chip "Mirror ×" shown, × clears it | none |
| Undo/Redo | before story 9 | visible, disabled, tooltip explains | none |
| Lock mode | Lock tapped, Next pressed | preview hidden, TV shows the next image | Unlock needs a long-press |
| Step | `scene.step{delta:1}` at last image | wraps to the first | empty library gives `err invalid` |
| Offline | TV unreachable | greyed preview, disabled controls, banner with two actions | none |
| Toast | other phone changes the view | one toast naming that phone, throttled | none |
| Theme | dark selected | whole app dark, survives restart | none |
| Left-handed | on | quick actions and top bar mirrored | none |
| Saved TVs | 2 pairings | both listed; switch reconnects to the other; forget removes the token | forgetting the active TV returns to Connect |
| Rename phone | new name | `device.rename`, shown in the TV's connected phones | empty name rejected |

</intent-contract>

## Code Map

- `lib/phone/screens/connected_screen.dart` (≈400 lines: placeholder with upload panel, library button, preview, share-intake and library-full handling) and `lib/main_phone.dart` (`PhoneApp`, boot, pairing switch) -- evolve into the new `MainScreen`; keep the share-intake, upload list, library-full dialog and their widget keys (`open-library`, `scene-preview`, `upload-remove-oldest`) so story 3 and 5 tests still pass or are moved deliberately
- `lib/phone/scene/scene_preview.dart` -- the gesture preview (Mirror, Flip, Fit buttons live here today; move them to quick actions and the Frame panel; add haptic on snaps; honour data-saver)
- `lib/phone/phone_controller.dart` -- scene state, devices list, library state, `sendView`; add scene.step, device rename, toast source
- `lib/phone/library/library_sheet.dart`, `lib/phone/images/uploader.dart` -- reused by the Image panel
- `lib/lan/hub_client.dart`, `lib/lan/token_store.dart` -- add listing, removing and labelling stored pairings (`HubTokenStore.allPairings()` or equivalent), keep the secure-storage keys; `lib/phone/screens/connect_screen.dart` -- reused for "Pair another TV"
- `lib/tv/scene/scene_module.dart` -- add `scene.step`; `lib/tv/library` for ordering
- `test/connected_screen_test.dart`, `test/library_screen_test.dart`, `test/entry_points_test.dart`, `test/scene_preview_test.dart` -- existing phone tests to keep green or update with the move

## Tasks & Acceptance

**Execution:**
- `lib/tv/scene/scene_module.dart` -- `scene.step` -- lock mode and story 16
- `lib/phone/settings/phone_settings.dart` -- `PhoneSettings` model, tolerant JSON, `ChangeNotifier`, persistence, locale-based unit default -- settings
- `lib/phone/theme/phone_theme.dart` -- light and dark themes, spacing and 48 dp target helpers -- look
- `lib/phone/tools/tool_panel_registry.dart`, `active_tool_chips.dart` -- registry and chips -- extension points
- `lib/phone/screens/main_screen.dart` -- layout, top bar, quick actions, toolbar, sheets, offline states, toasts, left-handed -- main screen
- `lib/phone/tools/image_panel.dart`, `frame_panel.dart` -- the two panels -- content
- `lib/phone/screens/lock_screen.dart` -- lock mode -- remote use
- `lib/phone/onboarding/first_run_guide.dart`, `coach_mark.dart` -- guide and coach mark with remembered state -- onboarding
- `lib/phone/screens/phone_settings_sheet.dart`, `saved_tvs.dart` -- settings UI, saved TVs list and actions, phone rename, help -- settings
- `lib/lan/token_store.dart`, `hub_client.dart` -- list, label, remove pairings, switch active TV -- multi-TV
- `lib/main_phone.dart` -- wire settings, theme, wakelock, guide, main screen -- app shell
- `test/` -- every matrix row: settings and theme persistence, registry, chips, lock mode, step on the real server, guide and coach mark once, offline, toast throttle, left-handed, saved TVs, rename; update moved tests -- coverage

**Acceptance Criteria:**
- Given a paired phone, when the main screen opens, then the preview, chips, quick actions and five tabs are visible and every control is at least 48 dp with a label.
- Given a first-time user, when they finish the guide, then the coach mark shows once and neither shows again after a restart.
- Given lock mode, when Next is pressed, then the TV shows the next image and the phone shows no preview.
- Given the repo, `flutter analyze`, `flutter test` and both APK builds succeed.

## Design Notes

The registry is the contract for stories 10-15: each registers its panel in `main_phone.dart`'s setup (or a `registerTools(registry)` function) with no change to `MainScreen`. Keep `MainScreen` free of tool logic. Theme: neutral surfaces, one accent colour, no pure black/white blocks, readable at arm's length.

## Verification

**Commands:**
- `flutter analyze`, `flutter test` and `cd packages/drawing_scene && flutter test` -- expected: clean, all pass
- `flutter build apk --release --target-platform android-arm -t lib/main_tv.dart` and `flutter build apk --debug -t lib/main_phone.dart` -- expected: APKs built

**Manual checks (if no CLI):**
- Hallway test per SPEC CAP-14: a first-time user pairs, shows an image, mirrors it and finds the Library without help.

## Spec Change Log

(empty: no bad_spec loopback)

## Review Triage Log

### 2026-11-20 — Review pass
- verdicts: 34 findings — high 0, medium 1, low 31, false 2, maybe-false 0
- findings (B = blind, V = verification gap, E = edge case; rows list the finding ids they cover):
  - `[medium]` `[patch]` E5: boot spinner could stay forever when settings load threw or the reconnect returned without a state change — load wrapped, spinner always cleared, tested
  - `[low]` `[patch]` V1: phone wakelock untested — injectable `wakelock` callback, tests added
  - `[low]` `[patch]` E3, E4: preference write failures unhandled — caught, in-memory value kept
  - `[low]` `[patch]` E1: view rollback after dispose — guarded
  - `[low]` `[patch]` E2, E9, E19: panel reset errors, stale TV label, coach mark reappearing — feedback, label cleared on switch, mark recorded when first shown
  - `[low]` `[patch]` E10, B11: lock mode ignored failures — snackbar
  - `[low]` `[patch]` E11, E18: dialogs after dispose, unbounded names — mounted checks, 40 characters, control characters rejected
  - `[low]` `[patch]` E12: switching to a TV with no stored pairing — returns false with no state change
  - `[low]` `[patch]` B5, E14: secure and memory token stores differed on forgetting the active TV — aligned
  - `[low]` `[patch]` B9, E6: preview loader that throws stuck loading — treated as failed, retry shown
  - `[low]` `[patch]` B10, E16: `scene.step` checked every file — checks only the candidate
  - `[low]` `[reject]` B1, B2, B3, B4: token sent before `ready.id`, other TV answering `pair_required`, slow handshake wait, wall clock — decided in story 2; only a second Drawing Aid TV on a stale address would answer
  - `[low]` `[reject]` B6, B7, B8, B13: controller request bypass, duplicated download code, event ordering, small notes — cosmetic or covered in story 4
  - `[low]` `[reject]` E7, E8, E13, E17: quality switch mid-load, setState timing, brief Connect flash on TV switch, id encoding — ids are server-generated, cosmetic
  - `[false]` `[reject]` B12: missing scene-module and `HubClient` tests — exist from stories 2 and 4
  - `[false]` `[reject]` E15: re-uploading a deleted image refused — image ids are random per upload
  - `[low]` `[reject]` V-other: `resetScene` assertion unconfirmed — exercised by story 7 tests

## Auto Run Result

Status: done

**Summary:** The phone's main screen: top bar (status chip, Undo, Redo, Lock, Settings), preview with active-tool chips and coach mark, quick actions, five-tab toolbar fed by a `ToolPanelRegistry` (Image and Frame registered now; later stories register theirs), lock mode with large buttons, a three-screen first-run guide, offline banners, other-phone toasts, theme and left-handed layout. Phone settings (theme, language, haptics, keep awake, preview quality, units, paper, phone name, help) and saved TVs (switch, rename, forget, pair another). New TV request `scene.step`.

**Files:** `lib/phone/{screens,tools,settings,theme,onboarding}/*`, `lib/phone/phone_controller.dart`, `lib/phone/scene/scene_preview.dart`, `lib/lan/{hub_client,token_store}.dart`, `lib/main_phone.dart`, `lib/tv/scene/scene_module.dart`, tests.

**Review:** 34 findings; patch rows applied in 11 groups (1 medium, 10 low); 0 deferred; the rest rejected with reasons above.

**Follow-up review recommended:** false (one medium patched).

**Verification:** `flutter analyze` clean; 306 app tests and 38 package tests pass; TV release APK (23.3 MB) and phone debug APK build.

**Residual risks:** the hallway test (CAP-14) has not been run with real users; haptics, wakelock and layouts on narrow phones are untested on devices; Undo and Redo are disabled until story 9; the "Guides", "Values" and "Timer" tabs show "arrives in a later update" until stories 11 to 15.
