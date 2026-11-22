---
title: 'Library browsing and management'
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

**Problem:** Images can be uploaded and shown, but nobody can find one again, tidy the collection, or recover when the TV's storage fills up.

**Approach:** Extend the `library` module and the phone with recent, favourites, albums and name search, rename, owner-only delete, and a storage cap that never deletes silently: when full the owner gets an explicit "Remove oldest unused" action.

## Boundaries & Constraints

**Always:** Follow connection spec §7.5 and §9 Library. Requests: `library.list {view: recent|favourites|album, albumId?, q?, cursor?, limit?}` → `{items:[{id,name,w,h,favourite}], next?}` (page size 60, recent ordered by `lastUsedAt` then `createdAt` descending); `library.rename {id,name}` (any role, 1–80 chars, trimmed); `library.favourite {id,on}` (any); album requests `album.create {name}`, `album.rename`, `album.delete` (delete keeps the images), `album.add {albumId,imageIds}`, `album.remove {albumId,imageIds}` (any role); `library.albums` → `{albums:[{id,name,count}]}`; `library.delete {id}` (owner only) deletes files and row, removes it from albums, and if it is the scene's current image clears the scene image; `library.stats` → `{count,bytes,maxCount,maxBytes}`; `library.cleanup {}` (owner only) deletes the oldest unused images (by `lastUsedAt`) until usage is under 90 % of the cap, never the current image, favourites or album members, and returns the deleted ids. Revisioned events: `library.deleted {id}`, `library.updated {id,name,favourite}`, `library.albums.changed`. Cap: 500 images or 1.5 GB (`LibraryLimits`, constructor-injected so story 7 can change it); an upload over the cap gets `507 {code:"library_full"}`, nothing is stored, and a `library.full` event is broadcast. Nothing is ever deleted without an owner request. Selecting an image updates its `lastUsedAt`. Name search is case-insensitive substring. Phone thumbnails use the token header and an in-memory LRU cache (200 entries). Library UI is a bottom sheet widget `LibrarySheet` so story 8 can host it. English strings.

**Never:** No TV library screen (D-pad next/previous is story 16); no tags beyond favourites and albums; no automatic deletion; no image editing; no cap settings UI (story 7).

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Recent | 3 images, one selected most recently | that one first | none |
| Search | `q:"sun"` | names containing "sun", any case | no match gives empty list |
| Paging | 130 images | 60, 60, 10 via `next` cursor | bad cursor gives `err invalid` |
| Favourite | `library.favourite{on:true}` | listed under favourites, `library.updated` | unknown id `not_found` |
| Album | create, add 2, remove 1 | album count 1, images stay in library | unknown album `not_found` |
| Rename | valid name | `library.updated` to all phones | empty or > 80 chars `invalid` |
| Delete as owner | current image | files and row gone, scene image cleared, `library.deleted` | none |
| Delete as controller | any image | `err forbidden`, nothing removed | none |
| Library full | upload at cap | `507 library_full`, nothing stored, `library.full` event | owner sees "Library full" with "Remove oldest unused" |
| Cleanup | owner, full library | oldest unused deleted to under 90 %, protected images kept, ids returned | controller `forbidden`; nothing deletable gives empty list |

</intent-contract>

## Code Map

- `lib/tv/library/library_module.dart`, `image_store.dart`, `image_routes.dart` -- add handlers, delete and file-size accounting, cap check before accepting an upload (use `Content-Length`, re-check after write)
- `lib/tv/db/hub_database.dart` -- `Images` gets `favourite`; new `Albums(id,name,createdAt)` and `AlbumImages(albumId,imageId,addedAt)` with cascade; schema 4 with migration; follow `test/image_hardening_test.dart` migration pattern; re-run `build_runner`
- `lib/tv/scene/scene_module.dart` -- `image.select` touches `lastUsedAt` (exists); add a `clearImage(id)` hook that the library calls on delete and that emits `scene.image` with a null image
- `lib/main_tv.dart` -- wire library to scene
- `lib/phone/phone_controller.dart`, `lib/lan/hub_client.dart` (`openAuthorized`) -- library state, thumbnail fetch with LRU cache, event handling
- `lib/phone/screens/connected_screen.dart` -- add a "Library" button opening the sheet
- `lib/phone/images/uploader.dart` -- map `507` to "Library full" and surface the owner action
- `test/support/fake_phone_harness.dart`, `test/image_upload_test.dart`, `test/scene_module_test.dart` -- rig and patterns to reuse

