# Drawing Aid Tool: UI inventory for the design system

What the user sees and does, screen by screen, on both apps. It describes the app as built on branch
`iter1-composite-fidelity` (v0.2.0 plus iteration 1: composites, image fidelity, image management).
Text in quotes is the exact on-screen copy.

**The product in one line:** the TV shows a reference picture and the artist draws on paper. The phone
is the remote: it picks the picture, frames it, adds guides and filters, and runs drawing timers. The
TV remote handles the basics without a phone.

---

## 1. Two apps, two design languages

| | Phone app (`main_phone.dart`) | TV app (`main_tv.dart`) |
| --- | --- | --- |
| Role | Remote control and editor | Display (the "hub") |
| Input | Touch: tap, long-press, drag, pinch, twist | D-pad remote: arrows, OK, OK-hold, Back, Menu |
| Viewing distance | Hand-held | 2–4 m, 10-foot UI |
| Theme | Material 3, System / Light / Dark | Always dark, custom `TvColors` palette |
| Layout | Portrait, one main screen plus bottom sheets and dialogs | Full-screen viewer plus a left drawer with side panels |
| Handedness | Optional left-handed mirror layout | — |

### Tokens that exist today

- **Phone spacing** (`phone_theme.dart`): `Gap.xs`, `Gap.s`, `Gap.m`, `Gap.l`, `Gap.xl`. The minimum tap target is `kTapTarget` = 48 dp.
- **TV colours** (`tv_theme.dart`): `surface`, `surfaceHi`, `border`, `mist` (secondary text), `primary`, `focusRing`, `focusFill`, `amber` (warning, paused, update badge), `sky` (rest and break). Overlays on the picture use black at 80 % (`0xCC000000`) or navy at 90 % (`0xE6181D33`).
- **TV type sizes in use:** 15 (cell captions), 20–22 (body, drawer items), 24–28 (dialog body, panel titles), 34–56 (banners, timer, break), 44 (timer digits, tabular figures).

The design system needs both families, plus shared semantic roles: success/connected, warning, danger/delete, focus, and overlay-on-image.

---

## 2. Phone app

### 2.1 Screen map

```
App start
 ├─ First-run guide (first launch only) ──▶ Connect screen
 ├─ Connect screen (no paired TV, or "Pair another TV")
 │    ├─ QR scanner (full-screen)
 │    └─ PIN dialog
 └─ Main screen (paired)
      ├─ Lock mode (replaces main screen)
      ├─ Picker mode (main screen with readout instead of toolbar)
      ├─ Tool panel sheets: Image · Frame · Guides · Values · Timer
      │    ├─ Library sheet ──▶ item menu, album dialogs, Manage storage sheet
      │    ├─ Saved scenes sheet
      │    ├─ Crop editor (full-screen)
      │    └─ Guide editors (inline in the Guides sheet)
      ├─ Settings sheet ──▶ Saved TVs, Tips dialog, About
      └─ System dialogs: Share-in confirm, Library full, confirms
```

### 2.2 First-run guide

A full-screen pager with three steps. Each has a large icon (96), a headline and a body line.

1. TV icon. "Your TV is the picture frame": "Drawing Aid shows a reference image on the big screen. You draw on paper. This phone is the remote: it picks the image and moves it."
2. Remote icon. "Show the pairing code on the TV": "On the TV press Back, then Pair a phone."
3. QR icon. "Scan the QR code": "Point this phone at the QR code on the TV. You only do this once."

- **Controls:** "Skip" at the top right on every step; page dots; "Back" (outlined, from step 2); "Next", then "Get started" on the last step (filled).
- **Replay:** Settings → "Replay the first-run guide".

### 2.3 Connect screen

The app bar reads "Connect to a TV" with a "Search again" refresh action.

