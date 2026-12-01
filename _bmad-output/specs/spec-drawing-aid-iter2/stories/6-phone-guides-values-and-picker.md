---
title: 'Phone Guides, Values and picker'
type: 'feature'
created: '2026-11-23'
status: 'done'
route: 'dispatch'
baseline_commit: '171012f'
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** Guides add tiles are a long list, colour swatches are weakly marked, and Hold to compare sits at the end of a long Values panel.

**Approach:** Per boards P5/P6: guides in a 2-column tile grid with a "N of 12" counter, swatches with a 4 px accent ring plus a check, and Hold to compare pinned at the foot of the Values sheet (new `ToolPanel.footer`).

## Boundaries & Constraints

**Always:** Keep keys and behaviour; limits follow the code (12 guides). Each tile keeps its one-line explanation.

**Never:** Add the board's "Guides hidden by Notan" banner or palette limit of 8: the code does neither.

</frozen-after-approval>

## Tasks & Acceptance

- [x] `tool_panel_registry.dart` footer; `main_screen.dart` renders it; `values_panel.dart` `CompareButton` + `pinCompare`
- [x] `guides_panel.dart` grid and counter; `guide_editors.dart` swatches
- [x] `test/guides_values_style_test.dart`

## Implementation Notes

- Picker and the other guide editors already follow the theme; their layouts are unchanged.
- Notan does not hide guides in the code, so the board's banner and note are omitted.
