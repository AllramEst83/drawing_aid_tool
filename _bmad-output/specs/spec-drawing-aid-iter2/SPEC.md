---
id: SPEC-drawing-aid-iter2
companions:
  - ../spec-drawing-aid/SPEC.md
  - ../spec-drawing-aid-iter1/SPEC.md
  - darkroom-tokens.md
  - phone-screens.md
  - tv-screens.md
sources: []
---

> **Canonical contract.** This SPEC and the files in `companions:` are the complete, preservation-validated contract for what to build, test, and validate. Source documents listed in frontmatter are for traceability — consult them only if you need narrative rationale or prose color this contract intentionally omits.

# Drawing Aid iteration 2: Darkroom design overhaul

## Why

A vision to realize, with a pain behind it. The app works, but its look grew screen by screen: a blue-seeded Material theme on the phone, a navy and lilac TV theme, chips and undo crowding the preview, 14–15 px TV captions, red delete buttons everywhere. For an artist judging values from a reference, chrome with colour and glare skews what they see. Darkroom (`docs/design/`, boards S0–S9, P1–P8, T1–T3) replaces this with one calm, dimmable, neutral-grey shell for phone and TV, where the picture is the only thing with colour. This spec is a change set over `../spec-drawing-aid/SPEC.md` and `../spec-drawing-aid-iter1/SPEC.md`: everything there still holds unless a constraint below overrides it.

## Capabilities

IDs continue the product sequence.

- **CAP-23**
  - **intent:** Every phone and TV screen uses the Darkroom visual language: pure neutral greys, one accent that means only focus or selection, state colours that always come with an icon and words, Inter for the interface and Space Grotesk for titles and numbers (`darkroom-tokens.md`).
  - **success:** Every screen listed in `phone-screens.md` and `tv-screens.md` matches its board side by side on the Pixel 9 Pro XL and X90K. Outside the token files, no widget code has a colour literal or a font family. Every interface grey has R = G = B.
- **CAP-24**
  - **intent:** On the phone main screen the picture sits alone. Active tools show in a strip below it, Undo/Redo/Mirror/Fit sit in a thumb row, a Recent filmstrip fills the free portrait space, and tool tabs open docked, non-modal sheets (`phone-screens.md` §Main).
  - **success:** No control is drawn over the preview except the coach mark and the phone-only layer selection. With any tool sheet at peek or half, pinching the preview zooms it and the TV follows within the CAP-5 budget. Tapping a Recent tile shows that image on the TV without opening the Library.
- **CAP-25**
  - **intent:** The phone tells connected, reconnecting, offline and TV-app-closed apart, each with its own icon, colour, copy and next action.
  - **success:** Forcing each of the four states on device shows the matching chip, banner, copy and actions from `phone-screens.md` §Connection states. TV-bound controls are disabled in every state except connected.
- **CAP-26**
  - **intent:** A user dims the phone interface from 0 to 60 % for drawing in a dark room, while the picture preview stays at full brightness.
  - **success:** At 60 %, a screenshot shows the chrome's text-high grey lowered by 60 % and the preview's pixels unchanged. The setting persists across restart.
- **CAP-27**
  - **intent:** The TV is readable and navigable from 3 m with the remote: no text under 20 px at 1080p logical, a focus ring that is unmistakable, and a wider Images panel (`tv-screens.md`).
  - **success:** A text-size audit of every TV screen finds nothing under 20 px. Every focusable element shows the 4 px accent ring plus 14 % fill. Drawer items are 72 px with 26 px labels. The Images panel is 1100 px wide with 2-line, 20 px captions. From 3 m, a tester names the focused item on every panel.
- **CAP-28**
  - **intent:** Destructive steps follow one pattern on phone and TV: outlined at row level, filled red only on the final confirm, which names the count or what is lost, with a worded cancel ("Keep them", "Stay").
  - **success:** Every delete, forget, reset and exit in the app opens a confirm whose danger button is the only filled red on screen and names what it does. On the TV, focus lands on Cancel. No row-level control is filled red.
- **CAP-29**
  - **intent:** Lock mode unlocks only by a deliberate slide, so a sleeve or palm can't leave it.
  - **success:** A tap, long press or short drag on the unlock bar stays locked. A full slide to the end unlocks. The screen stays awake while locked.