- **Primary action:** a large "Scan QR code on the TV" button.
- **Discovery list:** shows "Searching..." while scanning, then the TVs found on the network, each with its name and `host:port`. Tapping one starts pairing by PIN.
- **"Type the address" (expandable):** "TV address" field (hint `192.168.0.24`), "Port" field, and a "Connect with PIN" button.
- **QR scanner:** a full-screen camera view with a "Close" button. A good scan pairs at once.
- **PIN dialog:** title "Enter the PIN from the TV", text "Type the 4-digit code shown on the TV screen.", a 4-digit field (hint `----`), an inline error, and "Cancel" / "Pair".
- **Error messages:**
  - "Wrong PIN or expired code."
  - "Too many tries. Wait N s."
  - "This TV already has the maximum number of phones."
  - "The TV app is older than this app…"
  - "This TV no longer knows this phone. Pair again."
  - "This phone was connected from somewhere else."

### 2.4 Main screen

```
┌──────────────────────────────────────┐
│ ● Living room TV   ↶Undo ↷Redo 🔒Lock ⚙Settings │  top bar (mirrored when left-handed)
│   Connected                                     │
├──────────────────────────────────────┤
│ [offline banner, only when not connected]       │
│ ┌──────────────────────────────────┐ │
│ │       live preview, 16:9         │ │
│ │ [Grid 3×3 ×] [Greyscale ×] …     │ │  active-tool chips (bottom of preview)
│ └──────────────────────────────────┘ │
│                     [⇆ Mirror] [⛶ Fit]│  quick actions
├──────────────────────────────────────┤
│ Image  Frame  Guides  Values  Timer   │  toolbar (icon + label each)
└──────────────────────────────────────┘
```

**Top bar**

- **Status chip:**
  - Shows a dot (green when connected, outline grey otherwise), the TV name (the phone's local label, else the TV's own name) and a state line: "Connected", "Reconnecting", "Offline" or "App closed".
  - Tapping it opens Settings when online, or retries when offline.
- **Labelled icon buttons:**
  - "Undo" and "Redo", disabled when there is nothing to undo or redo.
  - "Lock", with the tooltip "Lock mode: big buttons, no preview".
  - "Settings".

**Offline banner** (error container, under the top bar)

- "TV not found", with "Try again" and "Scan QR code".
- "Drawing Aid isn't open on the TV. Open it with the remote.", with the same two actions.
- "Reconnecting to <TV>...", with no actions.

The preview stays visible but disabled while offline.

**Live preview**

- **Rendering:** the same scene the TV renders (image or composite, filters, guides), scaled to the phone.
- **Gestures:** pinch zooms, drag pans, two-finger twist rotates. The TV follows live. The picture snaps to fit (scale 1.0) and to 0/90/180/270° within 3°, with a haptic tick.
- **Composite layer mode** (two or more layers): tapping a picture selects it and draws a yellow outline on the phone only. One finger drags the layer; two fingers resize and turn it. "Done", or a tap on empty space, deselects.
- **Guide handles:** shown when a guide editor asks for them ("Guide handles, drag to move a point").
- **Error state:** "Preview unavailable, tap to retry".
- **Coach mark:** shown once, after the guide. "Pinch to zoom, the TV follows". It goes away on the first touch.

**Active-tool chips** (removable chips over the bottom of the preview; the × reads "Switch off <name>")

| Group | Chips |
| --- | --- |
| Frame | Mirror, Flip, Crop, Background |
| Timer | "Timer 04:32", or "Timer 04:32 paused" |
| Filters | Greyscale, Notan N, Contrast, Brightness, Saturation, Outline, Side by side |
| Guides | One per guide, e.g. "Grid 4×4", plus "Guides hidden" |

**Quick actions:** "Mirror" (horizontal flip) and "Fit" (reset zoom to fit). They are outlined buttons, aligned right, or left when left-handed. They are disabled with no image or when offline.

**Toolbar:** five equal tabs with icons and labels. Each opens its tool panel.

**Tool panel sheet (shared shell)**

- A modal bottom sheet at half the screen height, with a drag handle.
- The header has the tab icon, the title and a "Reset" text button that resets that tool. On failure it shows "Couldn't reset. Try again."
- The body is a scrolling list.

### 2.5 Image panel