## Tasks & Acceptance

**Execution:**
- `lib/tv/db/hub_database.dart` -- tables, migration, queries (list by view, search, paging, album ops, oldest-unused) -- persistence
- `lib/tv/library/image_store.dart`, `library_module.dart` -- handlers and events per the Always list, `LibraryLimits`, stats, delete, cleanup -- TV logic
- `lib/tv/library/image_routes.dart` -- cap enforcement with `507` and `library.full` -- limit
- `lib/tv/scene/scene_module.dart`, `lib/main_tv.dart` -- clear-image hook and wiring -- consistency
- `lib/phone/library/library_sheet.dart`, `thumb_cache.dart` -- sheet with Recent, Favourites, Albums tabs, search, thumbnail grid, tap to show on TV, long-press menu (rename, favourite, add to album, delete owner-only with confirm), multi-select, "Library full" dialog with owner-only "Remove oldest unused" -- phone UI
- `lib/phone/phone_controller.dart`, `connected_screen.dart`, `uploader.dart` -- state, button, error mapping -- integration
- `test/` -- module tests for every matrix row and role, cap and cleanup protection, schema 4 migration, thumb cache eviction, sheet widget tests -- coverage

**Acceptance Criteria:**
- Given a library with images, when a phone opens the sheet and taps one, then the TV shows it and it moves to the top of Recent.
- Given the cap is reached, when a phone uploads, then nothing is deleted automatically and the owner can free space only through the explicit action.
- Given the repo, `flutter analyze`, `flutter test` and both APK builds succeed.

## Verification

**Commands:**
- `dart run build_runner build --delete-conflicting-outputs` -- expected: generated
- `flutter analyze`, `flutter test` and `cd packages/drawing_scene && flutter test` -- expected: clean, all pass
- `flutter build apk --release --target-platform android-arm -t lib/main_tv.dart` and `flutter build apk --debug -t lib/main_phone.dart` -- expected: APKs built

**Manual checks (if no CLI):**
- With a small cap on a real TV, fill the library and confirm the owner phone shows the cleanup action and a controller does not.

## Spec Change Log

(empty: no bad_spec loopback)

## Review Triage Log

