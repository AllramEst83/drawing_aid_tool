---
title: 'Image upload and TV image storage'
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
warnings: []
deferred: []
---

<intent-contract>

## Intent

**Problem:** The TV has nothing to show: there is no way to get a photo from a phone onto the TV, and no safe place on the TV to keep it.

**Approach:** The phone prepares an image (orientation applied, metadata stripped, long edge ≤ 2560 px) and uploads it over token-authenticated HTTP on the existing server; the TV stores it with thumbnail and preview and tells every phone with a `library.added` event.

## Boundaries & Constraints

**Always:** Follow connection spec §7. Image bytes never use the WebSocket. Every image route needs `Authorization: Bearer <token>`: the TV hashes it and looks it up in `pairings`, cached in memory and dropped when a device or pairing is forgotten; 401 without a valid token. Max upload 20 MB (413). The server verifies the body's SHA-256 equals `X-Image-Sha256` (400) and that the body decodes as JPEG or PNG (415). A repeated SHA-256 returns the existing image (200) and writes nothing. Files live in the app's private dir `images/<id>.jpg`, `<id>_thumb.jpg` (320 px), `<id>_preview.jpg` (1280 px); thumb and preview are made in a background isolate so the UI thread never stalls. Phone preparation: apply EXIF orientation, strip all metadata, long edge ≤ 2560 px, JPEG quality 88 (PNG only when the image has transparency), work in a background isolate. Use pure Dart `package:image` for decode, resize and encode so it is unit-testable. English strings.

**Never:** No library browsing, rename, delete, favourites or storage cap (story 5); no viewer or scene (story 4); no token in a URL; no photos or EXIF in logs.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Upload | valid token, JPEG, correct hash | `201 {id,w,h,sha256}`, files written, `library.added{id,name,w,h}` to all phones | none |
| Duplicate | same SHA-256 again | `200` with the existing `{id,…}`, no new files or event | none |
| No token | no or wrong `Authorization` | `401` | nothing stored |
| Forgotten phone | token of a forgotten device | `401` immediately | cache dropped |
| Too big | body > 20 MB | `413`, connection closed early | nothing stored |
| Hash mismatch | body differs from `X-Image-Sha256` | `400` | nothing stored |
| Not an image | random bytes | `415` | nothing stored |
| exists | `image.exists{sha256}` over WebSocket | `ok{id?}` | none |
| Phone prep | 4000×3000 JPEG with EXIF rotation 6 and GPS | 2560×1920 upright, no EXIF, JPEG | undecodable file gives a clear error, no upload |
| Transparency | PNG with alpha | stays PNG, still ≤ 2560 | none |
| Interrupted | connection drops mid-upload | TV removes the partial file, phone shows "Upload failed, Try again" | no `library.added` |

</intent-contract>

## Code Map

- `lib/tv/server/hub_server.dart` -- `registerHttpHandler(HttpRouteHandler)` hook (line ~120) and `/health` are the HTTP entry; add a token-to-device lookup with in-memory cache invalidated by `forgetDevice`/`forgetPairings`; expose it for route handlers
- `lib/tv/server/hub_module.dart`, `devices_module.dart` -- module shape to copy for a `library` module (snapshot `{count}`, handler `image.exists`, event `library.added`)
- `lib/tv/db/hub_database.dart` -- add `Images(id,name,w,h,sha256,bytes,createdAt,lastUsedAt)` with unique sha256, bump schemaVersion with a migration, re-run `build_runner`
- `lib/lan/hub_client.dart` -- exposes `state.value.host/port/hubId` and `tokenStore`; add an authenticated HTTP helper (token read from `tokenStore`, header only)
- `lib/main_tv.dart`, `lib/main_phone.dart`, `lib/phone/screens/connected_screen.dart` -- wire the module and routes; add "Add images" (gallery multi-select, camera) with per-image progress and retry to the connected screen as a stop-gap for story 8
- `android/app/src/main/AndroidManifest.xml`, `MainActivity.kt` -- accept `ACTION_SEND` / `ACTION_SEND_MULTIPLE` `image/*` (share-to-app) and hand the URIs to Dart; prefer a maintained plugin, fall back to a method channel; on share, confirm "Send N images to <TV name>?"
- `test/support/fake_phone_harness.dart` -- rig with in-memory DB; extend with a temp image dir and an HTTP helper
- `pubspec.yaml` -- add `image`, `image_picker` and a share-intent solution; check pub.dev and that the TV release APK still builds

## Tasks & Acceptance

**Execution:**
- `lib/tv/db/hub_database.dart` -- `Images` table, migration, DAO helpers (by id, by sha256) -- persistence
- `lib/tv/library/image_store.dart` -- store, dedupe, thumb/preview generation in `compute`, cleanup of partial files -- TV storage
- `lib/tv/library/library_module.dart` -- `library` module and `image.exists`, `library.added` event -- sync
- `lib/tv/library/image_routes.dart` -- `POST /images`, `GET /images/<id>/{thumb,preview,full}.jpg` with auth, size, hash and type checks -- HTTP
- `lib/tv/server/hub_server.dart` -- token auth lookup with cache and invalidation -- security (connection spec §7.4)
- `lib/phone/images/image_prep.dart` -- prepare in an isolate per the Always list -- phone prep
- `lib/phone/images/uploader.dart` -- pick, prepare, hash, `image.exists`, streamed POST with progress, retry -- phone upload
- `lib/phone/screens/connected_screen.dart`, Android share handling -- UI and share-to-app -- entry points
- `test/` -- real server over loopback with temp dir for every matrix row; prep tests with a generated EXIF JPEG; two-phone test that `library.added` reaches both -- coverage