- **Buttons:** "Library" (opens the Library sheet), "Add images" (gallery, multi-select) and "Camera".
- **Upload list:** one row per image with a thumbnail and status: "Waiting", "Preparing", "N%", "Sent", "Already on TV", failed with "Try again", or Library full.
  - When the library is full, the owner sees "Remove oldest unused". A controller sees "Ask the owner to free space".
- **Layers section (composites):**
  - **One image:** the title "Build a composite" and an "Add to canvas" button.
  - **Two or more:** the title "On the canvas (N of 6)", a hint ("Tap a picture on the preview, or a row here, then drag it to move, pinch to resize and turn.") and a layer list, top layer first.
  - **Each layer row:** a 56 px thumbnail (dimmed when hidden), then icon buttons:
    - Hide/Show, Mirror, Turn 90°
    - Crop menu: Whole image, 1:1, 4:3, 3:2, 16:9
    - Bring forward, Send back, Remove from canvas
  - **Row states:** the selected row is tinted (secondary container). Disabled buttons show the limits (top/bottom of the stack, the last layer can't be removed).
  - **Messages:** "A composite holds up to 6 images" at the limit, and the toast "That shape doesn't fit this image".
- **List rows:**
  - "Manage storage", subtitle "See what the TV holds and delete images" (owner only).
  - "Saved scenes", subtitle "Save, load and delete named scenes".

### 2.6 Library sheet

- **Header:**
  - A segmented control: "Recent" · "Favourites" · "Albums".
  - A "Search by name" field.
  - Actions: "Manage storage" (owner only) and "Add images".
- **Grid:** thumbnails. A tap shows the image on the TV, which replaces the scene with one image. A long-press opens the item menu. A broken thumbnail has a "Reload thumbnail" button.
- **Item menu** (bottom sheet):
  - Header: name and "W x H".
  - "Add to canvas" ("Build a composite from several pictures"), only when something is showing.
  - "Rename", "Add to favourites" / "Remove from favourites", "Add to album", "Remove from this album" (inside an album), "Select several", and "Delete" (owner only).
- **Selection mode:**
  - The app bar shows the count, with "Cancel selection", "Add to album", "Remove from this album" and "Delete".
  - "Select all" is available.
- **Pick mode** (used by the timer's "Choose..."): the user selects images, then taps "Use".
- **Albums tab:**
  - A list of albums, each showing "N images", with an options menu: "Rename", "Delete album".
  - "New album" dialog. Inside an album there is a "Back to albums" action.
  - "Add to album" dialog: the list of albums plus "New album...".
  - Delete album confirm: "Delete album "X"?", "The images stay in the library.", button "Delete album".
- **Other dialogs and toasts:**
  - "Rename" dialog with a "Name" field.
  - Toasts: "Added to album", "Couldn't show that image. Try again."
  - Error state: "Try again".
- **"Library full" dialog:** shown once per refused upload batch. Buttons "Close" and "Remove oldest unused" (owner).

### 2.7 Manage storage sheet (owner only)

- **Layout:** a full-height bottom sheet (92 %).
- **Header:**
  - The title "Manage storage" with a close button.
  - Usage "2.1 GB of 3.0 GB · 412 of 500 images" with a progress bar.
  - A sort control: "Newest" · "Size" · "Name".
  - "Select all", which becomes "Clear".
- **Rows:** a 56 px thumbnail, the name, "4096×3072 · 3.2 MB", bold badges "On screen" and "In N scenes", and a trailing checkbox.
- **Footer:**
  - A full-width red button, "Select images to delete" or "Delete N (frees X MB)".
- **Confirm dialog:**
  - Title "Delete N images? Frees X MB."
  - Body "They are removed from the TV for good.", plus "N are used in saved scenes. They will show as missing there." and "One is on the TV screen now." when they apply.
  - Buttons "Cancel" and "Delete" (filled).
- **States:**
  - Loading.
  - Empty: "The TV holds no images".
  - Errors: "Only the owner can manage storage", "Couldn't reach the TV. Try again."
  - Toast: "Deleted N images".

### 2.8 Saved scenes sheet

- **Save:** the title "Saved scenes", a "Name for this scene" field and a "Save" button. With nothing showing it reads "Show an image first to save a scene."
- **List:** saved scenes. A tap loads one. A row whose image is gone reads "Its image is no longer on the TV". Each row has a "Delete" icon with a confirm.
- **States:** "No saved scenes yet", "Couldn't load scenes. Try again".

### 2.9 Frame panel

- **Buttons** (icon + label grid):
  - "Rotate -90°", "Rotate +90°"
  - "Mirror H", "Mirror V"
  - "Crop" (opens the crop editor)
  - "Reset crop", "Reset view"
- **Background swatches:** Black, "Grey 18%", White. The selected one is marked.
- **Crop editor** (full-screen):
  - Drag handles on the corners and edges, and a "Move crop area" drag.
  - Aspect presets: free, 1:1, 4:3, 3:2, A-series, paper.
  - "Reset crop", "Cancel", "Apply".
  - The snackbar "The image changed on the TV" appears if another phone switches the image.

### 2.10 Guides panel

- **Top:** a "Hide all guides" switch.
- **"Your guides":** the list of active guides, each with a remove button ("Remove Grid 4×4").
- **"Add guide":** Grid, Rule of thirds, Golden grid, Golden spiral, Diagonals, Centre lines, Custom lines. With no image it reads "Show an image on the TV first."
- **"Measure":** Angle, Plumb line, Proportion ruler, Landmark pins.
- **Guide editors** (inline, per guide):
  - **Common:** colour swatches ("Colour"), opacity and line width, and a stepper with "Fewer" / "More".
  - **Grid:** columns × rows, plus a "Paper grid" switch ("Match the grid to your sheet of paper"). It adds paper size, orientation ("Turn 90°") and a readout such as "A3 landscape, 4×4 → 10.5 cm cells". Cells are labelled A1, B2…
  - **Angle:** "Three points" or "Against horizontal", then "Place points". The readout in degrees shows on the phone and the TV.
  - **Plumb line:** a draggable vertical or horizontal line.
  - **Proportion ruler:** "Add segment (2 taps)". Each segment can be set as "Unit" or "Use as 1.00", and the others read as ratios (2.4×).
  - **Landmark pins:** "Add pins (tap the preview)". The pins are numbered.
  - **Custom lines:** "Add line", "Line N" rows with remove, and "Edit on the preview".
  - "Move points on the preview" hint.
- **Limit:** a maximum number of guides. The TV says "Guide limit reached".

### 2.11 Values panel

- **"Pick colour":** a "Pick colour" button that enters picker mode. Its states are "Waiting for the image" and "Could not read this image".
- **"Palette":** 5–8 dominant colours, each with a swatch, hex code and "Value N of 10".
- **"Presets":** chips for "Original", "Greyscale", "Values (notan 3)" and user presets. A user preset has a delete ×, confirmed with "Delete preset "X"?".
  - "Save as preset" dialog: a "Name" field with the helper "Saving a name that exists replaces it". The limit message reads "You can keep up to N presets. Delete one first."
- **Switches:**
  - "Side by side" ("Original on the left, filtered on the right")
  - "Greyscale" ("Takes the colour away so you see light and dark")
  - "Invert" ("Flips light and dark to check your values")
- **Notan:** 2–5 bands, with a "Where band N ends" threshold slider per band. Explanation: "Notan: shows only light and dark shapes".
- **Sliders** (label, value and a one-line explanation each):
  - Squint: "blurs detail so you judge big shapes"
  - Brightness: "Lighter or darker overall"
  - Contrast: "Pushes lights lighter and darks darker"
  - Saturation: "How strong the colours are"
  - Outline: "draws the edges of shapes"
- **"Hold to compare" button:** press and hold to show the original on the phone and the TV. While held it reads "Showing the original".
- **Capability note:** "Notan and Outline are not available on this device".

### 2.12 Picker mode

- **Layout:** the toolbar and quick actions are replaced by a readout panel (up to 40 % of the height). The Back gesture leaves picker mode.
- **Picking:** touch and hold the preview to get a loupe, then drag.
- **Readout:**
  - A colour swatch, hex, RGB, value step, and a value-scale strip (1–10) with the step marked.
  - "Reads the unfiltered image".
  - "Nothing picked yet" / "Touch and hold the picture, then drag".
- **Actions:** "Copy hex" (toast "Copied #A1B2C3"), "Mark on TV" (a pin on the TV) and "Done".
- **Palette states:** "Finding the main colours...", "Could not find the colours", "Try again".

### 2.13 Timer panel

- **Mode control:** "Stopwatch" · "Gesture" · "Eye rest".
- **Stopwatch:** "Start", then running controls "Reset" and "Stop".
- **Gesture:**
  - "Images": "Album" (album picker dialog "Use an album"; "No albums yet. Make one in the library."), "Recent", or "Choose..." (library in pick mode).
  - "Time per pose": chips for 30 s, 1, 2, 5 and 10 min, plus custom ("Pose length in seconds", "5 to 3600 seconds").
  - A "Shuffle" switch.
  - "Break between poses" chips.
  - "Start session".
  - While running: "Skip", "Reset", "Stop".
  - Toasts: "That album is empty", "No images yet. Add some first.", "Couldn't start the session. Try again."
- **Eye rest:** an "Eye-rest reminder" switch and an interval of "N min" chips.
- **Stop confirm:** "Stop the timer?" / "The session ends. The image on the TV stays." Buttons "Keep going" and "Stop".

### 2.14 Lock mode

For a phone lying on the desk. It replaces the main screen: no preview and no gestures.

- **Header:** a lock icon and "Locked", or "Locked, TV not connected".
- **Big buttons** (96 dp tonal):
  - "Previous image", "Next image"
  - "Mirror", "Fit"
  - "Pause timer" / "Resume timer" (follows the TV, also changes from other phones)
- **Unlock:** a 72 dp "Hold to unlock" button. A short tap shows "Press and hold to unlock".
- **Error toast:** "Could not reach the TV, try again".

### 2.15 Settings sheet (gear)

- **Appearance:**
  - Theme: "System" · "Light" · "Dark".
  - "Left-handed layout" ("Mirrors the top bar and quick actions").
  - Language: "System" · "English".
- **Feel:**
  - "Haptic feedback" ("A tick when the picture snaps").
  - "Keep screen on while connected".
  - Preview quality: "High" · "Data saver".
- **Drawing defaults:** units "cm" · "in"; "Default paper size" dropdown; orientation "Portrait" · "Landscape".
- **TVs** (Saved TVs):
  - Each saved TV is a card with its name, an "Active" chip, "Switch to this TV", "Rename" and "Forget".
  - "Pair another TV".
  - Empty state: "No saved TVs yet".
  - Rename dialog: "Rename TV", field "Name on this phone".
  - Forget confirm: "Forget X?" / "This phone will need to pair with this TV again."
- **Device:** a "Name shown on the TV" field with "Save name". Toast: "This phone is now "X"".
- **Help:** "Replay the first-run guide", "Tips" (dialog), "About" (with the line "A reference display for drawing: the TV shows, you draw.").
- **Close** button.

### 2.16 System-level flows

- **Share into the app:** from the gallery or another app, a dialog asks "Send N images to <TV>?" with "Cancel" / "Send". The images then appear in the upload list.
- **Add images:** Image tab → "Add images" → system picker (multi-select). The upload list shows progress. The first image shows on the TV automatically if nothing is showing.
- **Two phones:** the toast "<Phone> changed the grid" appears when another phone changes something.
- **Roles:** the first phone to pair is the owner. The owner sees Delete, Manage storage and "Remove oldest unused". Controllers don't see them and get "Ask the owner…" text.

---

## 3. TV app

### 3.1 Screen map

```
Viewer (always underneath)
 ├─ overlays on the picture: status strip, timer corner, break screen, session complete,
 │   eye-rest banner, pose flash, shortcut label, picture-mode tip, IP line, profiling,
 │   welcome card, "Can't show this image" card, update toast, idle dim
 └─ Drawer (Back / Menu) ── left column of items + one side panel at a time
      ├─ Pair a phone ──▶ Pair dialog (QR + PIN)
      ├─ Connected phones
      ├─ Images
      ├─ Settings ──▶ TV name dialog, Screen edges calibration, confirms
      ├─ Remote shortcuts
      ├─ Check for updates ──▶ Update address dialog
      ├─ About ──▶ Licences page
      └─ Exit app ──▶ confirm
```

### 3.2 Viewer (home)

- **Picture:** full screen, with the background colour (black, 18 % grey or white) behind and between layers. Filters, guides and measurements are drawn in.
- **Welcome card:** shown when nothing has been sent yet. A centred card with a QR icon, "Drawing Aid" and "Press Back or Menu on the remote and choose "Pair a phone". Then connect from the Drawing Aid app and send a picture to show it here."
- **Failed card:** "Can't show this image" with an amber border.
- **Status strip:** a top-centre pill, "Living room TV  -  2 phones". The setting chooses Always, Auto-hide (5 s) or Off.
- **Shortcut label:** a short confirmation, about 1.2 s, after a remote key. Texts:
  - "Image 3 of 12", "Next pose", "No previous pose"
  - "Grid on/off", "Greyscale on/off", "Guides hidden/shown"
  - "Timer paused/resumed", "View reset", "Guide limit reached", "Not available"
- **Picture-mode tip:** a bottom pill, "Use Graphics, PC or Game picture mode for true values", shown until dismissed in settings.
- **IP line:** a bottom-right monospace address (diagnostics setting).
- **Profiling overlay:** frame time and the gap between live frames (diagnostics setting).
- **Update toast:** "Update X available. Press Back or Menu and choose "Check for updates"."
- **Idle dim:** the screen dims after N minutes with no image and no phone.

**Remote on the viewer**

| Key | Action |
| --- | --- |
| ◀ / ▶ | Previous / next image. In a gesture session, ▶ skips the pose and ◀ says "No previous pose" |
| ▲ | Grid on/off (the last grid, or 3×3); shows hidden guides again |
| ▼ | Greyscale on/off |
| OK | Pause or resume a running timer; with no timer, hide or show all guides |
| OK held 600 ms | Reset view |
| Back / Menu | Open the drawer |

### 3.3 Timer overlays

- **Corner timer** (top right, 220 wide): large tabular digits, a pause icon (amber) when paused. In gesture mode it adds "Pose N of M" and a thin progress bar.
- **Break screen:** full screen, dark navy. "Break", "Next pose in 0:20", "Pose N of M", and a pause icon when paused.
- **Session complete card:** "Session complete".
- **Eye-rest banner:** a bottom pill with a sky-blue border, "Rest your eyes for 20 seconds".
- **Pose flash:** a thick white frame flash at the end of a pose (or a sound, or nothing, per the setting).

### 3.4 Drawer

- **Layout:** a 320-wide left column over a 70 % black scrim. A 600-wide side panel opens to its right.
- **Focus:** starts on "Pair a phone". Back closes the drawer, or leaves the Settings panel.
- **Items** (icon + label, focus fill on the focused one, highlighted when its panel is open):
  - "Pair a phone"
  - "Connected phones"
  - "Images"
  - "Settings"
  - "Remote shortcuts"
  - "Check for updates" (amber dot badge when an update is ready)
  - "About"
  - "Exit app" (confirm "Close Drawing Aid? Connected phones will go offline." / "Exit")

### 3.5 Pair dialog

- **Layout:** a large QR code and the title "Pair a phone". The text reads "Scan this QR code with the Drawing Aid app, or pick…" (the TV in the app's list and type the PIN).
- **PIN:** four large digits, with "Address: host:port  -  valid for Ns" (counts down).
- **"New code" button.**
- **States:**
  - "Creating QR code..."
  - "Not connected to Wi-Fi"
  - "Pairing is turned off": "New phones cannot pair. Turn on "Allow new phones to pair"…"

### 3.6 Connected phones panel

- **List:** each phone with its name, role (owner/controller) and last seen, and a "Forget" button. Confirm: "Forget "X"? It will need to pair again."
- **"Forget all phones":** confirm "Forget all phones? Every phone will need to pair again." / "Forget all".
- **States:** "Loading...", "No phones paired yet."

### 3.7 Images panel

- **Header:** the title "Images" and usage "2.1 GB of 3.0 GB · 412 of 500 images".
- **Buttons:** "Delete marked" / "Delete N marked" (primary when something is marked), and "Mark all" / "Clear marks". "Frees X MB" shows underneath.
- **Status line:** "Deleted N images", "Couldn't delete. Try again.", "Couldn't read the images".
- **Grid:** three columns, newest first, browsed with the D-pad. Each cell has the thumbnail, a black caption bar ("4096×3072 · 3.2 MB · On screen · 2 scenes") and a check badge when marked. OK marks or unmarks.
- **Confirm:** "Delete N images? Frees X MB." plus the scenes and on-screen warnings. Focus starts on "Cancel".
- **States:** a loading spinner, and the empty state "No images on the TV".

### 3.8 Settings panel

Rows are focusable. OK edits, cycles or toggles the value shown on the right.

| Group | Rows |
| --- | --- |
| General | TV name (dialog: "TV name" field, "Save" / "Cancel", "Use 1 to N characters"); Language: System / English |
| Display | Screen edges (overscan): "Full screen" or per-edge %; Status strip: Always / Auto-hide / Off; Picture-mode tip: "Show again"; Default background: Black / 18 % grey / White; Default overlay colour; Default overlay opacity 10–100 % |
| Screen | Keep screen on while an image shows; Dim when idle: Off / After N min; End-of-pose signal: Screen flash / Sound / None |
| Session | Restore last scene on start |
| Storage | Library cap (images) 100–2000; Library cap (GB) 0.5–4.0; usage line and bar (amber/red when over); "Remove oldest unused..."; "Delete all images..." (two confirms) |
| Pairing | Allow new phones to pair; Forget all phones |
| Updates | Update source address "Change..."; Check for updates at start |
| Diagnostics | Profiling overlay; Show IP and port on the viewer |
| Reset | Reset settings; Factory reset (two confirms) |

- **Control types used:** a text row with a value, a cycling option, a stepper (− / value / +), a toggle and an action row. An inline status message under Storage is shown in amber.
- **Confirm texts:**
  - "Remove the oldest unused images? Favourites, album images and the image on screen are kept." → "Remove". The result reads "Removed N images." or "Nothing to remove: the library is under 90 % of its cap".
  - "Delete all images from this TV?" → "Really delete every image? This cannot be undone." → "Yes, delete everything".
  - "Factory reset? This deletes all images, forgets all phones and resets all settings." → "Really erase everything on this TV? This cannot be undone." → "Yes, factory reset".
- **Screen edges calibration** (full-screen):
  - Four corner markers and the title "Screen edges".
  - The instruction "Move the edges in until all four corner markers are…" (fully visible).
  - Edge labels: "All edges", "Left N %", "Top N %", "Right N %", "Bottom N %".
  - Key hint: "Left / Right: pick edge    Up / Down: change …".

### 3.9 Remote shortcuts panel

The title "Remote shortcuts" and the note "On the image, with the drawer closed.". Below is a table of key names and descriptions, generated from the same list the remote uses (section 3.2).

### 3.10 Check for updates panel

- **Info:** "Installed version: X", "Update address: … / not set".
- **Buttons:** "Check now", "Change address" (dialog "Update address" with the on-screen keyboard, "Save" / "Cancel").
- **States:**
  - Checking: "Connecting to …"
  - Up to date: "You have the latest version"
  - Available: "Update available: version X" and "Install"
  - Downloading: "Downloading X... N%" with a progress bar
  - Installing: "Installing... follow the system installer."
  - Blocked: "Android blocked the install. In the settings screen that…" and "Install"
  - Error: the reason (for example "Could not reach the update server at …", "Download damaged, try again") and "Try again"

### 3.11 About panel

Rows: Version ("0.2.0 (code 3)"), Address (host:port, or "Not connected to Wi-Fi"), hub id, Library (count and size), Screen (logical, physical and pixel ratio, for 4K checks). There is also a "Licences" button.

### 3.12 Shared TV components

- **`TvFocusable`:** the base of every interactive element. It shows a focus ring and focus fill, and OK activates it.
- **`TvButton`:** label plus optional icon, a primary variant, and a disabled state (null `onTap`).
- **`TvPanelTitle`:** the panel heading.
- **`showTvConfirm`:** a modal with a message and Cancel plus a confirm label. Focus starts on Cancel. It is used for every destructive action.
- **Text-entry dialogs:** the TV name and the update address.

---

## 4. Cross-cutting behaviour the design must carry

1. **Live sync.** Every phone change shows on the TV within the latency budget. Drags send live frames; a release commits one undo step. The preview and the TV must look the same.
2. **Composite frame.** Guides, grids, crop, fit and measurements use the bounding box of the visible layers. While a layer is dragged the frame holds still and re-fits on release.
3. **Undo/redo.** Up to 50 steps per session, shared by all phones. Every discrete change and every gesture release is a step.
4. **Roles.** The owner (the first phone, or the TV remote) can delete and change storage and settings. Controllers do everything else. Owner-only controls are hidden from controllers, not disabled.
5. **Connection states:** connected, reconnecting, offline, TV app closed. Each needs a colour, an icon and copy. Controls that need the TV are disabled offline, and the preview stays visible.
6. **Destructive actions** always confirm. Large ones (delete all, factory reset) confirm twice. Confirms say what is freed and what breaks (missing images in saved scenes, the image on screen).
7. **Empty states** on every list: no images, no albums, no scenes, no phones, no saved TVs, nothing picked.
8. **Error copy pattern:** "Couldn't X. Try again." with a retry action where one makes sense.
9. **Toasts and snackbars** on the phone and **shortcut labels** on the TV are the short confirmation channel.
10. **Values accuracy.** The TV picture must not be tinted by the UI. Overlays on the picture are neutral (black or navy translucent, white text). Guide colours and opacity are user-chosen, with auto-contrast as an option.
11. **Accessibility.** Phone targets are at least 48 dp. Every icon has a label or tooltip. Gesture controls have semantics labels. TV text is 20 px or more at 1080p logical size, and focus must be visible from across the room.

---

## 5. Component checklist for the design system

**Phone**

- **Bars and navigation:** top bar with status chip; labelled icon button; five-tab bottom toolbar; bottom sheet (half height, 92 % height); full-screen editor (crop, scanner).
- **Live preview:** frame, active-tool chip (removable), coach mark, selection outline, guide handles.
- **Buttons:** filled, tonal (large lock buttons), outlined, text, icon, danger (full width).
- **Inputs:** segmented control, switch tile, slider with explanation, stepper (Fewer/More), chip/choice chip, colour swatch, dropdown, text field (name, PIN, address).
- **Lists:** list tile with thumbnail, checkbox list tile with badges, thumbnail grid tile, layer row card (icon strip), upload row with progress and status.
- **Feedback:** alert dialog (confirm, text entry, list choice), snackbar/toast, offline banner, progress bar (storage, upload), loader and empty and error blocks.
- **Picker:** loupe, swatch plus hex/RGB readout, value scale strip, palette row.
- **Onboarding:** page dots.

**TV**

- **Focus:** focusable with ring and fill.
- **Drawer:** item with badge, side panel, scrim.
- **Controls:** TV button (primary, normal, disabled); settings row types (value, option, stepper, toggle, action, group header).
- **Images:** thumbnail grid cell with caption bar and mark badge.
- **Dialogs:** confirm dialog, text-entry dialog with keyboard, pair dialog (QR, PIN, countdown).
- **Overlays on the picture:** status pill, shortcut label, tip pill, IP line, corner timer with progress, break screen, session-complete card, eye-rest banner, pose flash, welcome card, failed card, update toast, idle dim.
- **Full-screen tools:** calibration screen with corner markers.
