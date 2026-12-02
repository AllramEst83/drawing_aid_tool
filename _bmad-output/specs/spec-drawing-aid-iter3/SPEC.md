---
id: SPEC-drawing-aid-iter3
companions:
  - ../spec-drawing-aid/SPEC.md
  - ../spec-drawing-aid-iter1/SPEC.md
  - ../spec-drawing-aid-iter2/SPEC.md
  - ../spec-drawing-aid-iter2/darkroom-tokens.md
  - layers-and-setups.md
  - phone-layout.md
  - connection-resume.md
sources: []
---

> **Canonical contract.** This SPEC and the files in `companions:` are the complete, preservation-validated contract for what to build, test, and validate. Source documents listed in frontmatter are for traceability — consult them only if you need narrative rationale or prose color this contract intentionally omits.

# Drawing Aid iteration 3: canvas, layers and per-image setups

## Why

A pain to solve, found by using the app to draw. The preview is too small for big fingers. Guides are awkward to add, hard to tell apart in their list, and can't be moved on their own. Stepping through images in lock mode applies one set of guides and values to every image. Dragging an image too far clips it and then shrinks the whole picture. Leaving the app makes a reconnect banner jump into the layout. Sheets are fiddly to close, and the upload bar is hard to see. The artist's workflow this spec serves is **prepare each image in the Image tab, then draw in lock mode while the app plays back each image exactly as prepared**. This spec is a change set over the base, iter1 and iter2 specs: everything there still holds unless a constraint below overrides it.

## Capabilities

IDs continue the product sequence.

- **CAP-31**
  - **intent:** The user sees the picture as large as the phone allows: near edge-to-edge in portrait, and at full screen height when the phone is turned sideways (`phone-layout.md` §Canvas size).
  - **success:** In portrait the 16:9 preview's side margins are 2–4dp. Rotating to landscape shows the 16:9 canvas at full screen height with only Undo, Fit, layer Done and a status dot. Rotating back restores the portrait layout with the same sheet, selection and view. Pinch and drag map correctly at both sizes, with the TV following within the CAP-5 budget.
- **CAP-32**
  - **intent:** Each guide and measuring tool is its own layer that the user selects by tapping it on the canvas or picking it in a visual layers drawer, then moves, scales, rotates, hides, locks or edits like an image (`layers-and-setups.md` §Layers).
  - **success:** With two images, each with a grid and a ruler, a tap on a grid line selects that grid, and dragging anywhere moves only that grid on phone and TV. Each drawer row shows a recognisable preview (image thumbnail, or the guide drawn in its colour) and lists each guide under its image. A newly added guide appears selected. Scaling a ruler keeps its measured length correct.
- **CAP-33**
  - **intent:** Leaving and returning to the phone app does not interrupt the user: the link resumes quietly, and the interface never jumps (`connection-resume.md`).
  - **success:** After 30 s in the background with the TV still on, returning shows no banner and no layout shift. TV-bound controls are dimmed and disabled with a spinner on the status icon until connected, and are usable within 3 s on the home LAN. After 90 s away, the open sheet, selected layer and view are as left, and the TV never answers "TV full". After 3 min away, the app reconnects automatically and shows a brief "Reconnected" note. A banner appears only if no link is made within 8 s, and it overlays the screen without moving it.
- **CAP-34**
  - **intent:** The user closes a tool sheet without fiddling (`phone-layout.md` §Sheets).
  - **success:** Each of these closes the sheet: the header's ✕, a firm downward fling started anywhere on the header from any snap, a downward drag of content scrolled to the top continued below peek, the active toolbar tab, and system back. A tap on the canvas leaves the sheet open, and the tap acts on the canvas.
- **CAP-35**
  - **intent:** The user can read upload progress at a glance in the Image tab (`phone-layout.md` §Upload bar).
  - **success:** The bar is 6dp tall with rounded ends. Fill against track measures at least 3:1. Done shows green and failed shows the error colour.
- **CAP-36**
  - **intent:** Each image keeps its own setup (its guides, values, transform and crop), saved automatically on the TV. Lock mode, library picks and timer poses show each image as it was prepared (`layers-and-setups.md` §Per-image setups).
  - **success:** Give image 1 a thirds grid and greyscale, give image 2 a golden spiral and high contrast, and leave image 3 untouched. In lock mode, Next/Previous shows 1, 2 and 3 with their own guides and values, and image 3 is clean. The same holds after restarting the TV app and during a gesture timer session. On a shared canvas, each image keeps its own values and guides. Deleting an image deletes its setup.
