---
title: 'Darkroom foundation on phone and TV'
type: 'feature'
created: '2026-11-23'
status: 'done'
route: 'dispatch'
review_loop_iteration: 0
baseline_commit: 'a35647dcc61ff4d55f967305602fa551b9bdcfe1'
context:
  - '{project-root}/_bmad-output/specs/spec-drawing-aid-iter2/SPEC.md'
  - '{project-root}/_bmad-output/specs/spec-drawing-aid-iter2/darkroom-tokens.md'
---

<frozen-after-approval reason="human-owned intent — do not modify unless human renegotiates">

## Intent

**Problem:** The phone uses a blue-seeded light/dark Material theme and the TV a navy and lilac palette, with 14–15 px TV text and no bundled fonts. Every later screen story needs one set of Darkroom tokens to build on.

**Approach:** Bundle Inter and Space Grotesk, add one dark phone theme and the new TV palette and scales under the existing names, restyle the two shared widgets, and make the phone dark only. Screens are restyled in later stories; this one only swaps values and removes the Appearance setting.

## Boundaries & Constraints

**Always:** Keep the names `Gap`, `kTapTarget`, `TvColors`, `PhoneTheme`, `LabeledIconButton`, `TvFocusable`. Every interface grey has R = G = B. Fonts are bundled assets (OFL). TV focus is a 4 px accent ring plus 14 % fill, no scale. Existing tests keep passing, adjusted only for the removed light theme and Appearance.

**Never:** Change layout or behaviour of any screen beyond what token values force. Add network font loading. Keep a Light or System theme. Change protocol or scene code.

## I/O & Edge-Case Matrix

| Scenario | Input / State | Expected Output / Behavior | Error Handling |
|----------|--------------|---------------------------|----------------|
| Stored theme | Old settings JSON contains `theme: "light"` | Loads fine; value ignored; app is dark | Unknown keys never throw |
| Gap growth | `Gap.m/l/xl` become 16/24/32 | No RenderFlex overflow in widget tests | Fix the layout, not the token |

</frozen-after-approval>

## Code Map

- `lib/phone/theme/phone_theme.dart` -- `Gap`, `kTapTarget`, `PhoneTheme.light/dark`, `LabeledIconButton`; becomes the Darkroom phone theme (`PhoneTheme.dark()` only) plus `Radii`, `Motion`, `DarkroomColors` extension.
- `lib/tv/tv_theme.dart` -- `TvColors`, `buildTvTheme`, `TvFocusable`; new palette, `TvGap`, TV text styles, 4 px ring.
- `lib/main_phone.dart` (l.164–177) -- two `MaterialApp`s with `theme/darkTheme/themeMode`; use `PhoneTheme.dark()` only.
- `lib/main_tv.dart` (l.170) -- `buildTvTheme()` call.
- `lib/phone/settings/phone_settings.dart` (l.138–229) -- `themeMode` field and `'theme'` JSON key to remove.
- `lib/phone/screens/phone_settings_sheet.dart` (l.216–233) -- Appearance `SegmentedButton<ThemeMode>` to remove.
- TV `TvColors` users: `mist`(17) `border`(11) `amber`(10) `surface`(9) `surfaceHi`(7) `focusFill`(7) `sky`(6) `primary`(5) `focusRing`(5) in `lib/tv/**`. Map: mist→textMid, border→hairline, amber→warn, surfaceHi→row, primary→accent, sky→rest in timer_overlay.dart, accent elsewhere (focus/info).
- Tests using `PhoneTheme.light()`: framing_extra, framing, phone_history, phone_main_screen, timer_panel; `themeMode` asserts in `test/phone_main_screen_test.dart`.
- Do not touch: screen layouts, `packages/drawing_scene`, guide and filter colours in `scene_preview.dart`.

## Tasks & Acceptance

**Execution:**
- [x] `pubspec.yaml`, `assets/fonts/` -- declare Inter and Space Grotesk (variable TTFs already added with OFL texts) -- bundled fonts
- [x] `lib/phone/theme/phone_theme.dart` -- Darkroom `ColorScheme`, `DarkroomColors`, text theme (variable `wght` via `FontVariation`), `Radii`, `Motion`, new `Gap`; restyle `LabeledIconButton` (selected = accent, disabled ink-500) -- phone tokens
- [x] `lib/tv/tv_theme.dart` -- new `TvColors` values and names, `TvGap`, TV text styles with 20 px floor, 4 px ring + 14 % fill in `TvFocusable`, dark `buildTvTheme` with fonts -- TV tokens
- [x] `lib/tv/**` -- migrate removed `TvColors` names to new ones -- compile
- [x] `lib/main_phone.dart`, `phone_settings.dart`, `phone_settings_sheet.dart` -- dark only; drop `themeMode` and Appearance; ignore stored key -- dark only
- [x] `test/**` -- switch to `PhoneTheme.dark()`; update `themeMode` asserts; add token tests (grey ramp R=G=B, `Gap` values, contrast floors for text on ink-100, fonts declared) -- coverage

**Acceptance Criteria:**
- Given the phone app starts on a device set to light mode, when it opens, then it is dark with Inter and Space Grotesk.
- Given the TV app, when any `TvFocusable` is focused, then it shows a 4 px accent ring and 14 % fill with no scale.
- Given the token files, when the ink ramp is read, then every grey has equal R, G, B and text-high/mid/low on ink-100 meet 4.5:1.
- Given old stored settings with `theme: "light"`, when loaded, then no error and no Appearance row is shown.
- `flutter analyze` and `flutter test` pass.

## Implementation Notes

- Implemented directly (no subagent). `Ink` clashed with Material's `Ink` widget, so the grey ramp is `Neutral`. Shared type helper and font names live in `lib/darkroom_type.dart` so the TV theme does not import the phone theme.
- TV: `mist/border/amber/surfaceHi/primary/sky` migrated to `textMid/hairline/warn/row/accent/rest`. Navy overlay literals (`0xE6181D33`, `0xFF0F1426`, `0xFF0E1120`) replaced with `TvColors.veil/canvas/black`. Other literals are left to stories 3-10.
- Phone: `themeMode` removed from settings and the Appearance row; stored `theme` key ignored. Section renamed Layout.
- Tests: `PhoneTheme.light()` → `dark()`; entry-point test expects dark; `library_screen_test` scrolls the upload button into view because taller Gap grows the sheet in the 800x600 test viewport; new `test/darkroom_tokens_test.dart`.
- Fonts: Inter and Space Grotesk variable TTFs plus OFL texts in `assets/fonts/`. Weight set through `FontVariation('wght')`; confirm rendering on device.

## Spec Change Log

## Review Triage Log

| Finding | Verdict | Evidence |
|---|---|---|
| tv_theme imports phone_theme for the type helper | low, patched | Wrong dependency direction; moved to `lib/darkroom_type.dart`. |
| Variable font weight may not apply without `FontVariation` | false | Every style is built through `darkroomStyle`, which sets both. Device check still advised. |
| Inter opsz axis left at default | false | Default optical size is correct for UI text. |
| OFL licence texts not registered in the app licence page | maybe-false, deferred | Open source licences screen is built in story 8; register them there. |
| `FontWeight.values[(w~/100)-1]` out of range | false | Only called with fixed 400-700 literals. |

## Design Notes

Variable fonts: build every `TextStyle` through one helper that sets both `fontWeight` and `FontVariation('wght', w)`, so weight works on Android without static font files.

## Verification

**Commands:**
- `flutter analyze` -- expected: no issues
- `flutter test` -- expected: all pass
