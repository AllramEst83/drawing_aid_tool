---
title: 'Phone-TV connection, pairing and roles'
type: 'feature'
created: '2026-11-20'
status: 'done'
baseline_revision: 'NO_VCS'
review_loop_iteration: 0
followup_review_recommended: true
context:
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/SPEC.md'
  - '{project-root}/SPEC-phone-tv-connection.md'
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/phone-ux.md'
warnings: ['oversized']
deferred: []
---

<intent-contract>

## Intent

**Problem:** Phone and TV cannot find, pair with or talk to each other. Without that, no later story can send or show anything.

**Approach:** Port the Family Hub connection layer (`C:\Users\kaywi\dev\tv_app_exploration`) to this app with `_drawaid._tcp` on port 8771, swapping family members for devices with `owner`/`controller` roles, and add a minimal pairing UI on both sides.

## Boundaries & Constraints

**Always:** Follow connection spec §3–§5 and §12: JSON text frames ≤ 64 KB, unknown types ignored, per-connection ordered queue, `hot` handlers skip DB work, token 256-bit stored as SHA-256 hash, QR code 128-bit single use, PIN 4 digits, both expire after 120 s, 3 wrong tries lock 60 s, constant-time compares, up to 8 ready phones, same token replaces its older socket (`replaced`, no auto-reconnect), `hello.v` newer than the TV gives `err upgrade_tv`. The TV UI talks to the server in-process (`localEvents`, `invokeLocal`), not over a socket. First paired device is `owner`, later ones `controller`. Reconnect order: last address (2.5 s) then mDNS (~6 s), backoff 1, 2, 3, 5, 8 s. Clock offset uses the lowest-rtt of the last 5 pongs (`rtt = now − ts`, `offset = tvNow + rtt/2 − now`). Strings are English.

**Never:** No family members, avatars, Pictionary, mural or stroke code; no image routes or HTTP token auth (story 3); no scene, library or settings handlers (later stories); no raw IPs as pairing keys (key by hub id).

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| QR pairing | valid `pairCode` in `hello` | `paired{token}` then `ready`; code now invalid | reuse gives `pair_required` |
| PIN pairing | correct PIN | `paired{token}`, first device `owner` | none |
| PIN lockout | 3 wrong PINs | `pair_failed{retryInMs}`, credentials rotate, 60 s lock | correct PIN during lock still fails |
| Token reconnect | valid token | straight to `ready` | invalid token gives `pair_required` |
| Wrong hub | `ready.id` differs from expected | phone disconnects | state shows wrong-TV error |
| 9th phone | 8 ready already | `err{conflict}`, socket closed | none |
| Replaced | same token connects twice | old socket gets `replaced`, no reconnect | none |
| Forbidden | controller sends `device.forget` | `err{forbidden}` | none |
| Newer phone | `hello.v` = 2 | `err{upgrade_tv}` | phone suggests updating the TV |
| Hot relay | 1,000 hot frames from phone A | phone B gets all, in order, zero DB writes | none |
| App closed | TV refuses the TCP connection | phone state `appNotOpen`: "Drawing Aid isn't open on the TV. Open it with the remote." | timeout gives "TV not found" |

</intent-contract>

## Code Map

Copy then adapt (package `family_hub` → `drawing_poc`, remove member logic):
- `C:\Users\kaywi\dev\tv_app_exploration\lib\lan\{protocol,hub_client,hub_scanner,multicast_lock,advertiser,token_store}.dart` -- to `lib/lan/`; drop `memberSelect/Create`, stroke and pict messages and the choose-member phase; `kHubService='_drawaid._tcp'`, port 8771, QR scheme `drawaid`; key prefixes `drawaid.`
- `...\lib\tv\server\hub_server.dart`, `hub_module.dart` -- to `lib/tv/server/`; `MemberInfo`→`DeviceInfo{id,name,role,online}`, `requireParent`→`requireOwner`, targeted events by device id
- `...\lib\tv\db\hub_database.dart` -- tables `Devices(id,name,role,createdAt)` and `Pairings(tokenHash,deviceId,clientName,createdAt,lastSeenAt)`; db name `drawing_aid_v1`; run `build_runner`
- `...\lib\tv\{tv_store,tv_identity}.dart`, `...\lib\tv\screens\pair_dialog.dart`, `lib\phone\screens\connect_screen.dart`, `lib\phone\phone_controller.dart` -- UI and state shape to reuse
- `...\android\app\src\main\kotlin\com\codedbykay\family_hub\MainActivity.kt` -- `multicast` channel; put in `com.codedbykay.drawing_poc` (installer channel comes in story 6)
- `...\test\support\fake_phone_harness.dart`, `test\pairing_and_members_test.dart`, `test\hub_database_and_server_test.dart` -- test rig and cases to adapt
- `...\pubspec.yaml` -- dependency versions (drift, drift_flutter, nsd, multicast_dns, flutter_secure_storage, shared_preferences, device_info_plus, package_info_plus, path_provider, crypto, qr_flutter, mobile_scanner, wakelock_plus; dev: drift_dev, build_runner, mocktail)
- `lib/main_tv.dart`, `lib/main_phone.dart`, `packages/drawing_scene` -- story 1 shells to extend; keep the scene package untouched

