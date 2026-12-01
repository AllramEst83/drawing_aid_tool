---
title: 'Rename the project to drawing_aid_tool'
type: 'chore'
created: '2026-11-22'
status: 'done'
route: 'oneshot'
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** The Dart package is `drawing_poc` and the Android id `com.codedbykay.drawing_poc`; the user wants `drawing_aid_tool` / `com.codedbykay.drawing_aid_tool` (SPEC-drawing-aid-iter1 constraint Rename).

**Approach:** Rename the package, imports, Kotlin package, namespace, application id and method channels; keep the visible title "Drawing Aid" and the release keystore; bump the protocol version.

</frozen-after-approval>

## Implementation Notes

- pubspec `name`, all `package:drawing_poc/` imports (lib, test, tool, packages), Kotlin package dir and `MainActivity.kt` (package, channels `drawing_aid_tool/{multicast,share,installer}`, multicast lock tag), `build.gradle.kts` namespace + applicationId, docs, `.iml`.
- `kProtocolVersion` 1 → 2; the "newer version" test now uses `kProtocolVersion + 1`.
- Kept the keystore alias `drawing_poc` (keystore unchanged, per spec).
- Verified: `flutter analyze` clean, 687 tests pass, `flutter build apk --debug` (TV entry) builds.
