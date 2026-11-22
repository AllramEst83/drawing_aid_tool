---
title: 'Project skeleton and shared scene package'
type: 'feature'
created: '2026-11-20'
status: 'done'
baseline_revision: 'NO_VCS'
review_loop_iteration: 0
followup_review_recommended: false
context:
  - '{project-root}/_bmad-output/specs/spec-drawing-aid/SPEC.md'
  - '{project-root}/SPEC-phone-tv-connection.md'
warnings: []
deferred: []
---

<intent-contract>

## Intent

**Problem:** There is no code yet. Every later story needs a buildable Flutter project with separate phone and TV entry points, the right Android identity and signing, and one shared scene/view model so the phone preview and the TV render identically.

**Approach:** Create the Flutter project (`com.codedbykay.drawing_poc`, Android only), two placeholder entry points, and a local path package `packages/drawing_scene` holding the serializable scene model, view math and an empty overlay-renderer registry, all unit-tested without a device.

## Boundaries & Constraints

**Always:** Scene JSON follows connection spec §8 (image-space and screen-space, `scale` 1.0 = fit, `cx,cy` = image point at screen centre, `rot` in degrees then flips); `fromJson` ignores unknown keys and tolerates missing optional ones; model classes are immutable with value equality; the TV APK builds with `--target-platform android-arm`; release signing reads `android/key.properties` and falls back to debug signing when absent; minSdk 26.

**Never:** No networking, pairing, database, image decoding or real overlay geometry (stories 2, 3, 4, 11); no Family Hub package name, mDNS service or member code; no secrets or keystore committed (`.gitignore` covers `key.properties`, `*.jks`).

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Round trip | Scene with view, crop, overlays, filters | `Scene.fromJson(scene.toJson()) == scene` | None |
| Unknown keys | JSON with extra fields | Parsed; extras ignored | None |
| Missing optional | JSON with only `imageId` and `rev` | Defaults: view fit, full crop, no overlays, filters off | None |
| Bad types | `scale` is a string | `FormatException` naming the field | Caller treats as invalid frame |
| Fit view | scale 1, cx/cy 0.5, rot 0, 4:3 image on 16:9 screen | Image centred, fully visible, letterboxed | None |
| Rot + flip | rot 90, flipH | `imageToScreen` and `screenToImage` are exact inverses | None |

</intent-contract>

## Code Map

- `C:\Users\kaywi\dev\tv_app_exploration\android\app\build.gradle.kts` -- copy signing, `key.properties` fallback and 32-bit-only `jniLibs` excludes; change namespace/applicationId
- `C:\Users\kaywi\dev\tv_app_exploration\android\app\src\main\AndroidManifest.xml` -- copy unified phone+TV manifest (leanback, INTERNET, multicast, install-packages, camera); scheme becomes `drawaid`, label "Drawing Aid"
- `C:\Users\kaywi\dev\tv_app_exploration\android\key.properties.example` -- copy as is
- `C:\Users\kaywi\dev\tv_app_exploration\pubspec.yaml` -- dependency versions to reuse later (not all needed now)
- `C:\Users\kaywi\dev\tv_app_exploration\lib\main_tv.dart`, `main_phone.dart` -- entry-point shape only; their app code is not copied
- `SPEC-phone-tv-connection.md` §8, §6.5 -- scene object and render rules; `image-tools.md` -- filter/overlay names

## Tasks & Acceptance

