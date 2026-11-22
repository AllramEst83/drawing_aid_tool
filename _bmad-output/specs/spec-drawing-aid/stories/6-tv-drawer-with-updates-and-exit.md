---
title: 'TV drawer with updates and exit'
type: 'feature'
created: '2026-11-20'
status: 'done'
baseline_revision: 'NO_VCS'
review_loop_iteration: 0
followup_review_recommended: false
context:
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/SPEC.md'
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/tv-ui.md'
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/settings.md'
  - '{project-root}/SPEC-phone-tv-connection.md'
warnings: ['oversized']
deferred: []
---

<intent-contract>

## Intent

**Problem:** On the TV, pairing, connected phones, version info, updating and quitting are not reachable with the remote, and the app can only be updated by reinstalling over ADB.

**Approach:** Add a left-side drawer opened with Back or Menu from the viewer that holds Pair a phone, Connected phones, Settings, Check for updates, About and Exit app; port Family Hub's LAN self-update (`TvUpdater`, manifest, installer channel, `tool/serve_tv_update.dart`) with English text and this app's names.

## Boundaries & Constraints

**Always:** Follow tv-ui.md. Every focusable element uses `TvFocusable`; the drawer opens with Back or Menu on the viewer, Back inside it closes it, focus starts on the first item, and all of it works with the D-pad only. The TV remote counts as owner: forgetting phones and the update flow need no phone. "Exit app" asks for confirmation ("Close Drawing Aid? Connected phones will go offline."), then flushes the scene, stops the server and advertiser, and finishes the Activity. Update flow: installed version shown, saved update source `http://<pc-ip>:<port>/update.json` (address normalized: `http://` added, `/update.json` added for host:port), Check now with states checking, up to date, update available, downloading with progress, installing, error with reason and Try again; sha256 from the manifest is verified before the installer opens; the installer path must be inside the app cache; when Android blocks "Install unknown apps" the screen explains how to allow it. The app checks quietly at start (only when a source is saved) and shows a badge on the drawer item plus a one-time toast when a newer version exists; phones that get `upgrade_tv` are told to use "Check for updates" in the TV drawer. `tool/serve_tv_update.dart` serves `update.json` and `drawing-aid-tv.apk` (GET/HEAD only), default port 8099, reads `versionCode`/`versionName` from `pubspec.yaml` and the APK sha256, and warns when the APK is over 35 MB. English strings.

**Never:** No settings screen content (story 7, only an entry that opens a stub); no store-based distribution; no auto-install without the user pressing Install; no update over the internet; do not weaken the cache-path check.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Open drawer | Back on the viewer | drawer opens, first item focused | none |
| Close drawer | Back in the drawer | drawer closes, viewer unchanged | none |
| Exit | Exit app, confirm | scene flushed, server stopped, Activity finishes | Cancel does nothing |
| Forget all | confirm | every pairing deleted, sockets closed | Cancel does nothing |
| Up to date | manifest versionCode ≤ installed | "You have the latest version (x)" | none |
| Update available | manifest newer | version shown, Install enabled | none |
| Install | Install pressed | download with progress, sha256 ok, installer opens | sha mismatch shows "Download damaged, try again" and deletes the file |
| Unreachable | server off | "Could not reach the update server" with the address and Try again | none |
| No source | nothing saved | "Enter the update address" with the field focused | none |
| Blocked installs | Android denies unknown sources | "Allow Drawing Aid to install apps" screen opens, result `needs_permission` | none |
| Quiet check | newer version at start | badge and one toast | no source or error stays silent |
| Serve tool | GET `update.json`, GET APK, HEAD, POST, unknown path | JSON, bytes with length, headers only, 405, 404 | missing APK gives 404 |

</intent-contract>

## Code Map

