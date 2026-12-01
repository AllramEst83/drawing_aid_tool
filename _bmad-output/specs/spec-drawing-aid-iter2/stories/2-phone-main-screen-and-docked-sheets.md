---
title: 'Phone main screen and docked sheets'
type: 'feature'
created: '2026-11-23'
status: 'done'
route: 'dispatch'
review_loop_iteration: 0
baseline_commit: '2597880'
context:
  - '{project-root}/_bmad-output/specs/spec-drawing-aid-iter2/SPEC.md'
  - '{project-root}/_bmad-output/specs/spec-drawing-aid-iter2/phone-screens.md'
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** Chips float over the preview, Undo/Redo crowd the top bar, portrait leaves empty space, and tool panels are modal sheets that hide the picture.

**Approach:** Top bar keeps status, Lock, Settings. Under the picture: active-tool strip, quick row (Undo, Redo, Mirror, Fit; Done while a layer is selected), Recent filmstrip. Tool tabs open non-modal docked sheets at 30/50/92 %.

## Boundaries & Constraints

**Always:** Keep widget keys used by tests. Preview keeps taking gestures with a sheet open. Left-handed layout mirrors top bar and quick row. Recent uses the existing `library.list`; no protocol change. Offline asks the TV nothing.

**Never:** Draw a control over the preview except the coach mark. Add a scrim. Change tool panel contents.

</frozen-after-approval>

## Code Map

- `lib/phone/screens/main_screen.dart` -- layout, `_openTab`/`_snap` state, quick row, toolbar selection.
- `lib/phone/screens/docked_sheet.dart` -- new `DockedSheet` and `SheetSnap`.
- `lib/phone/screens/recent_strip.dart` -- new `RecentStrip`.
- `lib/phone/tools/active_tool_chips.dart` -- chips become a scrolling strip.

## Tasks & Acceptance

**Execution:**
- [x] `docked_sheet.dart` -- snap 30/50/92, drag to resize, below peek closes, reduce-motion aware
- [x] `recent_strip.dart` -- last six, tap shows, Library link, empty state, reloads on `libraryRevision`
- [x] `main_screen.dart` -- re-layout, Back closes sheet, open tab selected, tab tap toggles
- [x] `active_tool_chips.dart` -- strip below the picture
- [x] tests -- `test/main_layout_test.dart`; adjusted `phone_main_screen_test`, `picker_test`

**Acceptance Criteria:**
- Given a tool sheet at half height, when the preview is pinched, then it still responds (no scrim, sheet sits below it).
- Given a Recent tile, when tapped, then `image.select` is sent without opening the Library.
- `flutter analyze` and `flutter test` pass.

## Implementation Notes

- Implemented directly, reviewed inline. The preview is top-aligned (not centred) so it stays above a half-height sheet. Recent shows only when the content area is at least 520 dp tall, to avoid overflow on short viewports.
- Undo/Redo use 48 dp buttons so the quick row fits 412 dp wide.
- Tests: preview-touch offset in the coach mark test moved below the taller mark; picker test ignores `library.list` from Recent.
- Panel-level restyle (Reset header, etc.) is left to the per-tool stories. `_OfflineBanner` is replaced in story 3.

## Review Triage Log

| Finding | Verdict | Evidence |
|---|---|---|
| DockedSheet decoration hid ListTile ink | high, patched | Wrapped content in a Material. |
| Recent request fires while offline | false | `_load` returns when not online. |
| Sheet taller than available area | false | Height clamped to the layout box. |