**Execution:**
- project root -- `flutter create . --org com.codedbykay --project-name drawing_poc --platforms android`; set `version: 0.1.0+1`, sdk constraint as Family Hub, add `packages/drawing_scene` path dependency -- project base
- `android/app/build.gradle.kts`, `AndroidManifest.xml`, `key.properties.example`, `.gitignore` -- adapt from Family Hub per Code Map -- identity, signing, TV support
- `lib/main_phone.dart`, `lib/main_tv.dart` -- minimal `MaterialApp`s showing a `SceneCanvas` with an empty default `Scene`; TV one uses a dark theme; `lib/main.dart` forwards to `main_phone.dart` -- two entry points
- `packages/drawing_scene/lib/src/scene.dart` -- `Scene`, `ViewState`, `Crop`, `OverlaySpec`, `Filters`, `TimerState`, `Background` with `toJson/fromJson`, `copyWith`, equality -- shared model
- `packages/drawing_scene/lib/src/view_math.dart` -- `viewMatrix(view, imageSize, screenSize)`, `imageToScreen`, `screenToImage`, snap helpers (scale to 1.0, rotation to 90° within 3°) -- shared geometry
- `packages/drawing_scene/lib/src/scene_canvas.dart` -- `SceneCanvas` widget: a `ValueListenable<ViewState>` drives only a `Transform` layer; overlays painted by a `CustomPainter` in a `RepaintBoundary` using an `OverlayRendererRegistry` (kind to painter, empty now) -- render rules §6.5
- `packages/drawing_scene/test/` and `test/` -- unit tests for the I/O matrix (golden values at three view transforms), a widget test that a view change rebuilds only the transform layer, and smoke tests for both entry points -- coverage

**Acceptance Criteria:**
- Given the repo, when `flutter build apk --release --target-platform android-arm -t lib/main_tv.dart` runs, then it succeeds and the manifest shows `com.codedbykay.drawing_poc` with the leanback launcher.
- Given the repo, when `flutter build apk --debug -t lib/main_phone.dart` runs, then it succeeds.
- Given a scene, when it is serialized and parsed, then it equals the original, and view math inverses agree within 1e-9.
- Given `android/key.properties` is absent, when a release build runs, then it signs with the debug key without error.

## Design Notes

`drawing_scene` depends on Flutter (painters, `Matrix4`) but not on any app code, so both entry points import it. The Family Hub test rig (`test/support/fake_phone_harness.dart`) needs `HubServer`, so it is copied in story 2, not here. Later stories add scene fields additively (`paper`, `compare` is dropped); never rename existing keys without a protocol version bump.

## Verification

**Commands:**
- `flutter analyze` -- expected: no issues
- `flutter test` and `cd packages/drawing_scene && flutter test` -- expected: all pass
- `flutter build apk --release --target-platform android-arm -t lib/main_tv.dart` -- expected: APK built

**Manual checks (if no CLI):**
- Open the APK's merged manifest: applicationId, minSdk 26, leanback launcher present.

## Spec Change Log

(empty: no bad_spec loopback)

## Review Triage Log