Port from `C:\Users\kaywi\dev\tv_app_exploration` (translate Swedish strings to English, rename family_hub to drawing_poc):
- `lib\tv\updater.dart`, `lib\tv\update_manifest.dart` -- to `lib/tv/update/`; `UpdatePhase`, `UpdateState`, `TvUpdater` with injectable `fetch`, `download`, `installer`, `tempDir`; `normalizeAddress`, `isValidUpdateAddress`
- `tool\serve_tv_update.dart` -- to `tool/serve_tv_update.dart` (route `drawing-aid-tv.apk`, import `package:drawing_poc/...`); add `shelf` to dev dependencies
- `android\app\src\main\kotlin\com\codedbykay\family_hub\MainActivity.kt` -- `installer` method channel (`install`: cache-path check, unknown-sources check, FileProvider `ACTION_VIEW`); put it in `com.codedbykay.drawing_poc`'s `MainActivity.kt` next to `multicast` and `share`, channel `drawing_poc/installer`
- `lib/tv/tv_store.dart` -- has the update source key already (verify) and `PrefsTvStore`; `lib/tv/tv_theme.dart` -- `TvFocusable`, `TvColors`
- `lib/main_tv.dart` -- `TvHome` currently owns a standalone "Pair a phone" button and the pair dialog flow; move them into the drawer; `lib/tv/screens/pair_dialog.dart` -- reuse as is
- `lib/tv/server/hub_server.dart` -- `forgetPairings()`, `readyClientCount`, device list from `DevicesModule`; `lib/tv/library/image_store.dart` -- `stats()` for About; `lib/lan/hub_client.dart` -- `needsTvUpdate` message to point at the drawer
- `android/app/src/main/AndroidManifest.xml`, `res/xml/file_paths.xml` -- FileProvider and `REQUEST_INSTALL_PACKAGES` exist from story 1; verify, do not duplicate
- `test/tv_app_test.dart`, `test/entry_points_test.dart` -- TV widget test patterns; the old button flow tests must move to the drawer

## Tasks & Acceptance

**Execution:**
- `lib/tv/update/update_manifest.dart`, `updater.dart` -- port with English text and cache-path-safe temp file naming -- update core
- `tool/serve_tv_update.dart`, `pubspec.yaml` -- port, `shelf` dev dependency, usage header comment (build then serve; bump `versionCode` each release) -- dev PC side
- `android/.../MainActivity.kt` -- installer channel -- install
- `lib/tv/drawer/tv_drawer.dart` -- drawer widget, key handling (Back, Menu), items per tv-ui.md, focus start, dialogs for Forget all and Exit -- navigation
- `lib/tv/drawer/connected_phones.dart`, `check_updates.dart`, `about.dart`, `settings_stub.dart` -- panels; Check for updates shows version, source field, states, Install, unknown-sources help; About shows versions, IP:port, hub id, library usage, licences -- content
- `lib/tv/app_shutdown.dart` -- graceful shutdown (flush scene, stop advertiser and server, `SystemNavigator.pop`) behind an injectable exit hook -- exit
- `lib/main_tv.dart` -- use the drawer, remove the standalone button, quiet check at start with badge and toast; welcome card says how to open the drawer -- wiring
- `lib/lan/hub_client.dart` -- `upgrade_tv` message points to the drawer -- phone text
- `test/` -- ported updater and manifest tests, serve tool handler tests (temp APK), drawer widget tests for every matrix row with fake updater, installer, exit hook and server -- coverage

**Acceptance Criteria:**
- Given the viewer, when Back is pressed, then the drawer opens with the first item focused, and Back closes it.
- Given `serve_tv_update` is running with a newer build, when "Check for updates" is used, then the new version is offered, downloaded with progress, verified and handed to the Android installer.
- Given Exit app is confirmed, when it completes, then the server and advertiser are stopped, the scene is saved and the Activity finishes.
- Given the repo, `flutter analyze`, `flutter test` and both APK builds succeed.

## Design Notes

Back handling: `PopScope`/`Focus` key events so Back on the viewer opens the drawer instead of leaving the app; once the drawer is open Back closes it; when no dialog or drawer is open Back must never finish the Activity (Exit is the only way out). The `serve_tv_update` APK route and manifest field `apk` stay relative so the TV resolves them against the manifest address.

## Verification

**Commands:**
- `flutter pub get`, `flutter analyze`, `flutter test` and `cd packages/drawing_scene && flutter test` -- expected: clean, all pass
- `flutter build apk --release --target-platform android-arm -t lib/main_tv.dart` and `flutter build apk --debug -t lib/main_phone.dart` -- expected: APKs built
- `dart run tool/serve_tv_update.dart build/app/outputs/flutter-apk/app-release.apk 8099` -- expected: prints `http://<ip>:8099/update.json` and serves it (stop with Ctrl+C)

**Manual checks (if no CLI):**
- On the Sony: bump `versionCode`, build, serve, open the drawer and install through "Check for updates".

## Spec Change Log

(empty: no bad_spec loopback)

## Review Triage Log

