---
title: 'Phone Frame, crop, scenes and storage'
type: 'feature'
created: '2026-11-23'
status: 'done'
route: 'dispatch'
baseline_commit: '6aba262'
context:
  - '{project-root}/_bmad-output/specs/spec-drawing-aid-iter2/SPEC.md'
  - '{project-root}/_bmad-output/specs/spec-drawing-aid-iter2/phone-screens.md'
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** Frame is a flat wrap of buttons, Manage storage has a plain text summary and a coral delete, and its confirm uses a bare Cancel/Delete.

**Approach:** Per board P4: Frame grouped into Fit, Turn, Zoom (figure in Space Grotesk), Crop and Background; Manage storage with a summary card (used figure, bar that goes accent, amber at 80 %, coral at 95 % with a note), a footer note, and a confirm that offers "Keep them" and a filled-red button naming the count; crop on pure black.

## Boundaries & Constraints

**Always:** Keep keys and behaviour. Filled red appears only on the Manage footer and the final confirm.

**Never:** Change storage or scene protocol.

</frozen-after-approval>

## Tasks & Acceptance

- [x] `frame_panel.dart`, `manage_sheet.dart`, `scenes_sheet.dart`, `crop_editor.dart`
- [x] `test/frame_storage_style_test.dart`

## Implementation Notes

- Found and fixed a real overflow: the Manage sort segments and Select all did not fit on a 412 dp phone (now a Wrap).
- Save-scene dialog switches ("Include the guides / values") are not built: scenes always save the whole view, so partial saves would need scene-model work.
- Frame keeps today's controls (Fit, Fill, Rotate, Mirror H/V, Crop, Reset crop, background) under the board's group headings.