### 2026-11-20 — Review pass
- verdicts: 36 findings — high 0, medium 2, low 27, false 7, maybe-false 0
- findings:
  - `[low]` `[reject]` Blind: SceneCanvas ignores crop and filters — stories 10 and 13 own them; nothing in this story claims them
  - `[low]` `[patch]` Blind: default registry created per build forces overlay repaint — fixed with one shared static empty registry
  - `[low]` `[patch]` Blind: "immutable" doc while collections are mutable — doc reworded, constructors unchanged
  - `[low]` `[patch]` Blind: documented ranges unenforced — only `view.scale <= 0` patched (NaN in `screenToImage`); posterize/blur/crop ranges rejected, belong to stories 10 and 13
  - `[medium]` `[patch]` Blind: fragile `parseColor` — `#FFF` became near-transparent; now strict 6-hex else opaque black, tested
  - `[false]` `[reject]` Blind: Android resources missing — `tv_banner.xml`, `file_paths.xml`, `styles.xml`, launcher icons exist; both APK builds succeed
  - `[low]` `[reject]` Blind: manifest over-broad — spec Code Map directs copying the unified manifest; later stories use the camera, installer and cleartext LAN HTTP
  - `[low]` `[patch]` Blind: silent debug-signing fallback — `logger.warn` added, fallback kept, misleading Kotlin comment fixed
  - `[low]` `[reject]` Blind: duplicated `_SceneHome` and hard-coded sizes — placeholders, replaced in story 4
  - `[low]` `[reject]` Blind: test gaps — the colour gap was patched via the verification-gap row; rest are cosmetic paths
  - `[low]` `[reject]` Blind: awkward `fromJson` internals, public `deepEquals` — cosmetic, no named harm
  - `[low]` `[reject]` Edge: zero-size image or screen — image size comes from a decoded image in story 4; zero screen gives scale 0, not NaN
  - `[low]` `[patch]` Edge: bad ranges and scale 0 — grouped with the scale patch above
  - `[false]` `[reject]` Edge: `-0.0` hashes differently — checked, `(0.0).hashCode == (-0.0).hashCode` is true
  - `[medium]` `[patch]` Edge: `parseColor` shorthand and 8-digit input — grouped with the colour patch above
  - `[low]` `[reject]` Edge: overlay renderer exception aborts the frame — the registry is empty, speculative until story 11
  - `[low]` `[patch]` Edge: new registry per build — grouped with the registry patch above
  - `[low]` `[reject]` Edge: unbounded constraints give NaN — both apps are full screen, fails loudly otherwise
  - `[false]` `[reject]` Edge: non-string JSON keys collapse — `jsonDecode` only yields string keys
  - `[low]` `[reject]` Edge: duplicate or empty overlay ids — not demonstrated, story 11 validates
  - `[low]` `[reject]` Edge: incomplete `key.properties` gives an obscure Gradle error — developer-only, example file documents keys
  - `[low]` `[reject]` Edge: `target-platform` exact match — copied Family Hub behaviour, only `android-arm` is used
  - `[false]` `[reject]` Edge: manifest resources missing — same refutation as Blind, resources exist and builds pass
  - `[low]` `[patch]` Edge: mutable collections — grouped with the doc patch above
  - `[low]` `[reject]` Edge: NaN in `deepEquals` — `fromJson` rejects non-finite numbers, only Dart-built params could carry NaN
  - `[low]` `[patch]` Edge: claim "immutable" — grouped with the doc patch above
  - `[false]` `[reject]` Edge: claim resources missing — same refutation as above
  - `[low]` `[patch]` Verification gap: no test for background colour — tests added for `#112233`, `#FFF`, `zzz`, 8-digit
  - `[low]` `[patch]` Verification gap: matrix wiring unverified — exact `Transform` matrix and renderer-context assertions added
  - `[low]` `[reject]` Verification gap: posterize/blur range docs untested — ranges are not enforced yet
  - `[low]` `[reject]` Verification gap: entry-point image sizes unpinned — placeholders
  - `[low]` `[reject]` Verification gap: bad-type paths for Filters, Timer, Crop — the I/O matrix bad-type row is covered
  - `[false]` `[reject]` Verification gap: no check on Gradle and manifest — builds ran and `aapt2 dump badging` confirmed package, minSdk 26, leanback and armeabi-v7a only
  - `[low]` `[reject]` Intent: scope beyond the intent (manifest, extra models) — the spec Code Map and tasks direct them
  - `[false]` `[reject]` Intent: tests do not touch the Android surface — the AC builds were run and inspected
  - `[low]` `[reject]` Intent: phone-versus-TV equivalence untested — both use the same `SceneCanvas`, only the placeholder size differs

## Auto Run Result

Status: done

**Summary:** Flutter project `com.codedbykay.drawing_poc` (Android only, minSdk 26) with `main_phone.dart` and `main_tv.dart` placeholders. Local package `packages/drawing_scene` holds the scene model, view math and `SceneCanvas` with an empty overlay-renderer registry. Release signing reads `android/key.properties`, falls back to the debug key with a warning.

**Files:** `pubspec.yaml`; `android/app/build.gradle.kts`, `AndroidManifest.xml`, `res/*`, `key.properties.example`; `lib/main*.dart`; `test/entry_points_test.dart`; `packages/drawing_scene/lib/src/{scene,view_math,scene_canvas}.dart` and their tests.

**Review:** 36 findings, 8 patch rows in 6 groups applied (1 medium, 5 low), 0 deferred, 27 low and 7 false rejected with reasons above.

**Follow-up review recommended:** false (one medium patched, no high).

**Verification:** `flutter analyze` clean; `flutter test` 2 passed; package tests 20 passed; TV release APK built (11.7 MB, `armeabi-v7a` only, leanback launcher); phone debug APK built.

**Residual risks:** not run on a device; the Family Hub test rig moves to story 2 (needs `HubServer`); Filters has no saturation or split yet (added in story 13); no keystore yet, so release builds are debug-signed until the user creates one.
