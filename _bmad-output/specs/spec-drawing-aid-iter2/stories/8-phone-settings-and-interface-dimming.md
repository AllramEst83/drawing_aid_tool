---
title: 'Phone Settings and interface dimming'
type: 'feature'
created: '2026-11-23'
status: 'done'
route: 'dispatch'
baseline_commit: '04bb30b'
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** A bright phone screen beside the paper pulls the eye off true values, and Settings has no home for it.

**Approach:** Settings › Feel gets Interface dimming 0–60 % (`PhoneSettings.interfaceDimming`, stored). `DimLayer` darkens the chrome (top bar, state banner, strip, quick row, Recent, toolbar, docked sheet) and never the preview. Settings leads with the connected-TV card. The font licences join the licence page.

## Boundaries & Constraints

**Always:** The picture preview is never dimmed. Dimming is phone-local, no protocol.

**Never:** Add a Light theme or Appearance row.

</frozen-after-approval>

## Tasks & Acceptance

- [x] `phone_settings.dart` (clamped, JSON), `phone_theme.dart` `DimLayer`, `main_screen.dart`, `phone_settings_sheet.dart`
- [x] `font_licenses.dart` registered in both entry points; OFL texts declared as assets
- [x] `test/interface_dimming_test.dart`

## Implementation Notes

- The settings sheet itself, dialogs and the Library are not dimmed (they are separate routes); the preview and the controls on the main screen are the case that matters when drawing.
- Settings stays a single sheet with section headings rather than the board's three card groups; Saved TVs, Tips and About keep their current dialogs. Closes the deferred font-licence item from story 1.
