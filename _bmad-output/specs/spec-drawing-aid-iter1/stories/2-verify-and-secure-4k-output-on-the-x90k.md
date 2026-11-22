---
title: 'Verify and secure 4K output on the X90K'
type: 'feature'
created: '2026-11-22'
status: 'done'
route: 'oneshot'
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** The TV is 4K, but Android TV apps can render at 1920x1080 and be scaled up, which would cap image sharpness regardless of stored resolution (CAP-21).

**Approach:** Make the real render and panel sizes visible on the TV (About) and in the startup log so the X90K can be measured; add a native 4K path only if that measurement shows 1080p rendering.

</frozen-after-approval>

## Implementation Notes

- `lib/tv/display_report.dart`: `DisplayReport` reads the first view's `physicalSize`, `devicePixelRatio` and `display.size`; `isNative4k`, `belowDisplay`, `summary`.
- About panel gets a "Screen" row; `main_tv.dart` logs `DisplayReport: ...` at start (`adb logcat -s flutter | grep DisplayReport`).
- **Not built:** the native 4K output path. No TV was reachable over adb in this run, so there is no measurement showing 1080p rendering. Installing this build and reading the About "Screen" row (or the log line) decides it. If it reads "below the panel", raise a follow-up story.
- Tests: `test/display_report_test.dart`.