## Tasks & Acceptance

**Execution:**
- `pubspec.yaml` -- add the dependencies above, `flutter pub get`, generate drift code -- build base
- `lib/lan/*` -- port as in Code Map plus the rtt-based clock offset and an `appNotOpen` connection state (TCP refused vs timeout) -- phone transport
- `lib/tv/db/hub_database.dart` -- devices and pairings tables with first-device-is-owner helper -- persistence
- `lib/tv/server/*` -- port the server; modules registry kept; built-in `devices` module: snapshot `{devices:[…]}`, `device.rename` (self), `device.forget` (owner), `devices.changed` event on connect/disconnect; `forgetPairings()` for the TV remote -- server
- `android/.../MainActivity.kt` -- `multicast` method channel -- mDNS on phones
- `lib/main_tv.dart` -- start the server and advertiser, home shows a focusable "Pair a phone" opening QR + PIN dialog, wakelock on -- TV pairing surface
- `lib/main_phone.dart`, `lib/phone/*` -- connect screen (scan QR, list found TVs plus PIN entry), connected placeholder with TV name, role and offline banners with the two messages -- phone pairing surface
- `test/support/`, `test/*` -- adapted rig plus tests for every matrix row and `devices` module role checks -- coverage

**Acceptance Criteria:**
- Given a running `HubServer` and scripted phones, when each matrix row is exercised, then the stated behavior occurs.
- Given the TV app and a phone on one Wi-Fi, when the phone scans the TV's QR code, then it shows connected with the TV name and no further input.
- Given a paired phone and the TV app closed, when the phone retries, then it shows "Drawing Aid isn't open on the TV. Open it with the remote." and reconnects on its own after the app reopens.
- Given the repo, `flutter analyze`, `flutter test` and the TV and phone APK builds all succeed.

## Design Notes

Hot path: a test-only module registers a `hot: true` handler that relays to others; the test asserts relay order and that a counting `QueryExecutor` saw no writes. `view.live` itself arrives in story 4.

## Verification

**Commands:**
- `dart run build_runner build --delete-conflicting-outputs` -- expected: generated, no errors
- `flutter analyze` and `flutter test` -- expected: clean, all pass
- `flutter build apk --release --target-platform android-arm -t lib/main_tv.dart` and `flutter build apk --debug -t lib/main_phone.dart` -- expected: APKs built

**Manual checks (if no CLI):**
- On a real phone and the TV: pair by QR, then by PIN, kill and reopen the TV app, confirm the phone reconnects.

## Spec Change Log

(empty: no bad_spec loopback)

## Review Triage Log

