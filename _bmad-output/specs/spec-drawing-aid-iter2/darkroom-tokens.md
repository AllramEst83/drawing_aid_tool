# Darkroom tokens (CAP-23, CAP-30)

Visual reference: `docs/design/S0-Overview`, `S1-Colour-State`, `S1b-Type-Space-Icons`, `S9-Flutter-Tokens` (`.dc.html`). Values below are the contract. Class names other than `Gap`, `kTapTarget` and `TvColors` are proposals.

## Principles

1. The picture owns the colour. Every interface grey has R = G = B.
2. Keep the reference clear. Chips, undo and readouts sit beside the picture, never on it. Guides are the only marks on the image.
3. One accent, one meaning: focus or selection. A solid accent fill means the one primary action or an ON state.
4. Dim by design: dark on both devices, plus phone interface dimming.
5. Built for the room: phone targets ≥ 48 dp, TV text ≥ 20 px, and the TV works fully from the D-pad.

## Colour

| Token | Hex | Use |
| --- | --- | --- |
| ink-000 | #000000 | Overlay base, picture surround, crop/lock/calibration |
| ink-050 | #0A0A0A | TV canvas, toolbar |
| ink-100 | #121212 | Phone shell (L0) |
| ink-150 | #1A1A1A | Sheets, cards, TV panel (L1) |
| ink-200 | #232323 | Chips, fields, rows, dialogs (L2) |
| ink-250 | #2B2B2B | Hairline, tonal fill |
| ink-300 | #363636 | Border, track, pressed (L3) |
| ink-400 | #4A4A4A | Strong border, handle |
| ink-500 | #5C5C5C | Disabled only, never real text |
| ink-600 | #8F8F8F | Text low: captions (5.8:1) |
| ink-700 | #C8C8C8 | Text mid: body (11.2:1) |
| ink-900 | #F2F2F2 | Text high (16.7:1) |
| focus | #8FB4CC | Selected tab, chip, segment, switch, slider, focus ring (8.5:1) |
| on-focus | #0C1A22 | Label on a filled accent |
| focus-fill | 16 % accent (phone), 14 % (TV) | Selection fill, with a 1 px accent edge |
| focus-ring | 40 % accent on phone, solid on TV, 4 px | Focus |
| ok | #6FB58E | Connected, success |
| warn | #D6A94E | Paused, reconnecting, update ready, storage nearly full |
| danger | #E58C80 | Errors, offline, row-level delete (text and line only) |
| danger-fill | #B64A3E | Final confirm button only, white text (5.2:1) |
| rest | #A9A3D4 | Eye rest and breaks only (lavender, never mistaken for focus) |
| veil-80 / veil-60 | rgba(0,0,0,.80 / .60) | Picture overlays: status, timer, labels / tips, idle dim |
| scrim-62 | rgba(0,0,0,.62) | Behind dialogs and the TV drawer |

- State colour always travels with an icon and words.
- Guide swatches are the user's: White, Black, Yellow, Cyan, Magenta, Red, Lime, Auto (black or white per line from the pixels beneath). Opacity 10–100 %, width 1–6 px. The selected swatch gets the 4 px ring plus a check.
- Storage bars: accent (phone) or neutral (TV) up to 80 % / 90 %, amber above, coral at ≥ 95 % or full.

## Type

Phone in sp, scaling with system font size up to 200 %. Numbers use `FontFeature.tabularFigures()`.

| Role | Size / line | Face · weight |
| --- | --- | --- |
| display | 32 / 38 | Space Grotesk 700 |
| title | 22 / 28 | Space Grotesk 600 |
| heading | 17 / 24 | Inter 600 |
| body | 15 / 22 | Inter 400 |
| button | 15 / 20 | Inter 600 |
| label | 14 / 20 | Inter 500 |
| caption | 12 / 16 | Inter 400, text low |
| overline | 11 / 16, caps, +0.16em | Inter 600 |
| numeric | 40 / 44, tabular | Space Grotesk 600–700 |
| timer | 64 / 68, tabular | Space Grotesk 700 |
| data | 14, tabular | Space Grotesk 500 |

TV in px at 1080p logical. 20 is the floor.

