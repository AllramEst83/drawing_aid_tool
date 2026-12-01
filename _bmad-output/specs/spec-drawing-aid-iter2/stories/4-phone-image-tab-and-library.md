---
title: 'Phone Image tab and Library'
type: 'feature'
created: '2026-11-23'
status: 'done'
route: 'dispatch'
baseline_commit: 'e3d6403'
context:
  - '{project-root}/_bmad-output/specs/spec-drawing-aid-iter2/SPEC.md'
  - '{project-root}/_bmad-output/specs/spec-drawing-aid-iter2/phone-screens.md'
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** The Image tab, upload list and Library use default Material layout; the picture on the TV is not marked in the Library, albums are a plain list, and the item menu has an unmarked Delete.

**Approach:** Per board P3: three equal actions on the Image tab, thin upload bars with the failure reason in coral, the picture on the TV ringed and labelled, amber favourite star, accent selection ticks, 56 dp item menu with Delete last behind a rule in coral text, and a two-column Albums grid ending in a dashed New album tile.

## Boundaries & Constraints

**Always:** Keep widget keys and behaviour. Row-level delete is never filled red.

**Never:** Change library protocol or storage logic.

</frozen-after-approval>

## Tasks & Acceptance

- [x] `image_panel.dart` -- equal action row, thinner upload bars, coral failure text
- [x] `library_sheet.dart` -- On TV ring and label, tokens for star and ticks, item menu, album grid, dashed tile
- [x] `test/image_library_style_test.dart`

## Implementation Notes

- Album covers use an icon tile because the library has no cover-image field; a real cover needs protocol work and is left for later.
- The "On the TV now" card from the board is not built: it needs the image name, which the phone only gets from a library lookup.