### 2026-11-20 — Review pass
- verdicts: 52 findings — high 0, medium 12, low 37, false 3, maybe-false 0
- findings (B = blind, V = verification gap, E = edge case):
  - `[medium]` `[patch]` B1, V6, E15: capacity checked after device and pairing rows were written — now checked first, test asserts nothing is written
  - `[medium]` `[patch]` B2, E18: `op` cache keyed by `op` alone and before the owner check — keyed `deviceId|type|op`, owner check first, tests added
  - `[low]` `[reject]` B3: failed and in-flight ops not cached — spec caches successful results only
  - `[low]` `[reject]` B4: global pairing lockout — matches the spec; stale-failure decay patched under E19
  - `[low]` `[reject]` B5, E22: no cap on unauthenticated sockets — home LAN, 120 s timer
  - `[low]` `[reject]` B6: `e.toString()` in error messages, plaintext `ws://` — LAN design per spec §11; `/health` is unauthenticated by spec
  - `[medium]` `[patch]` B7, E8, E25: stale token kept and phone loops after the TV forgets it — pairing removed on `pair_required`, message shown, retries stop
  - `[low]` `[reject]` B8: memory and secure token stores differ on `removePairing` — test double only
  - `[low]` `[reject]` B9: hard-coded ports and timeouts — cosmetic
  - `[low]` `[patch]` B10, E12: scanner marks a name seen before resolving, and a stop during start leaks the client — fixed
  - `[low]` `[reject]` B11: request errors use `unauthorized` or a raw `TimeoutException` — no caller yet, revisit with the first consumer
  - `[low]` `[patch]` B12: test gaps — added forgetDevice, forgetPairings, concurrent pairing and revoked-token tests; Android-only paths cannot be unit-tested
  - `[low]` `[reject]` B13: polling handshake wait — cosmetic
  - `[low]` `[reject]` B14: other lifecycle edge cases — covered by the E-row patches
  - `[low]` `[patch]` V1: no resync test — added
  - `[low]` `[patch]` V2: no `op` test — added
  - `[low]` `[patch]` V3: no heartbeat or idle-timeout test — added with a short `idleTimeout`
  - `[low]` `[patch]` V4: mDNS fallback untested — added with a fake scanner
  - `[low]` `[patch]` V5: QR path during lockout untested — added
  - `[low]` `[reject]` V7: Android-only code (advertiser, multicast lock, Kotlin) untested — needs hardware
  - `[low]` `[patch]` E1: stale connect attempt could reach `connected` — generation checked after each await
  - `[medium]` `[patch]` E2, E30: reconnect attempts flipped the UI to ConnectScreen — phase kept while a pairing is known
  - `[low]` `[patch]` E3: connect hung in `connecting` after the 5 s wait — failure state set
  - `[low]` `[patch]` E4: PIN dialog stuck when the TV closed the socket — disconnected state closes it
  - `[medium]` `[patch]` E5: no pong timeout, so a powered-off TV looked connected — 15 s without a frame counts as closed
  - `[low]` `[reject]` E6: token sent to a changed host before `ready.id` is checked — spec accepts this and checks `ready.id` on mismatch
  - `[low]` `[patch]` E7, E9: secure-storage errors unhandled, boot spinner stuck — caught
  - `[low]` `[patch]` E10: PIN dialog Cancel popped twice — guarded
  - `[low]` `[reject]` E11: manual port and host not validated — shows "TV not found", harmless
  - `[low]` `[patch]` E13: shared multicast lock released by the first scan to end — Dart refcount
  - `[medium]` `[patch]` E14: QR could encode 127.0.0.1 — address resolved on each dialog open, "Not connected to Wi-Fi" with no QR otherwise
  - `[low]` `[patch]` E16, E17: frames from a deleted device kept running with the cached role — socket closed, device revoked
  - `[low]` `[patch]` E19: wrong-PIN counter never decayed — resets after the lockout window
  - `[low]` `[patch]` E20: non-integer `hello.v` got no reply — `err invalid`
  - `[low]` `[reject]` E21: non-numeric `rid` drops the frame — caller times out, loud enough
  - `[low]` `[reject]` E23: frame size checked after receipt — LAN, 64 KB cap still applies
  - `[low]` `[patch]` E24: owner could forget itself or the only owner — forbidden; TV remote still forgets all
  - `[false]` `[reject]` E26, E29: unknown frames close the socket before ready — spec §4.3 says exactly that
  - `[low]` `[reject]` E27: fallback bind failure crashes at launch — no port available is not a reachable state worth code
  - `[low]` `[patch]` E28: last-address attempt could take 5 s — one 2.5 s deadline
  - `[false]` `[reject]` E31: manifest lacks permissions — story 1 manifest has INTERNET, multicast and camera permissions

## Auto Run Result

Status: done

**Summary:** Family Hub's connection layer ported to `_drawaid._tcp` on 8771 with devices and owner/controller roles, SQLite pairings, QR and PIN pairing, reconnect (last address, mDNS, backoff), `appNotOpen` detection, rtt-based clock offset, a `devices` module, and minimal pairing UIs on both apps.

**Files:** `lib/lan/*`, `lib/tv/{db,server,screens}/*`, `lib/tv/{tv_store,tv_identity,tv_theme}.dart`, `lib/phone/*`, `lib/main_{tv,phone}.dart`, `android/.../MainActivity.kt`, `pubspec.yaml`, `test/*` incl. `test/support/fake_phone_harness.dart`.

**Review:** 52 findings; patch rows applied in 18 groups (6 medium, 12 low); 0 deferred; the rest rejected with reasons above.

**Follow-up review recommended:** true. Six medium patches changed client reconnect and server auth paths; they are verified only on loopback with fakes, not on real Wi-Fi, a power-cut TV or the Sony.

**Verification:** `flutter analyze` clean; 57 app tests and 20 package tests pass; TV release APK (20.1 MB) and phone debug APK build.

**Residual risks:** mDNS advertiser and scanner, QR scanning, and the Android multicast lock have never run on a device; 5 s handshake timeout has no dedicated test.