### 2026-11-20 — Review pass
- verdicts: 47 findings — high 0, medium 4, low 41, false 2, maybe-false 0
- findings (B = blind, V = verification gap, E = edge case; rows list the finding ids they cover):
  - `[medium]` `[patch]` E1 and its claim: cleanup worked from a stale snapshot and could delete a newly shown, favourited or album image — rechecked before each delete
  - `[low]` `[patch]` E2 and its claim: select racing a delete left the scene on a deleted image — rechecked right before applying
  - `[medium]` `[patch]` E3 and its claim: a slow upload refused early showed "Upload failed" instead of "Library full" — the phone checks `library.stats` before sending and probes after a socket error
  - `[low]` `[patch]` E4, B4: stalled upload held the `.part` file and queue — 30 s idle timeout on the TV
  - `[low]` `[patch]` E18 and its claim, V1, V2: `library.full` popped a dialog on every phone for every refused upload — only the uploading phone, once per batch; owner action retries only after something was deleted; widget tests added
  - `[low]` `[patch]` E20: cleanup could exceed the 6 s request timeout — 30 s
  - `[low]` `[patch]` E5: sheet closed when select failed — select returns bool
  - `[low]` `[patch]` E6, E7, E8, B5, E24: stale tiles on tab switch, duplicate tiles across pages, empty ids — spinner, dedupe by id, skip empty ids
  - `[low]` `[reject]` B5 (O(n) listing): 500 images at most
  - `[low]` `[patch]` E9: new album id discarded and a same-named album used — `createAlbum` returns the id
  - `[low]` `[patch]` E10: toasts rendered under the sheet — sheet has its own messenger
  - `[low]` `[patch]` E11: bulk delete aborted on `not_found` — continues
  - `[low]` `[patch]` E12: dialog continuations after dispose, leaked controller — mounted checks, controller owned by a widget
  - `[low]` `[patch]` E13, E25: upload names 120 vs rename 80, cut surrogate pairs — both 80 runes
  - `[low]` `[patch]` E14: failed thumbnail stuck — Reload button
  - `[low]` `[patch]` E15: stale bytes after evict — inflight identity checked
  - `[low]` `[patch]` E16: rollback overwrote a newer view — only when rev and view unchanged
  - `[low]` `[patch]` E17, B2: cache copies of failed shared images leaked — released on clear and dispose
  - `[low]` `[patch]` E21: 999-variable SQLite limit — chunked by 500
  - `[low]` `[reject]` E19: cleanup frees nothing when under 90 % but over the cap — 90 % of cap leaves far more room than the 20 MB upload limit
  - `[low]` `[reject]` E22, B10: `album.add` race and silent skip — now returns `skipped`; no album limits needed
  - `[low]` `[reject]` E23, B11: `server.start()` and startup failures — noted in earlier stories
  - `[low]` `[patch]` B3: 422 and 400 had no message — mapped
  - `[low]` `[patch]` B7: 100 MP decode limit too high for the TV — 40 MP
  - `[low]` `[patch]` B8, V5: misplaced doc comments — moved
  - `[low]` `[reject]` B1, B6, B12: sink error path, orphan files, conditional requests — covered in story 3 or not needed
  - `[false]` `[reject]` B9: HTTP routes untested — covered by `test/image_upload_test.dart` and `test/image_hardening_test.dart`
  - `[low]` `[patch]` V3 and E-claims on wiring: production wiring untested — shared `wireLibraryAndScene` used by `main_tv.dart` and the rig
  - `[low]` `[patch]` V4, V6: duplicate upload to a full library, byte-cap cleanup — tests added
  - `[low]` `[reject]` E-claim on `library.full` semantics duplicates E18; reload resets paging (E7) — cosmetic

## Auto Run Result

Status: done

**Summary:** The `library` module now lists (recent, favourites, album, name search, paged), renames, favourites, manages albums, deletes (owner only), reports stats, and cleans up the oldest unused images (owner only, never the current image, favourites or album members). Uploads over the 500 images / 1.5 GB cap get `507` and nothing is ever deleted automatically. The phone has a `LibrarySheet` with tabs, search, thumbnails, long-press menu, multi-select and the library-full flow.

**Files:** `lib/tv/library/{library_module,image_store,image_routes,wiring}.dart`, `lib/tv/db/hub_database.dart` (schema 4), `lib/tv/scene/scene_module.dart`, `lib/phone/library/{library_sheet,thumb_cache}.dart`, `lib/phone/{phone_controller,images/uploader,screens/connected_screen}.dart`, tests.

**Review:** 47 findings; patch rows applied in 25 groups (2 medium, 23 low); 0 deferred; the rest rejected with reasons above.

**Follow-up review recommended:** true. Two medium patches changed the cleanup and upload-limit paths; verified only with loopback tests and a fake rig, never with a real full TV.

**Verification:** `flutter analyze` clean; 171 app tests and 38 package tests pass; TV release APK (21.2 MB) and phone debug APK build.

**Residual risks:** the socket-error probe in the uploader has no dedicated test; the cap is a constructor value until story 7 exposes it; no manual run with a small cap on the real TV.