- **CAP-37**
  - **intent:** The canvas is a fixed 16:9 board, the TV screen, that images can't escape and that never resizes as images move (`layers-and-setups.md` §Fixed canvas).
  - **success:** With six images, dragging one hard past an edge stops when its centre reaches the edge. Nothing is clipped during the drag, the zoom on phone and TV is unchanged on release, and the part hanging off is cropped on both. A selected image can be dragged back from anywhere on the canvas, and "Bring inside" places it fully on the canvas. A saved composition that breaks the rule opens clamped.
- **CAP-38**
  - **intent:** The phone main screen's controls feel calmer and more consistent, as a refinement within Darkroom rather than a redesign (`phone-layout.md` §Control polish).
  - **success:** Side by side with the iter2 build, every polish item in `phone-layout.md` is visible. Every control meets the 48dp target, and no feature or label from iter2 is missing.

## Constraints

- **Overrides iter2's "No protocol change".** Guide transforms, guides owned by images, per-image setups, canvas bounds and the 2-minute session hold change the hub protocol, the scene schema and TV storage.
- **The TV is the authority.** It stores setups, enforces the bounds rule and owns undo. The phone clamps locally only to match what the TV will accept.
- **Every guide belongs to exactly one image.** There are no free-floating guides. This supersedes the earlier "optional attach to image" idea.
- **Images and guides share one stack.** A guide starts on top, and the user can drag any row above or below any other in the layers drawer. A guide keeps its owner image for setups, and a guide sits just beneath the image it was placed under, so images above it cover it.
- **Global, not per image:** background colour, the timer, and the "Hide all guides" switch.
- **No background or foreground service** and no persistent notification. Resume is handled on return to the app.
- **No phone-only zoom.** The phone preview always shows exactly what the TV shows.
- **Darkroom stays.** All visual changes use iter2 tokens (`darkroom-tokens.md`). New colours, such as the upload fill, are added as tokens and must meet iter2's contrast floors.
- **Limits stay:** 6 image layers per canvas and 12 guides. Whether 12 counts per image or per canvas is open.
- **Existing saved scenes keep working.** They are migrated on load: scene-wide guides and values move to the first image, and out-of-bounds layers are clamped.
- iter2's CAP-30 accessibility rules apply to every new control: labels, 200 % text, reduced motion, and contrast.

## Non-goals

- Keeping the link alive while the app is in the background.
- Guides that belong to no image.
- Closing a sheet by tapping outside it.
- Zooming the phone preview independently of the TV.
- A shared or template setup applied to new images automatically (new images open clean).
- A visual redesign beyond the polish items listed. Darkroom is not replaced.
- Tablet or TV layout changes, other than what the new scene model forces on the TV renderer.

## Success signal

- On the Pixel 9 Pro XL and X90K, an artist prepares three images in the Image tab: a grid and greyscale on one, a spiral and contrast on another, and a two-image composition with a ruler on one of the two images. They move each guide by tapping it, and drag an image hard against an edge without the picture shrinking. They switch to another app for a minute and come back to no banner. They lock the phone and step through all three: each appears on the TV exactly as prepared. Then they turn the phone sideways and see the canvas fill the screen.

## Assumptions

- The control polish items in `phone-layout.md` §Control polish were proposed by Claude. Kay asked for a light refinement and has not yet confirmed the specific items.
- The phone's disconnects on resume are caused by the frozen heartbeat. This was inferred from the code and not yet reproduced on a device.
- On migration, scene-wide guides and values attach to the composition's first image.
- A new guide attaches to the selected image, or to the topmost image when none is selected. The Values tab edits that same image.
- Locked layers are selectable only from the drawer. Pin placement and the colour picker take taps first while they are active.

## Confirmed by Kay after the build

- The 12-guide limit is **per image**.
- Changed after device testing: guides can be ordered freely among images (one stack), and the selection frame fits the guide's own lines, not the whole picture.
- The TV remote's guide shortcut **toggles all guides** (Hide all guides); the remote is unchanged.

## Known gaps in the build

- **Values are per composition, not per image inside one.** Each image has its own values, guides, view and crop. When several images share a canvas, they share the values of the composition's first image, so CAP-36's "each image on a shared canvas keeps its own values" holds for guides but not for values.
- **Scene-level crop stays.** The assumption that it retires was not built; per-layer crop is unchanged.
- **The layers drawer is full height with its own footer** (Edit, Remove, Bring inside, Done), not a short side panel.
- **Picking a colour stays in the portrait layout** when the phone is turned sideways.
- **Nothing was checked on a real phone or TV.** The tests are automated. The idea that a frozen heartbeat causes the reconnect banner comes from reading the code, and the visual layout (landscape, drawer, pills) was not looked at on a screen.