- **CAP-30**
  - **intent:** The redesigned app stays usable with system accessibility settings: large text, reduced motion, screen readers.
  - **success:** At 200 % system font size, no phone screen truncates a value or overflows. With reduce motion on, sheets and dialogs fade instead of sliding. Every icon has a visible label or tooltip. Text meets 4.5:1 contrast and icons and focus rings meet 3:1, checked against the ramp in `darkroom-tokens.md`.

## Constraints

- **No feature is removed.** Every capability in the base and iter1 specs keeps working. Features in the code that no board draws (golden spiral, squint, posterize, filter presets, split compare, gesture playlists, paper grid, crop aspect presets) are restyled with the nearest Darkroom component.
- **Function follows the code, looks follow the boards.** Where a board shows behaviour or copy that differs from today's app, today's behaviour wins, except for the changes listed in the capabilities and in the companions' "Changes" sections.
- **Limits follow the code:** 8 phones, 12 guides, 6 layers, and a palette computed from the image (no saved picks). Copy shows these numbers, not the boards' 4 / 6 / 8.
- **Dark only.** Light and System themes are retired, and Settings drops Appearance. This overrides the appearance row in `../spec-drawing-aid/settings.md`.
- **The picture is never touched by chrome.** No tint, easing, fade or filter from the interface. Overlays on the picture are neutral black only (veil 80 % / 60 %, scrim 62 %) with white text. Guide colours are the user's choice. Exceptions: the eye-rest and idle dims the boards specify.
- **Token names stay:** `Gap`, `kTapTarget` and `TvColors` keep their names with new values, so screens change by values more than rewrites. `Gap` m/l/xl change from 12/16/24 to 16/24/32.
- **Fonts are bundled** as assets (Inter, Space Grotesk, both OFL). No network font loading: the app is LAN-only.
- **TV performance:** focus animates the ring only (120 ms), never scale. Overlays and chrome add no per-frame work to the picture layer on the 32-bit X90K, and CAP-5 latency is unchanged.
- Pairing and error copy is kept word for word, except where a board rewrites it.
- Owner-only controls are hidden from controllers, not disabled.
- No protocol change: Recent uses the existing library recents, and dimming is local to the phone.

## Non-goals

- A light theme, or any theme beyond Darkroom.
- Features that are drawn but not in the code: brightness and contrast sliders, saved palette picks, picker "Mark on TV", a Countdown timer mode, saving a session to an album. They need protocol and scene changes and are left for a later iteration.
- Lowering limits to the boards' numbers (4 phones, 6 guides, 8 palette).
- The rejected directions on the canvas (Main "Studio grey", D2 Sketchbook, D3 Precision).
- Changing tool behaviour, protocol, storage or the connection layer.

## Success signal

- On fresh installs on the Pixel 9 Pro XL and X90K, an artist walks the base success flow in the new UI: pair by QR, send a photo, add a 4×4 grid, switch to 3-value notan, mirror, run a gesture playlist and lock the phone. The preview is never covered by a control, and the TV follows every pinch. Then, from 3 m with only the remote, they open the drawer, delete two images through the red confirm and exit. Side by side with each board, every screen matches.

## Assumptions

- The "What changes" proposals on boards S0 and S9 are accepted as drawn, because the request was to use the design system.
- Haptics and the left-handed layout already exist. They move into the new Settings › Feel group.
- Timer: the board's layout carries the code's three functions (Stopwatch, Gesture session, Eye rest) rather than the board's Stopwatch/Countdown + Eye rest switch.
- Remote shortcuts keep their current default actions. Board T1's Left/Right = zoom is treated as illustration.
- Sheet heights are 30 / 50 / 92 %. The Library and Manage storage open at full height.
- Save-scene switches ("Include the guides / values") are built only if saving a scene already supports partial saves. Otherwise they are left out.

## Decisions on former open questions

- The TV status pill sits bottom centre (board T1). That leaves the top free for the corner timer and the pose progress line.
- The TV update toast stays 8 s unless focused (board S3). It carries a sentence to read from the sofa; 1.2 s is the shortcut-label time.
