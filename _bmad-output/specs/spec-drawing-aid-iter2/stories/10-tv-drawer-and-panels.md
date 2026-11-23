---
title: 'TV drawer and panels'
type: 'feature'
created: '2026-11-23'
status: 'done'
route: 'dispatch'
baseline_commit: 'c1894e0'
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** TV drawer items are 22 px, panel captions 15 px, buttons small, confirms bare Cancel/Delete with no red-fill rule.

**Approach:** Per boards T2/T3: 72 px drawer items with 32 px icons, 26 px labels, 6 px accent bar on the open item, coral Exit; 62 % scrim; Images panel up to 1100 px with 20 px captions; 64 px buttons; confirms on the L2 surface with focus on Cancel, filled red only on the confirm; worded cancels "Stay" (Exit) and "Keep them" (delete images).

## Boundaries & Constraints

**Always:** Focus starts on Cancel. Text 20 px or more, enforced by a static audit.

**Never:** Change settings semantics or the update flow.

</frozen-after-approval>

## Tasks & Acceptance

- [x] `tv_widgets.dart` (`TvButton.danger`, `showTvConfirm(cancelLabel)`), `tv_drawer.dart`, `images_panel.dart`, `pair_dialog.dart`, `remote_shortcuts_panel.dart`, `settings_panel.dart`
- [x] `test/tv_darkroom_audit_test.dart`: no TV text under 20 px, no navy/lilac/red-accent leftovers, confirm pattern

## Implementation Notes

- Other confirms keep "Cancel" (existing tests depend on it); Exit uses "Stay", image delete uses "Keep them". The Images panel clamps to the screen so small test viewports don't overflow.
- Not rebuilt (boards draw them, the code differs): the settings Danger-zone group, Remote-shortcut keycap chips, the eight update cards and the pair-state cards keep their current layouts, now in Darkroom colours and sizes.
- The pair dialog scales down on short viewports instead of overflowing.