**Acceptance Criteria:**
- Given a paired phone, when it uploads a photo, then the TV stores it and every connected phone receives `library.added` without any WebSocket image bytes.
- Given a phone whose pairing was forgotten, when it requests any image route, then it gets 401.
- Given the repo, `flutter analyze`, `flutter test` and both APK builds succeed.

## Verification

**Commands:**
- `dart run build_runner build --delete-conflicting-outputs` -- expected: generated
- `flutter analyze` and `flutter test` -- expected: clean, all pass
- `flutter build apk --release --target-platform android-arm -t lib/main_tv.dart` and `flutter build apk --debug -t lib/main_phone.dart` -- expected: APKs built

**Manual checks (if no CLI):**
- Pick a 12 MP photo on a phone, confirm progress, and that it appears in the TV's images folder with no EXIF.

## Spec Change Log

(empty: no bad_spec loopback)

## Review Triage Log

### 2026-11-20 — Review pass
- verdicts: 35 findings — high 0, medium 5, low 29, false 1, maybe-false 0
- findings (B = blind, V = verification gap, E = edge case):
  - `[low]` `[reject]` B1: duplicate bytes still streamed before dedupe — the phone asks `image.exists` first, the server stays correct
  - `[low]` `[patch]` B2: PNG sniff checked two bytes and was duplicated — shared sniffer with the full 8-byte signature
  - `[low]` `[reject]` B3, E18: TV stores the uploaded bytes unchanged, so EXIF depends on the phone — only paired phones upload; spec puts stripping on the phone
  - `[medium]` `[patch]` B4, E4: decompression bomb on TV and phone — header size checked first (TV 100 MP gives 422, phone 64 MP clear error), pickers downscale to 2560 first
  - `[low]` `[patch]` B5, E2: 200 without a parsable id treated as success — now failed, parsed with `jsonDecode`
  - `[low]` `[patch]` B6: every failure shown as "Upload failed" — distinct messages for 401, 413, 415
  - `[low]` `[patch]` B7, E5: transparent PNG over 20 MB uploaded then rejected — re-encoded as JPEG, else clear error
  - `[low]` `[reject]` B8: orphan thumb and preview after a crash — rare, no data harm; story 5 owns the library lifecycle
  - `[low]` `[patch]` B9, E7, E8, E9, E11: share intake — cache copies deleted, names from `DISPLAY_NAME`, `ClipData` fallback, `setIntent`, main-thread callback
  - `[false]` `[reject]` B10: no role check or rate limit on uploads — spec lets any paired device upload
  - `[low]` `[reject]` B11: manifest permissions and cleartext scope — needed by stories 6 and LAN HTTP, as in story 1
  - `[low]` `[reject]` B12: generated registrant, duplicates, test-only `whenIdle` — cosmetic
  - `[low]` `[patch]` V1: 20 MB cap on chunked bodies untested — test added; the server now drains the body so the 413 reaches the client
  - `[low]` `[patch]` V2: share dialog and picker buttons untested — widget tests added
  - `[medium]` `[patch]` V3: v1 to v2 migration untested — test opens a v1 database file and checks data survives
  - `[low]` `[patch]` V4: `.part` cleanup untested — test added
  - `[low]` `[patch]` V5: `cleanImageName` untested — test added
  - `[medium]` `[patch]` E1, E17: stream or disk error answered 200 — discards the part file and replies 500
  - `[low]` `[patch]` E3: no response timeout on the phone — 60 s after the body is flushed
  - `[low]` `[patch]` E6: upload before the token is saved fails — falls back to the session token
  - `[low]` `[reject]` E10: share while offline — items fail and can be retried
  - `[low]` `[reject]` E12: lost camera result after a process kill — niche, revisit in story 8
  - `[low]` `[patch]` E13: pump after dispose — guarded
  - `[low]` `[reject]` E14: `images.init()` failure blocks startup — storage failure is not a reachable state worth code
  - `[low]` `[patch]` E15: file removed between `exists()` and `length()` — 404
  - `[low]` `[reject]` E16: DB row without files — nothing deletes files outside the store

## Auto Run Result

Status: done

**Summary:** Phones prepare images (orientation applied, metadata stripped, ≤ 2560 px, JPEG 88) and upload over token-authenticated HTTP. The TV stores `<id>.jpg` plus 320 px thumb and 1280 px preview made in an isolate, dedupes by SHA-256, and broadcasts `library.added`. Share-to-app, gallery and camera entry points exist on the phone.

**Files:** `lib/tv/library/{image_store,library_module,image_routes}.dart`, `lib/image_header.dart`, `lib/tv/db/hub_database.dart` (schema 2), `lib/tv/server/hub_server.dart` (`authenticateHttp`), `lib/phone/images/*`, `lib/phone/screens/connected_screen.dart`, `lib/lan/hub_client.dart`, `MainActivity.kt`, manifest, `test/{image_upload,image_hardening,connected_screen}_test.dart`.

**Review:** 35 findings; patch rows applied in 16 groups (3 medium, 13 low); 0 deferred; the rest rejected with reasons above.

**Follow-up review recommended:** true. Three medium patches touched the upload route (500 handling, 413 body drain) and size limits; they are tested on loopback only, not on real phone photos over Wi-Fi.

**Verification:** `flutter analyze` clean; 85 app tests and 20 package tests pass; TV release APK (21.0 MB) and phone debug APK build.

**Residual risks:** share-to-app, camera and the 12 MP end-to-end path never ran on a device; Kotlin share code compiled only; no storage cap yet (story 5).