### 2026-11-20 — Review pass
- verdicts: 50 findings — high 0, medium 3, low 46, false 1, maybe-false 0
- findings (B = blind, V = verification gap, E = edge case; rows list the finding ids they cover):
  - `[false]` `[reject]` B1: Android installer wiring missing — manifest provider, `REQUEST_INSTALL_PACKAGES`, cleartext setting and `file_paths.xml` exist from story 1
  - `[low]` `[patch]` B2, E15, E16: installer handler could throw — wrapped, replies `install_failed`
  - `[medium]` `[patch]` B3, E6, E29-claim: an update without `sha256` was handed to the installer unverified — now refused with a clear message; digest must be 64 hex
  - `[low]` `[patch]` B4, E14: APK URL could point at another host — same host and port as the manifest required
  - `[low]` `[reject]` B5: no version or package check before install — Android refuses a downgrade or different package/signature itself
  - `[low]` `[patch]` B6, E7, E8, E12: fetch decoding, download stall, partial file, unknown length — utf8, 15 s timeouts, partial deleted, indeterminate progress
  - `[low]` `[patch]` B8, E9: late quiet check overwrote a downloading state — phase re-read after each await
  - `[low]` `[patch]` B9, E27: serve tool stale manifest, bad port, port in use, missing `+build` — per-request manifest, clear errors
  - `[low]` `[reject]` B10 (bind to all interfaces), E28: dev tool on a home LAN — noted in its header; 404 on a delete race not worth code
  - `[low]` `[reject]` B11, B12, V5: share-intent copy, no Android tests — earlier story, no Android test setup
  - `[low]` `[patch]` B7 and E10: re-entrancy and `installerClosed` throwing — handled
  - `[low]` `[patch]` E13: uppercase `HTTP://` scheme — case-insensitive
  - `[low]` `[patch]` E1: About stuck on "Loading…" after an error — fallbacks
  - `[low]` `[patch]` E2, E4: address dialog controller disposed early, save errors — dialog owns its controller, error message
  - `[low]` `[patch]` E3: key-repeat popped twice — single pop guard
  - `[low]` `[reject]` E5: autofocus while the saved source loads — cosmetic
  - `[low]` `[reject]` E11: unparsable build number returns 0 — not reachable on a real install
  - `[low]` `[patch]` E17, E18: exit hook failure left Exit dead, database not closed — try/finally, close the database
  - `[low]` `[patch]` E19, E20: flush and LAN lookup errors unhandled — caught
  - `[low]` `[reject]` E21: startup failure shows a blank screen — rejected in earlier stories too, no reachable state
  - `[low]` `[reject]` E22: pair dialog over another dialog — Back closes the top one, acceptable
  - `[low]` `[patch]` E23, E24: focus lost after Forget, overlapping reloads — focus moves, loads do not overlap
  - `[low]` `[reject]` E25, E26: viewer decoder throwing, album FK — module already validates, decoder returns null on failure
  - `[low]` `[reject]` E30, E31: no-source focus lands on "Change address"; Back closes the whole drawer from a panel — the spec accepts both
  - `[low]` `[patch]` V1, V2, V3, V4: `installerClosed`, cached APK reuse, `AppShutdown` failures, one toast, per-row Forget — tests added
  - `[low]` `[reject]` other VG notes: `main()` wiring and tool helper functions untested — wiring and dev tooling

## Auto Run Result

Status: done

**Summary:** A left-side TV drawer, opened with Back or Menu, with Pair a phone, Connected phones (forget one or all), Settings stub, Check for updates, About and Exit app (confirm, flush scene, stop advertiser and server, close database, finish Activity). The updater is ported from Family Hub: LAN `update.json`, sha256 required, progress, installer hand-off through a cache-only FileProvider, quiet check at start with a badge and one toast. `tool/serve_tv_update.dart` serves `update.json` and `drawing-aid-tv.apk`.

**Files:** `lib/tv/update/*`, `lib/tv/drawer/*`, `lib/tv/app_shutdown.dart`, `lib/main_tv.dart`, `lib/tv/scene/viewer.dart`, `lib/tv/db/hub_database.dart`, `tool/serve_tv_update.dart`, `android/.../MainActivity.kt`, `pubspec.yaml`, tests.

**Review:** 50 findings; patch rows applied in 15 groups (1 medium, 14 low); 0 deferred; the rest rejected with reasons above.

**Follow-up review recommended:** false (one medium patched).

**Verification:** `flutter analyze` clean; 214 app tests and 38 package tests pass; TV release APK (23.2 MB) and phone debug APK build; `dart run tool/serve_tv_update.dart` prints `http://192.168.1.133:8099/update.json` and serves it.

**Residual risks:** the real Android installer, FileProvider hand-off, "Install unknown apps" screen and the Sony remote's Back and Menu keys are untested on a device; Back from a panel closes the whole drawer.
