# Phone layout changes (CAP-31, CAP-34, CAP-35, CAP-38)

All values use iter2 tokens (`../spec-drawing-aid-iter2/darkroom-tokens.md`). New tokens are named, not hard-coded.

## Canvas size (CAP-31)

- **Cause:** `lib/phone/screens/main_screen.dart:316-342` has `AspectRatio(16/9)` inside `Gap.m` side padding. In portrait, width caps the preview at about 360×200dp.
- **Portrait:** the side padding drops to 2–4dp. Everything else on the main screen stays.
- **Landscape:**
  - The canvas is 16:9 at full screen height, centred.
  - **Overlay controls:** Undo, Fit, layer Done, and a connection status dot.
  - **Hidden:** toolbar, active-tool chips, Mirror, Recent and docked sheets.
  - Left-handed mirrors the overlay controls.
- **Rotation keeps state:** the open sheet, selection, view and coach-mark state survive both directions. Interface dimming applies to the overlay controls.
- **Rejected:** phone-only zoom, and a touch area taller than the frame.

## Sheets (CAP-34)

- **Causes:**
  - Only the 24dp handle strip drags (`docked_sheet.dart:78-113`).
  - Closing needs a fraction below 0.2, so a flick from peek (0.30) snaps back (`docked_sheet.dart:91`).
  - There's no close button (`main_screen.dart:661`).
  - Content drags don't hand off to the sheet.
- **Header:** the grab bar and the title row together form one ~64dp drag handle. A 48dp ✕ sits at the end of the row, with Reset beside it.
- **Fling:** a firm downward fling closes the sheet from any snap. Slower drags snap to the nearest of 30/50/92 %, and a release below peek closes.
- **Scroll handoff:** with the content at its scroll-top, a downward drag moves the sheet.
- **Unchanged:** the active toolbar tab and system back close the sheet. The sheet stays non-modal: canvas taps go to the canvas and never close it.
- **Reduced motion:** close fades instead of sliding (iter2 CAP-30).

## Upload bar (CAP-35)

- **Cause:** `lib/phone/tools/image_panel.dart:190` has `minHeight: 3` and uses the theme's default colours.

| State | Look |
|---|---|
| Uploading | 6dp, rounded ends. Track `Neutral.i300` (as the Manage storage bar, `manage_sheet.dart:277`). Fill ~`#A8CCE4`, a new token, ≥3:1 on the track |
| Queued / processing | Indeterminate, same colours |
| Done | Full bar in ok green (`#6FB58E`) |
| Failed | Error colour |

## Control polish (CAP-38)

A light refinement within Darkroom. Proposed items, pending Kay's confirmation:

- **Quick row** (`main_screen.dart:493`): Mirror and Fit use the same icon-over-label button style as Undo/Redo, so the row reads as one set.
- **Toolbar** (`main_screen.dart:590`): the open tab gets an accent indicator pill behind its icon (accent = selection, per iter2), and the bar respects the bottom safe area.
- **Top bar** (`main_screen.dart:394`): trimmed from 64 to 56dp, giving height back to the preview. The status reads as one pill (icon, TV name, state).
- **Active-tool chips:** one horizontally scrolling row instead of wrapping onto more lines.
- **Rhythm:** every control is ≥48dp (`kTapTarget`), and spacing uses only `Gap` steps.
- **Sheet header:** as in §Sheets.