| Role | Size / line | Face · weight | Used for |
| --- | --- | --- | --- |
| pin | 96 | Space Grotesk 700 | PIN, rest and session figures |
| banner | 56 / 64 | Space Grotesk 700 | Welcome, Rest, Session |
| timer | 56, tabular | Space Grotesk 600 | Corner timer |
| title | 32 / 40 | Space Grotesk 700 | Panel titles |
| dialog | 28 / 38 | Inter 500 | Dialog titles |
| item | 26 / 32 | Inter 500 | Drawer, buttons |
| body | 22 / 30 | Inter 400 | Rows, paragraphs; values in Space Grotesk 22 |
| caption | 20 / 26 | Inter 500 | Chips, captions, group headers |

## Space, shape, surfaces, motion

- `Gap` (dp): xs 4, s 8, m 16, l 24, xl 32. `kTapTarget` = 48. Neighbouring targets are ≥ 8 dp apart. A 32 dp chip carries a 48 dp hit area.
- `TvGap` (px): xs 8, s 16, m 24, l 32, xl 48. Row radius 10, ring 4, focus 120 ms.
- `Radii`: s 8 (thumbnails, badges), m 12 (buttons, fields, segments), l 18 (cards; preview frame 14), xl 28 (dialogs; sheet top 26), pill 999. TV rows 10, TV cards 18, TV buttons 14.
- Surfaces are separated by lightness (L0–L3), not shadow. Shadows only where a layer floats: sheet 0 -12 40 at 50 %, dialog 0 24 60 at 60 %. The picture gets a neutral glow: 1 px ring at 6 % plus 40 px at 5 %.
- `Motion`: tap 100 ms (fill only), control 150 ms, dialog 180 ms (fade + 8 dp rise), sheet 240 ms cubic(0.2, 0, 0, 1), TV focus 120 ms ring only. Toasts last 2.4 s on the phone and 1.2 s for TV labels. The picture is never eased.
- Reduce motion: sheets and dialogs fade. The reconnect spinner stays, because it carries information.

## Icons and accessibility

- Icons use a 24 grid, 1.7 stroke, round caps and joins. Set: Image, Frame, Guides, Values, Timer, Undo, Redo, Mirror, Fit, Lock, Settings, Library, Camera, Add, Close, Check, Delete, Favourite, Album, Search, Share, Pause, Play, Skip, Stop, TV, QR code, Back, More.
- Every icon has a visible label or a tooltip. Gesture surfaces have semantic labels ("Preview. Pinch to zoom, drag to move, twist to rotate.").
- Contrast: 4.5:1 for text, 3:1 for icons and focus rings. ink-500 is exempt because it is used for disabled controls only.
- Haptic tick when the picture snaps to fit or to 0/90/180/270°, paired with a visible snap mark.

## Flutter mapping

- **Phone:** one dark `ColorScheme` built from the table: primary focus, onPrimary on-focus, primaryContainer #262C30, onPrimaryContainer #D6E4EE, secondary ink-700, error danger, onError #2B0A06, surface ink-100, onSurface ink-900, onSurfaceVariant ink-600, surfaceContainerLow/Container ink-150, High ink-200, Highest ink-250, outline ink-400, outlineVariant ink-250, scrim and shadow black.
- `ThemeData(useMaterial3, fontFamily: 'Inter')` with a Darkroom text theme and a `ThemeExtension` (proposed `DarkroomColors`) for ok, warn, rest, dangerFill, focusRing (40 %), hairline, and picture glow (#0FFFFFFF).
- **TV:** `TvColors` values are replaced: black, canvas ink-050, drawer #141414, surface ink-150, row/rowActive ink-200 (active adds a 6 px accent bar), hairline ink-250, track ink-300, text/textMid/textLow ink-900/700/600, disabled ink-500, accent, onAccent, focusFill #248FB4CC, focusRing solid accent, ok, warn, danger, dangerFill, rest, veil #CC000000, scrim #9E000000.
- Proposed classes `Radii`, `Motion` and `TvGap` hold the scales above. Fonts are declared in `pubspec.yaml` under `assets/fonts/`.
